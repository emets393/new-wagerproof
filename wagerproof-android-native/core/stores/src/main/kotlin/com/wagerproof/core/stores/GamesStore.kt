package com.wagerproof.core.stores

import androidx.compose.runtime.Stable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.models.BasketballSignalMarket
import com.wagerproof.core.models.FootballBlanketSignals
import com.wagerproof.core.models.GameListSort
import com.wagerproof.core.models.SignalBoardRank
import com.wagerproof.core.models.CFBSlateFlag
import com.wagerproof.core.models.CFBPredictedScore
import com.wagerproof.core.models.CFBPrediction
import com.wagerproof.core.models.CFBTeamAssets
import com.wagerproof.core.models.MLBGame
import com.wagerproof.core.models.MLBSignalItem
import com.wagerproof.core.models.MLBTeamMapping
import com.wagerproof.core.models.MLBTeams
import com.wagerproof.core.models.NBAFirstHalfMarket
import com.wagerproof.core.models.NBAGame
import com.wagerproof.core.models.NBASlateSignal
import com.wagerproof.core.models.NCAABGame
import com.wagerproof.core.models.NCAABSchoolColors
import com.wagerproof.core.models.NCAABTeamAssets
import com.wagerproof.core.models.NFLPrediction
import com.wagerproof.core.models.serialization.FlexibleStringSerializer
import com.wagerproof.core.models.serialization.WagerproofJson
import com.wagerproof.core.services.BuildFlags
import com.wagerproof.core.services.CFBSignalDefinitionsService
import com.wagerproof.core.services.CFBTeamsService
import com.wagerproof.core.services.NFLTeamsService
import com.wagerproof.core.services.ServiceDates
import com.wagerproof.core.services.SignalPerformanceService
import com.wagerproof.core.services.SignalSport
import com.wagerproof.core.services.ServiceHttp
import com.wagerproof.core.services.SupabaseClients
import com.wagerproof.core.services.runCatchingCancellable
import io.github.jan.supabase.postgrest.from
import okhttp3.Request
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * `GamesStore` mirrors the RN `(tabs)/index.tsx` data layer end-to-end (port of
 * iOS `GamesStore.swift`, the largest store).
 *
 * It owns five per-sport caches (`nfl`, `cfb`, `nba`, `ncaab`, `mlb`), each with
 * its own games array + `lastFetched` timestamp. Cache TTL is 5 minutes (matches
 * RN: `Date.now() - cached.lastFetch < 5 * 60 * 1000`).
 *
 * `refresh(sport, force)` runs the matching per-sport query against the CFB
 * (sports-data) Supabase project. NFL is a slate-first path (`nfl_slate_feed`)
 * falling back to a 4-way legacy merge; CFB is slate-only (`cfb_slate_feed` +
 * flags, hardcoded week 7); NBA/NCAAB/MLB are per-sport merges. All queries are
 * byte-identical to RN — do NOT change select strings / table names.
 *
 * NFL note: `NFLPrediction` (models) has private serialization backing fields, so
 * it can't be constructed field-by-field from this module. Both NFL paths instead
 * assemble a `JsonObject` with the derived wire keys and decode it through
 * `WagerproofJson` — this also inherits the model's fully-tolerant decode.
 */
@Stable
class GamesStore(cacheDirectory: (() -> java.io.File)? = null) {

    enum class Sport(val label: String) {
        mlb("MLB"), nba("NBA"), ncaab("NCAAB"), nfl("NFL"), cfb("CFB");

        val id: String get() = name

        companion object {
            // Seasonal sport ordering keys off ET, matching the app's sports-date logic.
            private val GAMES_ET: ZoneId = ZoneId.of("America/New_York")

            /**
             * Picker display order, seasonal: football-first from Sept 1 through
             * Feb 15 (kickoff → Super Bowl), MLB-first the rest of the year. Uses
             * ET to match the rest of the app's sports-date logic.
             */
            fun displayOrder(date: LocalDate = LocalDate.now(GAMES_ET)): List<Sport> {
                val month = date.monthValue
                val day = date.dayOfMonth
                val footballSeason = month >= 9 || month == 1 || (month == 2 && day <= 15)
                return if (footballSeason) listOf(nfl, cfb, mlb, nba, ncaab)
                else listOf(mlb, nfl, cfb, nba, ncaab)
            }
        }
    }

    enum class SortMode(val raw: String) {
        TIME("time"), SPREAD("spread"), OU("ou"), ML("ml"), SIGNALS("signals"),
    }

    /** Per-sport cached games. Mirrors RN `cachedData: {nfl: {games,...}, ...}`. */
    @Serializable
    data class SportFeed(
        val nfl: List<NFLPrediction> = emptyList(),
        val cfb: List<CFBPrediction> = emptyList(),
        val nba: List<NBAGame> = emptyList(),
        val ncaab: List<NCAABGame> = emptyList(),
        val mlb: List<MLBGame> = emptyList(),
    )

    // Store-owned scope; refreshes are awaited by the screen, but the scope keeps
    // parity with the architecture contract and is cancelled by close().
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /**
     * One shared request per sport. The tab shell owns the canonical eager
     * hydrate; this still protects against another screen lifecycle or a fast
     * pull-to-refresh joining the same sport before its TTL stamp is written.
     */
    private val refreshTasks = InFlightTaskRegistry<Sport>(scope)

    fun close() = scope.cancel()

    // MARK: - Observable state

    var games: SportFeed by mutableStateOf(SportFeed()); private set
    var nbaSignalsByGame by mutableStateOf<Map<Int, List<NBASlateSignal>>>(emptyMap()); private set
    var nbaSignalsByAbbr by mutableStateOf<Map<String, List<NBASlateSignal>>>(emptyMap()); private set
    /** Distinct `ncaab_slate_flags.signal_key` values per CBBD game id. The feed badge. */
    var ncaabSignalCountByGame by mutableStateOf<Map<Int, Int>>(emptyMap()); private set
    private var ncaabColorsLoaded = false
    var nbaFirstHalfByGame by mutableStateOf<Map<Int, List<NBAFirstHalfMarket>>>(emptyMap()); private set
    var nbaFirstHalfByAbbr by mutableStateOf<Map<String, List<NBAFirstHalfMarket>>>(emptyMap()); private set

    fun ncaabSignalCount(gameId: Int): Int = ncaabSignalCountByGame[gameId] ?: 0

    fun nbaSignals(gameId: Int, date: String, home: String, away: String): List<NBASlateSignal> {
        nbaSignalsByGame[gameId]?.takeIf { it.isNotEmpty() }?.let { return it }
        return nbaSignalsByAbbr["${date.take(10)}|$home|$away"].orEmpty()
    }

    fun nbaFirstHalf(gameId: Int, date: String, home: String, away: String): List<NBAFirstHalfMarket> {
        nbaFirstHalfByGame[gameId]?.takeIf { it.isNotEmpty() }?.let { return it }
        return nbaFirstHalfByAbbr["${date.take(10)}|$home|$away"].orEmpty()
    }
    // Explicit generic: without it the delegate infers Map<Sport, LoadState.Idle>,
    // whose setter would reject a Map<Sport, LoadState> (invariant value type).
    var loadState: Map<Sport, LoadState> by mutableStateOf<Map<Sport, LoadState>>(Sport.entries.associateWith { LoadState.Idle }); private set
    var lastFetched: Map<Sport, Long> by mutableStateOf(emptyMap()); private set

    /** Currently-selected sport. Defaults to the first sport in the seasonal picker order. */
    var selectedSport: Sport by mutableStateOf(Sport.displayOrder().firstOrNull() ?: Sport.mlb)

    /** Per-sport sort mode. Mirrors RN `sortModes` record. */
    var sortModes: Map<Sport, SortMode> by mutableStateOf(Sport.entries.associateWith { SortMode.TIME })

    /**
     * Best signal ROI (percentage points) and signal count, keyed by game id.
     * Filled when each sport's slate loads.
     */
    var signalRanks: Map<Sport, Map<String, SignalBoardRank>> by mutableStateOf(
        Sport.entries.associateWith { emptyMap() },
    )
        private set

    /** Per-sport search text. Mirrors RN `searchTexts` record. */
    var searchTexts: Map<Sport, String> by mutableStateOf(Sport.entries.associateWith { "" })

    /**
     * When true, NFL/CFB load from slate staging tables. Set by the tab shell
     * from `AdminModeStore.slatePreviewEnabled`. (Kept for parity; the fetch
     * paths already prefer slate tables when present.)
     */
    var slatePreviewEnabled: Boolean by mutableStateOf(false)

    private val cacheTTL: Long = 5 * 60 * 1000

    fun nflGames(): List<NFLPrediction> = games.nfl
    fun cfbGames(): List<CFBPrediction> = games.cfb
    fun mlbGames(): List<MLBGame> = games.mlb

    fun isLoading(sport: Sport): Boolean = (loadState[sport] ?: LoadState.Idle).isLoading

    fun errorMessage(sport: Sport): String? = (loadState[sport] ?: LoadState.Idle).errorMessage

    // MARK: - Refresh entry points

    /**
     * Refresh a single sport. Honors the 5-minute cache TTL unless `force` is
     * true (pull-to-refresh path). Errors are surfaced via `loadState`.
     *
     * The iOS DEBUG "Dummy Data Mode" branch (captured offseason slates) has no
     * Android equivalent (no `DummyData` harness ported) — see [debugSet].
     */
    suspend fun refresh(sport: Sport, force: Boolean = false) {
        // Mirror RN: skip if cached + within TTL + not forced.
        if (!force) {
            val last = lastFetched[sport]
            if (last != null && System.currentTimeMillis() - last < cacheTTL) return
        }
        // `lastFetched` is only written AFTER a fetch succeeds, so the TTL check
        // above cannot stop a second caller that arrives while the first is
        // still in flight (cold start used to run every sport 2-3x). Coalesce
        // per sport instead — matches iOS GamesStore.refresh.
        refreshTasks.run(sport) { performRefresh(sport) }
    }

    private val snapshots = cacheDirectory?.let(::GamesSnapshotCache)
    var restoredAt by mutableStateOf<Map<Sport, Long>>(emptyMap()); private set

    suspend fun loadAtLaunch() = coroutineScope {
        val first = selectedSport
        val visible = async { refresh(first) }
        kotlinx.coroutines.withTimeoutOrNull(350L) { visible.await() }
        Sport.entries.filterNot { it == first }.map { async { refresh(it) } }.awaitAll()
        Unit
    }

    private fun snapshot(sport: Sport): GamesSnapshot {
        val feed = when (sport) {
            Sport.nfl -> SportFeed(nfl = games.nfl)
            Sport.cfb -> SportFeed(cfb = games.cfb)
            Sport.mlb -> SportFeed(mlb = games.mlb)
            Sport.nba -> SportFeed(nba = games.nba)
            Sport.ncaab -> SportFeed(ncaab = games.ncaab)
        }
        val value = GamesSnapshot(System.currentTimeMillis(), feed, signalRanks[sport].orEmpty())
        return when (sport) {
            Sport.ncaab -> value.copy(counts = ncaabSignalCountByGame)
            Sport.nba -> value.copy(
                signals = nbaSignalsByGame, signalsByTeam = nbaSignalsByAbbr,
                halves = nbaFirstHalfByGame, halvesByTeam = nbaFirstHalfByAbbr,
            )
            else -> value
        }
    }

    internal fun restore(sport: Sport, value: GamesSnapshot) {
        if (slatePreviewEnabled || lastFetched[sport] != null) return
        games = when (sport) {
            Sport.nfl -> games.copy(nfl = value.feed.nfl)
            Sport.cfb -> {
                if (!CFBTeamAssets.isLoaded) {
                    CFBTeamAssets.install(value.feed.cfb.flatMap { listOfNotNull(it.homeTeamRef, it.awayTeamRef) })
                }
                games.copy(cfb = value.feed.cfb)
            }
            Sport.mlb -> games.copy(mlb = value.feed.mlb)
            Sport.ncaab -> {
                ncaabSignalCountByGame = value.counts
                games.copy(ncaab = value.feed.ncaab)
            }
            Sport.nba -> {
                nbaSignalsByGame = value.signals
                nbaSignalsByAbbr = value.signalsByTeam
                nbaFirstHalfByGame = value.halves
                nbaFirstHalfByAbbr = value.halvesByTeam
                games.copy(nba = value.feed.nba)
            }
        }
        putRanks(sport, value.ranks)
        restoredAt = restoredAt + (sport to value.saved)
    }

    /** The single mutation path behind a coalesced per-sport request. */
    private suspend fun performRefresh(sport: Sport) {
        val cache = snapshots?.takeUnless { slatePreviewEnabled }
        val firstLoad = loadState[sport] == LoadState.Idle
        loadState = loadState + (sport to LoadState.Loading)
        try {
            if (firstLoad) cache?.read(sport)?.let { restore(sport, it) }
            when (sport) {
                Sport.nfl -> fetchNFL()
                Sport.cfb -> fetchCFB()
                Sport.nba -> fetchNBA()
                Sport.ncaab -> fetchNCAAB()
                Sport.mlb -> fetchMLB()
            }
            loadState = loadState + (sport to LoadState.Loaded)
            restoredAt = restoredAt - sport
            lastFetched = lastFetched + (sport to System.currentTimeMillis())
            if (cache != null && !slatePreviewEnabled) cache.write(sport, snapshot(sport))
        } catch (cancellation: CancellationException) {
            // Leaving the tab mid-fetch is not a failure: reset to Idle so the
            // next visit re-fetches instead of showing "Failed to fetch …", and
            // rethrow so the parent job actually learns the child was cancelled.
            loadState = loadState + (sport to LoadState.Idle)
            throw cancellation
        } catch (e: Throwable) {
            loadState = loadState + (sport to LoadState.Failed("Failed to fetch ${sport.label} games"))
        }
    }

