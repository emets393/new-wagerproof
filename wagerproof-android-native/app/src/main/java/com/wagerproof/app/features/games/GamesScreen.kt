package com.wagerproof.app.features.games

import com.wagerproof.core.services.AnalyticsService

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.AppGraph
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.cfb.CFBGameCard
import com.wagerproof.app.features.components.QuickFilterEmptyState
import com.wagerproof.app.features.gamecards.GameCardFormatting
import com.wagerproof.app.features.gamecards.GameCardShimmer
import com.wagerproof.app.features.games.tools.SportTool
import com.wagerproof.app.features.games.tools.ToolBannerCard
import com.wagerproof.app.features.games.tools.ToolRouter
import com.wagerproof.app.features.home.HomeBestPicks
import com.wagerproof.app.features.home.HomeFeedHeader
import com.wagerproof.app.features.home.HomeMatchMotion
import com.wagerproof.app.features.home.HomePickRow
import com.wagerproof.app.features.watchlist.WatchSwipe
import com.wagerproof.app.features.watchlist.WatchlistButton
import com.wagerproof.app.features.home.HomePickSkeleton
import com.wagerproof.app.features.home.HomePropTools
import com.wagerproof.app.features.home.HomeSortSheet
import com.wagerproof.app.features.mlb.MLBGameCard
import com.wagerproof.app.features.navigation.SettingsToolbarButton
import com.wagerproof.app.features.navigation.WagerProofWordmark
import com.wagerproof.app.features.nba.NBAGameCard
import com.wagerproof.app.features.ncaab.NCAABGameCard
import com.wagerproof.app.features.nfl.NFLGameCard
import com.wagerproof.app.features.paywall.PaywallDialogHost
import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.app.nav.AppNavigator
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.core.design.components.staggeredAppear
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.MLBPlayerPropPicksStore
import com.wagerproof.core.stores.MainTabStore
import com.wagerproof.core.stores.PropsStore
import com.wagerproof.core.stores.SportSeason
import com.wagerproof.core.stores.homefeed.HomeFeedBuilder
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.HomeFeedStore
import com.wagerproof.core.stores.homefeed.HomePick
import com.wagerproof.core.stores.homefeed.PlayerPropRoute
import java.text.DateFormat
import java.time.Instant
import java.util.Date
import kotlinx.coroutines.coroutineScope
import androidx.compose.runtime.CompositionLocalProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.wagerproof.app.features.gamecards.LocalConsensusState
import kotlinx.coroutines.isActive
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.launch

