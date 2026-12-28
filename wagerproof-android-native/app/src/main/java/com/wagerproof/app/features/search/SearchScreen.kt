package com.wagerproof.app.features.search

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentFormScope
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentMotionProvider
import com.wagerproof.app.features.agents.RosterAgent
import com.wagerproof.app.features.cfb.CFBGameCard
import com.wagerproof.app.features.components.QuickFilterField
import com.wagerproof.app.features.gamecards.GameCardShimmer
import com.wagerproof.app.features.mlb.MLBGameCard
import com.wagerproof.app.features.nba.NBAGameCard
import com.wagerproof.app.features.ncaab.NCAABGameCard
import com.wagerproof.app.features.nfl.NFLGameCard
import com.wagerproof.app.features.navigation.WagerProofTopBar
import com.wagerproof.app.features.outliers.OutliersTrendCard
import com.wagerproof.app.features.outliers.OutliersTrendCardShimmer
import com.wagerproof.app.features.outliers.OutliersTrendDetailSheet
import com.wagerproof.app.features.parlaygod.ParlayGodAccessState
import com.wagerproof.app.features.parlaygod.ParlayGodDetailSheet
import com.wagerproof.app.features.parlaygod.ParlayGodRail
import com.wagerproof.app.features.paywall.PaywallDialogHost
import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.app.features.props.NFLPlayerPropSelection
import com.wagerproof.app.features.props.NFLPropFeed
import com.wagerproof.app.features.props.NFLPropFeedItem
import com.wagerproof.app.features.props.PlayerPropFeed
import com.wagerproof.app.features.props.PlayerPropFeedItem
import com.wagerproof.app.features.props.PlayerPropSelection
import com.wagerproof.app.features.props.components.NflPropPlayerCard
import com.wagerproof.app.features.props.components.PropCardShimmer
import com.wagerproof.app.features.props.components.PropPlayerCard
import com.wagerproof.app.features.props.detail.NflPropDetailScreen
import com.wagerproof.app.features.props.detail.PlayerPropDetailScreen
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.core.design.components.SkeletonBlock
import com.wagerproof.core.design.components.SkeletonCircle
import com.wagerproof.core.design.components.liquidGlassCapsule
import com.wagerproof.core.design.components.shimmering
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.Spacing
import com.wagerproof.core.models.ParlayTicket
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.services.RevenueCatService
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.MainTabStore
import com.wagerproof.core.stores.ParlayGodStore
import com.wagerproof.core.stores.PropsStore
import com.wagerproof.core.stores.SearchStore
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import com.wagerproof.app.features.props.MLBPropFeedFilters
import com.wagerproof.app.features.home.HomePropDestination
import com.wagerproof.app.features.home.HomePropPage
import com.wagerproof.core.stores.SearchMarket

/**
 * Cross-product Search tab. This is the Compose counterpart of iOS
 * `Features/Search/SearchView`: an Explore launchpad when the field is empty,
 * category browse modes, a 200 ms debounced scoped search, and imperative
 * handoffs into the owning Games/Agents tabs or local prop/trend details.
 *
 * Search deliberately reuses the exact feed cards instead of maintaining a
 * second set of result-row designs. The app-scoped [SearchStore] derives its
 * results from the same Games, Props, Outliers, and agent stores that power the
 * destination screens.
 */
