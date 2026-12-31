package com.wagerproof.app.nav

import com.wagerproof.core.services.AnalyticsService

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SharedTransitionLayout
import androidx.compose.animation.ExperimentalSharedTransitionApi
import com.wagerproof.app.features.agents.AgentHeroTransition
import com.wagerproof.app.features.agents.LocalAgentHero
import androidx.compose.animation.ExperimentalAnimationApi
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.wagerproof.app.AppGraph
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentCopyBuildPresentation
import com.wagerproof.app.features.agents.AgentCreateScreen
import com.wagerproof.app.features.agents.AgentDetailScreen
import com.wagerproof.app.features.agents.AgentSettingsScreen
import com.wagerproof.app.features.agents.AgentsScreen
import com.wagerproof.app.features.chat.WagerBotChatScreen
import com.wagerproof.app.features.featurerequests.FeatureRequestsScreen
import com.wagerproof.app.features.games.GameDetailScreen
import com.wagerproof.app.features.games.GamesScreen
import com.wagerproof.app.features.home.AgentThinkingBubble
import com.wagerproof.app.features.learn.LearnWagerProofSheet
import com.wagerproof.app.features.navigation.OfflineBanner
import com.wagerproof.app.features.outliers.OutliersScreen
import com.wagerproof.app.features.roast.RoastScreen
import com.wagerproof.app.features.scoreboard.ScoreboardScreen
import com.wagerproof.app.features.search.SearchScreen
import com.wagerproof.app.features.settings.SettingsScreen
import com.wagerproof.app.features.sidemenu.SideMenuSheet
import com.wagerproof.core.design.components.AppModalBottomSheet
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.AppLayout
import com.wagerproof.core.design.tokens.AppTypography
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.MainTabStore
import com.wagerproof.core.stores.homefeed.PlayerPropRoute
import com.wagerproof.app.features.home.RoutedPlayerProp
import com.wagerproof.core.stores.RootRouter
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.yield