    /**
     * Re-run only the sports whose last attempt FAILED. A no-op on the happy
     * path (nothing is `Failed`), so screens can call it on every mount without
     * reintroducing the duplicate cold-start fetches the shell hydrate removed.
     *
     * Needed because that shell hydrate is keyed on `Unit` and runs once per
     * process: a sport that lost its cold-start fetch to a network blip is
     * invisible until the user selects it in the picker, while every
     * cross-surface consumer that resolves games out of this store (Search,
     * Outliers detail, WagerBot) silently degrades to "no results" for it.
     */
    suspend fun retryFailed() {
        coroutineScope {
            Sport.entries
                .filter { loadState[it] is LoadState.Failed }
                .map { sport -> async { refresh(sport) } }
                .awaitAll()
        }
    }

    /** Refresh every available sport in parallel. Mirrors RN's mount-time loop. */
    suspend fun refreshAll(force: Boolean = false) {
        coroutineScope {
            Sport.entries.map { sport -> async { refresh(sport, force) } }.awaitAll()
        }
    }

    // MARK: - Filtered + sorted accessors
    //
    // Every list below is memoized with `derivedStateOf`, the Compose analogue
    // of iOS's `SortedCacheKey` + `feedVersions` pair (GamesStore.swift:97-122,
    // 198-230). Without it the whole feed is re-filtered and re-sorted on every
    // read, and the reads happen inside the games LazyColumn's content lambda —
    // i.e. once per recomposition, on the main thread.
    //
    // `derivedStateOf` (rather than a plain field keyed on a version counter,
    // as on iOS) because it also preserves the snapshot reads: callers stay
    // subscribed to `games` / `searchTexts` / `sortModes` and still recompose
    // when the feed changes. A non-observable cache would freeze the list.

    private val sortedNflState = derivedStateOf {
        val q = normalizedSearchText(Sport.nfl)
        val filtered = if (q.isEmpty()) games.nfl else games.nfl.filter {
            it.homeTeam.lowercase().contains(q) || it.awayTeam.lowercase().contains(q)
        }
        sortNFL(filtered, sortModes[Sport.nfl] ?: SortMode.TIME)
    }

    private val sortedCfbState = derivedStateOf {
        val q = normalizedSearchText(Sport.cfb)
        val filtered = if (q.isEmpty()) games.cfb else games.cfb.filter {
            it.homeTeam.lowercase().contains(q) || it.awayTeam.lowercase().contains(q)
        }
        sortCFB(filtered, sortModes[Sport.cfb] ?: SortMode.TIME)
    }

    private val sortedNbaState = derivedStateOf {
        val q = normalizedSearchText(Sport.nba)
        val filtered = if (q.isEmpty()) games.nba else games.nba.filter {
            it.homeTeam.lowercase().contains(q) || it.awayTeam.lowercase().contains(q)
        }
        sortNBA(filtered, sortModes[Sport.nba] ?: SortMode.TIME)
    }

    private val sortedNcaabState = derivedStateOf {
        val q = normalizedSearchText(Sport.ncaab)
        val filtered = if (q.isEmpty()) games.ncaab else games.ncaab.filter {
            it.homeTeam.lowercase().contains(q) || it.awayTeam.lowercase().contains(q)
        }
        sortNCAAB(filtered, sortModes[Sport.ncaab] ?: SortMode.TIME)
    }

    private val sortedMlbState = derivedStateOf {
        val q = normalizedSearchText(Sport.mlb)
        val filtered = if (q.isEmpty()) games.mlb else games.mlb.filter {
            (it.homeTeamName ?: "").lowercase().contains(q) ||
                (it.awayTeamName ?: "").lowercase().contains(q) ||
                it.homeAbbr.lowercase().contains(q) ||
                it.awayAbbr.lowercase().contains(q)
        }
        sortMLB(filtered, sortModes[Sport.mlb] ?: SortMode.TIME)
    }

    fun sortedNFL(): List<NFLPrediction> = sortedNflState.value

    fun sortedCFB(): List<CFBPrediction> = sortedCfbState.value

    fun sortedNBA(): List<NBAGame> = sortedNbaState.value

    fun sortedNCAAB(): List<NCAABGame> = sortedNcaabState.value

    fun sortedMLB(): List<MLBGame> = sortedMlbState.value

    /** Trim-then-lowercase, matching iOS `normalizedSearchText(for:)`. */
    private fun normalizedSearchText(sport: Sport): String =
        (searchTexts[sport] ?: "").trim().lowercase()

    private fun sortNFL(list: List<NFLPrediction>, mode: SortMode): List<NFLPrediction> {
        val ranks = signalRanks[Sport.nfl].orEmpty()
        if (mode == SortMode.SIGNALS && list.none { (ranks[it.gameId]?.count ?: 0) > 0 }) {
            return sortNFL(list, SortMode.TIME)
        }
        val anyRated = list.any { ranks[it.gameId]?.bestRoi != null }
        return list.sortedWith { a, b ->
            val primary = when (mode) {
                SortMode.TIME -> 0
                SortMode.SPREAD -> GameListSort.higherFirst(
                    GameListSort.magnitude(a.fgSpreadEdge),
                    GameListSort.magnitude(b.fgSpreadEdge),
                )
                SortMode.OU -> GameListSort.higherFirst(nflTotal(a), nflTotal(b))
                SortMode.ML -> GameListSort.higherFirst(
                    GameListSort.moneylineValue(a.homeAwayMlProb, a.homeMl, a.awayMl),
                    GameListSort.moneylineValue(b.homeAwayMlProb, b.homeMl, b.awayMl),
                )
                SortMode.SIGNALS -> GameListSort.signalsFirst(
                    ranks[a.gameId] ?: SignalBoardRank.empty,
                    ranks[b.gameId] ?: SignalBoardRank.empty,
                    anyRated,
                )
            }
            if (primary != 0) primary else epoch(a.gameDate).compareTo(epoch(b.gameDate))
        }
    }

    private fun nflTotal(game: NFLPrediction): Double? =
        GameListSort.magnitude(game.fgTotalEdge) ?: GameListSort.gap(game.predTotal, game.overLine)

    private fun sortCFB(list: List<CFBPrediction>, mode: SortMode): List<CFBPrediction> {
        val ranks = signalRanks[Sport.cfb].orEmpty()
        if (mode == SortMode.SIGNALS && list.none { (ranks[it.gameId]?.count ?: 0) > 0 }) {
            return sortCFB(list, SortMode.TIME)
        }
        val anyRated = list.any { ranks[it.gameId]?.bestRoi != null }
        return list.sortedWith { a, b ->
            val primary = when (mode) {
                SortMode.TIME -> 0
                SortMode.SPREAD -> GameListSort.higherFirst(
                    GameListSort.magnitude(a.fgSpreadEdge ?: a.homeSpreadDiff),
                    GameListSort.magnitude(b.fgSpreadEdge ?: b.homeSpreadDiff),
                )
                SortMode.OU -> GameListSort.higherFirst(cfbTotal(a), cfbTotal(b))
                SortMode.ML -> GameListSort.higherFirst(
                    GameListSort.moneylineValue(a.homeAwayMlProb ?: a.fgHomeWinProb, a.homeMl, a.awayMl),
                    GameListSort.moneylineValue(b.homeAwayMlProb ?: b.fgHomeWinProb, b.homeMl, b.awayMl),
                )
                SortMode.SIGNALS -> GameListSort.signalsFirst(
                    ranks[a.gameId] ?: SignalBoardRank.empty,
                    ranks[b.gameId] ?: SignalBoardRank.empty,
                    anyRated,
                )
            }
            if (primary != 0) primary else epoch(a.kickoff ?: a.gameTime).compareTo(epoch(b.kickoff ?: b.gameTime))
        }
    }

    private fun cfbTotal(game: CFBPrediction): Double? =
        GameListSort.magnitude(game.fgTotalEdge)
            ?: GameListSort.gap(game.fgPredTotal ?: game.predTotal, game.overLine ?: game.fgTotalClose)

    private fun sortNBA(list: List<NBAGame>, mode: SortMode): List<NBAGame> {
        val ranks = signalRanks[Sport.nba].orEmpty()
        if (mode == SortMode.SIGNALS && list.none { (ranks[it.gameId.toString()]?.count ?: 0) > 0 }) {
            return sortNBA(list, SortMode.TIME)
        }
        val anyRated = list.any { ranks[it.gameId.toString()]?.bestRoi != null }
        return list.sortedWith { a, b ->
            val primary = when (mode) {
                SortMode.TIME -> 0
                SortMode.SPREAD -> GameListSort.higherFirst(
                    GameListSort.gap(a.modelFairHomeSpread, a.homeSpread),
                    GameListSort.gap(b.modelFairHomeSpread, b.homeSpread),
                )
                SortMode.OU -> GameListSort.higherFirst(
                    GameListSort.gap(a.modelFairTotal, a.overLine),
                    GameListSort.gap(b.modelFairTotal, b.overLine),
                )
                SortMode.ML -> GameListSort.higherFirst(
                    GameListSort.moneylineValue(a.homeAwayMlProb, a.homeMl, a.awayMl),
                    GameListSort.moneylineValue(b.homeAwayMlProb, b.homeMl, b.awayMl),
                )
                SortMode.SIGNALS -> GameListSort.signalsFirst(
                    ranks[a.gameId.toString()] ?: SignalBoardRank.empty,
                    ranks[b.gameId.toString()] ?: SignalBoardRank.empty,
                    anyRated,
                )
            }
            if (primary != 0) primary else tipoff(a).compareTo(tipoff(b))
        }
    }

    private fun sortNCAAB(list: List<NCAABGame>, mode: SortMode): List<NCAABGame> {
        val ranks = signalRanks[Sport.ncaab].orEmpty()
        if (mode == SortMode.SIGNALS && list.none { (ranks[it.gameId.toString()]?.count ?: 0) > 0 }) {
            return sortNCAAB(list, SortMode.TIME)
        }
        val anyRated = list.any { ranks[it.gameId.toString()]?.bestRoi != null }
        return list.sortedWith { a, b ->
            val primary = when (mode) {
                SortMode.TIME -> 0
                SortMode.SPREAD -> GameListSort.higherFirst(ncaabSpread(a), ncaabSpread(b))
                SortMode.OU -> GameListSort.higherFirst(
                    GameListSort.gap(a.predTotalPoints, a.overLine),
                    GameListSort.gap(b.predTotalPoints, b.overLine),
                )
                SortMode.ML -> GameListSort.higherFirst(
                    GameListSort.moneylineValue(a.homeAwayMlProb, a.homeMl, a.awayMl),
                    GameListSort.moneylineValue(b.homeAwayMlProb, b.homeMl, b.awayMl),
                )
                SortMode.SIGNALS -> GameListSort.signalsFirst(
                    ranks[a.gameId.toString()] ?: SignalBoardRank.empty,
                    ranks[b.gameId.toString()] ?: SignalBoardRank.empty,
                    anyRated,
                )
            }
            if (primary != 0) primary else tipoff(a.gameTime, a.gameDate).compareTo(tipoff(b.gameTime, b.gameDate))
        }
    }

    /** Fair home spread versus the posted home spread. */
    private fun ncaabSpread(game: NCAABGame): Double? {
        val model = game.modelFairHomeSpread ?: game.predHomeMargin?.let { -it }
        return GameListSort.gap(model, game.homeSpread)
    }

    private fun sortMLB(list: List<MLBGame>, mode: SortMode): List<MLBGame> {
        val ranks = signalRanks[Sport.mlb].orEmpty()
        if (mode == SortMode.SIGNALS && list.none { (ranks[it.id]?.count ?: 0) > 0 }) {
            return sortMLB(list, SortMode.TIME)
        }
        val anyRated = list.any { ranks[it.id]?.bestRoi != null }
        return list.sortedWith { a, b ->
            val primary = when (mode) {
                SortMode.TIME -> 0
                // Baseball has no spread model. A leftover spread selection uses the moneyline edge.
                SortMode.SPREAD, SortMode.ML -> GameListSort.higherFirst(mlbMoneyline(a), mlbMoneyline(b))
                SortMode.OU -> GameListSort.higherFirst(
                    GameListSort.magnitude(a.ouEdge) ?: GameListSort.gap(a.ouFairTotal, a.totalLine),
                    GameListSort.magnitude(b.ouEdge) ?: GameListSort.gap(b.ouFairTotal, b.totalLine),
                )
                SortMode.SIGNALS -> GameListSort.signalsFirst(
                    ranks[a.id] ?: SignalBoardRank.empty,
                    ranks[b.id] ?: SignalBoardRank.empty,
                    anyRated,
                )
            }
            if (primary != 0) primary else epoch(a.gameTimeEt ?: a.officialDate).compareTo(epoch(b.gameTimeEt ?: b.officialDate))
        }
    }

    /** The larger published ML edge, matching the pill. */
    private fun mlbMoneyline(game: MLBGame): Double? {
        val home = game.homeMlEdgePct
        val away = game.awayMlEdgePct
        if (home != null && away != null) return kotlin.math.abs(maxOf(home, away))
        if (home != null) return kotlin.math.abs(home)
        if (away != null) return kotlin.math.abs(away)
        return GameListSort.moneylineValue(game.mlHomeWinProb, game.homeMl, game.awayMl)
    }

