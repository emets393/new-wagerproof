package com.wagerproof.core.stores

import androidx.compose.runtime.Stable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.models.MLBPropMatchup
import com.wagerproof.core.models.MLBPropsInsight
import com.wagerproof.core.models.NFLPropPlayer
import com.wagerproof.core.models.NflCheatEntry
import com.wagerproof.core.models.NflSpotlight
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import com.wagerproof.core.models.NFLPropsInsight
import com.wagerproof.core.models.NFLPropsInsightSummary
import com.wagerproof.core.models.NFLTeams
import com.wagerproof.core.models.PropsInsightSummary
import com.wagerproof.core.services.MLBPlayerPropsService
import com.wagerproof.core.services.NFLPlayerPropsService
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * The MLB and NFL player-prop slates, shared by Home, Search and the matchup pages.
 * Each has its own 5-minute cache that pull-to-refresh bypasses. NBA props load
 * through `HomeFeedStore`.
 */
@Stable
class PropsStore(
    private val service: MLBPlayerPropsService = MLBPlayerPropsService.shared,
    private val nflService: NFLPlayerPropsService = NFLPlayerPropsService.shared,
) {

    enum class Sport { MLB, NFL }

    // MARK: - Observable state

    var matchups by mutableStateOf<List<MLBPropMatchup>>(emptyList()); private set
    var nflPlayers by mutableStateOf<List<NFLPropPlayer>>(emptyList()); private set

    /** When true, NFL props load from `nfl_slate_*` staging tables. */
    var slatePreviewEnabled by mutableStateOf(false)

    // Snapshot-observable so the MLB/NFL-specific getters recompose the game
    // sheet + search hydrate paths.
    private val loadState = mutableStateMapOf<Sport, LoadState>()
    private val lastFetched = mutableStateMapOf<Sport, Long>()

    /** 5-minute cache TTL — matches the games feed. */
    private val ttlMs: Long = 300 * 1000L

    // MARK: - Derived state

    /** Why a slate could not load. Null once any version of it is on hand. */
    fun errorMessage(sport: Sport): String? = (loadState[sport] as? LoadState.Failed)?.message

    // Derived MLB caches, all invalidated by the slate itself: `matchups` is the
    // only input, so replacing it rebuilds the index and drops the memo. Mirrors
    // iOS PropsStore.swift:59-98 (matchupIndex / sortedMatchupsCache /
    // insightSummaryCache), where `setMatchups` is the single funnel.
    //
    // `derivedStateOf` rather than plain fields: reads stay snapshot-observable,
    // so the props feed and the MLB sheet still recompose after a refresh.
    private val matchupIndexState = derivedStateOf {
        // First-wins on a duplicate game_pk, matching the previous
        // `firstOrNull` lookup and iOS's `uniquingKeysWith: { first, _ in first }`.
        val index = LinkedHashMap<Int, MLBPropMatchup>(matchups.size)
        for (matchup in matchups) if (!index.containsKey(matchup.gamePk)) index[matchup.gamePk] = matchup
        index
    }

    private val sortedMatchupsState = derivedStateOf {
        matchups.sortedWith(compareBy({ it.officialDate }, { it.gameTimeEt ?: "" }))
    }

    // Plain map, not snapshot state: the MLB sheet reads this from a composable
    // body and writing observable state during composition is illegal.
    // Correctness comes from `matchupIndexState` — a new slate produces a new
    // index instance, which clears the memo below.
    private val insightSummaryCache = HashMap<Int, PropsInsightSummary?>()
    private var insightSummarySource: Map<Int, MLBPropMatchup>? = null
    private val nflInsightCache = HashMap<String, NFLPropsInsightSummary?>()
    private var nflInsightSource: List<NFLPropPlayer>? = null

    /** Per-game lookup for the MLB game-sheet "Player Props" widget. */
    fun matchup(gamePk: Int): MLBPropMatchup? = matchupIndexState.value[gamePk]

    /**
     * Memoized [MLBPropsInsight.summary] for one game.
     *
     * The uncached call walks every player in the matchup, picks a headline
     * prop, and makes five passes over that player's ~120-entry season log —
     * far too expensive to re-run on every recomposition of the props widget.
     * Null is memoized too (a matchup with no headline props hides the card),
     * so the miss path can't re-run the pipeline every frame.
     */
    fun propsInsightSummary(gamePk: Int): PropsInsightSummary? {
        val index = matchupIndexState.value
        if (insightSummarySource !== index) {
            insightSummaryCache.clear()
            insightSummarySource = index
        }
        if (insightSummaryCache.containsKey(gamePk)) return insightSummaryCache[gamePk]
        val built = index[gamePk]?.let { MLBPropsInsight.summary(it) }
        insightSummaryCache[gamePk] = built
        return built
    }

    /** The MLB game sheet reads these for the first-hydrate skeleton rule. */
    val isLoadingMLB: Boolean get() = loadState[Sport.MLB] is LoadState.Loading
    val hasLoadedMLB: Boolean get() = lastFetched[Sport.MLB] != null

    val isLoadingNFL: Boolean get() = loadState[Sport.NFL] is LoadState.Loading
    val hasLoadedNFL: Boolean get() = lastFetched[Sport.NFL] != null

    /**
     * Matchups ordered by game time (the service already orders by date then
     * time; this keeps a stable secondary sort if the API order drifts).
     *
     * Memoized, so the returned list keeps a stable identity between slates —
     * screen-side derivations (`PlayerPropFeed.items`,
     * `MLBPropGameFilterOptions.build`) can `remember(...)` on it.
     */
    fun sortedMatchups(): List<MLBPropMatchup> = sortedMatchupsState.value

    /**
     * Players in this matchup — team-abbr matching, not `game_id`. Player
     * pages synthesize a game key that may not match prediction row ids.
     */
    fun nflPlayers(matchingAway: String, home: String): List<NFLPropPlayer> {
        val teams = setOf(NFLTeams.abbr(matchingAway).uppercase(), NFLTeams.abbr(home).uppercase())
        return nflPlayers.filter { player ->
            val team = player.team?.let { NFLTeams.abbr(it).uppercase() } ?: return@filter false
            val opp = player.opponent?.let { NFLTeams.abbr(it).uppercase() } ?: return@filter false
            team in teams && opp in teams
        }
    }

    /** Memoized matchup digest for the NFL game-sheet Player Props widget. */
    fun nflPropsInsight(matchingAway: String, home: String): NFLPropsInsightSummary? {
        val key = "${NFLTeams.abbr(matchingAway).uppercase()}|${NFLTeams.abbr(home).uppercase()}"
        if (nflInsightSource !== nflPlayers) {
            nflInsightCache.clear()
            nflInsightSource = nflPlayers
        }
        if (nflInsightCache.containsKey(key)) return nflInsightCache[key]
        val built = NFLPropsInsight.summary(nflPlayers(matchingAway, home))
        nflInsightCache[key] = built
        return built
    }

    // MARK: - Fetch

    private val mlbMutex = Mutex()
    private val nflMutex = Mutex()

    /** Loads the MLB slate unless a fresh one is cached. */
    suspend fun refreshMLB(force: Boolean = false): Unit = mlbMutex.withLock {
        val last = lastFetched[Sport.MLB]
        if (!force && loadState[Sport.MLB] is LoadState.Loaded && last != null &&
            System.currentTimeMillis() - last < ttlMs
        ) {
            return
        }
        if (matchups.isEmpty()) loadState[Sport.MLB] = LoadState.Loading
        try {
            matchups = service.fetchMatchups()
            lastFetched[Sport.MLB] = System.currentTimeMillis()
            loadState[Sport.MLB] = LoadState.Loaded
        } catch (cancellation: CancellationException) {
            loadState[Sport.MLB] = if (matchups.isEmpty()) LoadState.Idle else LoadState.Loaded
            throw cancellation
        } catch (e: Exception) {
            loadState[Sport.MLB] =
                if (matchups.isEmpty()) LoadState.Failed(friendlyError(e)) else LoadState.Loaded
        }
    }

    /** NFL-specific hydrate for search — mirrors [refreshMLB]. */
    suspend fun refreshNFL(force: Boolean = false): Unit = nflMutex.withLock {
        val last = lastFetched[Sport.NFL]
        if (!force && loadState[Sport.NFL] is LoadState.Loaded && last != null &&
            System.currentTimeMillis() - last < ttlMs
        ) {
            return
        }
        if (nflPlayers.isEmpty()) loadState[Sport.NFL] = LoadState.Loading
        try {
            nflPlayers = nflService.fetchPlayers()
            val first = nflPlayers.firstOrNull()
            if (first?.season != reportsWeek?.first || first?.week != reportsWeek?.second) nflCheat = emptyList()
            lastFetched[Sport.NFL] = System.currentTimeMillis()
            loadState[Sport.NFL] = LoadState.Loaded
        } catch (cancellation: CancellationException) {
            loadState[Sport.NFL] = if (nflPlayers.isEmpty()) LoadState.Idle else LoadState.Loaded
            throw cancellation
        } catch (e: Exception) {
            loadState[Sport.NFL] =
                if (nflPlayers.isEmpty()) LoadState.Failed(friendlyError(e)) else LoadState.Loaded
        }
    }

    var nflCheat by mutableStateOf<List<NflCheatEntry>>(emptyList()); private set
    var nflRecord by mutableStateOf<List<NflSpotlight>>(emptyList()); private set
    private val reportsMutex = Mutex()
    private var reportsTime = 0L
    private var reportsWeek: Pair<Int, Int>? = null

    /** These larger reports are needed only while browsing the props filter. */
    suspend fun refreshNFLReports(force: Boolean = false): Unit = reportsMutex.withLock {
        val player = nflPlayers.firstOrNull() ?: return
        val season = player.season ?: return
        val week = player.week ?: return
        val key = season to week
        if (!force && reportsWeek == key && System.currentTimeMillis() - reportsTime < ttlMs) return
        if (reportsWeek != key) nflCheat = emptyList()
        coroutineScope {
            val record = async { nflService.spotlightHistory() }
            val sheet = async { nflService.cheatSheet(season, week) }
            val history = record.await().filter { it.graded }
            val cheat = sheet.await()
            // A refresh can move to the next week while this report is in flight.
            if (nflPlayers.firstOrNull()?.let { it.season == season && it.week == week } != true) return@coroutineScope
            nflRecord = history
            nflCheat = cheat
            reportsWeek = key
            reportsTime = if (nflRecord.isNotEmpty() && nflCheat.isNotEmpty()) System.currentTimeMillis() else 0L
        }
    }

    private fun friendlyError(error: Throwable): String =
        if (error is IOException) "No connection. Pull to retry."
        else "Couldn't load player props. Pull to retry."

    // MARK: - Debug

    /** Test-only seeding hook for parity-screenshot builds. */
    fun debugSetMatchups(matchups: List<MLBPropMatchup>) {
        this.matchups = matchups
        this.loadState[Sport.MLB] = LoadState.Loaded
        this.lastFetched[Sport.MLB] = System.currentTimeMillis()
    }

    fun debugSetNflPlayers(nflPlayers: List<NFLPropPlayer>) {
        this.nflPlayers = nflPlayers
        this.loadState[Sport.NFL] = LoadState.Loaded
        this.lastFetched[Sport.NFL] = System.currentTimeMillis()
    }
}