@Composable
fun SearchScreen(
    modifier: Modifier = Modifier,
    onFullScreenChanged: (Boolean) -> Unit = {},
) {
    val graph = appGraph()
    val search = graph.search
    val navigator = LocalAppNavigator.current
    val keyboard = LocalSoftwareKeyboardController.current

    // The SAME shell AgentsStore the Agents tab renders (iOS SearchView reads
    // MainTabView's hoisted store). Building a search-local one meant a third
    // copy of the user's agents, fetched again on every visit to this tab.
    // Lowercased id to match the shell/Agents-tab bind — a casing mismatch
    // would make the two screens rebind (and wipe) the store off each other.
    val ownAgents = graph.agents
    val userId = (graph.auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase()

    var selectedMlbProp by remember { mutableStateOf<PlayerPropSelection?>(null) }
    var selectedNflProp by remember { mutableStateOf<NFLPlayerPropSelection?>(null) }
    var selectedTrend by remember { mutableStateOf<SearchStore.SearchResult.Trend?>(null) }
    var selectedParlay by remember { mutableStateOf<ParlayTicket?>(null) }
    var showParlayPaywall by remember { mutableStateOf(false) }
    var selectedNBA by remember { mutableStateOf<HomePropDestination.Nba?>(null) }
    val hasFullScreenDetail = selectedMlbProp != null || selectedNflProp != null || selectedNBA != null
    val canSeeMarkets = !graph.proAccess.isLoading && !graph.proAccess.isTierRestricted(SubscriptionTier.PREMIUM)
    val wantsMarkets = canSeeMarkets && (search.debouncedQuery.isNotBlank() || search.browseScope == SearchStore.SearchScope.Players)
    val searchList = androidx.compose.foundation.lazy.rememberLazyListState()
    var expanded by remember(search.debouncedQuery, search.browseScope) { mutableStateOf(false) }
    val searchScope = androidx.compose.runtime.rememberCoroutineScope()
    val context = androidx.compose.ui.platform.LocalContext.current
    val games = graph.games.games.nba
    var indexing by remember(wantsMarkets, graph.props.nflPlayers, graph.props.matchups, graph.homeFeed.nbaRows, games) {
        mutableStateOf(wantsMarkets)
    }
    var index by remember { mutableStateOf(emptyList<SearchMarket>()) }
    LaunchedEffect(wantsMarkets, graph.props.nflPlayers, graph.props.matchups, graph.homeFeed.nbaRows, games) {
        if (!wantsMarkets) { index = emptyList(); return@LaunchedEffect }
        val nfl = graph.props.nflPlayers
        val mlb = graph.props.matchups
        val nba = graph.homeFeed.nbaRows
        index = withContext(Dispatchers.Default) {
            val teams = games.flatMap { listOf(it.homeAbbr to it.homeTeam, it.awayAbbr to it.awayTeam) }.toMap()
            SearchMarket.index(nfl, mlb, nba, teams)
        }
        indexing = false
    }
    LaunchedEffect(wantsMarkets, search.debouncedQuery) {
        if (wantsMarkets && !graph.homeFeed.isFixture) {
            searchScope.launch { graph.props.refreshMLB() }
            searchScope.launch { graph.props.refreshNFL() }
            searchScope.launch { graph.homeFeed.refreshNba() }
        }
    }

    LaunchedEffect(hasFullScreenDetail) { onFullScreenChanged(hasFullScreenDetail) }
    DisposableEffect(Unit) {
        onDispose { onFullScreenChanged(false) }
    }

    LaunchedEffect(Unit) {
        search.bind(
            games = graph.games,
            agents = ownAgents,
            trends = graph.outliersTrends,
            props = graph.props,
            following = graph.followedAgents,
        )
        if (graph.followedAgents.userId != null && graph.followedAgents.loadState is LoadState.Idle &&
            (graph.proAccess.isPro || graph.proAccess.isAdmin)) graph.followedAgents.refresh()
        // No games.refreshAll() here: Search spans every league, but the shell
        // already hydrated all five sports at launch. Calling it again just
        // raced the shell's fetch on cold start. Only sports that FAILED that
        // hydrate are retried — Search surfaces no per-sport error, so those
        // leagues would otherwise return zero results all session.
        graph.games.retryFailed()

        // Search's empty launchpad contains the rail before a user has typed or
        // browsed anything. Hydrate from this always-mounted effect so the rail
        // can transition from shimmer to tickets on a cold Search-tab visit.
        searchScope.launch { graph.parlayGod.refreshIfNeeded() }
    }

    LaunchedEffect(userId) {
        ownAgents.bind(userId)
        // Guarded — the shell prefetches this store, and it now outlives the
        // screen, so an unconditional refresh refetched on every visit. Search
        // shows no error state and has no retry affordance, so a Failed store
        // must be retried here or own-agent results stay silently empty.
        if (userId != null && ownAgents.loadState.needsInitialLoad) ownAgents.refresh()
    }

    // Lazy sources start only once the user searches or enters a browse mode.
    // Every call below is idempotent/TTL-guarded by its store.
    LaunchedEffect(search.debouncedQuery, search.browseScope) {
        if (graph.homeFeed.isFixture) return@LaunchedEffect
        val hasQuery = search.debouncedQuery.isNotBlank()
        val browse = search.browseScope
        if (hasQuery || browse == SearchStore.SearchScope.Agents) {
            searchScope.launch { search.loadPublicAgentsIfNeeded() }
        }
        if (hasQuery || browse == SearchStore.SearchScope.Outliers) {
            searchScope.launch { graph.outliersTrends.loadSearchIndexIfNeeded() }
        }
        if (hasQuery || browse == SearchStore.SearchScope.Players || browse == SearchStore.SearchScope.Outliers) {
            searchScope.launch { graph.parlayGod.refreshIfNeeded() }
        }
    }

    fun commitSearch() {
        search.flushDebounce()
        search.commitCurrentQueryToRecents()
        keyboard?.hide()
    }

    fun openGame(result: SearchStore.SearchResult.Game) {
        search.commitCurrentQueryToRecents()
        // Set the typed selected-game signal before pushing so GameDetailScreen
        // can append a cross-surface game that is not in the current sorted slate.
        when (result.sport) {
            SearchStore.GamesStoreSport.NFL -> {
                val game = graph.games.games.nfl.firstOrNull { it.uniqueId == result.resolvedId } ?: return
                graph.nflGameSheet.openGameSheet(game)
                navigator.openGameDetail("nfl", game.id)
            }
            SearchStore.GamesStoreSport.CFB -> {
                val game = graph.games.games.cfb.firstOrNull { it.uniqueId == result.resolvedId } ?: return
                graph.cfbGameSheet.openGameSheet(game)
                navigator.openGameDetail("cfb", game.gameId)
            }
            SearchStore.GamesStoreSport.NBA -> {
                val game = graph.games.games.nba.firstOrNull { it.id == result.resolvedId } ?: return
                graph.nbaGameSheet.openGameSheet(game)
                navigator.openGameDetail("nba", game.id)
            }
            SearchStore.GamesStoreSport.NCAAB -> {
                val game = graph.games.games.ncaab.firstOrNull { it.id == result.resolvedId } ?: return
                graph.ncaabGameSheet.openGameSheet(game)
                navigator.openGameDetail("ncaab", game.id)
            }
            SearchStore.GamesStoreSport.MLB -> {
                val game = graph.games.games.mlb.firstOrNull { it.id == result.resolvedId } ?: return
                graph.mlbGameSheet.openGameSheet(game)
                navigator.openGameDetail("mlb", game.id)
            }
        }
        graph.mainTab.select(MainTabStore.Tab.Games)
    }

    fun openAgent(result: SearchStore.SearchResult.Agent) {
        search.commitCurrentQueryToRecents()
        navigator.openAgentDetail(result.agentId, result.isPublic)
        graph.mainTab.select(MainTabStore.Tab.Agents)
    }

    // Prop details are local to the Search tab, just as they are local to the
    // iOS Search NavigationStack. Back returns to the exact query/browse state.
    BackHandler(enabled = hasFullScreenDetail) {
        selectedNBA = null
        selectedMlbProp = null
        selectedNflProp = null
    }
    selectedNBA?.let { destination ->
        HomePropPage(destination, graph.homeFeed) { selectedNBA = null }
        return
    }
    selectedMlbProp?.let { selection ->
        PlayerPropDetailScreen(selection = selection, onBack = { selectedMlbProp = null })
        return
    }
    selectedNflProp?.let { selection ->
        NflPropDetailScreen(selection = selection, onBack = { selectedNflProp = null })
        return
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(AppColors.appSurface)
            .imePadding(),
    ) {
        WagerProofTopBar(
            tabStore = graph.mainTab,
            modifier = Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.statusBars),
        )
        SearchHeader(
            store = search,
            onSubmit = ::commitSearch,
            onClear = {
                search.query = ""
                search.flushDebounce()
                search.exitBrowse()
            },
        )

        if (search.query.isNotBlank() || search.debouncedQuery.isNotBlank()) {
            SearchScopes(search)
        }

        SearchBody(
            listState = searchList, expanded = expanded, toggle = { expanded = !expanded },
            marketsLoading = graph.proAccess.isLoading || (wantsMarkets && (indexing || graph.props.isLoadingMLB ||
                graph.props.isLoadingNFL || graph.homeFeed.isLoadingNba)),
            index = if (canSeeMarkets) index else emptyList(),
            onLine = { line ->
                if (canSeeMarkets) {
                    when (val source = line.source) {
                        is SearchMarket.Source.Nba -> graph.homeFeed.nbaRows.firstOrNull { it.id == source.row && !it.isOut && it.line == line.line }?.let {
                            selectedNBA = HomePropDestination.Nba(it)
                        }
                        is SearchMarket.Source.Nfl -> graph.props.nflPlayers.firstOrNull { it.id == source.key && it.markets.any { m -> m.market == line.market && m.closeLine == line.line } }?.let {
                            selectedNflProp = NFLPlayerPropSelection(it, line.market, line.id)
                        }
                        is SearchMarket.Source.Mlb -> graph.props.matchup(source.game)?.takeIf { g ->
                            g.props.any { it.playerId == source.player && it.market == line.market && com.wagerproof.core.models.MLBPlayerProps.defaultLine(it.lines) == line.line }
                        }?.let { game ->
                            selectedMlbProp = PlayerPropFeed.items(listOf(game), MLBPropFeedFilters(market = line.market))
                                .firstOrNull { it.selection.playerId == source.player }?.selection
                        }
                    }
                    if (selectedNBA != null || selectedMlbProp != null || selectedNflProp != null) search.commitCurrentQueryToRecents()
                    else android.widget.Toast.makeText(context, "This line is no longer on the current board.", android.widget.Toast.LENGTH_SHORT).show()
                }
            },
            store = search,
            games = graph.games,
            props = graph.props,
            ownAgentsState = ownAgents.loadState,
            trendsLoading = graph.outliersTrends.isLoadingSearchIndex,
            parlayGod = graph.parlayGod,
            parlayAccess = when {
                graph.proAccess.isLoading -> ParlayGodAccessState.Resolving
                graph.proAccess.hasAccess(com.wagerproof.core.models.SubscriptionTier.PREMIUM) -> ParlayGodAccessState.Granted
                else -> ParlayGodAccessState.Locked
            },
            onBrowse = { scope ->
                search.commitCurrentQueryToRecents()
                search.browse(scope)
            },
            onExitBrowse = search::exitBrowse,
            onOpenGame = ::openGame,
            onOpenAgent = ::openAgent,
            onOpenMlbProp = {
                search.commitCurrentQueryToRecents()
                selectedMlbProp = it
            },
            onOpenNflProp = {
                search.commitCurrentQueryToRecents()
                selectedNflProp = it
            },
            onOpenTrend = {
                search.commitCurrentQueryToRecents()
                selectedTrend = it
            },
            onSelectTab = graph.mainTab::select,
            onSelectParlay = { selectedParlay = it },
            onRequestParlayPro = { showParlayPaywall = true },
        )
    }

    selectedTrend?.let { trend ->
        OutliersTrendDetailSheet(
            card = trend.card,
            sport = trend.sport,
            game = trend.game,
            onDismiss = { selectedTrend = null },
        )
    }


    selectedParlay?.let { ticket ->
        ParlayGodDetailSheet(ticket = ticket, onDismiss = { selectedParlay = null })
    }

    PaywallDialogHost(
        show = showParlayPaywall,
        placementId = RevenueCatService.Placement.GENERIC_FEATURE,
        onDismiss = { showParlayPaywall = false },
    )
}

