package com.wagerproof.core.stores.homefeed

import androidx.compose.runtime.Stable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.NbaPropDef
import com.wagerproof.core.models.NbaSlateProp
import com.wagerproof.core.services.AgentPicksService
import com.wagerproof.core.services.NBAPropsService
import com.wagerproof.core.stores.GamesStore
import kotlinx.coroutines.CancellationException
import java.time.Instant

/**
 * State behind the Home tab: the view mode, the filters, the user's own agent
 * picks, the NBA props board and the built feed. Other slates stay in the stores
 * that already own them. iOS `HomeFeedStore`.
 */
@Stable
class HomeFeedStore(
    private val fetchAgentPicks: suspend (List<String>) -> List<AgentPick> = { AgentPicksService.fetchUpcomingFeed(it, limit = 200) },
    private val loadNbaBoard: suspend () -> Pair<List<NbaSlateProp>, Map<String, NbaPropDef>> = { NBAPropsService.loadBoard() },
) {
    enum class Mode(val label: String) { PICKS("Picks"), MATCHUPS("Matchups") }

    var mode by mutableStateOf(Mode.PICKS)
    var filter by mutableStateOf(HomeFeedFilter())

    /** Bumps with each props link, so Home can close a tool left open over the list. */
    var openedLinks by mutableStateOf(0); private set

    /** The pick whose row opened the matchup on screen. Null for any other route. */
    var openedPick by mutableStateOf<HomePick?>(null)

    /** Debug fixture hosts set this so the shell starts no request of its own. */
    var isFixture = false

    /** Every pick on the board, unfiltered. */
    var picks by mutableStateOf<List<HomePick>>(emptyList()); private set
    var hasBuilt by mutableStateOf(false); private set
    var agentPicks by mutableStateOf<List<AgentPick>>(emptyList()); private set

    var nbaRows by mutableStateOf<List<NbaSlateProp>>(emptyList()); private set
    var nbaDefs by mutableStateOf<Map<String, NbaPropDef>>(emptyMap()); private set
    var isLoadingNba by mutableStateOf(false); private set
    var nbaError by mutableStateOf<String?>(null); private set
    private var nbaLoadedAt = 0L

    private var now by mutableStateOf(Instant.now())
    private var agentPicksOwner: String? = null
    private var agentRequest = 0L

    /** Discard private content immediately, including derived rows and pending detail state. */
    fun bindUser(userId: String?) {
        if (isFixture || agentPicksOwner == userId) return
        val changingAccount = agentPicksOwner != null
        agentPicksOwner = userId
        agentRequest++
        agentPicks = emptyList()
        if (changingAccount) {
            openedPick = null
            clearPropLink()
            clearFilters()
            mode = Mode.PICKS
            builder = null
            boards.clear()
            picks = emptyList()
            propSlate = HomeFeedBuilder.PropSlate()
            hasBuilt = false
        }
    }

    private var builder by mutableStateOf<HomeFeedBuilder?>(null)

    private data class BoardKey(val builder: HomeFeedBuilder, val market: String?, val signalsOnly: Boolean)

    /**
     * Prop boards already built from the current slate. Reading every player's log
     * is too slow to repeat on each keystroke. Plain map: a derived cache.
     */
    private val boards = HashMap<BoardKey, List<HomePick>>()

    /** A link that names one prop and waits for its slate. [id] is WagerBot's; widgets name a player and market. */
    private data class PendingProp(val id: String?, val filter: HomeFeedFilter)
    private var pendingProp: PendingProp? = null

    /** The one prop a link named, once its slate is loaded. The shell opens it, then calls [clearPropLink]. */
    var linkedProp by mutableStateOf<HomePick?>(null); private set

    fun clearPropLink() {
        pendingProp = null
        linkedProp = null
    }

    /** The slate's game for a prop row from any board. Reads snapshot state, so callers follow rebuilds. */
    fun propGame(sport: GamesStore.Sport, id: String, team: String, opponent: String, date: String, time: String?): HomeFeedBuilder.PropGame? =
        builder?.propGame(sport, id, team, opponent, date, time)

    private data class Listed(val picks: List<HomePick>, val otherProps: List<HomePick>)

    private val listed: Listed by derivedStateOf {
        val filter = filter
        val accepted = picks.filter(filter::accepts)
        if (!filter.browsesProps) return@derivedStateOf Listed(HomeFeedRanking.sorted(accepted, filter.sort, now), emptyList())
        // A player with a pick is not repeated below it.
        val isDefaultBoard = filter.propMarketKey == null && !filter.signalsOnly
        fun key(pick: HomePick): String {
            val prop = pick.prop ?: return pick.id
            val role = if (prop.marketKey.startsWith("pitcher_")) "pitcher" else ""
            return "${pick.gameKey}|${prop.playerId}|${if (isDefaultBoard) role else prop.marketKey}"
        }
        val shown = (if (isDefaultBoard) picks else accepted).filter { it.kind == HomePick.Kind.PROP }.mapTo(HashSet(), ::key)
        val (rest, leaning) = board(filter).filter { filter.accepts(it) && key(it) !in shown }.partition { it.side == HomePick.Side.UNDECIDED }
        Listed(
            HomeFeedRanking.sorted(accepted + leaning, filter.sort, now),
            rest.sortedWith(compareBy({ it.startsAt ?: Instant.MAX }, { it.prop?.playerName.orEmpty() })),
        )
    }

    private fun board(filter: HomeFeedFilter): List<HomePick> {
        val current = builder ?: return emptyList()
        return boards.getOrPut(BoardKey(current, filter.propMarketKey, filter.signalsOnly)) { current.propBoard(filter.propMarketKey, filter.signalsOnly) }
    }

    /** [picks] after the filters, in the chosen order. */
    val visible: List<HomePick> get() = listed.picks

    /** The rows a free plan sees: the strongest game picks, whatever filters are set. */
    val freePicks: List<HomePick> by derivedStateOf {
        HomeFeedRanking.sorted(
            picks.filter { it.kind == HomePick.Kind.GAME && it.side != HomePick.Side.UNDECIDED }, HomeFeedFilter.Sort.FOR_YOU, now,
        ).take(FREE_PICKS)
    }

    /**
     * While browsing props: every other posted prop that fits the filters, each with
     * its line and record but no side. Empty the rest of the time.
     */
    val otherProps: List<HomePick> get() = listed.otherProps
    var propSlate by mutableStateOf(HomeFeedBuilder.PropSlate()); private set

    /** `sport|gameId` keys that have at least one listed row. */
    val visibleGameKeys: Set<String> by derivedStateOf { (visible + otherProps).mapTo(HashSet()) { it.gameKey } }

    // Pills. Only values that exist on the board are offered.
    val sports: List<GamesStore.Sport> by derivedStateOf {
        val present = picks.mapTo(HashSet()) { it.sport } + propSlate.sports
        GamesStore.Sport.displayOrder(now.atZone(HomeFeedFormat.EASTERN).toLocalDate()).filter { it in present }
    }
    val gameMarkets: List<HomePick.Market> by derivedStateOf {
        val present = picks.filter { it.kind == HomePick.Kind.GAME }.mapTo(HashSet()) { it.market }
        listOf(HomePick.Market.SPREAD, HomePick.Market.TOTAL, HomePick.Market.MONEYLINE).filter { it in present }
    }
    val hasProps: Boolean get() = propSlate.markets.isNotEmpty()

    /**
     * Loads today's picks for the user's own agents. A failed read keeps what is
     * on screen, unless the account changed.
     */
    suspend fun refreshAgentPicks(userId: String?, agentIds: List<String>) {
        if (isFixture) return
        bindUser(userId)
        if (userId == null) return
        val request = ++agentRequest
        if (agentIds.isEmpty()) {
            agentPicks = emptyList()
            return
        }
        try {
            val loaded = fetchAgentPicks(agentIds)
            if (agentPicksOwner == userId && request == agentRequest) agentPicks = loaded
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (_: Throwable) {
            // Keep the picks already loaded.
        }
    }

    /** Same 5-minute life as the other prop slates. */
    suspend fun refreshNba(force: Boolean = false) {
        if (isLoadingNba) return
        if (!force && nbaLoadedAt > 0 && System.currentTimeMillis() - nbaLoadedAt < NBA_TTL_MS) return
        isLoadingNba = true
        try {
            val (rows, defs) = loadNbaBoard()
            nbaRows = rows
            nbaDefs = defs
            nbaError = null
            nbaLoadedAt = System.currentTimeMillis()
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (error: Throwable) {
            nbaError = error.message ?: "Couldn't load NBA props."
        } finally {
            isLoadingNba = false
        }
    }

    fun rebuild(input: HomeFeedBuilder.Input) {
        now = input.now
        val next = HomeFeedBuilder(input.copy(agentPicks = if (input.includesAgentPicks) agentPicks else emptyList(), nbaProps = if (input.includesProps) nbaRows else emptyList(), nbaPropDefs = nbaDefs))
        boards.clear()
        builder = next
        picks = next.build()
        propSlate = next.propSlate()
        hasBuilt = true
        // A refresh can remove the last prop a market pill stood for. The pill
        // disappears with it, so its filter must not stay on unseen. While no props
        // are loaded at all the filter waits, because a link may have set it.
        val key = filter.propMarketKey
        if (key != null && hasProps && (filter.sport == null || filter.sport in propSlate.sports) &&
            propSlate.markets.none { it.key == key }
        ) filter = filter.copy(market = null)
        resolvePendingProp()
    }

    /**
     * Every former route to the props page: Home, Picks, Props selected, and
     * narrowed to whatever the link names. The league in view is kept when the link
     * names none and that league has props.
     */
    fun open(link: HomePropsLink) {
        val leagues = listOf(GamesStore.Sport.nfl, GamesStore.Sport.nba, GamesStore.Sport.mlb)
        val names = link.sport != null || link.player != null || link.propId != null
        val sport = if (names) leagues.firstOrNull { it.name == link.sport } else filter.sport?.takeIf { it in leagues }
        val next = HomeFeedFilter(
            kind = HomePick.Kind.PROP, sport = sport, market = link.market?.let(HomeFeedFilter.MarketFilter::Prop), query = link.player.orEmpty(),
        )
        mode = Mode.PICKS
        filter = next
        openedLinks++
        linkedProp = null
        val specific = link.propId != null || link.player != null && link.market != null
        pendingProp = if (specific) PendingProp(link.propId, next) else null
        resolvePendingProp()
    }

    private fun resolvePendingProp() {
        val pending = pendingProp ?: return
        // The user has moved on; do not pull the feed away from them.
        if (mode != Mode.PICKS || filter != pending.filter) return clearPropLink()
        var next = pending.filter
        if (pending.id != null) {
            val match = builder?.player(pending.id) ?: return
            next = next.copy(
                query = match.name, sport = match.sport, market = match.market?.let(HomeFeedFilter.MarketFilter::Prop) ?: next.market,
            )
            filter = next
            pendingProp = PendingProp(null, next)
        }
        // A partial name or a doubleheader stays on the filtered list, where the user can choose.
        val market = next.propMarketKey ?: return clearPropLink()
        val name = HomeFeedFormat.fold(next.query)
        val exact = (visible + otherProps).filter { it.prop?.marketKey == market && HomeFeedFormat.fold(it.prop?.playerName.orEmpty()) == name }
        val first = exact.firstOrNull() ?: return
        pendingProp = null
        if (exact.all { it.gameKey == first.gameKey && it.prop?.playerId == first.prop?.playerId }) linkedProp = first
    }

    fun clearFilters() {
        filter = HomeFeedFilter()
    }

    fun debugSet(agentPicks: List<AgentPick>, nbaRows: List<NbaSlateProp> = emptyList()) {
        this.nbaRows = nbaRows
        this.agentPicks = agentPicks
    }

    companion object {
        const val FREE_PICKS = 5
        private const val NBA_TTL_MS = 5 * 60 * 1000L
        fun gameKey(sport: GamesStore.Sport, gameId: String): String = "${sport.name}|${gameId.lowercase()}"
    }
}