/**
 * Signed-in tab shell — the Android port of iOS `MainTabView` (doc 08 §3.1).
 *
 * Structure:
 * - bottom [NavigationBar]: Home / Agents / Outliers / Search (iOS bar order +
 *   icons, brand-green tint). Scoreboard + Settings are NOT bar tabs, and player
 *   props have no page of their own: every route to them selects Home's Props filter.
 * - the active tab's per-tab back stack ([TabBackStacks]) rendered through an
 *   [AnimatedContent] with push/pop slide animations.
 * - [BackHandler] pops the active tab's stack; at a tab root it falls back to the
 *   Games tab, then lets the system exit.
 * - shell-level modal hosts driven by `MainTabStore` booleans: Settings + Chat as
 *   full-screen overlays (iOS pushes them per-tab; a single overlay is the clean
 *   Android equivalent — doc 08 §3.2 note), Side Menu / Feature Requests / Learn
 *   as bottom sheets, Roast as a full-screen cover.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalAnimationApi::class)
@Composable
fun MainScaffold(modifier: Modifier = Modifier) {
    val graph = appGraph()
    val tabStore = graph.mainTab
    val learnStore = graph.learn
    val backStacks = rememberTabBackStacks()
    val navigator = remember(backStacks, tabStore) { AppNavigator(backStacks, tabStore) }

    val selectedTab = tabStore.selected
    // Settings is presented as an overlay, not a bar tab — keep the visible bar
    // selection on a real tab even while the flag routes elsewhere.
    val visibleTab = if (selectedTab in TabBackStacks.BAR_TABS) selectedTab else MainTabStore.Tab.Games
    val activeRoute = backStacks.top(visibleTab)
    androidx.compose.runtime.LaunchedEffect(activeRoute) {
        when (activeRoute) {
            is AppRoute.GameDetail -> AnalyticsService.track("Game Detail Viewed", mapOf(
                "sport" to activeRoute.sport, "game_id" to activeRoute.gameId))
            is AppRoute.PlayerProp -> AnalyticsService.track("Prop Opened", mapOf("from_watchlist" to activeRoute.fromWatchlist))
            AppRoute.WagerBotChat -> AnalyticsService.track("WagerBot Chat Opened")
            AppRoute.AgentCreate -> AnalyticsService.track("Agent Builder Started", mapOf("source" to "agents"))
            else -> Unit
        }
    }
    val section = if (visibleTab == MainTabStore.Tab.Games) "feed" else visibleTab.raw
    androidx.compose.runtime.LaunchedEffect(section) {
        AnalyticsService.track("Section Viewed", mapOf("section" to section))
    }
    androidx.compose.runtime.SideEffect { AnalyticsService.reached(section) }
    var searchHasInternalDestination by remember { mutableStateOf(false) }
    val hasInternalDestination = when (visibleTab) {
        MainTabStore.Tab.Search -> searchHasInternalDestination
        else -> false
    }
    val isFullScreenRoute = hasInternalDestination ||
        // Copy-build isn't a route — the Agents hub keeps it as an in-tab
        // overlay so the copied draft never has to survive serialization — but
        // it IS full-screen, and iOS hides the tab bar under it.
        AgentCopyBuildPresentation.isPresented ||
        activeRoute is AppRoute.GameDetail ||
        activeRoute is AppRoute.PlayerProp ||
        activeRoute is AppRoute.AgentDetail ||
        activeRoute is AppRoute.AgentEdit ||
        activeRoute == AppRoute.AgentCreate ||
        activeRoute == AppRoute.Settings ||
        activeRoute == AppRoute.WagerBotChat

    // Match MainTabView's shell work: hydrate the game slate ONCE, before any
    // tab needs to resolve a cross-surface result. Unforced — GamesStore's
    // 5-minute TTL plus its per-sport in-flight coalescing then make every
    // other caller (Games tab, Search) a no-op instead of a second full run of
    // all five multi-query pipelines.
    LaunchedEffect(Unit) {
        syncSlatePreview(graph)
        if (!graph.homeFeed.isFixture) graph.games.loadAtLaunch()
    }

    // force=true belongs to an ACTUAL admin transition — the Secret Settings
    // toggle, or the has_role RPC resolving — because slate flips which
    // tables the slate reads. drop(1) skips the value that is already live at
    // subscribe time so first composition doesn't redo the hydrate above.
    LaunchedEffect(Unit) {
        snapshotFlow { graph.adminMode.adminModeEnabled to graph.adminMode.isAdmin }
            .drop(1)
            .collect { (_, isAdmin) ->
                syncSlatePreview(graph)
                graph.games.refreshAll(force = true)
                if (isAdmin) graph.props.refreshNFL(force = true)
            }
    }

    // Agents data is cheap next to the pixel-office UI, so prefetch it at the
    // shell (iOS MainTabView:258-265). The first Agents tap then only mounts
    // presentation work, and Search reuses the same owned-agent results.
    val currentUserId = (graph.auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase()
    LaunchedEffect(currentUserId) {
        graph.agents.bind(currentUserId)
        if (currentUserId == null || !graph.agents.loadState.needsInitialLoad) return@LaunchedEffect
        // Let the first Games frame commit before starting the request.
        yield()
        graph.agents.refresh()
    }

    // A props link replaces whatever is open over Home.
    LaunchedEffect(tabStore.pendingPropsLink) {
        val link = tabStore.pendingPropsLink ?: return@LaunchedEffect
        backStacks.popToRoot(MainTabStore.Tab.Games)
        graph.homeFeed.open(link)
        tabStore.pendingPropsLink = null
    }

    // A widget or chat link that named one prop opens it once the slate has it. If the
    // user has already gone elsewhere, the filtered list is waiting on Home instead.
    val linkedProp = graph.homeFeed.linkedProp
    LaunchedEffect(linkedProp) {
        if (linkedProp == null) return@LaunchedEffect
        if (tabStore.selected == MainTabStore.Tab.Games && !backStacks.canPop(MainTabStore.Tab.Games)) {
            PlayerPropRoute.of(linkedProp)?.let { navigator.openPlayerProp(it) }
        }
        graph.homeFeed.clearPropLink()
    }

    AgentHomeEffects(graph, currentUserId)

    // Search → Agents handoff: push the pending agent route, then clear it.
    LaunchedEffect(tabStore.pendingAgentRoute) {
        tabStore.pendingAgentRoute?.let { route ->
            tabStore.selected = MainTabStore.Tab.Agents
            backStacks.push(
                MainTabStore.Tab.Agents,
                AppRoute.AgentDetail(route.agentId, route.isPublic),
            )
            tabStore.pendingAgentRoute = null
        }
    }

    // Legacy store signals are still emitted by shared toolbars and sheets.
    // Convert them immediately into typed pushes on the originating tab.
    LaunchedEffect(tabStore.isSettingsPresented) {
        if (tabStore.isSettingsPresented) {
            backStacks.push(visibleTab, AppRoute.Settings)
            tabStore.isSettingsPresented = false
        }
    }
    LaunchedEffect(tabStore.isChatPresented) {
        if (tabStore.isChatPresented) {
            backStacks.push(visibleTab, AppRoute.WagerBotChat)
            tabStore.isChatPresented = false
        }
    }

    // Every surface opens a game through the same sheet-store contract. Games
    // cards also push directly; TabBackStacks de-duplicates that identical top.
    // Search/Outliers only set selectedGame + switch tabs, so these observers
    // supply the missing cross-tab push.
    LaunchedEffect(graph.nflGameSheet.selectedGame?.id) {
        graph.nflGameSheet.selectedGame?.let {
            tabStore.selected = MainTabStore.Tab.Games
            backStacks.push(MainTabStore.Tab.Games, AppRoute.GameDetail("nfl", it.id))
        }
    }
    LaunchedEffect(graph.cfbGameSheet.selectedGame?.gameId) {
        graph.cfbGameSheet.selectedGame?.let {
            tabStore.selected = MainTabStore.Tab.Games
            backStacks.push(MainTabStore.Tab.Games, AppRoute.GameDetail("cfb", it.gameId))
        }
    }
    LaunchedEffect(graph.nbaGameSheet.selectedGame?.id) {
        graph.nbaGameSheet.selectedGame?.let {
            tabStore.selected = MainTabStore.Tab.Games
            backStacks.push(MainTabStore.Tab.Games, AppRoute.GameDetail("nba", it.id))
        }
    }
    LaunchedEffect(graph.ncaabGameSheet.selectedGame?.id) {
        graph.ncaabGameSheet.selectedGame?.let {
            tabStore.selected = MainTabStore.Tab.Games
            backStacks.push(MainTabStore.Tab.Games, AppRoute.GameDetail("ncaab", it.id))
        }
    }
    LaunchedEffect(graph.mlbGameSheet.selectedGame?.id) {
        graph.mlbGameSheet.selectedGame?.let {
            tabStore.selected = MainTabStore.Tab.Games
            backStacks.push(MainTabStore.Tab.Games, AppRoute.GameDetail("mlb", it.id))
        }
    }

    // Re-tapping the active tab (scrollToTopTrigger bump) pops that tab to root.
    LaunchedEffect(tabStore.scrollToTopTrigger) {
        backStacks.popToRoot(visibleTab)
    }

    val openProp = remember(navigator) { { prop: PlayerPropRoute -> navigator.openPlayerProp(prop) } }
    CompositionLocalProvider(LocalAppNavigator provides navigator, LocalPropOpener provides openProp) {
        // No app-wide LiquidGlassScene: hazeEffect pills can't sample a source
        // they're nested inside (the whole Scaffold was the source, so every
        // pill under it rendered with NO fill at all). Screens that want real
        // blur declare their own scene with the source on a background layer;
        // everything else gets liquidGlassBackground's opaque-enough fallback.
        run {
            Scaffold(
                modifier = modifier.fillMaxSize(),
                containerColor = AppColors.appSurface,
                // Every screen owns its top/cutout inset. Scaffold only contributes
                // the measured bottom-bar height through its content padding.
                contentWindowInsets = WindowInsets(0, 0, 0, 0),
                bottomBar = {
                    if (!isFullScreenRoute) WagerBottomBar(tabStore, isThinking = graph.agentActivity.isActive)
                },
            ) { insets ->
                // consumeWindowInsets is what makes a nested imePadding() land on
                // the keyboard instead of a bar-height above it. Without it the
                // Search screen's imePadding() re-applies the FULL ime inset to a
                // node already lifted by the bottom bar, so results collapse into a
                // strip with ~98dp of dead space between them and the keyboard.
                Box(Modifier.fillMaxSize().padding(insets).consumeWindowInsets(insets)) {
                    TabNavHost(
                        tab = visibleTab,
                        backStacks = backStacks,
                        isFullScreen = isFullScreenRoute,
                        onSearchFullScreenChanged = { searchHasInternalDestination = it },
                        modifier = Modifier.fillMaxSize(),
                    )
                    if (!isFullScreenRoute) {
                        OfflineBanner(
                            Modifier
                                .align(Alignment.TopCenter)
                                .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal)),
                        )
                    }
                }
            }
        }
    }

    // System back: pop the active tab, else drop to Games, else exit (enabled=false).
    val atTabRoot = !backStacks.canPop(visibleTab)
    BackHandler(enabled = !atTabRoot || visibleTab != MainTabStore.Tab.Games) {
        if (backStacks.canPop(visibleTab)) {
            backStacks.pop(visibleTab)
        } else {
            tabStore.select(MainTabStore.Tab.Games)
        }
    }

    // --- Shell-level modal hosts (single source of truth) --------------------

    com.wagerproof.app.features.watchlist.WatchlistHost(
        // A modal sheet draws over every page, so it steps aside for the prop it opened.
        hidden = (activeRoute as? AppRoute.PlayerProp)?.fromWatchlist == true,
        onOpenProp = { navigator.openPlayerProp(it, fromWatchlist = true) },
    )

    if (tabStore.isRoastPresented) {
        FullScreenOverlay(onDismiss = { tabStore.isRoastPresented = false }) {
            RoastScreen()
        }
    }

    if (tabStore.isSideMenuPresented) {
        ShellBottomSheet(onDismiss = { tabStore.isSideMenuPresented = false }) { SideMenuSheet() }
    }
    if (tabStore.isFeatureRequestsPresented) {
        ShellBottomSheet(onDismiss = { tabStore.isFeatureRequestsPresented = false }) {
            FeatureRequestsScreen()
        }
    }
    if (learnStore.activeTopic != null) {
        ShellBottomSheet(onDismiss = { learnStore.closeSheet() }) { LearnWagerProofSheet() }
    }
    if (tabStore.isStoriesPresented) {
        ShellBottomSheet(onDismiss = { tabStore.isStoriesPresented = false }) {
            com.wagerproof.app.features.stories.StoryListScreen(onOpen = { id ->
                tabStore.isStoriesPresented = false
                com.wagerproof.app.features.stories.StoryPresenter.show(id)
            })
        }
    }
    // Last, so a story covers every tab and sheet beneath it.
    com.wagerproof.app.features.stories.StoryPresenter.current?.let { story ->
        FullScreenOverlay(onDismiss = { com.wagerproof.app.features.stories.StoryPresenter.close() }) {
            com.wagerproof.app.features.stories.StoryFlowScreen(story, graph, currentUserId)
        }
    }
}

/**
 * Reports app opens and keeps the user's own agent picks current.
 *
 * Fixtures, entitlement previews, signed-out sessions, plans without agent picks
 * and accounts with no active agent never reach the server.
 */