    private fun tipoff(game: NBAGame): String = game.gameTime.ifEmpty { game.gameDate }
    private fun tipoff(time: String, date: String): String = time.ifEmpty { date }
    private fun epoch(raw: String): Double = parseEpoch(raw) ?: Double.MAX_VALUE

    private fun putRanks(sport: Sport, ranks: Map<String, SignalBoardRank>) {
        signalRanks = signalRanks + (sport to ranks)
    }

    // MARK: - NFL fetch (slate-first, then legacy 4-way merge)

    private suspend fun fetchNFL() {
        val cfb = SupabaseClients.cfb

        // Preserve an existing board on failure, but retain the legacy
        // fallback when the user has no cards yet.
        val slate = runCatchingCancellable { fetchNFLSlate(cfb) }.getOrElse {
            if (games.nfl.isNotEmpty()) throw it
            emptyList()
        }
        if (slate.isNotEmpty()) {
            games = games.copy(nfl = slate)
            restoredAt = restoredAt - Sport.nfl
            putRanks(Sport.nfl, nflSignalRanks(cfb, slate))
            return
        }

        // Step 1: input view (no filters — matches RN exactly).
        val viewRows: List<NFLViewRow> = cfb.from("v_input_values_with_epa").select().decodeList()
        if (viewRows.isEmpty()) {
            games = games.copy(nfl = emptyList())
            putRanks(Sport.nfl, emptyMap())
            return
        }

        // Steps 2-4 are independent and optional, so they run together.
        val (predictionRows, bettingRows, weatherRows) = coroutineScope {
            // Step 2: predictions, latest run_id only (lexicographically largest).
            val predictionsD = async {
                runCatchingCancellable {
                    cfb.from("nfl_predictions_epa")
                        .select(columns = Columns.raw("training_key, home_away_ml_prob, home_away_spread_cover_prob, ou_result_prob, run_id"))
                        .decodeList<NFLPredictionRow>()
                }.getOrDefault(emptyList())
            }
            // Step 3: betting lines, most-recent as_of_ts per training_key.
            val bettingD = async {
                runCatchingCancellable {
                    cfb.from("nfl_betting_lines")
                        .select(columns = Columns.raw("training_key, home_ml, away_ml, over_line, home_spread, spread_splits_label, ml_splits_label, total_splits_label, as_of_ts, game_date, game_time, home_ml_handle, away_ml_handle, home_ml_bets, away_ml_bets, home_spread_handle, away_spread_handle, home_spread_bets, away_spread_bets, over_handle, under_handle, over_bets, under_bets"))
                        .decodeList<NFLBettingRow>()
                }.getOrDefault(emptyList())
            }
            // Step 4: weather.
            val weatherD = async {
                runCatchingCancellable {
                    cfb.from("production_weather").select().decodeList<WeatherRow>()
                }.getOrDefault(emptyList())
            }
            Triple(predictionsD.await(), bettingD.await(), weatherD.await())
        }
        val predictionsMap = HashMap<String, NFLPredictionRow>()
        if (predictionRows.isNotEmpty()) {
            val latestRunId = predictionRows.mapNotNull { it.runId }.maxOrNull()
            for (row in predictionRows) if (row.runId == latestRunId) predictionsMap[row.trainingKey] = row
        }

        val bettingMap = HashMap<String, NFLBettingRow>()
        for (row in bettingRows) {
            val existing = bettingMap[row.trainingKey]
            when {
                existing == null -> bettingMap[row.trainingKey] = row
                row.asOfTs != null && existing.asOfTs != null && row.asOfTs > existing.asOfTs ->
                    bettingMap[row.trainingKey] = row
                existing.asOfTs == null -> bettingMap[row.trainingKey] = row
            }
        }

        val weatherMap = HashMap<String, WeatherRow>()
        for (row in weatherRows) row.trainingKey?.let { weatherMap[it] = row }

        // Step 5: merge — match on view.home_away_unique == prediction.training_key.
        val merged = viewRows.map { row ->
            val matchKey = row.homeAwayUnique ?: ""
            val prediction = predictionsMap[matchKey]
            val bet = bettingMap[matchKey]
            val weather = weatherMap[matchKey]
            val homeSpread = row.homeSpread ?: bet?.homeSpread
            val awaySpread = row.homeSpread?.let { -it } ?: bet?.homeSpread?.let { -it }
            val obj = buildJsonObject {
                put("id", row.id ?: matchKey)
                put("away_team", row.awayTeam ?: "")
                put("home_team", row.homeTeam ?: "")
                put("home_ml", bet?.homeMl)
                put("away_ml", bet?.awayMl)
                put("home_spread", homeSpread)
                put("away_spread", awaySpread)
                put("over_line", row.overUnder ?: bet?.overLine)
                put("game_date", row.gameDate ?: "")
                put("game_time", bet?.gameTime ?: row.gameTime ?: "")
                put("training_key", matchKey)
                put("unique_id", row.uniqueId ?: matchKey)
                put("home_away_ml_prob", prediction?.homeAwayMlProb)
                put("home_away_spread_cover_prob", prediction?.homeAwaySpreadCoverProb)
                put("ou_result_prob", prediction?.ouResultProb)
                put("run_id", prediction?.runId)
                put("temperature", weather?.temperature)
                put("precipitation", weather?.precipitationPct)
                put("wind_speed", weather?.windSpeed)
                put("icon", weather?.icon)
                put("spread_splits_label", bet?.spreadSplitsLabel)
                put("total_splits_label", bet?.totalSplitsLabel)
                put("ml_splits_label", bet?.mlSplitsLabel)
                put("home_ml_handle", bet?.homeMlHandle)
                put("away_ml_handle", bet?.awayMlHandle)
                put("home_ml_bets", bet?.homeMlBets)
                put("away_ml_bets", bet?.awayMlBets)
                put("home_spread_handle", bet?.homeSpreadHandle)
                put("away_spread_handle", bet?.awaySpreadHandle)
                put("home_spread_bets", bet?.homeSpreadBets)
                put("away_spread_bets", bet?.awaySpreadBets)
                put("over_handle", bet?.overHandle)
                put("under_handle", bet?.underHandle)
                put("over_bets", bet?.overBets)
                put("under_bets", bet?.underBets)
            }
            WagerproofJson.decodeFromJsonElement(NFLPrediction.serializer(), obj)
        }
        games = games.copy(nfl = merged)
        putRanks(Sport.nfl, emptyMap())
    }

    private val nflSlotLabels = mapOf(
        "thu_fri" to "Thu/Fri", "sun_early" to "Sun Early",
        "sun_late_sat" to "Sun Late", "snf" to "SNF", "monday" to "MNF",
    )

    /**
     * Slate mapped onto the card model. Spreads are home-relative. Throws when
     * the slate can't be read, so an empty list always means "no slate" and
     * only that falls through to the legacy tables.
     */
    private suspend fun fetchNFLSlate(cfb: io.github.jan.supabase.SupabaseClient): List<NFLPrediction> {
        val rows = coroutineScope {
            // Held as a Result so a slate error can't cancel the team load.
            val rowsD = async { runCatchingCancellable { fetchNFLSlateRows(cfb) } }
            // Team logos/abbrs come from `nfl_teams` — must be warm before mapping.
            NFLTeamsService.ensureLoaded()
            rowsD.await().getOrThrow()
        }
        return rows.map { nflPredictionFromSlate(it) }
            .sortedWith(compareBy({ it.topConvictionRank }, { it.kickoff ?: it.gameDate }))
    }

    private suspend fun fetchNFLSlateRows(cfb: io.github.jan.supabase.SupabaseClient): List<JsonObject> {
        val (season, week) = resolveFootballCurrentWeek(cfb, "nfl_slate_feed") ?: return emptyList()
        return cfb.from("nfl_slate_feed")
            .select {
                filter {
                    eq("season", season)
                    eq("week", week)
                }
                order("kickoff", Order.ASCENDING)
            }
            .decodeList<JsonObject>()
    }

    /**
     * Games-feed anchor: soonest upcoming kickoff (6h grace), else latest slate.
     * `null` means the table is empty; a failed lookup throws.
     */
    private suspend fun resolveFootballCurrentWeek(
        cfb: io.github.jan.supabase.SupabaseClient,
        table: String,
    ): Pair<Int, Int>? {
        val graceIso = Instant.now().minusSeconds(6 * 60 * 60).toString()
        val upcoming = cfb.from(table)
            .select(columns = Columns.raw("season,week,kickoff")) {
                filter { gte("kickoff", graceIso) }
                order("kickoff", Order.ASCENDING)
                limit(1)
            }
            .decodeList<JsonObject>()
        upcoming.firstOrNull()?.let { row ->
            val season = jsonInt(row, "season")
            val week = jsonInt(row, "week")
            if (season != null && week != null) return season to week
        }
        val latest = cfb.from(table)
            .select(columns = Columns.raw("season,week")) {
                order("season", Order.DESCENDING)
                order("week", Order.DESCENDING)
                limit(1)
            }
            .decodeList<JsonObject>()
        val row = latest.firstOrNull() ?: return null
        val season = jsonInt(row, "season") ?: return null
        val week = jsonInt(row, "week") ?: return null
        return season to week
    }

    private fun nflPredictionFromSlate(row: JsonObject): NFLPrediction {
        val gameId = jsonString(row, "game_id") ?: ""
        val season = jsonInt(row, "season")
        val week = jsonInt(row, "week")
        val kickoff = jsonString(row, "kickoff")
        val gameday = jsonString(row, "gameday")
        val slot = jsonString(row, "slot")
        val fgSpreadClose = jsonDouble(row, "fg_spread_close")
        val fgTotalClose = jsonDouble(row, "fg_total_close")
        val homeMl = jsonDouble(row, "fg_ml_home_close")?.roundToInt()
        val awayMl = jsonDouble(row, "fg_ml_away_close")?.roundToInt()
        val gameDate = kickoff ?: gameday ?: ""
        val gameTime = kickoff ?: slot?.let { nflSlotLabels[it] } ?: ""

        // Start from the raw row (fg_/tt_/h1_/wx_/conviction_ keys already match
        // NFLPrediction's SerialNames) and override the derived generic keys.
        val m = row.toMutableMap()
        m["id"] = JsonPrimitive(gameId)
        homeMl?.let { m["home_ml"] = JsonPrimitive(it) }
        awayMl?.let { m["away_ml"] = JsonPrimitive(it) }
        fgSpreadClose?.let {
            m["home_spread"] = JsonPrimitive(it)
            m["away_spread"] = JsonPrimitive(-it)
        }
        fgTotalClose?.let { m["over_line"] = JsonPrimitive(it) }
        m["game_date"] = JsonPrimitive(gameDate)
        m["game_time"] = JsonPrimitive(gameTime)
        m["training_key"] = JsonPrimitive(gameId)
        m["unique_id"] = JsonPrimitive(gameId)
        jsonDouble(row, "fg_home_win_prob")?.let { m["home_away_ml_prob"] = JsonPrimitive(it) }
        jsonDouble(row, "fg_home_cover_prob")?.let { m["home_away_spread_cover_prob"] = JsonPrimitive(it) }
        m.remove("ou_result_prob") // iOS sets nil for the slate path.
        jsonDouble(row, "fg_pred_total")?.let { m["pred_total"] = JsonPrimitive(it) }
        m["run_id"] = JsonPrimitive("nfl-slate-${season ?: 2026}-${week ?: 1}")
        jsonDouble(row, "wx_temp_f")?.let { m["temperature"] = JsonPrimitive(it) }
        jsonDouble(row, "wx_precip_mm")?.let { m["precipitation"] = JsonPrimitive(it) }
        jsonDouble(row, "wx_wind_mph")?.let { m["wind_speed"] = JsonPrimitive(it) }
        jsonString(row, "wx_icon")?.let { m["icon"] = JsonPrimitive(it) }
        return WagerproofJson.decodeFromJsonElement(NFLPrediction.serializer(), JsonObject(m))
    }

    // MARK: - CFB fetch (slate-only; legacy kept but unreferenced)

    private suspend fun fetchCFB() = fetchCFBSlate()

    private class CFBSlateFetch(
        val season: Int,
        val week: Int,
        val rows: List<CFBSlateGameRow>,
        val flags: List<CFBSlateFlagRow>,
    )

    /** `null` means the slate table is empty; a failed read throws. */
    private suspend fun fetchCFBSlateRows(cfb: io.github.jan.supabase.SupabaseClient): CFBSlateFetch? {
        val (season, week) = resolveFootballCurrentWeek(cfb, "cfb_slate_feed") ?: return null
        return coroutineScope {
            val gameRowsD = async {
                cfb.from("cfb_slate_feed").select {
                    filter {
                        eq("season", season)
                        eq("week", week)
                    }
                }.decodeList<CFBSlateGameRow>()
            }
            val flagRowsD = async {
                cfb.from("cfb_slate_flags").select {
                    filter {
                        eq("season", season)
                        eq("week", week)
                    }
                }.decodeList<CFBSlateFlagRow>()
            }
            CFBSlateFetch(season, week, gameRowsD.await(), flagRowsD.await())
        }
    }