/**
 * The Home tab: one feed of the picks worth looking at, with matchup browsing a
 * tap away in the same screen. iOS `GamesView`.
 *
 * **Picks** (default) mixes game picks and player props from the slates the app
 * already loads, ranked by `HomeFeedRanking`. **Matchups** is the full game list
 * with its cards, tools and sorts. One search field and one row of pills drive
 * both. A game row opens its matchup page and a prop row its player page.
 *
 * Without a subscription (either free cohort) Home is `HomeFeedStore.freePicks`
 * only: no matchups, props or agent picks, and the header opens the plan picker.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GamesScreen(modifier: Modifier = Modifier) {
    val graph = appGraph()
    val store = graph.games
    val feed = graph.homeFeed
    val nav = LocalAppNavigator.current
    val scope = rememberCoroutineScope()
    val access = graph.proAccess
    val canSeeProps = !access.isLoading && access.hasAccess(SubscriptionTier.PREMIUM)
    // Not `isLoading ||`: a paying user's plan stays known while it refreshes.
    val isLocked = !access.hasSubscription
    var showUpgrade by remember { mutableStateOf(false) }
    var isPullRefreshing by remember { mutableStateOf(false) }
    var showSortSheet by remember { mutableStateOf(false) }

    // The NCAAB model-accuracy report backs a tool banner that hides when empty.
    // Shell-scoped: a per-screen `remember` was thrown away on every tab switch,
    // so the banner vanished and refetched on each return.
    val ncaabAccuracy = graph.ncaabModelAccuracy
    var selectedTool by remember { mutableStateOf<SportTool?>(null) }
    val bestPicks = remember { MLBPlayerPropPicksStore() }
    var showBestPicks by remember { mutableStateOf(false) }

    val isMatchups = !isLocked && feed.mode == HomeFeedStore.Mode.MATCHUPS
    val sportsWithGames = GamesStore.Sport.displayOrder().filter { store.games.count(it) > 0 }
    val matchupSports = feed.filter.sport?.let(::listOf) ?: sportsWithGames

    // Links and a lapsed plan can leave a view set that the locked header can't undo.
    LaunchedEffect(isLocked, access.isLoading, feed.filter, feed.mode) {
        if (!isLocked || access.isLoading) return@LaunchedEffect
        if (feed.filter.kind == HomePick.Kind.PROP) showUpgrade = true
        feed.clearFilters()
        feed.clearPropLink()
        feed.mode = HomeFeedStore.Mode.PICKS
        showSortSheet = false
        showBestPicks = false
        selectedTool = null
    }

    // No refreshAll here — MainScaffold hydrates the slate once at the shell
    // (iOS deleted GamesView's duplicate `.task` in 7166b538). Only the sports
    // that FAILED that hydrate get another try: without it one blip at launch
    // hides a sport from Search/Outliers/WagerBot for the rest of the process.
    LaunchedEffect(Unit) { if (!feed.isFixture) store.retryFailed() }
    LaunchedEffect(feed.filter.sport) {
        // Tools and chat open on the league last looked at.
        feed.filter.sport?.let {
            store.selectedSport = it
            if (!feed.isFixture) store.refresh(it)
        }
    }
    LaunchedEffect(isMatchups, matchupSports) {
        // needsInitialLoad, not `is Idle`: one failed fetch would otherwise hide
        // the banner for good, with no error row and no retry anywhere.
        if (!feed.isFixture && isMatchups && GamesStore.Sport.ncaab in matchupSports && ncaabAccuracy.loadState.needsInitialLoad) ncaabAccuracy.refresh()
    }

    // Agent consensus is fetched ONCE per slate, never per card: the flag
    // threshold scales with the whole day's pick volume, so it can't be derived
    // inside a per-sport adapter. MLB's feed spans today AND tomorrow, so every
    // distinct date goes into the same call or the next day's cards stay bare.
    // See .claude/docs/18_agent_consensus.md.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val requests = remember(store.games) { sportsWithGames.associateWith { slateDates(store, it) } }
    val active = graph.mainTab.selected == MainTabStore.Tab.Games && !feed.isFixture && access.isPro
    LaunchedEffect(requests, lifecycle, active) {
        if (!active || requests.isEmpty()) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            requests.forEach { (sport, dates) ->
                launch {
                    while (isActive) {
                        graph.agentConsensus.refresh(sport, dates)
                        delay(graph.agentConsensus.refreshDelayMillis(sport, dates))
                    }
                }
            }
        }
    }
    val isBrowsingProps = feed.filter.kind == HomePick.Kind.PROP
    val leagues = propSports(feed)
    LaunchedEffect(canSeeProps, leagues, isBrowsingProps, feed.filter.sport) { if (canSeeProps && !feed.isFixture) loadProps(graph, bestPicks, force = false) }
    // A props link lands on the list, not under a tool that was left open.
    LaunchedEffect(feed.openedLinks) {
        selectedTool = null
        showBestPicks = false
        showSortSheet = false
    }

    // Rebuild whenever something the feed is built from changes, and once a
    // minute so a game leaves Picks when it starts.
    LaunchedEffect(Unit) {
        while (true) {
            delay(60_000)
            feed.rebuild(feedInput(graph))
        }
    }
    LaunchedEffect(Unit) {
        snapshotFlow { feedInput(graph) to listOf(feed.agentPicks, feed.nbaRows, feed.nbaDefs, graph.agentConsensus.bySport) }
            .conflate()
            .collect { (input, _) ->
                feed.rebuild(input)
                // Several slates land close together on launch. The pause turns
                // those into one more rebuild instead of one each.
                delay(150)
            }
    }

    Column(modifier.fillMaxSize().background(AppColors.appSurface)) {
        // Header: wordmark + settings gear (WagerBot hidden here, matching iOS).
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp).semantics { heading(); contentDescription = "WagerProof Picks" },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.weight(1f)) { WagerProofWordmark() }
            Text("Picks", color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            Row(Modifier.weight(1f), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
                WatchlistButton()
                SettingsToolbarButton(graph.mainTab)
            }
        }
        HomeFeedHeader(
            feed, if (access.isPro) graph.agents.agents.size else 0, sportsWithGames, onSort = { showSortSheet = true },
            onLocked = if (isLocked) ({ showUpgrade = true }) else null,
        )

        PullToRefreshBox(
            // Only a gesture-driven refresh should show Material's pull
            // indicator, never a background one.
            isRefreshing = isPullRefreshing,
            onRefresh = {
                scope.launch {
                    isPullRefreshing = true
                    try {
                        refreshEverything(graph, bestPicks, canSeeProps)
                    } finally {
                        isPullRefreshing = false
                    }
                }
            },
            modifier = Modifier.weight(1f),
        ) {
            // One list state per view, so switching back keeps the place.
            val picksState = rememberLazyListState()
            val matchupsState = rememberLazyListState()
            LaunchedEffect(graph.mainTab.scrollToTopTrigger) {
                if (graph.mainTab.selected == MainTabStore.Tab.Games) (if (isMatchups) matchupsState else picksState).scrollToItem(0)
            }
            LaunchedEffect(feed.filter) { picksState.scrollToItem(0) }
            HomeMatchMotion(picksState, if (isLocked) feed.freePicks else feed.visible + feed.otherProps, graph.agents.userId,
                showing = !isMatchups && !showSortSheet && !showBestPicks && selectedTool == null,
            ) {
                LazyColumn(
                    Modifier.fillMaxSize().testTag(if (isMatchups) "home.matchups" else "home.picks"),
                    state = if (isMatchups) matchupsState else picksState,
                    contentPadding = PaddingValues(bottom = 32.dp),
                ) {
                    staleNote(store)?.let { note -> item(key = "stale") { StaleNote(note) } }
                    if (isMatchups) {
                        val tools = matchupSports.flatMap { SportTool.tools(it) }.filter {
                            it.category != com.wagerproof.core.stores.OutliersStore.Category.ncaabAccuracy || ncaabAccuracy.games.isNotEmpty()
                        }
                        // Tools are slate-wide shortcuts, not games. Above a short
                        // filtered result they would read as noise.
                        if (tools.isNotEmpty() && !feed.filter.needsMatchingPick && feed.filter.normalizedQuery.isEmpty()) {
                            item(key = "tools") { ToolBanners(tools) { selectedTool = it } }
                        }
                        matchups(graph, nav, matchupSports, canSeeProps, onRetry = { scope.launch { store.refreshAll(force = true) } })
                    } else {
                        picks(graph, nav, canSeeProps, bestPicks, onOpenBestPicks = { showBestPicks = true }, onRetry = { scope.launch { refreshEverything(graph, bestPicks, canSeeProps) } })
                    }
                }
            }
        }
    }

    if (showSortSheet) {
        HomeSortSheet(feed, store, onDismiss = { showSortSheet = false })
    }

    LaunchedEffect(showUpgrade) {
        if (showUpgrade) AnalyticsService.track("Feature Gate Hit", mapOf("feature" to "home_filters"))
    }
    LaunchedEffect(feed.filter.sport) {
        AnalyticsService.track("Games Sport Viewed", mapOf("sport" to (feed.filter.sport?.name?.lowercase() ?: "all")))
    }
    PaywallDialogHost(showUpgrade, "home_filters", onDismiss = { showUpgrade = false }, minimumTier = SubscriptionTier.STANDARD)

    if (showBestPicks) HomeBestPicks(bestPicks, onBack = { showBestPicks = false })

    // Tool leaf page as a full-screen overlay (iOS pushes it onto the stack).
    selectedTool?.let { tool ->
        BackHandler(enabled = true) { selectedTool = null }
        Column(Modifier.fillMaxSize().background(AppColors.appSurface)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = { selectedTool = null }) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back", tint = AppColors.appTextPrimary) }
                Text(tool.pageTitle, color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.semantics { heading() })
            }
            ToolRouter.LeafView(tool.category)
        }
    }
}

// MARK: - Data

private fun GamesStore.SportFeed.count(sport: GamesStore.Sport): Int = when (sport) {
    GamesStore.Sport.nfl -> nfl.size
    GamesStore.Sport.cfb -> cfb.size
    GamesStore.Sport.nba -> nba.size
    GamesStore.Sport.ncaab -> ncaab.size
    GamesStore.Sport.mlb -> mlb.size
}

/** Reads snapshot state, so `snapshotFlow` re-runs it when any slate changes. */
private fun feedInput(graph: AppGraph): HomeFeedBuilder.Input {
    val access = graph.proAccess
    val canSeeProps = !access.isLoading && access.hasAccess(SubscriptionTier.PREMIUM)
    return HomeFeedBuilder.Input(
        games = graph.games.games,
        nbaSignals = { graph.games.nbaSignals(it.gameId, it.gameDate, it.homeAbbr, it.awayAbbr) },
        // Consensus and the user's own agents both put agent picks on Home rows.
        consensus = if (access.isPro) graph.agentConsensus::consensus else ({ _, _ -> null }),
        mlbProps = if (canSeeProps) graph.props.matchups else emptyList(),
        nflPropPlayers = if (canSeeProps) graph.props.nflPlayers else emptyList(),
        agents = if (access.isPro) graph.agents.agents else emptyList(),
        includesAgentPicks = access.isPro,
        includesInsights = access.hasAccess(SubscriptionTier.STANDARD),
        includesProps = canSeeProps,
        now = Instant.now(),
    )
}