@Composable
private fun AgentHomeEffects(graph: AppGraph, currentUserId: String?) {
    val access = graph.proAccess
    val agents = graph.agents.agents
    LaunchedEffect(currentUserId, access.isPro, access.isAdmin) {
        if (currentUserId != null && !graph.homeFeed.isFixture && (access.isPro || access.isAdmin)) {
            graph.agentsLeaderboard.refreshCrowns()
        }
    }
    val checkingUserId = currentUserId?.takeIf {
        graph.rootRouter.phase == RootRouter.Phase.Ready && !graph.homeFeed.isFixture &&
            !access.isLoading && !access.isPreviewing && (access.isPro || access.isAdmin) &&
            graph.agents.userId == it && agents.any { row -> row.agent.isActive }
    }
    val owner = LocalLifecycleOwner.current
    // Leaving the foreground cancels the polling; coming back only reads status.
    LaunchedEffect(owner, checkingUserId) {
        owner.repeatOnLifecycle(Lifecycle.State.RESUMED) { graph.agentActivity.appOpened(checkingUserId) }
    }
    val agentIds = remember(agents) { agents.map { it.id }.sorted() }
    val finishedRuns = graph.agentActivity.finishedRuns
    // A scheduled run can finish entirely while the app is backgrounded,
    // leaving no active job to observe on resume.
    val rosterReady = currentUserId == null || (graph.agents.userId == currentUserId &&
        (agentIds.isNotEmpty() || graph.agents.loadState is LoadState.Loaded))
    LaunchedEffect(owner, currentUserId, agentIds, finishedRuns, rosterReady, access.isPro) {
        if (graph.homeFeed.isFixture) return@LaunchedEffect
        // Agent picks need Pro, the owner's included. An empty list also drops loaded ones.
        if (!access.isPro) return@LaunchedEffect graph.homeFeed.refreshAgentPicks(currentUserId, emptyList())
        // The roster has to be known first: an empty list would read as "no picks".
        if (!rosterReady) return@LaunchedEffect
        owner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            graph.homeFeed.refreshAgentPicks(currentUserId, agentIds)
        }
    }
    LaunchedEffect(Unit) {
        snapshotFlow { graph.agentActivity.finishedRuns }.drop(1).collect { graph.agents.refresh() }
    }
}