    private suspend fun fetchCFBSlate() {
        val cfb = SupabaseClients.cfb
        val (slate, definitionsBySource) = coroutineScope {
            // Held as a Result: a slate error would otherwise cancel the definitions
            // load, and that service then caches an empty glossary for the process.
            val slateD = async { runCatchingCancellable { fetchCFBSlateRows(cfb) } }
            val teamsD = async { CFBTeamsService.ensureLoaded() }
            val definitions = CFBSignalDefinitionsService.shared.definitionsBySource()
            teamsD.await()
            slateD.await().getOrThrow() to definitions
        }
        if (slate == null) {
            games = games.copy(cfb = emptyList())
            putRanks(Sport.cfb, emptyMap())
            return
        }

        val flagModels = slate.flags.map { r ->
            val flag = r.toModel()
            flag.withSignalDefinition(CFBSignalDefinitionsService.definition(flag.source, definitionsBySource))
        }
        val flagsByGame = flagModels.groupBy { it.gameId }
        val built = slate.rows.map { mapCFBSlate(it, flagsByGame, slate.season, slate.week) }
        games = games.copy(cfb = built)
        restoredAt = restoredAt - Sport.cfb
        val performances = SignalPerformanceService.shared.performances(SignalSport.CFB, slate.season)
        putRanks(Sport.cfb, cfbSignalRanks(built, performances))
    }

    private fun mapCFBSlate(
        row: CFBSlateGameRow,
        flagsByGame: Map<String, List<CFBSlateFlag>>,
        season: Int,
        week: Int,
    ): CFBPrediction {
        val gameId = row.gameId ?: ""
        val away = row.awayTeam ?: "Away"
        val home = row.homeTeam ?: "Home"
        val attachedFlags = (flagsByGame[gameId] ?: emptyList()).sortedWith(
            compareByDescending<CFBSlateFlag> { it.isActive }
                .thenBy { it.convictionTier.sortRank }
                .thenByDescending { it.stakeUnits ?: 0.0 },
        )
        val score = cfbPredictedScore(row.fgPredHomePts, row.fgPredAwayPts, row.fgPredTotal, row.fgPredMargin)
        return CFBPrediction(
            id = gameId,
            awayTeam = away,
            homeTeam = home,
            homeMl = row.fgMlHomeClose?.roundToInt(),
            awayMl = row.fgMlAwayClose?.roundToInt(),
            homeSpread = row.fgSpreadClose,
            awaySpread = row.fgSpreadClose?.let { -it },
            overLine = row.fgTotalClose,
            gameDate = row.kickoff ?: "",
            gameTime = row.kickoff ?: "",
            trainingKey = gameId,
            uniqueId = gameId,
            homeAwayMlProb = row.fgHomeWinProb,
            homeAwaySpreadCoverProb = row.fgHomeCoverProb,
            ouResultProb = null,
            runId = "cfb-slate-$season-$week",
            temperature = row.wxTempF,
            precipitation = row.wxPrecipMm,
            windSpeed = row.wxWindMph,
            icon = row.wxIcon,
            wxTempF = row.wxTempF,
            wxWindMph = row.wxWindMph,
            wxPrecipMm = row.wxPrecipMm,
            wxIndoors = row.wxIndoors,
            wxIcon = row.wxIcon,
            wxSummary = row.wxSummary,
            conference = listOfNotNull(row.awayConf, row.homeConf).joinToString(" / "),
            predAwayScore = score?.away,
            predHomeScore = score?.home,
            predAwayPoints = score?.away,
            predHomePoints = score?.home,
            predSpread = row.fgPredSpread,
            homeSpreadDiff = row.fgSpreadEdge,
            predTotal = row.fgPredTotal,
            totalDiff = row.fgTotalEdge,
            predOverLine = row.fgPredTotal,
            overLineDiff = row.fgTotalEdge,
            openingSpread = row.fgSpreadOpen,
            openingTotal = row.fgTotalOpen,
            gameId = gameId,
            season = row.season,
            week = row.week,
            kickoff = row.kickoff,
            neutralSite = row.neutralSite,
            homeConf = row.homeConf,
            awayConf = row.awayConf,
            homeRank = row.homeRank,
            awayRank = row.awayRank,
            homeClassification = CFBTeamAssets.team(home)?.classification ?: row.classification,
            awayClassification = CFBTeamAssets.team(away)?.classification ?: row.classification,
            homeTeamRef = CFBTeamAssets.team(home),
            awayTeamRef = CFBTeamAssets.team(away),
            fgSpreadOpen = row.fgSpreadOpen,
            fgSpreadClose = row.fgSpreadClose,
            fgTotalOpen = row.fgTotalOpen,
            fgTotalClose = row.fgTotalClose,
            fgMlHomeClose = row.fgMlHomeClose?.roundToInt(),
            fgMlAwayClose = row.fgMlAwayClose?.roundToInt(),
            ttHomeClose = row.ttHomeClose,
            ttAwayClose = row.ttAwayClose,
            ttHomeBestUnder = row.ttHomeBestUnder,
            ttHomeBestOver = row.ttHomeBestOver,
            ttAwayBestUnder = row.ttAwayBestUnder,
            ttAwayBestOver = row.ttAwayBestOver,
            h1SpreadClose = row.h1SpreadClose,
            h1TotalClose = row.h1TotalClose,
            h1MlHomeClose = row.h1MlHomeClose?.roundToInt(),
            h1MlAwayClose = row.h1MlAwayClose?.roundToInt(),
            fgPredMargin = row.fgPredMargin,
            fgPredSpread = row.fgPredSpread,
            fgSpreadEdge = row.fgSpreadEdge,
            fgSpreadPick = row.fgSpreadPick,
            fgSpreadCapped = row.fgSpreadCapped,
            fgPredTotal = row.fgPredTotal,
            fgTotalEdge = row.fgTotalEdge,
            fgTotalPick = row.fgTotalPick,
            ttHomePred = row.ttHomePred,
            ttAwayPred = row.ttAwayPred,
            ttHomePick = row.ttHomePick,
            ttAwayPick = row.ttAwayPick,
            h1PredMargin = row.h1PredMargin,
            h1PredTotal = row.h1PredTotal,
            h1SpreadPick = row.h1SpreadPick,
            h1TotalPick = row.h1TotalPick,
            h1MlPick = row.h1MlPick,
            fgHomeCoverProb = row.fgHomeCoverProb,
            fgHomeWinProb = row.fgHomeWinProb,
            convictionTierRaw = row.convictionTier ?: "none",
            stakeUnits = row.stakeUnits,
            nFlagsActive = row.nFlagsActive,
            nFlagsTracking = row.nFlagsTracking,
            mammoth = row.mammoth ?: false,
            flags = attachedFlags,
        )
    }


    // MARK: - NBA fetch

    /** Compute away ML from home ML when missing. Mirrors RN `calculateAwayML`. */
    private fun calculateAwayML(homeML: Int?): Int? {
        if (homeML == null) return null
        return if (homeML > 0) -(homeML + 100) else 100 - homeML
    }

    private suspend fun fetchNBA() {
        val cfb = SupabaseClients.cfb

        val inputRows: List<NBAInputRow> = cfb.from("nba_input_values_view").select().decodeList()
        if (inputRows.isEmpty()) {
            games = games.copy(nba = emptyList())
            nbaSignalsByGame = emptyMap()
            nbaSignalsByAbbr = emptyMap()
            nbaFirstHalfByGame = emptyMap()
            nbaFirstHalfByAbbr = emptyMap()
            putRanks(Sport.nba, emptyMap())
            return
        }

        // Originator model rows (spread margin + total) for the dates on the board. Replaced
        // nba_predictions' model_fair_* on 2026-10-13 (owner call): those were a transform of win
        // probability with zero correlation to results. nba_predictions is kept for home_win_prob only.
        val dates = inputRows.mapNotNull { it.gameDate?.take(10) }.distinct()
        val modelRows: List<NBAModelPredRow> = if (dates.isEmpty()) emptyList() else runCatchingCancellable {
            cfb.from("nba_model_preds")
                .select(columns = Columns.raw("espn_game_id, game_id, game_date, home_abbr, away_abbr, market, model_home_margin, model_total, tier, home_win_prob")) {
                    filter { isIn("game_date", dates) }
                }
                .decodeList<NBAModelPredRow>()
        }.getOrDefault(emptyList())
        val spreadByGameId = HashMap<Int, NBAModelPredRow>(); val totalByGameId = HashMap<Int, NBAModelPredRow>()
        val spreadByAbbr = HashMap<String, NBAModelPredRow>(); val totalByAbbr = HashMap<String, NBAModelPredRow>()
        for (row in modelRows) {
            if (row.market == "total") {
                row.gameId?.let { totalByGameId[it] = row }; totalByAbbr[row.abbrKey] = row
            } else {
                row.gameId?.let { spreadByGameId[it] = row }; spreadByAbbr[row.abbrKey] = row
            }
        }

        val predictionRows: List<NBAPredictionRow> = runCatchingCancellable {
            cfb.from("nba_predictions")
                .select(columns = Columns.raw("game_id, home_win_prob, away_win_prob, run_id, as_of_ts_utc"))
                .decodeList<NBAPredictionRow>()
        }.getOrDefault(emptyList())
        val predictionsByGame = HashMap<Int, NBAPredictionRow>()
        for (row in predictionRows) {
            val existing = predictionsByGame[row.gameId]
            if (existing == null) {
                predictionsByGame[row.gameId] = row
            } else if ((row.asOfTsUtc ?: "") > (existing.asOfTsUtc ?: "")) {
                predictionsByGame[row.gameId] = row
            }
        }

        val flagRows: List<NBAFlagRow> = if (dates.isEmpty()) emptyList() else runCatchingCancellable {
            cfb.from("nba_slate_flags")
                .select(columns = Columns.raw("game_id, game_date, game, signal_key, side, record_text, market")) {
                    filter { isIn("game_date", dates) }
                }
                .decodeList<NBAFlagRow>()
        }.getOrDefault(emptyList())
        val defRows: List<NBASignalDefRow> = runCatchingCancellable {
            cfb.from("nba_signal_defs")
                .select(columns = Columns.raw("signal_key, display_name, definition, record_text, season_record_text, market"))
                .decodeList<NBASignalDefRow>()
        }.getOrDefault(emptyList())
        val defsByKey = defRows.associateBy { it.signalKey }
        val signalsByGame = HashMap<Int, MutableList<NBASlateSignal>>()
        val signalsByAbbr = HashMap<String, MutableList<NBASlateSignal>>()
        for (flag in flagRows) {
            val key = flag.signalKey ?: continue
            if (key.isEmpty()) continue
            val def = defsByKey[key]
            val signal = NBASlateSignal(
                id = "${flag.gameId ?: 0}|$key",
                title = def?.displayName ?: key,
                side = flag.side,
                definition = def?.definition,
                recordText = def?.recordText ?: flag.recordText,
                seasonRecordText = def?.seasonRecordText,
                market = BasketballSignalMarket.canonical(flag.market) ?: BasketballSignalMarket.canonical(def?.market) ?: "",
            )
            flag.gameId?.let { signalsByGame.getOrPut(it) { mutableListOf() }.add(signal) }
            val parts = (flag.game ?: "").split("@").map { it.trim() }
            if (parts.size == 2) {
                val abbr = "${(flag.gameDate ?: "").take(10)}|${parts[1]}|${parts[0]}"
                signalsByAbbr.getOrPut(abbr) { mutableListOf() }.add(signal)
            }
        }
        nbaSignalsByGame = signalsByGame
        nbaSignalsByAbbr = signalsByAbbr
        putRanks(Sport.nba, nbaSignalRanks(signalsByGame))

        val h1Rows: List<NBAH1Row> = if (dates.isEmpty()) emptyList() else runCatchingCancellable {
            cfb.from("nba_model_preds_h1")
                .select(columns = Columns.raw("game_id, game_date, home_abbr, away_abbr, market, model_home_margin, model_total, market_home_spread, market_total, disagreement, tier")) {
                    filter { isIn("game_date", dates) }
                }
                .decodeList<NBAH1Row>()
        }.getOrDefault(emptyList())
        val h1ByGame = HashMap<Int, MutableList<NBAFirstHalfMarket>>()
        val h1ByAbbr = HashMap<String, MutableList<NBAFirstHalfMarket>>()
        for (row in h1Rows) {
            val tracking = row.market == "h1_total"
            val market = NBAFirstHalfMarket(
                id = row.market,
                title = if (row.market == "h1_spread") "1H spread" else "1H total",
                modelNumber = if (row.market == "h1_spread") row.modelHomeMargin?.let { -it } else row.modelTotal,
                marketNumber = if (row.market == "h1_spread") row.marketHomeSpread else row.marketTotal,
                disagreement = row.disagreement,
                tier = if (tracking && row.tier == "bet") "tracking" else row.tier,
                trackingOnly = tracking,
                homeAbbr = row.homeAbbr,
                awayAbbr = row.awayAbbr,
            )
            row.gameId?.let { h1ByGame.getOrPut(it) { mutableListOf() }.add(market) }
            h1ByAbbr.getOrPut(row.abbrKey) { mutableListOf() }.add(market)
        }
        nbaFirstHalfByGame = h1ByGame
        nbaFirstHalfByAbbr = h1ByAbbr

        games = games.copy(
            nba = inputRows.map { input ->
                val pred = predictionsByGame[input.gameId]
                val abbrKey = "${(input.gameDate ?: "").take(10)}|${input.homeAbbr ?: ""}|${input.awayAbbr ?: ""}"
                val spreadRow = spreadByGameId[input.gameId] ?: spreadByAbbr[abbrKey]
                val totalRow = totalByGameId[input.gameId] ?: totalByAbbr[abbrKey]
                // The model predicts the HOME MARGIN; +7.6 is the home team at -7.6, so the fair home
                // spread is the negated margin (negated exactly once, here).
                val modelMargin = spreadRow?.modelHomeMargin
                val modelFairSpreadNew: Double? = modelMargin?.let { -it }
                // Total hidden while the model is warming up (< 10 games played): no season-to-date form yet.
                val modelFairTotalNew: Double? = totalRow?.modelTotal
                val simTotal = totalRow?.modelTotal
                val homeScorePredNew: Double? = if (simTotal != null && modelMargin != null) (simTotal + modelMargin) / 2 else null
                val awayScorePredNew: Double? = if (simTotal != null && modelMargin != null) (simTotal - modelMargin) / 2 else null
                var spreadCoverProb: Double? = null
                val modelFairSpread = modelFairSpreadNew
                val hs = input.homeSpread
                if (modelFairSpread != null && hs != null) {
                    val diff = abs(modelFairSpread - hs)
                    spreadCoverProb = if (modelFairSpread < hs) 0.5 + minOf(diff * 0.05, 0.35)
                    else 0.5 - minOf(diff * 0.05, 0.35)
                } else if (pred?.homeWinProb != null) {
                    spreadCoverProb = pred.homeWinProb
                }
                var ouProb: Double? = null
                val modelFairTotal = modelFairTotalNew
                if (modelFairTotal != null && input.totalLine != null) {
                    val totalDiff = modelFairTotal - input.totalLine
                    ouProb = if (totalDiff > 0) 0.5 + minOf(abs(totalDiff) * 0.02, 0.35)
                    else 0.5 - minOf(abs(totalDiff) * 0.02, 0.35)
                }
                val gameIdStr = input.gameId.toString()
                val awayAbbr = input.awayAbbr?.takeIf { it.trim().isNotEmpty() } ?: (input.awayTeam ?: "AWAY")
                val homeAbbr = input.homeAbbr?.takeIf { it.trim().isNotEmpty() } ?: (input.homeTeam ?: "HOME")
                NBAGame(
                    id = gameIdStr,
                    gameId = input.gameId,
                    awayTeam = input.awayTeam ?: "",
                    homeTeam = input.homeTeam ?: "",
                    awayAbbr = awayAbbr,
                    homeAbbr = homeAbbr,
                    homeMl = input.homeMoneyline,
                    awayMl = input.awayMoneyline ?: calculateAwayML(input.homeMoneyline),
                    homeSpread = input.homeSpread,
                    awaySpread = input.homeSpread?.let { -it },
                    overLine = input.totalLine,
                    gameDate = input.gameDate ?: "",
                    gameTime = input.tipoffTimeEt ?: "",
                    trainingKey = gameIdStr,
                    uniqueId = gameIdStr,
                    homeAdjOffense = input.homeAdjOffRtgPregame,
                    awayAdjOffense = input.awayAdjOffRtgPregame,
                    homeAdjDefense = input.homeAdjDefRtgPregame,
                    awayAdjDefense = input.awayAdjDefRtgPregame,
                    homeAdjPace = input.homeAdjPacePregame,
                    awayAdjPace = input.awayAdjPacePregame,
                    homeAtsPct = input.homeAtsPct,
                    awayAtsPct = input.awayAtsPct,
                    homeOverPct = input.homeOverPct,
                    awayOverPct = input.awayOverPct,
                    homeAwayMlProb = spreadRow?.homeWinProb ?: pred?.homeWinProb,
                    homeAwaySpreadCoverProb = spreadCoverProb,
                    ouResultProb = ouProb,
                    runId = pred?.runId,
                    homeScorePred = homeScorePredNew,
                    awayScorePred = awayScorePredNew,
                    modelFairHomeSpread = modelFairSpreadNew,
                    modelFairTotal = modelFairTotalNew,
                    totalTier = totalRow?.tier,
                )
            },
        )
    }