/** Leagues whose props are loaded: those in season, plus one the user picked. */
private fun propSports(feed: HomeFeedStore): List<GamesStore.Sport> =
    listOf(GamesStore.Sport.nfl, GamesStore.Sport.nba, GamesStore.Sport.mlb)
        .filter { SportSeason.isInSeason(it) || (feed.filter.kind == HomePick.Kind.PROP && feed.filter.sport == it) }

/** Each slate keeps its own 5-minute cache, so returning to Home is free. */
private suspend fun loadProps(graph: AppGraph, bestPicks: MLBPlayerPropPicksStore, force: Boolean) = coroutineScope {
    val sports = propSports(graph.homeFeed)
    if (GamesStore.Sport.mlb in sports) launch { graph.props.refreshMLB(force) }
    if (GamesStore.Sport.nfl in sports) launch {
        graph.props.refreshNFL(force)
        if (graph.homeFeed.filter.kind == HomePick.Kind.PROP && graph.homeFeed.filter.sport in listOf(null, GamesStore.Sport.nfl)) {
            graph.props.refreshNFLReports(force)
        }
    }
    if (GamesStore.Sport.nba in sports) launch { graph.homeFeed.refreshNba(force) }
    // The tools above the list, only once someone is looking at props.
    if (graph.homeFeed.filter.kind == HomePick.Kind.PROP) {
        if (GamesStore.Sport.mlb in sports) launch { bestPicks.refreshSummaryOnly(force) }
        launch { graph.parlayGod.refreshIfNeeded(force) }
    }
}

private suspend fun refreshEverything(graph: AppGraph, bestPicks: MLBPlayerPropPicksStore, canSeeProps: Boolean) {
    if (graph.homeFeed.isFixture) return
    coroutineScope {
        launch { graph.games.refreshAll(force = true) }
        if (canSeeProps) launch { loadProps(graph, bestPicks, force = true) }
        launch { graph.agents.refresh() }
    }
    if (!graph.proAccess.isPro) return
    graph.homeFeed.refreshAgentPicks(graph.agents.userId, graph.agents.agents.map { it.id })
    // Past the consensus TTL too, with dates from the refreshed slate.
    GamesStore.Sport.entries.forEach { sport ->
        slateDates(graph.games, sport).takeIf { it.isNotEmpty() }?.let { graph.agentConsensus.refresh(sport, it, force = true) }
    }
}

/** Named when a league failed to refresh and its older numbers are showing. */
private fun staleNote(store: GamesStore): String? {
    val stale = GamesStore.Sport.displayOrder().filter { store.errorMessage(it) != null && store.games.count(it) > 0 }
    if (stale.isEmpty()) {
        val saved = store.restoredAt.filterKeys { store.games.count(it) > 0 }.values.minOrNull() ?: return null
        return "Saved at ${DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(saved))} · Updating…"
    }
    val since = stale.mapNotNull { store.lastFetched[it] ?: store.restoredAt[it] }.minOrNull()?.let {
        " Showing lines from ${DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(it))}."
    }.orEmpty()
    return "Couldn't refresh ${stale.joinToString { it.label }}.$since"
}