/** Keep slate table routing in sync with Secret Settings admin mode. */
private fun syncSlatePreview(graph: AppGraph) {
    val enabled = graph.adminMode.slatePreviewEnabled
    graph.games.slatePreviewEnabled = enabled
    graph.props.slatePreviewEnabled = enabled
}

/** Renders one tab's back stack, animating push (forward slide) vs pop (back slide). */
@Composable
@OptIn(ExperimentalAnimationApi::class, ExperimentalSharedTransitionApi::class)
private fun TabNavHost(
    tab: MainTabStore.Tab,
    backStacks: TabBackStacks,
    isFullScreen: Boolean,
    onSearchFullScreenChanged: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
) {
    // iOS's TabView retains every tab it has mounted. Compose composes only the
    // visible one, so without this holder a tab switch threw away scroll
    // offsets, pager pages and every other rememberSaveable in the destination
    // — the user came back to a feed scrolled to the top. The holder lives
    // above AnimatedContent so it outlives the content it is saving for.
    val stateHolder = rememberSaveableStateHolder()
    // A pushed page keeps its state while another page covers it, and loses it once popped.
    val pushed = TabBackStacks.BAR_TABS.flatMap(backStacks::stackFor).filter { it.tabRootStateKey == null }.mapTo(HashSet()) { it.pushedStateKey }
    val kept = remember { HashSet<String>() }
    LaunchedEffect(pushed) {
        (kept - pushed).forEach(stateHolder::removeState)
        kept.clear()
        kept.addAll(pushed)
    }
    val stack = backStacks.stackFor(tab)
    val depth = stack.size
    val top = stack.last()
    var previousDepth by remember(tab) { mutableIntStateOf(depth) }
    val isPush = remember(tab, top, depth) { depth > previousDepth }
    SideEffect { previousDepth = depth }

    val selection = remember(tab) { com.wagerproof.app.features.agents.AgentHeroSelection() }
    SharedTransitionLayout(modifier = modifier) {
        val layout = this
        AnimatedContent(
            targetState = top,
            transitionSpec = {
                // Capture direction from the depth change. Looking routes up in the
                // already-mutated stack misclassified every pop as a forward push.
                val dir = if (isPush) 1 else -1
                (slideInHorizontally(tween(260)) { w -> dir * w } + fadeIn(tween(260))) togetherWith
                    (slideOutHorizontally(tween(260)) { w -> -dir * w } + fadeOut(tween(260)))
            },
            modifier = Modifier.fillMaxSize(),
            label = "tab-nav-$tab",
        ) { route ->
            val hero = remember(layout, this, selection, route) {
                AgentHeroTransition(layout, this, selection, route is AppRoute.AgentDetail)
            }
            CompositionLocalProvider(LocalAgentHero provides hero) {
                stateHolder.SaveableStateProvider(route.tabRootStateKey ?: route.pushedStateKey) {
                    RouteContent(
                        route = route,
                        isFullScreen = isFullScreen,
                        onSearchFullScreenChanged = onSearchFullScreenChanged,
                    )
                }
            }
        }
    }
}