@Composable
private fun SearchHeader(
    store: SearchStore,
    onSubmit: () -> Unit,
    onClear: () -> Unit,
) {
    Column(
        Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 8.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = "Search",
            color = AppColors.appTextPrimary,
            fontSize = 34.sp,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(horizontal = Spacing.lg),
        )
        // The same capsule — and the same 14dp inset — as the Games/Props/
        // Outliers headers. It was a Material TextField with an opaque
        // `appSurfaceElevated` container, which made Search the one tab whose
        // field didn't read as glass.
        QuickFilterField(
            value = store.query,
            onValueChange = { store.query = it },
            accessibilityLabel = "Search games, players, agents, and outliers",
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp),
            placeholder = "Search teams, players, markets, agents…",
            imeAction = ImeAction.Search,
            onSubmit = onSubmit,
            onClear = onClear,
        )
    }
}

@Composable
private fun SearchScopes(store: SearchStore) {
    LazyRow(
        contentPadding = PaddingValues(horizontal = Spacing.lg, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(SearchStore.SearchScope.entries, key = { it.name }) { scope ->
            val selected = store.scope == scope
            // Glass capsule with the selection carried by the same
            // appPrimary tint the segmented pickers use — a solid appPrimary
            // fill here was the only opaque chip in any pinned header.
            Text(
                text = scope.label,
                color = if (selected) AppColors.appTextPrimary else AppColors.appTextSecondary,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier
                    .liquidGlassCapsule(if (selected) AppColors.appPrimary else null)
                    .clickable { store.scope = scope }
                    .padding(horizontal = 13.dp, vertical = 8.dp),
            )
        }
    }
}

@Composable
private fun SearchBody(
    listState: androidx.compose.foundation.lazy.LazyListState,
    expanded: Boolean, toggle: () -> Unit, marketsLoading: Boolean,
    index: List<SearchMarket>,
    onLine: (SearchMarket) -> Unit,
    store: SearchStore,
    games: GamesStore,
    props: PropsStore,
    ownAgentsState: LoadState,
    trendsLoading: Boolean,
    parlayGod: ParlayGodStore,
    parlayAccess: ParlayGodAccessState,
    onBrowse: (SearchStore.SearchScope) -> Unit,
    onExitBrowse: () -> Unit,
    onOpenGame: (SearchStore.SearchResult.Game) -> Unit,
    onOpenAgent: (SearchStore.SearchResult.Agent) -> Unit,
    onOpenMlbProp: (PlayerPropSelection) -> Unit,
    onOpenNflProp: (NFLPlayerPropSelection) -> Unit,
    onOpenTrend: (SearchStore.SearchResult.Trend) -> Unit,
    onSelectTab: (MainTabStore.Tab) -> Unit,
    onSelectParlay: (ParlayTicket) -> Unit,
    onRequestParlayPro: () -> Unit,
) {
    val isActiveSearch = store.query.isNotBlank() || store.debouncedQuery.isNotBlank()

    val matches = remember(index, store.debouncedQuery, store.browseScope, store.scope) {
        when {
            store.browseScope == SearchStore.SearchScope.Players -> index.filter { it.source is SearchMarket.Source.Nba }.take(12)
            store.debouncedQuery.length >= 2 && showsScope(store, SearchStore.SearchScope.Players) ->
                SearchMarket.results(index, store.debouncedQuery, 24)
            else -> emptyList()
        }
    }
    val graph = appGraph()
    val premium = !graph.proAccess.isLoading && !graph.proAccess.isTierRestricted(SubscriptionTier.PREMIUM)
    val pro = !graph.proAccess.isLoading && !graph.proAccess.isTierRestricted(SubscriptionTier.PRO)
    val agents = when {
        !pro -> emptyList()
        isActiveSearch && showsScope(store, SearchStore.SearchScope.Agents) -> store.agentResults
        !isActiveSearch && store.browseScope == SearchStore.SearchScope.Agents -> store.browseAgentResults
        else -> emptyList()
    }
    val user = (graph.auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase()
    val ids = agents.mapTo(linkedSetOf()) { it.agentId }
    val publicIds = agents.filter { it.isPublic }.mapTo(linkedSetOf()) { it.agentId }
    AgentMotionProvider(enabled = ids.isNotEmpty() && graph.mainTab.selected == MainTabStore.Tab.Search) {
        AgentFormScope(user, java.time.LocalDate.now(), graph.agents.lastRefreshedAt, ids, publicIds) {
            LazyColumn(
                state = listState,
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(bottom = 32.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                when {
                    isActiveSearch -> activeSearch(
                        premium = premium, agents = agents,
                        lines = matches, expanded = expanded, toggle = toggle, onLine = onLine, marketsLoading = marketsLoading,
                        store = store,
                        games = games,
                        props = props,
                        trendsLoading = trendsLoading,
                        onOpenGame = onOpenGame,
                        onOpenAgent = onOpenAgent,
                        onOpenMlbProp = onOpenMlbProp,
                        onOpenNflProp = onOpenNflProp,
                        onOpenTrend = onOpenTrend,
                    )
                    store.browseScope != null -> {
                        exploreRail(store, onBrowse)
                        val agentBrowse = store.browseScope == SearchStore.SearchScope.Agents
                        if ((agentBrowse && !pro) || (!agentBrowse && !premium)) {
                            item {
                                TieredAccessGate(if (agentBrowse) SubscriptionTier.PRO else SubscriptionTier.PREMIUM,
                                    if (agentBrowse) "Agents" else "Advanced Research") {}
                            }
                            return@LazyColumn
                        }
                        if (matches.isNotEmpty()) marketLines(matches, expanded, toggle, onLine)
                        browseResults(
                            hasLines = matches.isNotEmpty(), marketsLoading = marketsLoading,
                            store = store,
                            props = props,
                            ownAgentsState = ownAgentsState,
                            trendsLoading = trendsLoading,
                            onExitBrowse = onExitBrowse,
                            onOpenAgent = onOpenAgent,
                            onOpenMlbProp = onOpenMlbProp,
                            onOpenNflProp = onOpenNflProp,
                            onOpenTrend = onOpenTrend,
                        )
                    }
                    else -> launchpad(
                        store = store,
                        parlayGod = parlayGod,
                        parlayAccess = parlayAccess,
                        onBrowse = onBrowse,
                        onSelectTab = onSelectTab,
                        onSelectParlay = onSelectParlay,
                        onRequestParlayPro = onRequestParlayPro,
                    )
                }
            }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.launchpad(
    store: SearchStore,
    parlayGod: ParlayGodStore,
    parlayAccess: ParlayGodAccessState,
    onBrowse: (SearchStore.SearchScope) -> Unit,
    onSelectTab: (MainTabStore.Tab) -> Unit,
    onSelectParlay: (ParlayTicket) -> Unit,
    onRequestParlayPro: () -> Unit,
) {
    if (store.recentQueries.isNotEmpty()) {
        item(key = "recent-header") {
            SectionHeader(
                title = "Recent",
                icon = AppIcon.CLOCK_ARROW_CIRCLEPATH.imageVector,
                action = "Clear",
                onAction = store::clearRecentQueries,
            )
        }
        item(key = "recent-rail") {
            Row(
                Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = Spacing.lg, vertical = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                store.recentQueries.forEach { recent -> RecentChip(recent) { store.applyRecent(recent) } }
            }
        }
    }

    exploreRail(store, onBrowse)

    // Empty-launchpad only, directly after Explore. Active search and category
    // browse prioritize their result sets exactly like iOS.
    if (parlayGod.hasContent || parlayGod.isLoading) {
        item(key = "parlay-god-header") {
            SectionHeader("Parlay God", AppIcon.BOLT_FILL.imageVector)
        }
        item(key = "parlay-god-rail") {
            ParlayGodRail(
                title = "Parlay God",
                tickets = parlayGod.slateTickets,
                isLoading = parlayGod.isLoading,
                sports = parlayGod.slateSports,
                showsHeader = false,
                onTicketClick = onSelectParlay,
                accessState = parlayAccess,
                onRequestPro = onRequestParlayPro,
                modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
            )
        }
    }

    item(key = "suggestions-header") {
        SectionHeader("Suggestions", AppIcon.LIGHTBULB_FILL.imageVector)
    }
    item(key = "sports") { SportChips(store) }
    item(key = "trending-agents") {
        SuggestionRow(
            icon = AppIcon.BRAIN_HEAD_PROFILE.imageVector,
            tint = AppColors.appAccentPurple,
            title = "Trending agents",
            subtitle = "Browse the leaderboard",
        ) { onSelectTab(MainTabStore.Tab.Agents) }
    }
    item(key = "top-outliers") {
        SuggestionRow(
            icon = AppIcon.BELL_BADGE_FILL.imageVector,
            tint = AppColors.appAccentAmber,
            title = "Top outliers",
            subtitle = "Situational betting trends",
        ) { onSelectTab(MainTabStore.Tab.Outliers) }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.exploreRail(
    store: SearchStore,
    onBrowse: (SearchStore.SearchScope) -> Unit,
) {
    item(key = "explore-header") { SectionHeader("Explore", AppIcon.WAND_AND_STARS.imageVector) }
    item(key = "explore-rail") {
        LazyRow(
            contentPadding = PaddingValues(horizontal = Spacing.lg),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item(key = "explore-props") {
                SearchToolCard(
                    title = "Props",
                    subtitle = "Player prop matchups",
                    isSelected = store.browseScope == SearchStore.SearchScope.Players,
                    onTap = { onBrowse(SearchStore.SearchScope.Players) },
                    modifier = Modifier.width(158.dp),
                ) {
                    AngledStatSheetGraphic(
                        rows = listOf(
                            "figure.baseball" to "Judge O 1.5 total bases",
                            "target" to "Has 4 hits in last 10",
                            "flame.fill" to "8+ K's in 3 straight",
                            "baseball.fill" to "Ohtani O 0.5 HR +320",
                            "chart.bar.fill" to "Hits prop cashing 70%",
                            "bolt.fill" to "Skenes 7+ K streak",
                        ),
                        startDelay = 800,
                    )
                }
            }
            item(key = "explore-agents") {
                SearchToolCard(
                    title = "Agents",
                    subtitle = "Top performing AI experts",
                    isSelected = store.browseScope == SearchStore.SearchScope.Agents,
                    onTap = { onBrowse(SearchStore.SearchScope.Agents) },
                    modifier = Modifier.width(158.dp),
                ) {
                    Row(
                        Modifier.fillMaxSize(),
                        horizontalArrangement = Arrangement.spacedBy((-6).dp, Alignment.CenterHorizontally),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        AgentMascot(1, "#3b82f6", 48.dp, static = true)
                        AgentMascot(4, "#22c55e", 58.dp, static = true)
                        AgentMascot(7, "#f97316", 48.dp, static = true)
                    }
                }
            }
            item(key = "explore-outliers") {
                SearchToolCard(
                    title = "Outliers",
                    subtitle = "Situational betting trends",
                    isSelected = store.browseScope == SearchStore.SearchScope.Outliers,
                    onTap = { onBrowse(SearchStore.SearchScope.Outliers) },
                    modifier = Modifier.width(158.dp),
                ) { RadarSweepGraphic() }
            }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.marketLines(
    lines: List<SearchMarket>, expanded: Boolean, toggle: () -> Unit, onLine: (SearchMarket) -> Unit,
) {
    item("market-heading") { SectionHeader("Player lines", AppIcon.CHART_LINE_UPTREND.imageVector) }
    items(if (expanded) lines else lines.take(3), key = { "market-" + it.id }) { line ->
        Row(Modifier.fillMaxWidth().clickable { onLine(line) }.padding(horizontal = Spacing.lg, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(Modifier.weight(1.4f)) {
                Text(line.player, color = AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                Text(line.context, color = AppColors.appTextSecondary, fontSize = 12.sp)
            }
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.End) {
                Text(line.line.toString().removeSuffix(".0"), color = AppColors.appPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                Text(line.title, color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
            Icon(AppIcon.CHEVRON_RIGHT.imageVector, null, tint = AppColors.appTextMuted, modifier = Modifier.size(14.dp))
        }
    }
    if (lines.size > 3) item("expand-lines") {
        Text(if (expanded) "Show fewer lines" else "More lines", color = AppColors.appPrimary,
            modifier = Modifier.clickable(onClick = toggle).padding(horizontal = Spacing.lg, vertical = 10.dp))
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.activeSearch(
    premium: Boolean, agents: List<SearchStore.SearchResult.Agent>,
    lines: List<SearchMarket>, expanded: Boolean, toggle: () -> Unit, onLine: (SearchMarket) -> Unit, marketsLoading: Boolean,
    store: SearchStore,
    games: GamesStore,
    props: PropsStore,
    trendsLoading: Boolean,
    onOpenGame: (SearchStore.SearchResult.Game) -> Unit,
    onOpenAgent: (SearchStore.SearchResult.Agent) -> Unit,
    onOpenMlbProp: (PlayerPropSelection) -> Unit,
    onOpenNflProp: (NFLPlayerPropSelection) -> Unit,
    onOpenTrend: (SearchStore.SearchResult.Trend) -> Unit,
) {
    val matchups = if (showsScope(store, SearchStore.SearchScope.Games)) store.gameResults else emptyList()
    val players = if (premium && showsScope(store, SearchStore.SearchScope.Players)) store.playerResults else emptyList()
    val trends = if (premium && showsScope(store, SearchStore.SearchScope.Outliers)) store.trendResults else emptyList()
    val count = matchups.size + players.size + agents.size + trends.size + lines.size
    val outlierLoadingForScope = premium && trendsLoading &&
        (store.scope == SearchStore.SearchScope.All || store.scope == SearchStore.SearchScope.Outliers)

    if ((store.isDebouncing || (marketsLoading && showsScope(store, SearchStore.SearchScope.Players))) && count == 0) {
        item(key = "search-loading-matchup-header") { SectionHeader("Matchup", AppIcon.SPORTSCOURT_FILL.imageVector) }
        item(key = "search-loading-game") { GameCardShimmer(Modifier.padding(horizontal = 12.dp, vertical = 4.dp)) }
        item(key = "search-loading-outliers-header") { SectionHeader("Outliers", AppIcon.CHART_LINE_UPTREND.imageVector) }
        item(key = "search-loading-outliers") { OutlierShimmerRail() }
        return
    }

    if (count == 0 && !outlierLoadingForScope && !store.isDebouncing) {
        item(key = "no-results") {
            SearchEmptyState(
                title = "No results for “${store.debouncedQuery}”",
                message = "Try both teams with vs, or a player and market.",
            )
            val all = store.scope == SearchStore.SearchScope.All
            Text(if (all) "Clear search" else "Search all", color = AppColors.appPrimary,
                modifier = Modifier.clickable {
                    if (all) store.applyRecent("")
                    store.scope = SearchStore.SearchScope.All
                }.padding(Spacing.lg))
        }
        return
    }

    if (showsScope(store, SearchStore.SearchScope.Games) && matchups.isNotEmpty()) {
        item(key = "game-header") {
            SectionHeader("Matchup", AppIcon.SPORTSCOURT_FILL.imageVector, matchups.size)
        }
        items(matchups, key = { it.id }) { result ->
            SearchGameCard(result, games, onOpenGame, Modifier.padding(horizontal = 12.dp, vertical = 4.dp))
        }
    }

    if (lines.isNotEmpty()) marketLines(lines, expanded, toggle, onLine)
    if (showsScope(store, SearchStore.SearchScope.Players) && players.isNotEmpty()) {
        item(key = "player-header") {
            SectionHeader("Props", AppIcon.FIGURE_BASKETBALL.imageVector, players.size)
        }
        items(players, key = { it.id }) { result ->
            SearchPlayerCard(result, props, onOpenMlbProp, onOpenNflProp)
        }
    }

    if (showsScope(store, SearchStore.SearchScope.Agents) && agents.isNotEmpty()) {
        item(key = "agent-header") {
            SectionHeader("Agents", AppIcon.BRAIN_HEAD_PROFILE.imageVector, agents.size)
        }
        items(agents, key = { it.id }) { result ->
            RosterAgent(
                row = result.model,
                unread = false,
                onTap = { onOpenAgent(result) },
                modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
            )
        }
    }

    if (premium && showsScope(store, SearchStore.SearchScope.Outliers)) {
        when {
            trends.isNotEmpty() -> {
                item(key = "outlier-header") {
                    SectionHeader("Outliers", AppIcon.CHART_LINE_UPTREND.imageVector, trends.size)
                }
                item(key = "outlier-results") { OutlierRail(trends, onOpenTrend) }
            }
            trendsLoading -> {
                item(key = "outlier-loading-header") {
                    SectionHeader("Outliers", AppIcon.CHART_LINE_UPTREND.imageVector)
                }
                item(key = "outlier-loading") { OutlierShimmerRail() }
            }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.browseResults(
    hasLines: Boolean, marketsLoading: Boolean,
    store: SearchStore,
    props: PropsStore,
    ownAgentsState: LoadState,
    trendsLoading: Boolean,
    onExitBrowse: () -> Unit,
    onOpenAgent: (SearchStore.SearchResult.Agent) -> Unit,
    onOpenMlbProp: (PlayerPropSelection) -> Unit,
    onOpenNflProp: (NFLPlayerPropSelection) -> Unit,
    onOpenTrend: (SearchStore.SearchResult.Trend) -> Unit,
) {
    when (store.browseScope) {
        SearchStore.SearchScope.Players -> {
            val results = store.browsePlayerResults
            item(key = "browse-props-header") {
                BrowseHeader("Props", AppIcon.FIGURE_BASKETBALL.imageVector, results.size, onExitBrowse)
            }
            when {
                results.isNotEmpty() -> items(results, key = { it.id }) { result ->
                    SearchPlayerCard(result, props, onOpenMlbProp, onOpenNflProp)
                }
                marketsLoading -> items(4) { index ->
                    PropCardShimmer(Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
                }
                hasLines -> Unit
                else -> item { BrowseEmpty("No props available", "Player props load in-season. Check back when games are on the board.", onExitBrowse) }
            }
        }
        SearchStore.SearchScope.Agents -> {
            val results = store.browseAgentResults
            item(key = "browse-agents-header") {
                BrowseHeader("Agents", AppIcon.BRAIN_HEAD_PROFILE.imageVector, results.size, onExitBrowse)
            }
            when {
                results.isNotEmpty() -> items(results, key = { it.id }) { result ->
                    RosterAgent(
                        row = result.model,
                        unread = false,
                        onTap = { onOpenAgent(result) },
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
                    )
                }
                ownAgentsState.isLoading || store.isLoadingPublicAgents -> items(4) { index ->
                    SearchAgentSkeleton(Modifier.padding(horizontal = 12.dp, vertical = 4.dp))
                }
                else -> item { BrowseEmpty("No agents yet", "Create an agent or browse the leaderboard to find picks experts.", onExitBrowse) }
            }
        }
        SearchStore.SearchScope.Outliers -> {
            val results = store.browseTrendResults
            item(key = "browse-outliers-header") {
                BrowseHeader("Outliers", AppIcon.CHART_LINE_UPTREND.imageVector, results.size, onExitBrowse)
            }
            when {
                results.isNotEmpty() -> item(key = "browse-outliers") { OutlierRail(results, onOpenTrend) }
                trendsLoading -> item(key = "browse-outliers-loading") { OutlierShimmerRail() }
                else -> item { BrowseEmpty("No outliers available", "Situational trends load when games are scheduled.", onExitBrowse) }
            }
        }
        else -> item { BrowseEmpty("Nothing to browse", "Choose Props, Agents, or Outliers above.", onExitBrowse) }
    }
}

@Composable
private fun SearchGameCard(
    result: SearchStore.SearchResult.Game,
    games: GamesStore,
    onOpen: (SearchStore.SearchResult.Game) -> Unit,
    modifier: Modifier = Modifier,
) {
    when (result.sport) {
        SearchStore.GamesStoreSport.NFL -> games.games.nfl.firstOrNull { it.uniqueId == result.resolvedId }?.let {
            NFLGameCard(it, { onOpen(result) }, modifier)
        }
        SearchStore.GamesStoreSport.CFB -> games.games.cfb.firstOrNull { it.uniqueId == result.resolvedId }?.let {
            CFBGameCard(it, { onOpen(result) }, modifier)
        }
        SearchStore.GamesStoreSport.NBA -> games.games.nba.firstOrNull { it.id == result.resolvedId }?.let {
            NBAGameCard(it, { onOpen(result) }, modifier)
        }
        SearchStore.GamesStoreSport.NCAAB -> games.games.ncaab.firstOrNull { it.id == result.resolvedId }?.let {
            NCAABGameCard(it, { onOpen(result) }, modifier)
        }
        SearchStore.GamesStoreSport.MLB -> games.games.mlb.firstOrNull { it.id == result.resolvedId }?.let {
            MLBGameCard(it, { onOpen(result) }, modifier)
        }
    }
}

@Composable
private fun SearchPlayerCard(
    result: SearchStore.SearchResult.Player,
    props: PropsStore,
    onOpenMlb: (PlayerPropSelection) -> Unit,
    onOpenNfl: (NFLPlayerPropSelection) -> Unit,
) {
    when (val kind = result.kind) {
        is SearchStore.SearchResult.Player.Kind.Mlb -> {
            val item = mlbPropItem(kind, props) ?: return
            PropPlayerCard(item, onOpenMlb, Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
        }
        is SearchStore.SearchResult.Player.Kind.Nfl -> {
            val item = nflPropItem(kind, props) ?: return
            NflPropPlayerCard(item, onOpenNfl, Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
        }
    }
}

private fun mlbPropItem(kind: SearchStore.SearchResult.Player.Kind.Mlb, props: PropsStore): PlayerPropFeedItem? {
    val matchup = props.matchup(kind.gamePk) ?: return null
    return PlayerPropFeed.items(listOf(matchup)).firstOrNull { it.selection.playerId == kind.playerId }
}

private fun nflPropItem(kind: SearchStore.SearchResult.Player.Kind.Nfl, props: PropsStore): NFLPropFeedItem? {
    val player = props.nflPlayers.firstOrNull { it.id == kind.playerKey } ?: return null
    return NFLPropFeed.items(listOf(player)).firstOrNull()
}

@Composable
private fun OutlierRail(
    results: List<SearchStore.SearchResult.Trend>,
    onOpen: (SearchStore.SearchResult.Trend) -> Unit,
) {
    // Search renders these cards directly, without entering the gated Outliers tab.
    // Protect both keyword results and Browse Outliers before any card is opened.
    TieredAccessGate(SubscriptionTier.PREMIUM, "Outliers") {
        LazyRow(
            contentPadding = PaddingValues(horizontal = Spacing.lg, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(results, key = { it.id }) { result ->
                Box(Modifier.width(300.dp).clickable { onOpen(result) }) {
                    OutliersTrendCard(card = result.card, sport = result.sport, game = result.game)
                }
            }
        }
    }
}

@Composable
private fun OutlierShimmerRail() {
    LazyRow(
        contentPadding = PaddingValues(horizontal = Spacing.lg, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        userScrollEnabled = false,
    ) {
        items(4) { OutliersTrendCardShimmer(Modifier.width(300.dp)) }
    }
}

@Composable
private fun SectionHeader(
    title: String,
    icon: ImageVector,
    count: Int? = null,
    action: String? = null,
    onAction: (() -> Unit)? = null,
) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = Spacing.lg).padding(top = 18.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(icon, null, tint = AppColors.appTextSecondary, modifier = Modifier.size(12.dp))
        Text(title.uppercase(), color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.6.sp)
        count?.let { Text(it.toString(), color = AppColors.appTextMuted, fontSize = 12.sp) }
        Spacer(Modifier.weight(1f))
        if (action != null && onAction != null) {
            Text(
                action,
                color = AppColors.appPrimary,
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.clickable(onClick = onAction).padding(6.dp),
            )
        }
    }
}

@Composable
private fun BrowseHeader(title: String, icon: ImageVector, count: Int, onClear: () -> Unit) {
    SectionHeader(title = title, icon = icon, count = count.takeIf { it > 0 }, action = "Clear", onAction = onClear)
}

@Composable
private fun RecentChip(text: String, onTap: () -> Unit) {
    Row(
        Modifier.clip(CircleShape).background(AppColors.appSurfaceMuted).clickable(onClick = onTap).padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(AppIcon.CLOCK_ARROW_CIRCLEPATH.imageVector, null, tint = AppColors.appTextSecondary, modifier = Modifier.size(13.dp))
        Text(text, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

@Composable
private fun SportChips(store: SearchStore) {
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = Spacing.lg, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        SearchStore.GamesStoreSport.entries.forEach { sport ->
            Row(
                Modifier.clip(CircleShape).background(AppColors.appSurfaceMuted).clickable {
                    store.scope = SearchStore.SearchScope.Games
                    store.query = sport.label
                    store.flushDebounce()
                }.padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Icon(sportIcon(sport), null, tint = AppColors.appTextPrimary, modifier = Modifier.size(14.dp))
                Text(sport.label, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
private fun SuggestionRow(
    icon: ImageVector,
    tint: Color,
    title: String,
    subtitle: String,
    onTap: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onTap).padding(horizontal = Spacing.lg, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(36.dp).clip(RoundedCornerShape(8.dp)).background(tint.copy(alpha = 0.16f)), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = tint, modifier = Modifier.size(17.dp))
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            Text(subtitle, color = AppColors.appTextSecondary, fontSize = 13.sp)
        }
        Icon(AppIcon.CHEVRON_RIGHT.imageVector, null, tint = AppColors.appTextMuted, modifier = Modifier.size(13.dp))
    }
}

@Composable
private fun SearchEmptyState(title: String, message: String) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 64.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(AppIcon.MAGNIFYINGGLASS.imageVector, null, tint = AppColors.appTextMuted, modifier = Modifier.size(38.dp))
        Text(title, color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Text(message, color = AppColors.appTextSecondary, fontSize = 14.sp, textAlign = TextAlign.Center)
    }
}

@Composable
private fun BrowseEmpty(title: String, message: String, onBack: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 48.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(AppIcon.MAGNIFYINGGLASS.imageVector, null, tint = AppColors.appTextMuted, modifier = Modifier.size(34.dp))
        Text(title, color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Text(message, color = AppColors.appTextSecondary, fontSize = 13.sp, textAlign = TextAlign.Center)
        Text(
            "Back to Explore",
            color = Color.White,
            fontSize = 14.sp,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.clip(RoundedCornerShape(12.dp)).background(AppColors.appPrimary).clickable(onClick = onBack).padding(horizontal = 16.dp, vertical = 10.dp),
        )
    }
}

@Composable
private fun SearchAgentSkeleton(modifier: Modifier = Modifier) {
    Row(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(26.dp))
            .background(AppColors.appSurfaceElevated)
            .padding(14.dp)
            .shimmering(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        SkeletonCircle(48.dp)
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            SkeletonBlock(width = 150.dp, height = 14.dp)
            SkeletonBlock(width = 96.dp, height = 11.dp)
        }
        Spacer(Modifier.weight(1f))
        SkeletonBlock(width = 52.dp, height = 28.dp, cornerRadius = 8.dp)
    }
}

private fun showsScope(store: SearchStore, scope: SearchStore.SearchScope): Boolean =
    store.scope == SearchStore.SearchScope.All || store.scope == scope

private fun sportIcon(sport: SearchStore.GamesStoreSport): ImageVector = when (sport) {
    SearchStore.GamesStoreSport.NFL, SearchStore.GamesStoreSport.CFB -> AppIcon.FOOTBALL_FILL.imageVector
    SearchStore.GamesStoreSport.NBA, SearchStore.GamesStoreSport.NCAAB -> AppIcon.BASKETBALL.imageVector
    SearchStore.GamesStoreSport.MLB -> AppIcon.FIGURE_BASEBALL.imageVector
}