@Composable
private fun StaleNote(text: String) {
    Text(text, color = AppColors.appTextSecondary, fontSize = 12.sp, lineHeight = 16.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
}

// MARK: - Picks

private fun LazyListScope.picks(
    graph: AppGraph, nav: AppNavigator, canSeeProps: Boolean, bestPicks: MLBPlayerPropPicksStore, onOpenBestPicks: () -> Unit, onRetry: () -> Unit,
) {
    val feed = graph.homeFeed
    val wantsProps = feed.filter.kind == HomePick.Kind.PROP
    val isLocked = wantsProps && !canSeeProps && !graph.proAccess.isLoading
    item(key = "intro") { PicksIntro(graph) }
    if (!graph.proAccess.hasSubscription) return freePicks(graph, nav, onRetry)
    when {
        isLocked -> propsGate()
        feed.visible.isNotEmpty() || feed.otherProps.isNotEmpty() -> {
            if (feed.isPlainPropsView) item(key = "props-tools") {
                HomePropTools(feed.filter.sport?.let(::listOf) ?: feed.sports.filter { it in feed.propSlate.sports }, bestPicks, onOpenBestPicks)
            }
            items(feed.visible, key = { it.id }) { pick ->
                WatchSwipe(pick) { HomePickRow(pick, onTap = { openPick(graph, nav, pick) }) }
            }
            if (feed.otherProps.isNotEmpty()) {
                item(key = "other-props") { OtherPropsHeader(isOnlySection = feed.visible.isEmpty(), count = feed.otherProps.size) }
                items(feed.otherProps, key = { it.id }) { pick ->
                    WatchSwipe(pick) { HomePickRow(pick, onTap = { openPick(graph, nav, pick) }) }
                }
            }
            if (wantsProps) (propsError(graph) ?: unmatchedNote(feed))?.let { note -> item(key = "props-note") { StaleNote(note) } }
        }
        isLoadingPicks(graph, canSeeProps) -> items(6) { HomePickSkeleton() }
        else -> item(key = "empty") { EmptyPicks(graph, onRetry) }
    }
}

/** Five open rows, then the gate. It sits over placeholders: `blur` draws nothing below Android 12, so real rows would show. */
private fun LazyListScope.freePicks(graph: AppGraph, nav: AppNavigator, onRetry: () -> Unit) {
    val shown = graph.homeFeed.freePicks
    when {
        shown.isNotEmpty() -> {
            items(shown, key = { it.id }) { pick ->
                WatchSwipe(pick) { HomePickRow(pick, onTap = { openPick(graph, nav, pick) }) }
            }
            item(key = "free-gate") {
                TieredAccessGate(SubscriptionTier.STANDARD, "See every pick", includesLegacyFree = true) {
                    Column { repeat(3) { HomePickSkeleton() } }
                }
            }
        }
        isLoadingPicks(graph, canSeeProps = false) -> items(6) { HomePickSkeleton() }
        else -> item(key = "empty") { EmptyPicks(graph, onRetry) }
    }
}

/** The Premium gate player props have always had, with a real way to unlock. */
private fun LazyListScope.propsGate() = item(key = "props-gate") {
    TieredAccessGate(SubscriptionTier.PREMIUM, "Player props") { Column { repeat(3) { HomePickSkeleton() } } }
}

/** Props with no further filter. Tools are shortcuts, not results, so any filter drops them. */
private val HomeFeedStore.isPlainPropsView: Boolean
    get() = filter.kind == HomePick.Kind.PROP && filter.market == null && !filter.signalsOnly && filter.minimumAgents == 0 && filter.normalizedQuery.isEmpty()

@Composable
private fun OtherPropsHeader(isOnlySection: Boolean, count: Int) {
    Column(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 20.dp, bottom = 2.dp).testTag("home.otherProps").semantics(mergeDescendants = true) { heading() }) {
        Text("${if (isOnlySection) "Posted props" else "More posted props"} ($count)", color = AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
        Text("Recent games lean neither way", color = AppColors.appTextSecondary, fontSize = 12.sp, lineHeight = 16.sp)
    }
}

/**
 * Players whose game is not on the board yet. They have no matchup to open, so they
 * are counted here instead of listed. Under a further filter the count would claim
 * more than is known.
 */
private fun unmatchedNote(feed: HomeFeedStore): String? {
    val count = feed.propSlate.unmatched.filterKeys { feed.filter.sport == null || feed.filter.sport == it }.values.sum()
    if (count == 0 || !feed.isPlainPropsView) return null
    return "$count more ${if (count == 1) "player has props" else "players have props"} posted. They appear here once their matchup loads."
}

/** Set only when a league in view failed and nothing was loaded for it. */
private fun propsError(graph: AppGraph): String? {
    val feed = graph.homeFeed
    val failed = propSports(feed).filter { feed.filter.sport == null || feed.filter.sport == it }.filter { sport ->
        when (sport) {
            GamesStore.Sport.mlb -> graph.props.errorMessage(PropsStore.Sport.MLB) != null
            GamesStore.Sport.nfl -> graph.props.errorMessage(PropsStore.Sport.NFL) != null
            else -> feed.nbaError != null && feed.nbaRows.isEmpty()
        }
    }
    if (failed.isEmpty()) return null
    return "${failed.joinToString(" and ") { it.label }} player props couldn't load. Check your connection and try again."
}

/**
 * A prop opens its player page. Anything else opens the matchup page. Rows are only built for loaded games,
 * so a miss means the slate changed under this tap; the rebuild takes the row away.
 */
private fun openPick(graph: AppGraph, nav: AppNavigator, pick: HomePick) {
    // The user has chosen, so a link still waiting for its slate must not open later.
    graph.homeFeed.clearPropLink()
    PlayerPropRoute.of(pick)?.let { return nav.openPlayerProp(it) }
    val games = graph.games.games
    fun matches(key: String) = key.equals(pick.gameId, ignoreCase = true)
    graph.homeFeed.openedPick = pick
    when (pick.sport) {
        GamesStore.Sport.nfl -> games.nfl.firstOrNull { matches(GameConsensusKey.of(it)) }?.let { graph.nflGameSheet.openGameSheet(it); return nav.openGameDetail("nfl", it.id) }
        GamesStore.Sport.cfb -> games.cfb.firstOrNull { matches(GameConsensusKey.of(it)) }?.let { graph.cfbGameSheet.openGameSheet(it); return nav.openGameDetail("cfb", it.gameId) }
        GamesStore.Sport.nba -> games.nba.firstOrNull { matches(it.gameId.toString()) }?.let { graph.nbaGameSheet.openGameSheet(it); return nav.openGameDetail("nba", it.id) }
        GamesStore.Sport.ncaab -> games.ncaab.firstOrNull { matches(it.gameId.toString()) }?.let { graph.ncaabGameSheet.openGameSheet(it); return nav.openGameDetail("ncaab", it.id) }
        GamesStore.Sport.mlb -> games.mlb.firstOrNull { matches(it.gamePk.toString()) }?.let { graph.mlbGameSheet.openGameSheet(it); return nav.openGameDetail("mlb", it.id) }
    }
    graph.homeFeed.openedPick = null
    graph.homeFeed.rebuild(feedInput(graph))
}

private fun isLoadingPicks(graph: AppGraph, canSeeProps: Boolean): Boolean {
    val feed = graph.homeFeed
    if (!feed.hasBuilt || graph.proAccess.isLoading) return true
    val props = canSeeProps && (
        (graph.props.isLoadingMLB && !graph.props.hasLoadedMLB) || (graph.props.isLoadingNFL && !graph.props.hasLoadedNFL) ||
            (feed.isLoadingNba && feed.nbaRows.isEmpty())
        )
    val games = GamesStore.Sport.entries.any { (graph.games.isLoading(it) || graph.games.loadState[it] is LoadState.Idle) && graph.games.games.count(it) == 0 }
    return when (feed.filter.kind) {
        // A prop needs its game too: until both slates are in, it cannot be listed.
        HomePick.Kind.PROP -> props || games
        HomePick.Kind.GAME -> games
        null -> games || props
    }
}

@Composable
private fun PicksIntro(graph: AppGraph) {
    val feed = graph.homeFeed
    val count = feed.visible.size
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(
            if (count == 0 && feed.filter.kind == HomePick.Kind.PROP) "Player props" else if (feed.filter.isNarrowed && count > 0) "$count ${if (count == 1) "pick" else "picks"}" else "For you",
            color = AppColors.appTextPrimary, fontSize = 19.sp, fontWeight = FontWeight.Bold,
            modifier = Modifier.weight(1f).padding(vertical = 8.dp).semantics { heading() },
        )
        agentStatus(graph).takeIf { graph.proAccess.isPro }?.let { status ->
            Row(
                Modifier.heightIn(min = 40.dp).testTag("home.agentStatus")
                    .clickable(onClickLabel = "Open your agents", role = Role.Button) { graph.mainTab.select(MainTabStore.Tab.Agents) },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                val icon = if (graph.agentActivity.isActive) AppIcon.WAVEFORM else AppIcon.CHECKMARK
                Icon(icon.imageVector, contentDescription = null, tint = AppColors.appPrimary, modifier = Modifier.size(14.dp))
                Text(status, color = AppColors.appPrimary, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                Icon(AppIcon.CHEVRON_RIGHT.imageVector, contentDescription = null, tint = AppColors.appPrimary, modifier = Modifier.size(14.dp))
            }
        }
    }
}

/** Real progress only: jobs running now, or agents that generated today. */
private fun agentStatus(graph: AppGraph): String? {
    val agents = graph.agents.agents.map { it.agent }
    if (agents.isEmpty()) return null
    val working = agents.filter { it.id.lowercase() in graph.agentActivity.activeIds }
    if (working.isNotEmpty()) return working.singleOrNull()?.let { "Checking · ${it.name}" } ?: "${working.size} agents checking"
    val today = HomeFeedFormat.dateKey(Instant.now())
    val active = agents.filter { it.isActive }
    val checked = active.count { HomeFeedFormat.checked(it, today) }
    return when {
        checked == 0 -> null
        checked < active.size -> "$checked of ${active.size} checked"
        checked == 1 -> "Agent checked"
        else -> "All $checked checked"
    }
}

@Composable
private fun EmptyPicks(graph: AppGraph, onRetry: () -> Unit) {
    val feed = graph.homeFeed
    val wantsProps = feed.filter.kind == HomePick.Kind.PROP
    val propsProblem = if (wantsProps) propsError(graph) ?: unmatchedNote(feed) else null
    val (message, action, onClick) = when {
        propsProblem != null -> Triple(propsProblem, "Try again", onRetry)
        feed.filter.isNarrowed -> Triple(
            when {
                feed.filter.minimumAgents > 0 && graph.agentActivity.isActive -> "Your agents are still checking games."
                wantsProps && !feed.hasProps -> "No player props are posted right now."
                else -> "No picks match these filters."
            },
            "Clear filters", feed::clearFilters,
        )
        GamesStore.Sport.entries.all { graph.games.errorMessage(it) != null } ->
            Triple("Picks couldn't load. Check your connection and try again.", "Try again", onRetry)
        !graph.proAccess.hasSubscription -> Triple("Nothing on the board stands out from the market right now.", "Check again", onRetry)
        else -> Triple("Nothing on the board stands out from the market right now.", "Browse matchups") { feed.mode = HomeFeedStore.Mode.MATCHUPS }
    }
    Column(Modifier.fillMaxWidth()) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(message, color = AppColors.appTextSecondary, fontSize = 14.sp)
            Box(
                Modifier.fillMaxWidth().height(48.dp).testTag("home.empty.action").clip(CircleShape).background(AppColors.appTextPrimary)
                    .clickable(role = Role.Button) { onClick() },
                contentAlignment = Alignment.Center,
            ) { Text(action, color = AppColors.appSurface, fontSize = 15.sp, fontWeight = FontWeight.SemiBold) }
        }
    }
}