/**
 * Stable save slot for a tab root, or null for a pushed leaf. Strings only —
 * the holder's map is persisted through the parent SaveableStateRegistry.
 */
private val AppRoute.tabRootStateKey: String?
    get() = when (this) {
        AppRoute.GamesFeed -> "tab-root:games"
        AppRoute.AgentsList -> "tab-root:agents"
        AppRoute.OutliersFeed -> "tab-root:outliers"
        AppRoute.SearchHome -> "tab-root:search"
        AppRoute.Scoreboard -> "tab-root:scoreboard"
        else -> null
    }

/** Data-class text names the page and its ids. */
private val AppRoute.pushedStateKey: String get() = "pushed:$this"

/** AppRoute → screen composable dispatch. Later agents wire real nav callbacks. */
@Composable
private fun RouteContent(
    route: AppRoute,
    isFullScreen: Boolean,
    onSearchFullScreenChanged: (Boolean) -> Unit,
) {
    val navigator = LocalAppNavigator.current
    when (route) {
        AppRoute.GamesFeed -> TabRootContent { GamesScreen() }
        AppRoute.AgentsList -> TabRootContent { AgentsScreen() }
        AppRoute.OutliersFeed -> TabRootContent { OutliersScreen() }
        AppRoute.SearchHome -> TabRootContent(isFullScreen) {
            SearchScreen(onFullScreenChanged = onSearchFullScreenChanged)
        }
        AppRoute.Scoreboard -> TabRootContent { ScoreboardScreen() }
        AppRoute.AgentCreate -> AgentCreateScreen()
        is AppRoute.GameDetail -> GameDetailScreen(route.sport, route.gameId)
        is AppRoute.PlayerProp -> RoutedPlayerProp(route.prop, onBack = navigator::popCurrent)
        is AppRoute.AgentDetail -> Box(Modifier.fillMaxSize()) {
            AgentDetailScreen(route.agentId, route.isPublic)
            com.wagerproof.app.features.agents.LoadingAgentFace(route.agentId)
        }
        is AppRoute.AgentEdit -> AgentSettingsScreen(route.agentId)
        AppRoute.Settings -> SettingsScreen(onDismiss = navigator::popCurrent)
        AppRoute.WagerBotChat -> WagerBotChatScreen(
            onDismiss = navigator::popCurrent,
            onOpenSettings = navigator::openSettings,
        )
    }
}