    // MARK: - NCAAB fetch (3-way merge)

    private suspend fun fetchNCAAB() {
        CFBTeamsService.ensureLoaded()
        installNcaabSchoolColors()
        val cfb = SupabaseClients.cfb

        // This is the authoritative slate query. Let transport/decoding errors
        // propagate so refresh() keeps the prior cached list and reports
        // Failed; converting an outage to `emptyList()` erased good data for
        // the full five-minute TTL.
        // Same window as the website: the opening slate before Sunday tip,
        // then today and tomorrow once the season is underway.
        val (startDate, endDate) = SportSeason.ncaabBoardSpan()
        val columns = "game_id,away_team,home_team,away_team_id,home_team_id,homeMoneyline,awayMoneyline,spread,over_under,game_date_et,tipoff_time_et,start_utc,home_adj_offense,away_adj_offense,home_adj_defense,away_adj_defense,home_adj_pace,away_adj_pace,home_ranking,away_ranking,conference_game,neutral_site"
        val inputs: List<NCAABInputRow> = cfb.from("v_cbb_input_values").select(columns = Columns.raw(columns)) {
            filter {
                gte("game_date_et", startDate)
                lte("game_date_et", endDate)
            }
        }.decodeList<NCAABInputRow>()
        if (inputs.isEmpty()) {
            games = games.copy(ncaab = emptyList())
            ncaabSignalCountByGame = emptyMap()
            putRanks(Sport.ncaab, emptyMap())
            return
        }

        val latestRunId: String? = runCatchingCancellable {
            cfb.from("ncaab_predictions").select(columns = Columns.raw("run_id")) {
                order("as_of_ts_utc", Order.DESCENDING)
                limit(1)
            }.decodeList<NCAABRunRow>()
        }.getOrDefault(emptyList()).firstOrNull()?.runId
        val predictionRows: List<NCAABPredictionRow> = if (latestRunId.isNullOrBlank()) emptyList() else runCatchingCancellable {
            cfb.from("ncaab_predictions")
                .select(columns = Columns.raw("game_id, run_id, as_of_ts_utc, home_win_prob, away_win_prob, pred_home_margin, pred_total_points, home_score_pred, away_score_pred, model_fair_home_spread, vegas_home_spread, vegas_total")) {
                    filter { eq("run_id", latestRunId) }
                }
                .decodeList<NCAABPredictionRow>()
        }.getOrDefault(emptyList())
        val predictionMap = HashMap<Int, NCAABPredictionRow>()
        for (row in predictionRows) predictionMap[row.gameId] = row

        val mappingRows: List<NCAABMappingRow> = runCatchingCancellable {
            cfb.from("ncaab_team_mapping")
                .select(columns = Columns.raw("api_team_id, team_abbrev, espn_team_id"))
                .decodeList<NCAABMappingRow>()
        }.getOrDefault(emptyList())
        val mappingMap = HashMap<Int, Pair<String?, String?>>() // apiTeamId -> (abbrev, logo)
        for (row in mappingRows) {
            val espnId = row.espnTeamId?.let { it.toIntOrNull() ?: it.toDoubleOrNull()?.toInt() }
            val logo = espnId?.let { "https://a.espncdn.com/i/teamlogos/ncaa/500/$it.png" }
            mappingMap[row.apiTeamId] = row.teamAbbrev to logo
        }
        val logosByName = HashMap<String, String>()
        val abbrevsByName = HashMap<String, String>()
        for (row in inputs) {
            rememberNcaabIdentity(row.awayTeam, row.awayTeamId?.let { mappingMap[it] }, logosByName, abbrevsByName)
            rememberNcaabIdentity(row.homeTeam, row.homeTeamId?.let { mappingMap[it] }, logosByName, abbrevsByName)
        }
        NCAABTeamAssets.install(logosByName, abbrevsByName)

        val dates = inputs.mapNotNull { it.gameDateEt?.take(10)?.takeIf { date -> date.length == 10 } }.distinct()
        val flagRows: List<NCAABFlagCountRow> = if (dates.isEmpty()) emptyList() else runCatchingCancellable {
            cfb.from("ncaab_slate_flags")
                .select(columns = Columns.raw("game_id, signal_key")) {
                    filter { isIn("game_date", dates) }
                }
                .decodeList<NCAABFlagCountRow>()
        }.getOrDefault(emptyList())
        val keysByGame = HashMap<Int, MutableSet<String>>()
        for (flag in flagRows) {
            val gameId = flag.gameId ?: continue
            val key = flag.signalKey?.takeIf { it.isNotBlank() } ?: continue
            keysByGame.getOrPut(gameId) { mutableSetOf() }.add(key)
        }
        ncaabSignalCountByGame = keysByGame.mapValues { it.value.size }
        putRanks(Sport.ncaab, ncaabSignalRanks(cfb, keysByGame))

        games = games.copy(
            ncaab = inputs.map { row ->
                val pred = predictionMap[row.gameId]
                val awayMap = row.awayTeamId?.let { mappingMap[it] }
                val homeMap = row.homeTeamId?.let { mappingMap[it] }
                val spread = row.homeSpread ?: pred?.vegasHomeSpread
                NCAABGame(
                    id = row.gameId.toString(),
                    gameId = row.gameId,
                    awayTeam = row.awayTeam ?: "",
                    homeTeam = row.homeTeam ?: "",
                    homeMl = row.homeMl,
                    awayMl = row.awayMl,
                    homeSpread = spread,
                    awaySpread = spread?.let { -it },
                    overLine = row.overUnder ?: pred?.vegasTotal,
                    gameDate = row.gameDateEt ?: "",
                    gameTime = row.startUtc ?: row.tipoffTimeEt ?: "",
                    trainingKey = row.gameId.toString(),
                    uniqueId = row.gameId.toString(),
                    homeAdjOffense = row.homeAdjOffense,
                    awayAdjOffense = row.awayAdjOffense,
                    homeAdjDefense = row.homeAdjDefense,
                    awayAdjDefense = row.awayAdjDefense,
                    homeAdjPace = row.homeAdjPace,
                    awayAdjPace = row.awayAdjPace,
                    homeRanking = row.homeRanking,
                    awayRanking = row.awayRanking,
                    conferenceGame = row.conferenceGame,
                    neutralSite = row.neutralSite,
                    homeAwayMlProb = pred?.homeAwayMlProb,
                    homeAwaySpreadCoverProb = pred?.homeAwaySpreadCoverProb,
                    ouResultProb = pred?.ouResultProb,
                    predHomeMargin = pred?.predHomeMargin,
                    predTotalPoints = pred?.predTotalPoints,
                    runId = pred?.runId,
                    homeScorePred = pred?.homeScorePred,
                    awayScorePred = pred?.awayScorePred,
                    modelFairHomeSpread = pred?.modelFairHomeSpread,
                    homeTeamLogo = homeMap?.second,
                    awayTeamLogo = awayMap?.second,
                    homeTeamAbbrev = homeMap?.first,
                    awayTeamAbbrev = awayMap?.first,
                )
            },
        )
    }

    private fun rememberNcaabIdentity(
        name: String?,
        mapped: Pair<String?, String?>?,
        logos: MutableMap<String, String>,
        abbrevs: MutableMap<String, String>,
    ) {
        val trimmed = name?.trim().orEmpty()
        val abbrev = mapped?.first?.trim().orEmpty()
        val logo = mapped?.second
        if (!logo.isNullOrEmpty()) {
            if (trimmed.isNotEmpty()) logos[trimmed] = logo
            if (abbrev.isNotEmpty()) logos[abbrev] = logo
        }
        if (abbrev.isNotEmpty()) {
            if (trimmed.isNotEmpty()) abbrevs[trimmed] = abbrev
            abbrevs[abbrev] = abbrev
        }
    }

    // MARK: - MLB fetch