// MARK: - Matchups

/**
 * A game stays listed when it fits the search text, and when any other pill is
 * on, only when it has a pick that fits every pill.
 */
private fun HomeFeedStore.lists(sport: GamesStore.Sport, id: String, names: List<String?>): Boolean {
    val hasPick = HomeFeedStore.gameKey(sport, id) in visibleGameKeys
    if (filter.needsMatchingPick) return hasPick
    val query = filter.normalizedQuery
    return query.isEmpty() || hasPick || names.any { query in HomeFeedFormat.fold(it.orEmpty()) }
}

private fun hasListedGame(graph: AppGraph, sport: GamesStore.Sport): Boolean {
    val feed = graph.homeFeed
    val games = graph.games.games
    return when (sport) {
        GamesStore.Sport.nfl -> games.nfl.any { feed.lists(sport, GameConsensusKey.of(it), listOf(it.awayTeam, it.homeTeam, it.awayAb, it.homeAb)) }
        GamesStore.Sport.cfb -> games.cfb.any { feed.lists(sport, GameConsensusKey.of(it), listOf(it.awayTeam, it.homeTeam)) }
        GamesStore.Sport.nba -> games.nba.any { feed.lists(sport, GameConsensusKey.of(it), listOf(it.awayTeam, it.homeTeam, it.awayAbbr, it.homeAbbr)) }
        GamesStore.Sport.ncaab -> games.ncaab.any { feed.lists(sport, GameConsensusKey.of(it), listOf(it.awayTeam, it.homeTeam, it.awayTeamAbbrev, it.homeTeamAbbrev)) }
        GamesStore.Sport.mlb -> games.mlb.any { feed.lists(sport, GameConsensusKey.of(it), listOf(it.awayTeamName, it.homeTeamName, it.awayAbbr, it.homeAbbr)) }
    }
}