@Composable
private fun TabRootContent(
    fullScreen: Boolean = false,
    content: @Composable () -> Unit,
) {
    val sides = if (fullScreen) {
        WindowInsetsSides.Top + WindowInsetsSides.Bottom + WindowInsetsSides.Horizontal
    } else {
        WindowInsetsSides.Top + WindowInsetsSides.Horizontal
    }
    Box(
        Modifier
            .fillMaxSize()
            .windowInsetsPadding(WindowInsets.safeDrawing.only(sides)),
    ) {
        content()
    }
}

/** The four bar tabs (order + icons per doc 08 §3.1). */
private data class BarTab(val tab: MainTabStore.Tab, val label: String, val icon: AppIcon)

private val BAR_ITEMS = listOf(
    BarTab(MainTabStore.Tab.Games, "Home", AppIcon.TROPHY_FILL),
    BarTab(MainTabStore.Tab.Agents, "Agents", AppIcon.BRAIN_HEAD_PROFILE),
    BarTab(MainTabStore.Tab.Outliers, "Outliers", AppIcon.BELL_BADGE_FILL),
    BarTab(MainTabStore.Tab.Search, "Search", AppIcon.MAGNIFYINGGLASS),
)

@Composable
private fun WagerBottomBar(tabStore: MainTabStore, isThinking: Boolean) {
    // SwiftUI's TabView uses a compact translucent bar with a tint-only
    // selection. Material3's stock navigation bar is substantially taller and
    // adds an opaque selection pill, so the shared shell renders the iOS
    // geometry directly instead.
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(AppColors.appSurface.copy(alpha = 0.96f))
            .drawBehind {
                drawLine(
                    color = AppColors.appBorder,
                    start = androidx.compose.ui.geometry.Offset.Zero,
                    end = androidx.compose.ui.geometry.Offset(size.width, 0f),
                    strokeWidth = 0.5.dp.toPx(),
                )
            }
            .windowInsetsPadding(WindowInsets.navigationBars)
            .height(AppLayout.bottomBarContentHeight)
            .selectableGroup(),
    ) {
        BAR_ITEMS.forEach { item ->
            val selected = tabStore.selected == item.tab
            val tint = if (selected) AppColors.brandGreenBright else AppColors.appTextSecondary
            Column(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .selectable(
                        selected = selected,
                        onClick = { tabStore.select(item.tab) },
                        role = Role.Tab,
                    ),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                Box {
                    Icon(
                        imageVector = item.icon.imageVector,
                        contentDescription = item.label,
                        tint = tint,
                        modifier = Modifier.size(22.dp),
                    )
                    if (isThinking && item.tab == MainTabStore.Tab.Agents) {
                        // matchParentSize keeps the bubble out of the tab's layout; the
                        // Row does not clip, so it may draw above the bar.
                        Box(Modifier.matchParentSize().wrapContentSize(Alignment.TopStart, unbounded = true)) {
                            AgentThinkingBubble(Modifier.offset(x = 9.dp, y = (-14).dp))
                        }
                    }
                }
                Spacer(Modifier.height(2.dp))
                Text(
                    text = item.label,
                    style = AppTypography.micro,
                    color = tint,
                    maxLines = 1,
                )
            }
        }
    }
}

/** Full-screen overlay for pushed hosts (Settings/Chat/Roast). Back = dismiss. */
@Composable
private fun FullScreenOverlay(
    onDismiss: () -> Unit,
    content: @Composable () -> Unit,
) {
    BackHandler(enabled = true, onBack = onDismiss)
    Box(Modifier.fillMaxSize()) { content() }
}

/** Shared modal wrapper for shell-owned sheets. */
@Composable
private fun ShellBottomSheet(
    onDismiss: () -> Unit,
    content: @Composable () -> Unit,
) {
    AppModalBottomSheet(
        onDismissRequest = onDismiss,
    ) {
        content()
    }
}