    private suspend fun fetchMLB() {
        val cfb = SupabaseClients.cfb
        // today..today+2d in ET (matches RN window).
        val startDate = ServiceDates.todayET()
        val endDate = ServiceDates.etDate(2L)

        // Preserve a previously loaded slate on a primary-query failure. An
        // actual successful empty response still clears the list below.
        val gamesRows: List<MLBGamesTodayRow> = cfb.from("mlb_games_today")
            .select {
                filter {
                    gte("official_date", startDate)
                    lte("official_date", endDate)
                }
            }
            .decodeList<MLBGamesTodayRow>()
        if (gamesRows.isEmpty()) {
            games = games.copy(mlb = emptyList())
            putRanks(Sport.mlb, emptyMap())
            return
        }
        val pks = gamesRows.mapNotNull { it.gamePk }

        // These three are independent and optional, so they run together.
        val (predRows, mappingRows, signalRows) = coroutineScope {
            val predsD = async {
                runCatchingCancellable {
                    cfb.from("mlb_predictions_current")
                        .select { filter { isIn("game_pk", pks) } }
                        .decodeList<MLBPredictionsCurrentRow>()
                }.getOrDefault(emptyList())
            }
            val mappingD = async {
                runCatchingCancellable {
                    cfb.from("mlb_team_mapping").select().decodeList<MLBTeamMapping>()
                }.getOrDefault(emptyList())
            }
            // Signals: jsonb array | text[] of JSON strings | JSON string, with
            // case-variant keys. Decode as JsonObject and parse defensively.
            val signalsD = async {
                runCatchingCancellable {
                    cfb.from("mlb_game_signals")
                        .select { filter { isIn("game_pk", pks) } }
                        .decodeList<JsonObject>()
                }.getOrDefault(emptyList())
            }
            Triple(predsD.await(), mappingD.await(), signalsD.await())
        }
        val predsByPk = HashMap<Int, MLBPredictionsCurrentRow>()
        for (row in predRows) row.gamePk?.let { if (!predsByPk.containsKey(it)) predsByPk[it] = row }

        val mappingByName = HashMap<String, MLBTeamMapping>()
        val mappingById = HashMap<Int, MLBTeamMapping>()
        for (m in mappingRows) {
            val key = MLBTeams.normalize(m.teamName)
            if (!mappingByName.containsKey(key)) mappingByName[key] = m
            if (!mappingById.containsKey(m.mlbApiId)) mappingById[m.mlbApiId] = m
        }

        val signalsByPk = HashMap<Int, List<MLBSignalItem>>()
        for (o in signalRows) {
            val pk = jsonInt(o, "game_pk") ?: continue
            if (signalsByPk.containsKey(pk)) continue
            // Combine in spec order: game → home → away.
            val combined = parseSignalList(o["game_signals"]) +
                parseSignalList(o["home_signals"]) +
                parseSignalList(o["away_signals"])
            signalsByPk[pk] = combined
        }

        val merged = gamesRows.mapNotNull { row ->
            val pk = row.gamePk ?: return@mapNotNull null
            val pred = predsByPk[pk]
            val awayName = row.awayTeamName ?: row.awayTeam ?: ""
            val homeName = row.homeTeamName ?: row.homeTeam ?: ""

            // Resolve mapping by mlb_api_id first, then normalized name.
            val awayMapping = row.awayTeamId?.let { mappingById[it] } ?: mappingByName[MLBTeams.normalize(awayName)]
            val homeMapping = row.homeTeamId?.let { mappingById[it] } ?: mappingByName[MLBTeams.normalize(homeName)]

            // Static fallback when the mapping table can't resolve the team.
            val awayFallback = MLBTeams.info(awayName)
            val homeFallback = MLBTeams.info(homeName)

            val awayAbbr = awayMapping?.team ?: awayFallback?.team ?: fallbackMLBAbbrev(awayName)
            val homeAbbr = homeMapping?.team ?: homeFallback?.team ?: fallbackMLBAbbrev(homeName)

            MLBGame(
                id = pk.toString(),
                gamePk = pk,
                officialDate = row.officialDate ?: "",
                gameTimeEt = row.gameTimeEt,
                awayTeamName = row.awayTeamName,
                homeTeamName = row.homeTeamName,
                awayTeam = row.awayTeam,
                homeTeam = row.homeTeam,
                awayTeamFullName = row.awayTeamFullName,
                homeTeamFullName = row.homeTeamFullName,
                awayTeamId = row.awayTeamId,
                homeTeamId = row.homeTeamId,
                awayAbbr = awayAbbr,
                homeAbbr = homeAbbr,
                awayLogoUrl = awayMapping?.logoUrl ?: awayFallback?.logoUrl,
                homeLogoUrl = homeMapping?.logoUrl ?: homeFallback?.logoUrl,
                status = row.status,
                isPostponed = row.isPostponed,
                isCompleted = row.isCompleted,
                isActive = row.isActive,
                awayMl = row.awayMl,
                homeMl = row.homeMl,
                awaySpread = row.awaySpread,
                homeSpread = row.homeSpread,
                totalLine = row.totalLine,
                mlHomeWinProb = pred?.mlHomeWinProb,
                mlAwayWinProb = pred?.mlAwayWinProb,
                homeImpliedProb = pred?.homeImpliedProb,
                awayImpliedProb = pred?.awayImpliedProb,
                homeMlEdgePct = pred?.homeMlEdgePct,
                awayMlEdgePct = pred?.awayMlEdgePct,
                homeMlStrongSignal = pred?.homeMlStrongSignal,
                awayMlStrongSignal = pred?.awayMlStrongSignal,
                ouEdge = pred?.ouEdge,
                ouDirection = pred?.ouDirection,
                ouFairTotal = pred?.ouFairTotal,
                ouStrongSignal = pred?.ouStrongSignal,
                ouModerateSignal = pred?.ouModerateSignal,
                f5HomeMl = pred?.f5HomeMl,
                f5AwayMl = pred?.f5AwayMl,
                f5FairTotal = pred?.f5FairTotal,
                f5PredMargin = pred?.f5PredMargin,
                f5TotalLine = pred?.f5TotalLine,
                f5HomeSpread = pred?.f5HomeSpread,
                f5AwaySpread = pred?.f5AwaySpread,
                f5OuEdge = pred?.f5OuEdge,
                f5HomeWinProb = pred?.f5HomeWinProb,
                f5AwayWinProb = pred?.f5AwayWinProb,
                f5HomeImpliedProb = pred?.f5HomeImpliedProb,
                f5AwayImpliedProb = pred?.f5AwayImpliedProb,
                f5HomeMlEdgePct = pred?.f5HomeMlEdgePct,
                f5AwayMlEdgePct = pred?.f5AwayMlEdgePct,
                f5HomeMlStrongSignal = pred?.f5HomeMlStrongSignal,
                f5AwayMlStrongSignal = pred?.f5AwayMlStrongSignal,
                homeSpName = row.homeSpName,
                awaySpName = row.awaySpName,
                homeSpConfirmed = row.homeSpConfirmed,
                awaySpConfirmed = row.awaySpConfirmed,
                isFinalPrediction = pred?.isFinalPrediction,
                projectionLabel = pred?.projectionLabel,
                weatherConfirmed = row.weatherConfirmed,
                weatherImputed = row.weatherImputed,
                temperatureF = row.temperatureF,
                windSpeedMph = row.windSpeedMph,
                windDirection = row.windDirection,
                sky = row.sky,
                venueName = row.venueName,
                signals = signalsByPk[pk] ?: emptyList(),
            )
        }

        games = games.copy(mlb = merged)
        putRanks(Sport.mlb, merged.associate { it.id to SignalBoardRank(count = it.signals.size) })
    }

    private fun fallbackMLBAbbrev(teamName: String): String {
        val trimmed = teamName.trim()
        if (trimmed.isEmpty()) return "MLB"
        return trimmed.split(" ")
            .mapNotNull { it.firstOrNull() }
            .take(3)
            .joinToString("") { it.toString().uppercase() }
    }

    // MARK: - Debug helpers (screenshot harness)

    fun debugSet(
        nfl: List<NFLPrediction> = emptyList(),
        cfb: List<CFBPrediction> = emptyList(),
        nba: List<NBAGame> = emptyList(),
        ncaab: List<NCAABGame> = emptyList(),
        mlb: List<MLBGame> = emptyList(),
        sport: Sport = Sport.mlb,
        state: LoadState = LoadState.Loaded,
    ) {
        if (!BuildFlags.isDebugBuild) return
        games = SportFeed(nfl = nfl, cfb = cfb, nba = nba, ncaab = ncaab, mlb = mlb)
        selectedSport = sport
        loadState = Sport.entries.associateWith { state }
        lastFetched = if (state == LoadState.Loaded) {
            val now = System.currentTimeMillis()
            Sport.entries.associateWith { now }
        } else {
            emptyMap()
        }
    }

    private companion object {
        private val FMT_DATETIME: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss")

        /**
         * ISO8601 (with/without fractional seconds) → `yyyy-MM-dd HH:mm:ss` (UTC)
         * → `yyyy-MM-dd` (UTC). Returns epoch seconds, or null when unparseable.
         */
        private fun parseEpoch(raw: String): Double? {
            if (raw.isEmpty()) return null
            runCatching { OffsetDateTime.parse(raw).toInstant() }.getOrNull()
                ?.let { return it.epochSecond + it.nano / 1_000_000_000.0 }
            runCatching { Instant.parse(raw) }.getOrNull()
                ?.let { return it.epochSecond + it.nano / 1_000_000_000.0 }
            runCatching { LocalDateTime.parse(raw, FMT_DATETIME).toEpochSecond(ZoneOffset.UTC) }.getOrNull()
                ?.let { return it.toDouble() }
            runCatching { LocalDate.parse(raw).atStartOfDay(ZoneOffset.UTC).toEpochSecond() }.getOrNull()
                ?.let { return it.toDouble() }
            return null
        }

        // JSON coercion helpers (raw rows for NFL slate + MLB signals).
        private fun jsonPrimitive(o: JsonObject, key: String): JsonPrimitive? {
            val el = o[key] ?: return null
            if (el is JsonNull) return null
            return el as? JsonPrimitive
        }

        private fun jsonDouble(o: JsonObject, key: String): Double? {
            val p = jsonPrimitive(o, key) ?: return null
            return if (p.isString) p.content.toDoubleOrNull() else p.doubleOrNull
        }

        private fun jsonInt(o: JsonObject, key: String): Int? {
            val p = jsonPrimitive(o, key) ?: return null
            if (p.isString) return p.content.toDoubleOrNull()?.toInt()
            return p.intOrNull ?: p.doubleOrNull?.toInt()
        }

        private fun jsonString(o: JsonObject, key: String): String? {
            val p = jsonPrimitive(o, key) ?: return null
            return p.content
        }

        // --- MLB signal parsing ---

        private fun parseSignalList(el: JsonElement?): List<MLBSignalItem> {
            if (el == null || el is JsonNull) return emptyList()
            return when (el) {
                is JsonArray -> el.mapNotNull { item ->
                    when (item) {
                        is JsonObject -> signalFromObject(item)
                        is JsonPrimitive -> if (item.isString) parseSignalString(item.content) else null
                        else -> null
                    }
                }
                is JsonPrimitive -> if (el.isString) {
                    // The whole field is a JSON array encoded as a string.
                    runCatching { WagerproofJson.parseToJsonElement(el.content) }.getOrNull()
                        ?.let { parseSignalList(it) } ?: emptyList()
                } else {
                    emptyList()
                }
                else -> emptyList()
            }
        }

        private fun parseSignalString(raw: String): MLBSignalItem? {
            val obj = runCatching { WagerproofJson.parseToJsonElement(raw) }.getOrNull() as? JsonObject ?: return null
            return signalFromObject(obj)
        }

        private fun signalFromObject(o: JsonObject): MLBSignalItem? {
            val category = firstString(o, "category", "Category", "type")
            val severity = firstString(o, "severity", "Severity", "level")
            val message = firstString(o, "message", "Message", "text", "body", "summary")
            if (message.isNullOrEmpty()) return null
            return MLBSignalItem(category = category ?: "", severity = severity ?: "", message = message)
        }

        private fun firstString(o: JsonObject, vararg keys: String): String? {
            for (key in keys) {
                val p = o[key] as? JsonPrimitive ?: continue
                if (p is JsonNull) continue
                if (p.isString) return p.content
            }
            return null
        }

        private fun cfbPredictedScore(home: Double?, away: Double?, total: Double?, margin: Double?): CFBPredictedScore? {
            if (home != null && away != null) return CFBPredictedScore(home, away)
            if (total == null || margin == null) return null
            // |margin| > total makes the raw split negative for the dog — floor at 0 like the generator.
            val h = (total + margin) / 2
            val a = (total - margin) / 2
            if (a < 0) return CFBPredictedScore(home = total, away = 0.0)
            if (h < 0) return CFBPredictedScore(home = 0.0, away = total)
            return CFBPredictedScore(home = h, away = a)
        }
    }

    private suspend fun nflSignalRanks(
        client: io.github.jan.supabase.SupabaseClient,
        games: List<NFLPrediction>,
    ): Map<String, SignalBoardRank> {
        val season = games.firstNotNullOfOrNull { it.season } ?: return emptyMap()
        val week = games.firstNotNullOfOrNull { it.week }
        val (performances, defs, flags) = coroutineScope {
            val performancesD = async { SignalPerformanceService.shared.performances(SignalSport.NFL, season) }
            val defsD = async {
                runCatchingCancellable {
                    client.from("nfl_signal_defs")
                        .select(columns = Columns.raw("signal_key,typical_hit"))
                        .decodeList<SignalDefHitRow>()
                }.getOrDefault(emptyList())
            }
            val flagsD = async {
                if (week == null) emptyList<FootballFlagKeyRow>() else runCatchingCancellable {
                    client.from("nfl_slate_flags")
                        .select(columns = Columns.raw("game_id,signal_key,source")) {
                            filter {
                                eq("season", season)
                                eq("week", week)
                            }
                        }
                        .decodeList<FootballFlagKeyRow>()
                }.getOrDefault(emptyList())
            }
            Triple(performancesD.await(), defsD.await(), flagsD.await())
        }
        val hitByKey = defs.mapNotNull { row -> row.typicalHit?.let { row.signalKey to it } }.toMap()
        val grouped = flags.mapNotNull { row -> row.gameId?.let { id -> id to row } }
            .groupBy({ it.first }, { it.second })
        return games.associate { game ->
            val keys = FootballBlanketSignals.displayKeys(
                "nfl",
                (grouped[game.gameId] ?: emptyList()).mapNotNull { it.signalKey ?: it.source },
            )
            val ratings = keys.map { key ->
                val row = performances[key]
                GameListSort.rating(row?.roi, row?.n ?: 0, null, hitByKey[key])
            }
            game.gameId to GameListSort.boardRank(keys.size, ratings)
        }
    }