private fun LazyListScope.matchups(graph: AppGraph, nav: AppNavigator, sports: List<GamesStore.Sport>, canSeeProps: Boolean, onRetry: () -> Unit) {
    val store = graph.games
    if (graph.homeFeed.filter.kind == HomePick.Kind.PROP && !canSeeProps && !graph.proAccess.isLoading) return propsGate()
    val chosen = graph.homeFeed.filter.sport
    val isEmpty = sports.none { store.games.count(it) > 0 }
    // With no league chosen and nothing loaded, every league decides the state.
    val candidates = chosen?.let(::listOf) ?: GamesStore.Sport.displayOrder()
    val listed = sports.filter { hasListedGame(graph, it) }
    when {
        isEmpty && candidates.any { store.isLoading(it) || store.loadState[it] is LoadState.Idle } -> item(key = "matchups-loading") {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { repeat(5) { GameCardShimmer() } }
        }
        isEmpty && candidates.any { store.errorMessage(it) != null } -> item(key = "matchups-error") {
            ErrorState(candidates.firstNotNullOf { store.errorMessage(it) }, onRetry)
        }
        isEmpty -> item(key = "matchups-empty") { (chosen ?: store.selectedSport).let { EmptyTile(it, sportSymbol(it)) } }
        listed.isEmpty() -> item(key = "matchups-none") {
            QuickFilterEmptyState(
                title = "No matching matchups", message = "No games fit your search and filters.", onClear = graph.homeFeed::clearFilters,
            )
        }
        else -> listed.forEach { sport ->
            if (listed.size > 1) item(key = "${sport.name}-league") { LeagueHeader(sport) }
            sportDateSections(store, sport, nav, graph)
        }
    }
}

@Composable
private fun LeagueHeader(sport: GamesStore.Sport) {
    Text(
        sport.label, color = AppColors.appTextPrimary, fontSize = 19.sp, fontWeight = FontWeight.Bold,
        modifier = Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 10.dp).semantics { heading() },
    )
}

/**
 * Distinct ET dates present in the current sport's slate. Uses the same
 * [GameDateGrouping.dateKey] normalization as the feed's date sections so the
 * dates handed to the consensus RPC line up with what the user actually sees.
 */
private fun slateDates(store: GamesStore, sport: GamesStore.Sport): List<String> = when (sport) {
    GamesStore.Sport.nfl -> store.games.nfl.map { GameDateGrouping.dateKey(it.gameDate) }
    GamesStore.Sport.cfb -> store.games.cfb.map { GameDateGrouping.dateKey(it.gameDate) }
    GamesStore.Sport.nba -> store.games.nba.map { GameDateGrouping.dateKey(it.gameDate) }
    GamesStore.Sport.ncaab -> store.games.ncaab.map { GameDateGrouping.dateKey(it.gameDate) }
    GamesStore.Sport.mlb -> store.games.mlb.map { GameDateGrouping.dateKey(it.officialDate) }
}.filter { it.isNotBlank() }.distinct().sorted()

/** Android has no SF Symbol for a generic ball, so each sport carries its own. */
private fun sportSymbol(sport: GamesStore.Sport): String = when (sport) {
    GamesStore.Sport.mlb -> "baseball"
    GamesStore.Sport.nba, GamesStore.Sport.ncaab -> "basketball"
    GamesStore.Sport.nfl -> "football"
    GamesStore.Sport.cfb -> "graduationcap"
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ToolBanners(tools: List<SportTool>, onTap: (SportTool) -> Unit) {
    val pagerState = rememberPagerState(pageCount = { tools.size })
    val sport = tools.firstOrNull()?.sport
    LaunchedEffect(sport) {
        if (tools.isNotEmpty() && pagerState.currentPage != 0) pagerState.scrollToPage(0)
    }
    Column(
        Modifier.padding(top = 4.dp, bottom = 6.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        HorizontalPager(state = pagerState, modifier = Modifier.fillMaxWidth().height(64.dp)) { page ->
            ToolBannerCard(tools[page], onTap = { onTap(tools[page]) }, modifier = Modifier.padding(horizontal = 12.dp))
        }
        if (tools.size > 1) {
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
            ) {
                tools.indices.forEach { i ->
                    Box(
                        Modifier.size(6.dp).clip(CircleShape)
                            .background(if (i == pagerState.currentPage) AppColors.appPrimary else AppColors.appBorder),
                    )
                }
            }
        }
    }
}

@Composable
private fun ErrorState(message: String, onRetry: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(top = 40.dp, start = 24.dp, end = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(
            (AppIcon.fromSystemName("exclamationmark.triangle") ?: AppIcon.SPORTSCOURT_FILL).imageVector,
            contentDescription = null,
            tint = AppColors.appTextMuted,
            modifier = Modifier.size(44.dp),
        )
        Text("Failed to load games", color = AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        Text(message, color = AppColors.appTextSecondary, fontSize = 13.sp, textAlign = TextAlign.Center)
        Text(
            "Retry",
            color = Color.White,
            fontSize = 15.sp,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier
                .clip(RoundedCornerShape(50))
                .background(AppColors.appPrimary)
                .clickable { onRetry() }
                .padding(horizontal = 16.dp, vertical = 8.dp),
        )
    }
}

/** Section header above a per-date group. Scrolls inline (not pinned). */
@Composable
private fun DateSectionHeader(label: String) {
    Text(
        label.uppercase(),
        color = AppColors.appTextSecondary,
        fontSize = 11.sp,
        fontWeight = FontWeight.Bold,
        letterSpacing = 0.8.sp,
        modifier = Modifier.fillMaxWidth().padding(start = 20.dp, end = 16.dp, top = 6.dp, bottom = 6.dp),
    )
}

@Composable
private fun EmptyTile(sport: GamesStore.Sport, systemImage: String) {
    val copy = SportSeason.emptyCopy(sport)
    Column(
        Modifier.fillMaxWidth().height(220.dp).padding(horizontal = 32.dp, vertical = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(
            (AppIcon.fromSystemName(systemImage) ?: AppIcon.SPORTSCOURT_FILL).imageVector,
            contentDescription = null,
            tint = AppColors.appTextMuted,
            modifier = Modifier.size(44.dp),
        )
        Text(copy.title, color = AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 12.dp))
        Text(copy.message, color = AppColors.appTextSecondary, fontSize = 13.sp, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 6.dp))
    }
}

/**
 * Per-sport date sections. Kept as a LazyListScope extension so each card is its
 * own lazy item (staggered appearance + recycling). Card tap opens the sheet
 * store + pushes the detail carousel.
 *
 * Consensus is a LEFT JOIN onto the slate — most games have no row, and that is
 * normal rather than an error (picks exist before predictions populate). The
 * lookup happens inside each item's composable body so a late-arriving RPC
 * recomposes only the affected cards.
 */
private fun androidx.compose.foundation.lazy.LazyListScope.sportDateSections(
    store: GamesStore,
    sport: GamesStore.Sport,
    nav: com.wagerproof.app.nav.AppNavigator,
    graph: com.wagerproof.app.AppGraph,
) {
    when (sport) {
        GamesStore.Sport.nfl -> {
            val games = store.sortedNFL().filter { graph.homeFeed.lists(sport, GameConsensusKey.of(it), listOf(it.awayTeam, it.homeTeam, it.awayAb, it.homeAb)) }
            if (games.isNotEmpty()) {
                val sections = GameDateGrouping.group(games, { GameDateGrouping.dateKey(it.gameDate) }, { GameCardFormatting.formatCompactDate(it.gameDate) })
                sections.forEach { section ->
                    item(key = "${sport.name}-hdr-${section.key}") { DateSectionHeader(section.label) }
                    itemsIndexedKeyed(section.items, sport, section.key, { "${sport.name}-${it.id}" }) { index, game ->
                        NFLGameCard(game = game, deferPicks = store.restoredAt[sport] != null && store.isLoading(sport), onPress = {
                            graph.homeFeed.openedPick = null
                            graph.nflGameSheet.openGameSheet(game)
                            nav.openGameDetail("nfl", game.id)
                        }, modifier = Modifier.padding(horizontal = 12.dp).padding(bottom = 8.dp).staggeredAppear(index),
                            consensus = graph.agentConsensus.consensus(sport, GameConsensusKey.of(game)))
                    }
                }
            }
        }
        GamesStore.Sport.cfb -> {
            val games = store.sortedCFB().filter { graph.homeFeed.lists(sport, GameConsensusKey.of(it), listOf(it.awayTeam, it.homeTeam)) }
            if (games.isNotEmpty()) {
                val sections = GameDateGrouping.group(games, { GameDateGrouping.dateKey(it.gameDate) }, { GameCardFormatting.formatCompactDate(it.gameDate) })
                sections.forEach { section ->
                    item(key = "${sport.name}-hdr-${section.key}") { DateSectionHeader(section.label) }
                    itemsIndexedKeyed(section.items, sport, section.key, { "${sport.name}-${it.id}" }) { index, game ->
                        CFBGameCard(game = game, deferPicks = store.restoredAt[sport] != null && store.isLoading(sport), onPress = {
                            graph.homeFeed.openedPick = null
                            graph.cfbGameSheet.openGameSheet(game)
                            nav.openGameDetail("cfb", game.id)
                        }, modifier = Modifier.padding(horizontal = 12.dp).padding(bottom = 8.dp).staggeredAppear(index),
                            consensus = graph.agentConsensus.consensus(sport, GameConsensusKey.of(game)))
                    }
                }
            }
        }
        GamesStore.Sport.ncaab -> {
            val games = store.sortedNCAAB().filter { graph.homeFeed.lists(sport, GameConsensusKey.of(it), listOf(it.awayTeam, it.homeTeam, it.awayTeamAbbrev, it.homeTeamAbbrev)) }
            if (games.isNotEmpty()) {
                val sections = GameDateGrouping.group(games, { GameDateGrouping.dateKey(it.gameDate) }, { GameCardFormatting.formatCompactDate(it.gameDate) })
                sections.forEach { section ->
                    item(key = "${sport.name}-hdr-${section.key}") { DateSectionHeader(section.label) }
                    itemsIndexedKeyed(section.items, sport, section.key, { "${sport.name}-${it.id}" }) { index, game ->
                        NCAABGameCard(game = game, onPress = {
                            graph.homeFeed.openedPick = null
                            graph.ncaabGameSheet.openGameSheet(game)
                            nav.openGameDetail("ncaab", game.id)
                        }, modifier = Modifier.padding(horizontal = 12.dp).padding(bottom = 8.dp).staggeredAppear(index),
                            consensus = graph.agentConsensus.consensus(sport, GameConsensusKey.of(game)),
                            signalCount = store.ncaabSignalCount(game.gameId))
                    }
                }
            }
        }
        GamesStore.Sport.mlb -> {
            val games = store.sortedMLB().filter { graph.homeFeed.lists(sport, GameConsensusKey.of(it), listOf(it.awayTeamName, it.homeTeamName, it.awayAbbr, it.homeAbbr)) }
            if (games.isNotEmpty()) {
                val sections = GameDateGrouping.group(games, { GameDateGrouping.dateKey(it.officialDate) }, { GameCardFormatting.formatCompactDate(it.officialDate) })
                sections.forEach { section ->
                    item(key = "${sport.name}-hdr-${section.key}") { DateSectionHeader(section.label) }
                    itemsIndexedKeyed(section.items, sport, section.key, { "${sport.name}-${it.id}" }) { index, game ->
                        MLBGameCard(game = game, onPress = {
                            graph.homeFeed.openedPick = null
                            graph.mlbGameSheet.openGameSheet(game)
                            nav.openGameDetail("mlb", game.id)
                        }, modifier = Modifier.padding(horizontal = 12.dp).padding(bottom = 8.dp).staggeredAppear(index),
                            consensus = graph.agentConsensus.consensus(sport, GameConsensusKey.of(game)))
                    }
                }
            }
        }
        GamesStore.Sport.nba -> {
            val games = store.sortedNBA().filter { graph.homeFeed.lists(sport, GameConsensusKey.of(it), listOf(it.awayTeam, it.homeTeam, it.awayAbbr, it.homeAbbr)) }
            if (games.isNotEmpty()) {
                val sections = GameDateGrouping.group(games, { GameDateGrouping.dateKey(it.gameDate) }, { GameCardFormatting.formatCompactDate(it.gameDate) })
                sections.forEach { section ->
                    item(key = "${sport.name}-hdr-${section.key}") { DateSectionHeader(section.label) }
                    itemsIndexedKeyed(section.items, sport, section.key, { "${sport.name}-${it.id}" }) { index, game ->
                        NBAGameCard(game = game, onPress = {
                            graph.homeFeed.openedPick = null
                            graph.nbaGameSheet.openGameSheet(game)
                            nav.openGameDetail("nba", game.id)
                        }, modifier = Modifier.padding(horizontal = 12.dp).padding(bottom = 8.dp).staggeredAppear(index),
                            consensus = graph.agentConsensus.consensus(sport, GameConsensusKey.of(game)),
                            signalCount = store.nbaSignals(game.gameId, game.gameDate, game.homeAbbr, game.awayAbbr).size)
                    }
                }
            }
        }
    }
}

/** items() with a stable string key + zero-based index passed to the content. */
private inline fun <T> androidx.compose.foundation.lazy.LazyListScope.itemsIndexedKeyed(
    list: List<T>,
    sport: GamesStore.Sport,
    date: String,
    crossinline key: (T) -> String,
    crossinline content: @Composable (index: Int, item: T) -> Unit,
) {
    list.forEachIndexed { index, item ->
        item(key = key(item)) {
            val graph = appGraph()
            val state = if (!graph.proAccess.isPro) null
                else graph.agentConsensus.loadState(sport, date)
            CompositionLocalProvider(LocalConsensusState provides state) { content(index, item) }
        }
    }
}