    private fun cfbSignalRanks(
        games: List<CFBPrediction>,
        performances: Map<String, com.wagerproof.core.models.SignalPerformance>,
    ): Map<String, SignalBoardRank> = games.associate { game ->
        val flags = game.activeFlags
        val keys = FootballBlanketSignals.displayKeys("cfb", flags.map { it.source })
        val ratings = keys.map { key ->
            val flag = flags.firstOrNull { it.source == key }
            val perfKey = flag?.signalDefinition?.signalKey ?: key
            val row = performances[perfKey] ?: performances[key]
            GameListSort.rating(row?.roi, row?.n ?: 0, null, flag?.signalDefinition?.typicalHit)
        }
        game.gameId to GameListSort.boardRank(keys.size, ratings)
    }

    private fun nbaSignalRanks(byGame: Map<Int, List<NBASlateSignal>>): Map<String, SignalBoardRank> =
        byGame.mapKeys { it.key.toString() }.mapValues { (_, signals) ->
            val seen = linkedSetOf<String>()
            val ratings = mutableListOf<Double?>()
            for (signal in signals) {
                if (!seen.add(signal.id)) continue
                ratings += GameListSort.rating(null, 0, signal.seasonRecordText, signal.recordText)
            }
            GameListSort.boardRank(seen.size, ratings)
        }

    private suspend fun ncaabSignalRanks(
        client: io.github.jan.supabase.SupabaseClient,
        keysByGame: Map<Int, Set<String>>,
    ): Map<String, SignalBoardRank> {
        val defs = runCatchingCancellable {
            client.from("ncaab_signal_defs")
                .select(columns = Columns.raw("signal_key,record_text,season_record_text"))
                .decodeList<NcaabSignalTextRow>()
        }.getOrDefault(emptyList()).associateBy { it.signalKey }
        return keysByGame.mapKeys { it.key.toString() }.mapValues { (_, keys) ->
            val ratings = keys.map { key ->
                val def = defs[key]
                GameListSort.rating(null, 0, def?.seasonRecordText, def?.recordText)
            }
            GameListSort.boardRank(keys.size, ratings)
        }
    }

    // MARK: - Private row decoders

    @Serializable
    private data class FootballFlagKeyRow(
        @SerialName("game_id") @Serializable(with = FlexibleStringSerializer::class) val gameId: String? = null,
        @SerialName("signal_key") val signalKey: String? = null,
        val source: String? = null,
    )

    @Serializable
    private data class SignalDefHitRow(
        @SerialName("signal_key") val signalKey: String = "",
        @SerialName("typical_hit") val typicalHit: String? = null,
    )

    @Serializable
    private data class NcaabSignalTextRow(
        @SerialName("signal_key") val signalKey: String = "",
        @SerialName("record_text") val recordText: String? = null,
        @SerialName("season_record_text") val seasonRecordText: String? = null,
    )

    @Serializable
    private data class NFLViewRow(
        @Serializable(with = FlexibleStringSerializer::class) val id: String? = null,
        @SerialName("away_team") val awayTeam: String? = null,
        @SerialName("home_team") val homeTeam: String? = null,
        @SerialName("home_away_unique") val homeAwayUnique: String? = null,
        @SerialName("unique_id") val uniqueId: String? = null,
        @SerialName("home_spread") val homeSpread: Double? = null,
        @SerialName("over_under") val overUnder: Double? = null,
        @SerialName("game_date") val gameDate: String? = null,
        @SerialName("game_time") val gameTime: String? = null,
    )

    @Serializable
    private data class NFLPredictionRow(
        @SerialName("training_key") val trainingKey: String,
        @SerialName("home_away_ml_prob") val homeAwayMlProb: Double? = null,
        @SerialName("home_away_spread_cover_prob") val homeAwaySpreadCoverProb: Double? = null,
        @SerialName("ou_result_prob") val ouResultProb: Double? = null,
        @SerialName("run_id") val runId: String? = null,
    )

    @Serializable
    private data class NFLBettingRow(
        @SerialName("training_key") val trainingKey: String,
        @SerialName("home_ml") val homeMl: Int? = null,
        @SerialName("away_ml") val awayMl: Int? = null,
        @SerialName("over_line") val overLine: Double? = null,
        @SerialName("home_spread") val homeSpread: Double? = null,
        @SerialName("spread_splits_label") val spreadSplitsLabel: String? = null,
        @SerialName("ml_splits_label") val mlSplitsLabel: String? = null,
        @SerialName("total_splits_label") val totalSplitsLabel: String? = null,
        @SerialName("as_of_ts") val asOfTs: String? = null,
        @SerialName("game_date") val gameDate: String? = null,
        @SerialName("game_time") val gameTime: String? = null,
        @SerialName("home_ml_handle") val homeMlHandle: String? = null,
        @SerialName("away_ml_handle") val awayMlHandle: String? = null,
        @SerialName("home_ml_bets") val homeMlBets: String? = null,
        @SerialName("away_ml_bets") val awayMlBets: String? = null,
        @SerialName("home_spread_handle") val homeSpreadHandle: String? = null,
        @SerialName("away_spread_handle") val awaySpreadHandle: String? = null,
        @SerialName("home_spread_bets") val homeSpreadBets: String? = null,
        @SerialName("away_spread_bets") val awaySpreadBets: String? = null,
        @SerialName("over_handle") val overHandle: String? = null,
        @SerialName("under_handle") val underHandle: String? = null,
        @SerialName("over_bets") val overBets: String? = null,
        @SerialName("under_bets") val underBets: String? = null,
    )

    @Serializable
    private data class WeatherRow(
        @SerialName("training_key") val trainingKey: String? = null,
        val temperature: Double? = null,
        @SerialName("precipitation_pct") val precipitationPct: Double? = null,
        @SerialName("wind_speed") val windSpeed: Double? = null,
        val icon: String? = null,
    )



    @Serializable
    private data class CFBSlateGameRow(
        @SerialName("game_id") @Serializable(with = FlexibleStringSerializer::class) val gameId: String? = null,
        val season: Int? = null,
        val week: Int? = null,
        val kickoff: String? = null,
        @SerialName("neutral_site") val neutralSite: Boolean? = null,
        @SerialName("home_team") val homeTeam: String? = null,
        @SerialName("away_team") val awayTeam: String? = null,
        @SerialName("home_conf") val homeConf: String? = null,
        @SerialName("away_conf") val awayConf: String? = null,
        @SerialName("home_rank") val homeRank: Int? = null,
        @SerialName("away_rank") val awayRank: Int? = null,
        val classification: String? = null,
        @SerialName("fg_spread_open") val fgSpreadOpen: Double? = null,
        @SerialName("fg_spread_close") val fgSpreadClose: Double? = null,
        @SerialName("fg_total_open") val fgTotalOpen: Double? = null,
        @SerialName("fg_total_close") val fgTotalClose: Double? = null,
        @SerialName("fg_ml_home_close") val fgMlHomeClose: Double? = null,
        @SerialName("fg_ml_away_close") val fgMlAwayClose: Double? = null,
        @SerialName("tt_home_close") val ttHomeClose: Double? = null,
        @SerialName("tt_away_close") val ttAwayClose: Double? = null,
        @SerialName("tt_home_best_under") val ttHomeBestUnder: Double? = null,
        @SerialName("tt_home_best_over") val ttHomeBestOver: Double? = null,
        @SerialName("tt_away_best_under") val ttAwayBestUnder: Double? = null,
        @SerialName("tt_away_best_over") val ttAwayBestOver: Double? = null,
        @SerialName("h1_spread_close") val h1SpreadClose: Double? = null,
        @SerialName("h1_total_close") val h1TotalClose: Double? = null,
        @SerialName("h1_ml_home_close") val h1MlHomeClose: Double? = null,
        @SerialName("h1_ml_away_close") val h1MlAwayClose: Double? = null,
        @SerialName("fg_pred_margin") val fgPredMargin: Double? = null,
        @SerialName("fg_pred_home_pts") val fgPredHomePts: Double? = null,
        @SerialName("fg_pred_away_pts") val fgPredAwayPts: Double? = null,
        @SerialName("fg_pred_spread") val fgPredSpread: Double? = null,
        @SerialName("fg_spread_edge") val fgSpreadEdge: Double? = null,
        @SerialName("fg_spread_pick") val fgSpreadPick: String? = null,
        @SerialName("fg_spread_capped") val fgSpreadCapped: Boolean? = null,
        @SerialName("fg_pred_total") val fgPredTotal: Double? = null,
        @SerialName("fg_total_edge") val fgTotalEdge: Double? = null,
        @SerialName("fg_total_pick") val fgTotalPick: String? = null,
        @SerialName("tt_home_pred") val ttHomePred: Double? = null,
        @SerialName("tt_away_pred") val ttAwayPred: Double? = null,
        @SerialName("tt_home_pick") val ttHomePick: String? = null,
        @SerialName("tt_away_pick") val ttAwayPick: String? = null,
        @SerialName("h1_pred_margin") val h1PredMargin: Double? = null,
        @SerialName("h1_pred_total") val h1PredTotal: Double? = null,
        @SerialName("h1_spread_pick") val h1SpreadPick: String? = null,
        @SerialName("h1_total_pick") val h1TotalPick: String? = null,
        @SerialName("h1_ml_pick") val h1MlPick: String? = null,
        @SerialName("fg_home_cover_prob") val fgHomeCoverProb: Double? = null,
        @SerialName("fg_home_win_prob") val fgHomeWinProb: Double? = null,
        @SerialName("wx_temp_f") val wxTempF: Double? = null,
        @SerialName("wx_wind_mph") val wxWindMph: Double? = null,
        @SerialName("wx_precip_mm") val wxPrecipMm: Double? = null,
        @SerialName("wx_indoors") val wxIndoors: Boolean? = null,
        @SerialName("wx_icon") val wxIcon: String? = null,
        @SerialName("wx_summary") val wxSummary: String? = null,
        @SerialName("conviction_tier") val convictionTier: String? = null,
        @SerialName("stake_units") val stakeUnits: Double? = null,
        @SerialName("n_flags_active") val nFlagsActive: Int? = null,
        @SerialName("n_flags_tracking") val nFlagsTracking: Int? = null,
        val mammoth: Boolean? = null,
    )

    @Serializable
    private data class CFBSlateFlagRow(
        @Serializable(with = FlexibleStringSerializer::class) val id: String? = null,
        @SerialName("game_id") @Serializable(with = FlexibleStringSerializer::class) val gameId: String? = null,
        val season: Int? = null,
        val week: Int? = null,
        val game: String? = null,
        val source: String? = null,
        val market: String? = null,
        val side: String? = null,
        val line: Double? = null,
        val price: Int? = null,
        val edge: Double? = null,
        val conviction: String? = null,
        val tier: String? = null,
        @SerialName("stake_units") val stakeUnits: Double? = null,
        @SerialName("grade_line") val gradeLine: String? = null,
        val mammoth: Boolean? = null,
        @SerialName("bet_team") val betTeam: String? = null,
        @SerialName("bet_direction") val betDirection: String? = null,
        @SerialName("bet_line") val betLine: Double? = null,
    ) {
        fun toModel(): CFBSlateFlag = CFBSlateFlag(
            id = id.orEmpty(),
            gameId = gameId.orEmpty(),
            season = season,
            week = week,
            game = game,
            source = source ?: "Signal",
            market = market ?: "",
            side = side ?: "",
            line = line,
            price = price,
            edge = edge,
            conviction = conviction ?: "track",
            tier = tier ?: "tracking",
            stakeUnits = stakeUnits,
            gradeLine = gradeLine,
            mammoth = mammoth,
            betTeam = betTeam,
            betDirection = betDirection,
            betLine = betLine,
        )
    }

    @Serializable
    private data class NBAInputRow(
        @SerialName("game_id") val gameId: Int,
        @SerialName("away_team") val awayTeam: String? = null,
        @SerialName("home_team") val homeTeam: String? = null,
        @SerialName("away_abbr") val awayAbbr: String? = null,
        @SerialName("home_abbr") val homeAbbr: String? = null,
        @SerialName("home_moneyline") val homeMoneyline: Int? = null,
        @SerialName("away_moneyline") val awayMoneyline: Int? = null,
        @SerialName("home_spread") val homeSpread: Double? = null,
        @SerialName("total_line") val totalLine: Double? = null,
        @SerialName("game_date") val gameDate: String? = null,
        @SerialName("tipoff_time_et") val tipoffTimeEt: String? = null,
        @SerialName("home_adj_off_rtg_pregame") val homeAdjOffRtgPregame: Double? = null,
        @SerialName("away_adj_off_rtg_pregame") val awayAdjOffRtgPregame: Double? = null,
        @SerialName("home_adj_def_rtg_pregame") val homeAdjDefRtgPregame: Double? = null,
        @SerialName("away_adj_def_rtg_pregame") val awayAdjDefRtgPregame: Double? = null,
        @SerialName("home_adj_pace_pregame") val homeAdjPacePregame: Double? = null,
        @SerialName("away_adj_pace_pregame") val awayAdjPacePregame: Double? = null,
        @SerialName("home_ats_pct") val homeAtsPct: Double? = null,
        @SerialName("away_ats_pct") val awayAtsPct: Double? = null,
        @SerialName("home_over_pct") val homeOverPct: Double? = null,
        @SerialName("away_over_pct") val awayOverPct: Double? = null,
    )

    /**
     * One `nba_model_preds` row: the originator models, one row per game per market. `gameId`
     * (balldontlie) is null until nba_input_values_view carries the game, so rows are also matched on
     * date + abbreviations. Mirrors web `nbaGames.ts` (2026-10-13).
     */
    @Serializable
    private data class NBAModelPredRow(
        @SerialName("espn_game_id") val espnGameId: Long,
        @SerialName("game_id") val gameId: Int? = null,
        @SerialName("game_date") val gameDate: String,
        @SerialName("home_abbr") val homeAbbr: String,
        @SerialName("away_abbr") val awayAbbr: String,
        val market: String,
        @SerialName("model_home_margin") val modelHomeMargin: Double? = null,
        @SerialName("model_total") val modelTotal: Double? = null,
        val tier: String? = null,
        @SerialName("home_win_prob") val homeWinProb: Double? = null,
    ) {
        val abbrKey: String get() = "${gameDate.take(10)}|$homeAbbr|$awayAbbr"
    }

    @Serializable
    private data class NBAPredictionRow(
        @SerialName("game_id") val gameId: Int,
        @SerialName("home_win_prob") val homeWinProb: Double? = null,
        @SerialName("away_win_prob") val awayWinProb: Double? = null,
        @SerialName("model_fair_total") val modelFairTotal: Double? = null,
        @SerialName("home_score_pred") val homeScorePred: Double? = null,
        @SerialName("away_score_pred") val awayScorePred: Double? = null,
        @SerialName("model_fair_home_spread") val modelFairHomeSpread: Double? = null,
        @SerialName("run_id") val runId: String? = null,
        @SerialName("as_of_ts_utc") val asOfTsUtc: String? = null,
    )

    @Serializable
    private data class NBAFlagRow(
        @SerialName("game_id") val gameId: Int? = null,
        @SerialName("game_date") val gameDate: String? = null,
        val game: String? = null,
        @SerialName("signal_key") val signalKey: String? = null,
        val side: String? = null,
        @SerialName("record_text") val recordText: String? = null,
        val market: String? = null,
    )

    @Serializable
    private data class NBASignalDefRow(
        @SerialName("signal_key") val signalKey: String,
        @SerialName("display_name") val displayName: String? = null,
        val definition: String? = null,
        @SerialName("record_text") val recordText: String? = null,
        @SerialName("season_record_text") val seasonRecordText: String? = null,
        val market: String? = null,
    )

    @Serializable
    private data class NBAH1Row(
        @SerialName("game_id") val gameId: Int? = null,
        @SerialName("game_date") val gameDate: String,
        @SerialName("home_abbr") val homeAbbr: String,
        @SerialName("away_abbr") val awayAbbr: String,
        val market: String,
        @SerialName("model_home_margin") val modelHomeMargin: Double? = null,
        @SerialName("model_total") val modelTotal: Double? = null,
        @SerialName("market_home_spread") val marketHomeSpread: Double? = null,
        @SerialName("market_total") val marketTotal: Double? = null,
        val disagreement: Double? = null,
        val tier: String? = null,
    ) {
        val abbrKey: String get() = "${gameDate.take(10)}|$homeAbbr|$awayAbbr"
    }

    @Serializable
    private data class NCAABInputRow(
        @SerialName("game_id") val gameId: Int,
        @SerialName("away_team") val awayTeam: String? = null,
        @SerialName("home_team") val homeTeam: String? = null,
        @SerialName("away_team_id") val awayTeamId: Int? = null,
        @SerialName("home_team_id") val homeTeamId: Int? = null,
        @SerialName("homeMoneyline") val homeMl: Int? = null,
        @SerialName("awayMoneyline") val awayMl: Int? = null,
        // One home number. Negative when home is favored; away is the negation.
        @SerialName("spread") val homeSpread: Double? = null,
        @SerialName("over_under") val overUnder: Double? = null,
        @SerialName("game_date_et") val gameDateEt: String? = null,
        @SerialName("tipoff_time_et") val tipoffTimeEt: String? = null,
        @SerialName("start_utc") val startUtc: String? = null,
        @SerialName("home_adj_offense") val homeAdjOffense: Double? = null,
        @SerialName("away_adj_offense") val awayAdjOffense: Double? = null,
        @SerialName("home_adj_defense") val homeAdjDefense: Double? = null,
        @SerialName("away_adj_defense") val awayAdjDefense: Double? = null,
        @SerialName("home_adj_pace") val homeAdjPace: Double? = null,
        @SerialName("away_adj_pace") val awayAdjPace: Double? = null,
        @SerialName("home_ranking") val homeRanking: Int? = null,
        @SerialName("away_ranking") val awayRanking: Int? = null,
        @SerialName("conference_game") val conferenceGame: Boolean? = null,
        @SerialName("neutral_site") val neutralSite: Boolean? = null,
    )

    @Serializable
    private data class NCAABRunRow(
        @SerialName("run_id") val runId: String? = null,
    )

    @Serializable
    private data class NCAABFlagCountRow(
        @SerialName("game_id") val gameId: Int? = null,
        @SerialName("signal_key") val signalKey: String? = null,
    )

    @Serializable
    private data class NCAABPredictionRow(
        @SerialName("game_id") val gameId: Int,
        @SerialName("run_id") val runId: String? = null,
        @SerialName("as_of_ts_utc") val asOfTsUtc: String? = null,
        @SerialName("home_away_ml_prob") val homeAwayMlProb: Double? = null,
        @SerialName("home_away_spread_cover_prob") val homeAwaySpreadCoverProb: Double? = null,
        @SerialName("ou_result_prob") val ouResultProb: Double? = null,
        @SerialName("home_win_prob") val homeWinProb: Double? = null,
        @SerialName("away_win_prob") val awayWinProb: Double? = null,
        @SerialName("pred_home_margin") val predHomeMargin: Double? = null,
        @SerialName("pred_total_points") val predTotalPoints: Double? = null,
        @SerialName("home_score_pred") val homeScorePred: Double? = null,
        @SerialName("away_score_pred") val awayScorePred: Double? = null,
        @SerialName("model_fair_home_spread") val modelFairHomeSpread: Double? = null,
        @SerialName("vegas_home_spread") val vegasHomeSpread: Double? = null,
        @SerialName("vegas_total") val vegasTotal: Double? = null,
    )

    // espn_team_id may be Int or String — FlexibleString coerces both to String.
    @Serializable
    private data class NCAABMappingRow(
        @SerialName("api_team_id") val apiTeamId: Int,
        @SerialName("team_abbrev") @Serializable(with = FlexibleStringSerializer::class) val teamAbbrev: String? = null,
        @SerialName("espn_team_id") @Serializable(with = FlexibleStringSerializer::class) val espnTeamId: String? = null,
    )

    @Serializable
    private data class MLBGamesTodayRow(
        @SerialName("game_pk") val gamePk: Int? = null,
        @SerialName("official_date") val officialDate: String? = null,
        @SerialName("game_time_et") val gameTimeEt: String? = null,
        @SerialName("away_team_name") val awayTeamName: String? = null,
        @SerialName("home_team_name") val homeTeamName: String? = null,
        @SerialName("away_team") val awayTeam: String? = null,
        @SerialName("home_team") val homeTeam: String? = null,
        @SerialName("away_team_full_name") val awayTeamFullName: String? = null,
        @SerialName("home_team_full_name") val homeTeamFullName: String? = null,
        @SerialName("away_team_id") val awayTeamId: Int? = null,
        @SerialName("home_team_id") val homeTeamId: Int? = null,
        val status: String? = null,
        @SerialName("is_postponed") val isPostponed: Boolean? = null,
        @SerialName("is_completed") val isCompleted: Boolean? = null,
        @SerialName("is_active") val isActive: Boolean? = null,
        @SerialName("away_ml") val awayMl: Int? = null,
        @SerialName("home_ml") val homeMl: Int? = null,
        @SerialName("away_spread") val awaySpread: Double? = null,
        @SerialName("home_spread") val homeSpread: Double? = null,
        @SerialName("total_line") val totalLine: Double? = null,
        @SerialName("home_sp_name") val homeSpName: String? = null,
        @SerialName("away_sp_name") val awaySpName: String? = null,
        @SerialName("home_sp_confirmed") val homeSpConfirmed: Boolean? = null,
        @SerialName("away_sp_confirmed") val awaySpConfirmed: Boolean? = null,
        @SerialName("weather_confirmed") val weatherConfirmed: Boolean? = null,
        @SerialName("weather_imputed") val weatherImputed: Boolean? = null,
        @SerialName("temperature_f") val temperatureF: Double? = null,
        @SerialName("wind_speed_mph") val windSpeedMph: Double? = null,
        @SerialName("wind_direction") val windDirection: String? = null,
        val sky: String? = null,
        @SerialName("venue_name") val venueName: String? = null,
    )

    @Serializable
    private data class MLBPredictionsCurrentRow(
        @SerialName("game_pk") val gamePk: Int? = null,
        @SerialName("ml_home_win_prob") val mlHomeWinProb: Double? = null,
        @SerialName("ml_away_win_prob") val mlAwayWinProb: Double? = null,
        @SerialName("home_implied_prob") val homeImpliedProb: Double? = null,
        @SerialName("away_implied_prob") val awayImpliedProb: Double? = null,
        @SerialName("home_ml_edge_pct") val homeMlEdgePct: Double? = null,
        @SerialName("away_ml_edge_pct") val awayMlEdgePct: Double? = null,
        @SerialName("home_ml_strong_signal") val homeMlStrongSignal: Boolean? = null,
        @SerialName("away_ml_strong_signal") val awayMlStrongSignal: Boolean? = null,
        @SerialName("ou_edge") val ouEdge: Double? = null,
        @SerialName("ou_direction") val ouDirection: String? = null,
        @SerialName("ou_fair_total") val ouFairTotal: Double? = null,
        @SerialName("ou_strong_signal") val ouStrongSignal: Boolean? = null,
        @SerialName("ou_moderate_signal") val ouModerateSignal: Boolean? = null,
        @SerialName("f5_home_ml") val f5HomeMl: Int? = null,
        @SerialName("f5_away_ml") val f5AwayMl: Int? = null,
        @SerialName("f5_fair_total") val f5FairTotal: Double? = null,
        @SerialName("f5_pred_margin") val f5PredMargin: Double? = null,
        @SerialName("f5_total_line") val f5TotalLine: Double? = null,
        @SerialName("f5_home_spread") val f5HomeSpread: Double? = null,
        @SerialName("f5_away_spread") val f5AwaySpread: Double? = null,
        @SerialName("f5_ou_edge") val f5OuEdge: Double? = null,
        @SerialName("f5_home_win_prob") val f5HomeWinProb: Double? = null,
        @SerialName("f5_away_win_prob") val f5AwayWinProb: Double? = null,
        @SerialName("f5_home_implied_prob") val f5HomeImpliedProb: Double? = null,
        @SerialName("f5_away_implied_prob") val f5AwayImpliedProb: Double? = null,
        @SerialName("f5_home_ml_edge_pct") val f5HomeMlEdgePct: Double? = null,
        @SerialName("f5_away_ml_edge_pct") val f5AwayMlEdgePct: Double? = null,
        @SerialName("f5_home_ml_strong_signal") val f5HomeMlStrongSignal: Boolean? = null,
        @SerialName("f5_away_ml_strong_signal") val f5AwayMlStrongSignal: Boolean? = null,
        @SerialName("is_final_prediction") val isFinalPrediction: Boolean? = null,
        @SerialName("projection_label") val projectionLabel: String? = null,
    )

    private suspend fun installNcaabSchoolColors() {
        if (ncaabColorsLoaded) return
        val body = runCatchingCancellable {
            withContext(Dispatchers.IO) {
                val request = Request.Builder()
                    .url("https://site.api.espn.com/apis/site/v2/sports/basketball/mens-college-basketball/teams?limit=400")
                    .build()
                ServiceHttp.client.newCall(request).execute().use { response ->
                    if (!response.isSuccessful) null else response.body?.string()
                }
            }
        }.getOrNull() ?: return
        val payload = runCatching {
            WagerproofJson.decodeFromString(EspnCollegeTeams.serializer(), body)
        }.getOrNull() ?: return
        val map = HashMap<String, NCAABSchoolColors.Hex>()
        for (wrapper in payload.sports.flatMap { it.leagues }.flatMap { it.teams }) {
            val team = wrapper.team
            val color = team.color?.trim().orEmpty()
            if (color.isEmpty()) continue
            val alt = team.alternateColor?.trim().orEmpty().ifEmpty { color }
            val hex = NCAABSchoolColors.Hex(color, alt)
            listOf(team.displayName, team.location, team.name, team.abbreviation).forEach { raw ->
                val key = raw?.trim()?.lowercase().orEmpty()
                if (key.isNotEmpty()) map[key] = hex
            }
            val combined = listOfNotNull(team.location, team.name).joinToString(" ").trim().lowercase()
            if (combined.isNotEmpty()) map[combined] = hex
        }
        if (map.isEmpty()) return
        ncaabColorsLoaded = true
        NCAABSchoolColors.install(map)
    }

    @Serializable
    private data class EspnCollegeTeams(val sports: List<EspnSport> = emptyList())

    @Serializable
    private data class EspnSport(val leagues: List<EspnLeague> = emptyList())

    @Serializable
    private data class EspnLeague(val teams: List<EspnTeamWrap> = emptyList())

    @Serializable
    private data class EspnTeamWrap(val team: EspnTeam = EspnTeam())

    @Serializable
    private data class EspnTeam(
        val displayName: String? = null,
        val abbreviation: String? = null,
        val location: String? = null,
        val name: String? = null,
        val color: String? = null,
        val alternateColor: String? = null,
    )
}
