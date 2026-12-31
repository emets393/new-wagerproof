package com.wagerproof.app.features.agents

import com.wagerproof.core.services.AnalyticsService

import android.app.Activity
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.runtime.key
import com.wagerproof.app.features.navigation.WagerProofWordmark
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.outlined.Business
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.edit
import com.wagerproof.app.BuildConfig
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.components.AgencyStatsPill
import com.wagerproof.app.features.agents.components.AgentLeaderboard
import com.wagerproof.app.features.agents.components.RowSwipeAction
import com.wagerproof.app.features.agents.components.TopAgentPicksFeed
import com.wagerproof.app.features.agents.creation.AgentBuilderScreen
import com.wagerproof.app.features.agents.creation.AgentCreationPreflight
import com.wagerproof.app.features.agents.creation.runAgentCreationPreflight
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.app.features.paywall.PaywallDialogHost
import com.wagerproof.app.features.paywall.TierUpgradePrompt
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.core.design.components.liquidGlassBackground
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentParlay
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentWithPerformance
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.services.AgentChatService
import com.wagerproof.core.services.runCatchingCancellable
import com.wagerproof.core.stores.AgentCreationStore
import com.wagerproof.core.stores.AgentEntitlementsStore
import com.wagerproof.core.stores.AgentPicksSeenStore
import com.wagerproof.core.stores.AgentsStore
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.FollowedAgentsStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.MainTabStore
import com.wagerproof.core.stores.StorePrefs
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.RosterSelections
import java.time.Instant
import kotlin.math.roundToInt
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/** Sort orders for the My Agents list and featured shortcuts. */
internal enum class AgentSortOption(val label: String, val icon: String) {
    WinRate("Win %", "percent"),
    Units("Units", "dollarsign.circle"),
    Streak("Streak", "flame"),
    Name("Name", "textformat"),
    Newest("Newest", "clock"),
}

private const val LIST_ONLY_KEY = "agents-list-only"
private const val PINNED_IDS_KEY = "agents-pinned-ids"

/** Left of the row when a full trailing swipe should fire the destructive action. */
private const val FULL_SWIPE_FRACTION = 0.5f

/**
 * True while the hub's copy-build builder is up. `MainScaffold` reads it to hide
 * `WagerBottomBar`, the same way iOS presents that builder in a `fullScreenCover`
 * with `.toolbar(.hidden, for: .tabBar)` (AgentsView.swift:307-321).
 *
 * A shared flag rather than an `AppRoute`: the builder is seeded with a copied
 * `AgentCreationStore.Draft` that a route would have to serialize, and the
 * overlay has to stay inside this screen to keep that draft hand-off intact.
 */
internal object AgentCopyBuildPresentation {
    var isPresented by mutableStateOf(false)
        private set

    // Not a property setter: `isPresented`'s generated JVM setter is already `setPresented`.
    fun update(value: Boolean) {
        isPresented = value
    }
}

/**
 * The shell owns deep links. All three views share the toolbar and the search and filter header.
 * Every plan can explore the roster, leaderboard and profiles. Picks need Pro, the owner's included.
 */
@Composable
fun AgentsScreen(modifier: Modifier = Modifier) {
    val graph = appGraph()
    val visible = graph.mainTab.selected == MainTabStore.Tab.Agents
    val viewer = (graph.auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase()
    AgentMotionProvider(enabled = visible && !LocalFeatureGatePreview.current) {
        // Another account starts clean: no search, open menu or ticket carries over.
        AgentFormProvider { key(viewer) { AgentsScreenContent(viewer, modifier) } }
    }
}

/** A message with nothing to decide. */
private data class RosterNotice(val title: String, val message: String)

@Composable
private fun AgentsScreenContent(currentUserId: String?, modifier: Modifier = Modifier) {
    val featurePreview = LocalFeatureGatePreview.current
    val graph = appGraph()
    val proAccess = graph.proAccess
    val nav = LocalAppNavigator.current
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    val focus = LocalFocusManager.current

    val animationsActive = graph.mainTab.selected == MainTabStore.Tab.Agents

    // Per-render facade — reads live ProAccessStore state (matches iOS).
    val entitlements = AgentEntitlementsStore(proAccess)
    val canSeePicks = entitlements.canViewAgentPicks
    var showUpgrade by remember { mutableStateOf(false) }

    // Shell-scoped (iOS hoisted AgentsStore to MainTabView in 7166b538). A
    // `remember` here died with the composable on every tab switch, so the
    // agents list, its inner-tab selection and the leaderboard all reset and
    // refetched — and each dead instance leaked its SupervisorJob.
    val store = graph.agents
    val leaderboardStore = graph.agentsLeaderboard
    val topPicksStore = graph.topAgentPicks
    val topPicksFavorites = graph.favoriteAgents
    // Same instance PublicAgentDetailScreen's Follow toggle writes to, so a
    // follow/unfollow there is reflected in this section without a manual refresh.
    val followedAgents = graph.followedAgents
    // Fixture hosts and gate previews draw what is already in memory.
    val canLoad = currentUserId != null && !featurePreview && !graph.homeFeed.isFixture

    var query by rememberSaveable { mutableStateOf("") }
    var filter by rememberSaveable { mutableStateOf(RosterFilter.All) }
    var sortOption by rememberSaveable { mutableStateOf(AgentSortOption.WinRate) }
    var listOnly by remember { mutableStateOf(StorePrefs.standard.getBoolean(LIST_ONLY_KEY, false)) }
    var pendingDeleteId by remember { mutableStateOf<String?>(null) }
    var pendingLongPress by remember { mutableStateOf<AgentWithPerformance?>(null) }
    var notice by remember { mutableStateOf<RosterNotice?>(null) }
    var ticket by remember { mutableStateOf<RosterTicket?>(null) }
    var unreadRefreshToken by remember { mutableIntStateOf(0) }
    var isPullRefreshing by remember { mutableStateOf(false) }
    var copyBuildDraft by remember { mutableStateOf<AgentCreationStore.Draft?>(null) }
    var copyBuildPreflightBusy by remember { mutableStateOf(false) }
    // A pushed page replaces this screen, so the return is only visible as a new
    // composition. Saved, to tell it apart from an ordinary tab switch.
    var leftForPage by rememberSaveable { mutableStateOf(false) }

    fun fail(message: String) { notice = RosterNotice("Couldn't complete action", message) }

    LaunchedEffect(store.activeTab) {
        AnalyticsService.track("Agents Section Viewed", mapOf("section" to store.activeTab.name.lowercase()))
    }
    var reordering by remember(store.activeTab, animationsActive) { mutableStateOf(false) }
    var gridBounds by remember { mutableStateOf(androidx.compose.ui.geometry.Rect.Zero) }
    var rootOffset by remember { mutableStateOf(Offset.Zero) }
    BackHandler(enabled = reordering) { reordering = false }
    val pinKey = "$PINNED_IDS_KEY.$currentUserId"
    var savedPins by remember(pinKey) {
        mutableStateOf(StorePrefs.standard.getString(pinKey, null)
            ?: StorePrefs.standard.getString(PINNED_IDS_KEY, null)?.takeIf { it.isNotEmpty() })
    }
    fun savePins(ids: List<String>) {
        val value = ids.joinToString(",")
        savedPins = value
        if (currentUserId != null) StorePrefs.standard.edit { putString(pinKey, value) }
    }
    val available = store.agents.map { it.id }.toSet() + followedAgents.follows.map { it.avatarId }
    val rawPins = savedPins?.split(",")?.filter { it.isNotBlank() }?.distinct()
        ?: sortedAgents(store.agents, AgentSortOption.WinRate, emptySet()).take(3).map { it.id }
    LaunchedEffect(store.agents) {
        if (savedPins == null && store.userId == currentUserId && rawPins.isNotEmpty()) savePins(rawPins)
    }
    val pinnedIds = rawPins.filter { it in available }.take(MAX_PINS)
    // Keep a pinned follow whose row hasn't loaded yet.
    val editable = if (followedAgents.loadState is LoadState.Loaded && store.loadState is LoadState.Loaded)
        pinnedIds else rawPins.take(MAX_PINS)
    fun togglePin(id: String) {
        if (id in editable) savePins(editable - id)
        else if (editable.size < MAX_PINS) savePins(editable + id)
        else notice = RosterNotice("Six agents pinned", "Unpin an agent to make room for another.")
    }

    /** Clears whatever narrowed the view being left, so each one opens on its full list. */
    fun selectTab(tab: AgentsStore.InnerTab) {
        if (tab == store.activeTab) return
        focus.clearFocus()
        if (store.activeTab == AgentsStore.InnerTab.TopPicks) {
            topPicksStore.searchText = ""
            if (canLoad && canSeePicks) scope.launch { topPicksStore.applySearchText("") }
        }
        query = ""
        filter = RosterFilter.All
        reordering = false
        store.activeTab = tab
    }

    /** Singles are shared with the Home feed. It drops them if the account differs. */
    suspend fun reloadOwnedPicks() {
        if (canSeePicks && store.userId == currentUserId && store.agents.isNotEmpty()) {
            graph.homeFeed.refreshAgentPicks(currentUserId, store.agents.map { it.id })
        }
    }

    // Bind + first load. The stores outlive this screen, so returning to the tab
    // must not refetch lists that are already here; `needsInitialLoad` also
    // retries one the shell prefetch left Failed.
    LaunchedEffect(Unit) {
        if (featurePreview) return@LaunchedEffect
        store.bind(currentUserId)
        topPicksStore.bind(currentUserId)
        followedAgents.bind(currentUserId)
        unreadRefreshToken += 1
        if (!canLoad) return@LaunchedEffect
        // Edit, generate and copy happen on other pages and can change both the
        // roster and its tickets.
        val returned = leftForPage
        leftForPage = false
        launch {
            if (store.loadState.needsInitialLoad || (returned && !store.isLoading)) store.refresh()
            if (returned) reloadOwnedPicks()
        }
        // Unconditional: a follow made on a public page has to show up here. The
        // store coalesces concurrent calls.
        launch { followedAgents.refresh() }
        launch { if (leaderboardStore.loadState.needsInitialLoad) leaderboardStore.refresh() }
    }
    // Keyed on the plan, so an upgrade made from this screen loads them.
    LaunchedEffect(canSeePicks) {
        if (canLoad && canSeePicks && topPicksStore.loadState.needsInitialLoad) topPicksStore.refresh()
    }
    LaunchedEffect(store.lastRefreshedAt, canSeePicks) {
        if (canLoad && canSeePicks && store.userId == currentUserId && store.lastRefreshedAt != null) store.refreshParlays()
    }

    fun refreshAll() {
        if (isPullRefreshing || !canLoad) return
        scope.launch {
            isPullRefreshing = true
            try {
                coroutineScope {
                    launch { store.refresh(); reloadOwnedPicks() }
                    launch { followedAgents.refresh() }
                    launch { leaderboardStore.refresh() }
                    if (canSeePicks) launch { topPicksStore.refresh() }
                }
            } finally {
                isPullRefreshing = false
            }
        }
    }

    // DEBUG-only forced inner tab so a screenshot harness can land straight on a
    // branch — Android equivalent of iOS's `-agentsTab` launch argument
    // (AgentsView.swift:167-182), read from the launching Intent.
    val context = LocalContext.current
    LaunchedEffect(Unit) {
        if (featurePreview) return@LaunchedEffect
        if (!BuildConfig.DEBUG) return@LaunchedEffect
        val forced = (context as? Activity)?.intent?.getStringExtra("agentsTab")?.lowercase()
            ?: return@LaunchedEffect
        store.activeTab = when (forced) {
            "leaderboard" -> AgentsStore.InnerTab.Leaderboard
            "toppicks", "top-picks", "picks" -> AgentsStore.InnerTab.TopPicks
            else -> AgentsStore.InnerTab.MyAgents
        }
    }

    val canCreate = entitlements.canCreateAnotherAgent(store.activeCount, store.totalCount)

    fun toggleActive(row: AgentWithPerformance) {
        val willActivate = !row.agent.isActive
        if (willActivate && entitlements.isTierRestricted) { showUpgrade = true; return }
        if (willActivate && store.activeCount >= AgentEntitlementsStore.MAX_CONCURRENT_ACTIVE_AGENTS) {
            notice = RosterNotice(
                "Active limit reached",
                "You can have up to ${AgentEntitlementsStore.MAX_CONCURRENT_ACTIVE_AGENTS} " +
                    "agents active at once. Pause one to activate another.",
            )
            return
        }
        scope.launch { store.setActive(row.id, willActivate) }
    }

    fun unfollowAgent(agentId: String) {
        val userId = currentUserId
        if (userId == null) {
            fail("Sign in to unfollow agents.")
            return
        }
        scope.launch {
            // Optimistic drop first so the row leaves under the finger; the
            // refresh below is the authority if the call fails.
            followedAgents.removeLocally(agentId)
            runCatchingCancellable { AgentChatService.setFollow(userId, agentId, follow = false) }
                .onFailure { fail(it.message ?: "Couldn't unfollow that agent.") }
            followedAgents.refresh()
        }
    }

    fun copyFollowedAgent(agentId: String) {
        if (copyBuildPreflightBusy) return
        scope.launch {
            copyBuildPreflightBusy = true
            try {
                when (val preflight = runAgentCreationPreflight(currentUserId, store, entitlements)) {
                    AgentCreationPreflight.Allowed -> Unit
                    is AgentCreationPreflight.Blocked -> {
                        fail(preflight.message)
                        return@launch
                    }
                }
            // The rail row carries only display columns — the full build
            // (personality + insights) needs the detail snapshot.
                val detail = graph.agentDetailStores.store(agentId)
                if (detail.snapshot?.agent == null) detail.refreshSnapshot()
                val source = detail.snapshot?.agent
                if (source == null) {
                    fail("That agent's build couldn't be loaded.")
                    return@launch
                }
                copyBuildDraft = AgentCreationStore.Draft.copying(fromPublicAgent = source)
            } finally {
                copyBuildPreflightBusy = false
            }
        }
    }

    fun openAgent(id: String, isPublic: Boolean) {
        leftForPage = true
        nav.openAgentDetail(id, isPublic = isPublic)
    }

    fun startReordering() {
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        reordering = true
    }

    fun leadingActions(row: AgentWithPerformance) = leadingSwipeActions(
        row = row,
        isPinned = row.id in pinnedIds,
        onToggleActive = { toggleActive(row) },
        onTogglePin = { togglePin(row.id) },
        onEdit = { leftForPage = true; nav.openAgentEdit(row.id) },
        onDetails = { openAgent(row.id, isPublic = false) },
    )

    fun pinAction(id: String) = RowSwipeAction(
        "pin", if (id in pinnedIds) "Unpin" else "Pin", "pin.fill", Color(0xFFEAB308),
    ) { togglePin(id) }

    fun unfollowAction(id: String) =
        RowSwipeAction("unfollow", "Unfollow", "person.badge.minus", AppColors.appLoss) { unfollowAgent(id) }

    fun followedActions(id: String) = listOf(
        pinAction(id),
        RowSwipeAction("details", "Details", "info.circle", AppColors.appPrimary) { openAgent(id, isPublic = true) },
        RowSwipeAction("copy", "Copy", "doc.on.doc", AppColors.appPrimary) { copyFollowedAgent(id) },
        unfollowAction(id),
    )

    fun toggleAutopilot(row: AgentWithPerformance) {
        if (!row.agent.autoGenerate && !entitlements.canUseAutopilot) { showUpgrade = true; return }
        scope.launch { store.setAutoGenerate(row.id, !row.agent.autoGenerate) }
    }

    fun deleteAction(row: AgentWithPerformance) =
        RowSwipeAction("delete", "Delete", "trash.fill", AppColors.appLoss) { pendingDeleteId = row.id }

    fun createAgent() {
        if (entitlements.isTierRestricted) { showUpgrade = true; return }
        if (!canCreate) {
            notice = RosterNotice("Agent limit reached", "Your current plan has no open agent slots.")
            return
        }
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        leftForPage = true
        nav.openAgentCreate()
    }

    // Scrolling the list puts the keyboard away. Only an actual drag does.
    var searchFocused by remember { mutableStateOf(false) }
    val dismissKeyboard = remember(focus) {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                if (searchFocused && source == NestedScrollSource.UserInput && available.y != 0f) focus.clearFocus()
                return Offset.Zero
            }
        }
    }

    // Box, not a bare Column: the copy-build builder renders as a full-screen
    // overlay ON TOP of the tab, and a Column parent would stack it below.
    Box(modifier.fillMaxSize().background(AppColors.appSurface)
        .onGloballyPositioned { rootOffset = it.boundsInRoot().topLeft }
        .pointerInput(reordering) {
            if (reordering) awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                if (!gridBounds.contains(rootOffset + down.position)) {
                    down.consume()
                    reordering = false
                }
            }
        }) {
        Column(Modifier.fillMaxSize()) {
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.weight(1f)) { WagerProofWordmark() }
                Text("Agents", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = AppColors.appTextPrimary)
                Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.End) {
                    if (reordering) {
                        TextButton(onClick = { reordering = false }) { Text("Done") }
                    } else {
                        com.wagerproof.app.features.watchlist.WatchlistButton()
                        ToolbarButton(Icons.Outlined.Settings, "Settings") { graph.mainTab.isSettingsPresented = true }
                        ToolbarButton(Icons.Filled.Add, "Create new agent", onClick = ::createAgent)
                    }
                }
            }
            RosterFeedHeader(
                tab = store.activeTab, onTab = ::selectTab,
                query = query, onQuery = { query = it },
                filter = filter, onFilter = { filter = it },
                sortOption = sortOption, onSortOption = { sortOption = it },
                listOnly = listOnly,
                onListOnly = {
                    listOnly = it
                    StorePrefs.standard.edit { putBoolean(LIST_ONLY_KEY, it) }
                },
                leaderboard = leaderboardStore, topPicks = topPicksStore, picksLocked = !canSeePicks,
                modifier = Modifier.onFocusChanged { searchFocused = it.hasFocus },
            )

            Box(Modifier.weight(1f).imePadding().nestedScroll(dismissKeyboard)) {
                when (store.activeTab) {
                    AgentsStore.InnerTab.MyAgents -> MyAgentsBody(
                        store = store,
                        follows = followedAgents.follows,
                        followsLoaded = followedAgents.loadState is LoadState.Loaded,
                        followsFailed = followedAgents.loadState is LoadState.Failed,
                        tickets = if (canSeePicks) graph.homeFeed.agentPicks else emptyList(),
                        parlays = if (canSeePicks) store.parlays else emptyList(),
                        sortOption = sortOption, listOnly = listOnly,
                        query = query.trim(), filter = filter,
                        pinnedIds = pinnedIds,
                        unreadToken = unreadRefreshToken,
                        reordering = reordering,
                        onReorder = ::startReordering,
                        onStopReordering = { reordering = false },
                        reportBounds = { gridBounds = it },
                        onMovePin = { id, delta -> savePins(movePinned(editable, id, delta)) },
                        onTogglePin = ::togglePin,
                        onOpen = ::openAgent,
                        onOpenTicket = { ticket = it },
                        onLongPress = { pendingLongPress = it },
                        onCreate = ::createAgent,
                        onRetry = { scope.launch { store.refresh() } },
                        isRefreshing = isPullRefreshing,
                        onRefresh = ::refreshAll,
                        leadingActions = ::leadingActions,
                        deleteAction = ::deleteAction,
                        pinAction = ::pinAction,
                        unfollowAction = ::unfollowAction,
                        pinMenu = { row, followed ->
                            if (followed) followedActions(row.id) else leadingActions(row) + RowSwipeAction(
                                "autopilot", if (row.agent.autoGenerate) "Turn Autopilot Off" else "Turn Autopilot On", "bolt.fill", AppColors.appPrimary,
                            ) { toggleAutopilot(row) } + deleteAction(row)
                        },
                    ) {
                        rosterDiscovery(
                            leaderboard = leaderboardStore, topPicks = topPicksStore, favorites = topPicksFavorites, entitlements = entitlements,
                            onOpenTab = ::selectTab,
                            onOpenAgent = { openAgent(it, isPublic = true) },
                            onRetryBoard = { scope.launch { leaderboardStore.refresh() } },
                            onRetryPicks = { scope.launch { topPicksStore.refresh() } },
                        )
                    }

                    AgentsStore.InnerTab.Leaderboard -> AgentLeaderboard(
                        store = leaderboardStore,
                        entitlements = entitlements,
                        showsFilters = false,
                        query = query,
                        onRowTap = { entry -> openAgent(entry.avatarId, isPublic = true) },
                    )

                    AgentsStore.InnerTab.TopPicks -> if (!canSeePicks) AgentPicksLocked() else TopAgentPicksFeed(
                        store = topPicksStore,
                        favorites = topPicksFavorites,
                        showsFilters = false,
                        onAgentTap = { id -> openAgent(id, isPublic = true) },
                        // No public pick-detail sheet yet — open the picking agent.
                        onPickTap = { row -> openAgent(row.avatarId, isPublic = true) },
                    )
                }
            }
        }

        // Inside this Box for the same reason as the builder below.
        ticket?.takeIf { canSeePicks }?.let { RosterTicketDrawer(it) { ticket = null } }

        // Copy build renders full-screen over the tab (same treatment as public
        // detail) because the builder owns its own chrome + pixelwave background.
        copyBuildDraft?.let { seed ->
            // Tell the shell to drop the bottom bar for the duration — iOS's
            // fullScreenCover hides the tab bar, and leaving it visible under
            // the builder is the whole of AND-parity item "copy-build overlay".
            DisposableEffect(Unit) {
                AgentCopyBuildPresentation.update(true)
                onDispose { AgentCopyBuildPresentation.update(false) }
            }
            AgentBuilderScreen(
                modifier = Modifier.fillMaxSize(),
                initialDraft = seed,
                onCreated = { created ->
                    copyBuildDraft = null
                    openAgent(created.id, isPublic = false)
                },
                onCancel = { copyBuildDraft = null },
            )
        }
    }

    PaywallDialogHost(showUpgrade, "tier_upgrade_pro", onDismiss = { showUpgrade = false }, minimumTier = SubscriptionTier.PRO)

    notice?.let { shown ->
        AlertDialog(
            onDismissRequest = { notice = null },
            title = { Text(shown.title) },
            text = { Text(shown.message) },
            confirmButton = { TextButton(onClick = { notice = null }) { Text("OK") } },
            containerColor = AppColors.appSurfaceElevated,
        )
    }

    // --- Dialogs -----------------------------------------------------------

    pendingLongPress?.let { row ->
        val owned = store.agents.any { it.id == row.id }
        LongPressActionSheet(
            agent = row,
            owned = owned,
            actions = if (owned) leadingActions(row) else followedActions(row.id),
            onToggleAutopilot = {
                toggleAutopilot(row)
                pendingLongPress = null
            },
            onDelete = {
                pendingDeleteId = row.id
                pendingLongPress = null
            },
            onDismiss = { pendingLongPress = null },
        )
    }

    pendingDeleteId?.let { id ->
        val name = store.agents.firstOrNull { it.id == id }?.agent?.name ?: "Agent"
        AlertDialog(
            onDismissRequest = { pendingDeleteId = null },
            title = { Text("Delete agent?") },
            text = { Text("“$name” and its picks will be permanently removed. This can't be undone.") },
            confirmButton = {
                TextButton(onClick = {
                    pendingDeleteId = null
                    scope.launch { store.delete(id) }
                }) { Text("Delete", color = AppColors.appLoss) }
            },
            dismissButton = {
                TextButton(onClick = { pendingDeleteId = null }) { Text("Cancel") }
            },
            containerColor = AppColors.appSurfaceElevated,
        )
    }
}

/** Stands in for agent picks on a plan without them. */
@Composable
internal fun AgentPicksLocked(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().heightIn(min = 160.dp).padding(18.dp), contentAlignment = Alignment.Center) {
        // The plan is still resolving, so a Pro user must not see the offer flash past.
        if (appGraph().proAccess.isLoading) CircularProgressIndicator(Modifier.size(22.dp), color = AppColors.appTextSecondary, strokeWidth = 2.dp)
        else TierUpgradePrompt(SubscriptionTier.PRO, "Agent picks")
    }
}

// ---------------------------------------------------------------------------
// Toolbar
// ---------------------------------------------------------------------------

@Composable
private fun ToolbarButton(
    icon: ImageVector,
    label: String,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    IconButton(onClick = onClick, enabled = enabled) {
        Box(
            Modifier.size(44.dp).background(AppColors.appSurfaceMuted, CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, label, tint = if (enabled) AppColors.appTextPrimary else AppColors.appTextMuted)
        }
    }
}

// ---------------------------------------------------------------------------
// My Agents body
// ---------------------------------------------------------------------------

internal enum class MyAgentsBodyMode {
    INITIAL_LOADING,
    FAILED_EMPTY,
    TRUE_EMPTY,
    FOLLOWING_ONLY,
    OWNED_AGENTS,
}

/**
 * Keeps the followed-agent rail independent from ownership: following public
 * agents is valid even before the viewer creates an agent of their own.
 */
internal fun myAgentsBodyMode(
    loadState: LoadState,
    ownedAgentsEmpty: Boolean,
    hasFollows: Boolean,
): MyAgentsBodyMode = when {
    (loadState is LoadState.Idle || loadState is LoadState.Loading) && ownedAgentsEmpty ->
        MyAgentsBodyMode.INITIAL_LOADING
    loadState is LoadState.Failed && ownedAgentsEmpty -> MyAgentsBodyMode.FAILED_EMPTY
    loadState is LoadState.Loaded && ownedAgentsEmpty && hasFollows -> MyAgentsBodyMode.FOLLOWING_ONLY
    loadState is LoadState.Loaded && ownedAgentsEmpty -> MyAgentsBodyMode.TRUE_EMPTY
    else -> MyAgentsBodyMode.OWNED_AGENTS
}

/**
 * With no search or filter this is the overview: pins, both groups and the public
 * previews. Narrowed, it is one flat list of matches, whatever is collapsed or
 * pinned. Clearing the search brings the overview back as it was.
 */
@Composable
@OptIn(ExperimentalMaterial3Api::class)
private fun MyAgentsBody(
    store: AgentsStore,
    follows: List<FollowedAgentsStore.FollowedAgent>,
    followsLoaded: Boolean,
    followsFailed: Boolean,
    tickets: List<AgentPick>,
    parlays: List<AgentParlay>,
    sortOption: AgentSortOption,
    listOnly: Boolean,
    query: String,
    filter: RosterFilter,
    pinnedIds: List<String>,
    unreadToken: Int,
    reordering: Boolean,
    onReorder: () -> Unit,
    onStopReordering: () -> Unit,
    reportBounds: (androidx.compose.ui.geometry.Rect) -> Unit,
    onMovePin: (String, Int) -> Unit,
    onTogglePin: (String) -> Unit,
    onOpen: (id: String, isPublic: Boolean) -> Unit,
    onOpenTicket: (RosterTicket) -> Unit,
    onLongPress: (AgentWithPerformance) -> Unit,
    onCreate: () -> Unit,
    onRetry: () -> Unit,
    isRefreshing: Boolean,
    onRefresh: () -> Unit,
    leadingActions: (AgentWithPerformance) -> List<RowSwipeAction>,
    deleteAction: (AgentWithPerformance) -> RowSwipeAction,
    pinAction: (String) -> RowSwipeAction,
    unfollowAction: (String) -> RowSwipeAction,
    pinMenu: (row: AgentWithPerformance, followed: Boolean) -> List<RowSwipeAction>,
    discovery: LazyListScope.() -> Unit,
) {
    val state = store.loadState
    val empty = store.agents.isEmpty()
    val bodyMode = myAgentsBodyMode(
        loadState = state,
        ownedAgentsEmpty = empty,
        hasFollows = follows.isNotEmpty(),
    )

    // Large font sizes need full-width labels instead of three narrow columns.
    val useRows = listOnly || LocalDensity.current.fontScale >= 1.3f
    val overview = filter == RosterFilter.All && query.isEmpty()
    val sorted = remember(store.agents, sortOption, pinnedIds) { sortedAgents(store.agents, sortOption, pinnedIds.toSet()) }
    val followedRows = remember(follows) { follows.map { it.agentWithPerformance } }
    val ownedIds = remember(store.agents) { store.agents.mapTo(HashSet()) { it.id } }
    val roster = agentRoster(sorted, follows, useRows, query.ifEmpty { null }, pinnedIds, filter)
    var mineOpen by rememberSaveable { mutableStateOf(true) }
    var followingOpen by rememberSaveable { mutableStateOf(true) }

    val listState = rememberLazyListState()
    LaunchedEffect(reordering) { if (reordering) listState.scrollToItem(0) }
    val canReorder = roster.featured.size > 1
    LaunchedEffect(canReorder) { if (!canReorder) onStopReordering() }
    // Results start at the top. Not on first composition, which restores a position.
    var shownSearch by remember { mutableStateOf(query to filter) }
    LaunchedEffect(query, filter) {
        if (shownSearch != query to filter) {
            shownSearch = query to filter
            listState.scrollToItem(0)
        }
    }

    // Seen state lives in SharedPreferences. Re-read after a detail visit.
    val unread = remember(store.agents, followedRows, unreadToken) {
        (store.agents + followedRows).filter { AgentPicksSeenStore.hasUnread(it.id, it.agent.lastGeneratedAt) }
            .mapTo(HashSet()) { it.id }
    }
    val slate = HomeFeedFormat.dateKey(Instant.now())
    // Group once here instead of scanning the feed again inside every row.
    val upcoming = remember(tickets, parlays, slate) { RosterSelections(tickets, parlays) }
    val pull = rememberPullToRefreshState()
    PullToRefreshBox(
        isRefreshing = isRefreshing,
        onRefresh = onRefresh,
        state = pull,
        modifier = Modifier.fillMaxSize(),
        indicator = {
            // Keep drag feedback native. Once released, leave every face visible.
            if (isRefreshing) {
                AgentThinkingDots(Modifier.align(Alignment.TopCenter).size(36.dp, 18.dp))
            } else {
                PullToRefreshDefaults.Indicator(
                    state = pull, isRefreshing = false, modifier = Modifier.align(Alignment.TopCenter),
                )
            }
        },
    ) {
        LazyColumn(
            Modifier.fillMaxSize(),
            state = listState,
            userScrollEnabled = !reordering,
            contentPadding = PaddingValues(top = 4.dp, bottom = 96.dp),
        ) {
            if (bodyMode == MyAgentsBodyMode.INITIAL_LOADING || bodyMode == MyAgentsBodyMode.FAILED_EMPTY) {
                item("roster-status") {
                    Column(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        AgentStatusGlyph(blocked = bodyMode == MyAgentsBodyMode.FAILED_EMPTY)
                        if (state is LoadState.Failed) ErrorState(message = state.message, onRetry = onRetry)
                        else AgentRosterShimmer(showFeatured = !useRows)
                    }
                }
                return@LazyColumn
            }

            // --- Pins, then the open tickets of the pinned agents that are the user's own ---
            if (roster.featured.isNotEmpty()) {
                item("featured") {
                    RosterPinGrid(
                        pins = roster.featured, reordering = reordering,
                        owned = store.agents.filter { it.id !in pinnedIds },
                        followed = followedRows.filter { it.id !in pinnedIds && it.id !in ownedIds },
                        actions = { row -> pinMenu(row, row.id !in ownedIds) },
                        onMove = onMovePin, onTogglePin = onTogglePin, onReorder = onReorder, reportBounds = reportBounds,
                    ) { row, compact, onTileLongPress, tileModifier ->
                        val followed = row.id !in ownedIds
                        RosterAgent(
                            row = row, unread = row.id in unread, followed = followed, compactPins = compact, featured = true,
                            sortOption = sortOption, latestPick = if (followed) null else upcoming.latest[row.id.lowercase()],
                            onTap = if (reordering) null else ({ onOpen(row.id, followed) }),
                            onLongPress = onTileLongPress, modifier = tileModifier,
                        )
                    }
                }
                if (!reordering) roster.featured.filter { it.id in ownedIds }.forEach { row ->
                    rosterRail(row, upcoming, named = true, onOpenTicket)
                }
            }

            // --- My Agents ---
            if (overview) item("mine-header") { RosterHeader("My Agents", roster.rows.size, mineOpen) { mineOpen = !mineOpen } }
            if (!overview || mineOpen) {
                if (overview && empty) item("mine-empty") { EmptyState(onCreate = onCreate) }
                roster.rows.forEach { row ->
                    item(row.id) {
                        AgentSwipeRow(
                            leadingActions = leadingActions(row),
                            trailingActions = listOf(deleteAction(row)),
                            modifier = Modifier.animateItem().padding(horizontal = 18.dp),
                        ) {
                            RosterAgent(
                                row = row, unread = row.id in unread, pinned = row.id in pinnedIds, sortOption = sortOption,
                                latestPick = upcoming.latest[row.id.lowercase()],
                                onTap = { onOpen(row.id, false) }, onLongPress = { onLongPress(row) },
                            )
                        }
                    }
                    rosterRail(row, upcoming, named = false, onOpenTicket)
                }
            }

            // --- Following ---
            if (overview) item("following-header") {
                RosterHeader("Following", roster.following.size, followingOpen) { followingOpen = !followingOpen }
            }
            if (!overview || followingOpen) {
                if (overview && follows.isEmpty() && followsLoaded) item("following-empty") {
                    RosterMessage("Follow agents on the leaderboard to see them here.")
                }
                items(roster.following, key = { "follow-" + it.avatarId }) { follow ->
                    val row = follow.agentWithPerformance
                    AgentSwipeRow(
                        leadingActions = listOf(pinAction(row.id)),
                        trailingActions = listOf(unfollowAction(row.id)),
                        // Unfollowing asks nothing first, so it takes a deliberate tap.
                        fullSwipe = false,
                        modifier = Modifier.animateItem().padding(horizontal = 18.dp),
                    ) {
                        RosterAgent(
                            row = row, followed = true, pinned = row.id in pinnedIds, unread = row.id in unread, sortOption = sortOption,
                            onTap = { onOpen(row.id, true) }, onLongPress = { onLongPress(row) },
                        )
                    }
                }
            }

            if (!overview) {
                // Not while follows are still on their way: that would read as having none.
                val settled = followsLoaded || followsFailed || filter == RosterFilter.Active || filter == RosterFilter.Paused
                if (settled && roster.rows.isEmpty() && roster.following.isEmpty()) item("no-match") {
                    RosterMessage(
                        when {
                            query.isNotEmpty() -> "No agents match “$query”."
                            filter == RosterFilter.Following && followsFailed -> "Couldn’t load the agents you follow. Pull down to try again."
                            filter == RosterFilter.Following -> "You aren’t following any agents yet."
                            filter == RosterFilter.Active -> "No active agents."
                            else -> "No paused agents."
                        },
                    )
                }
                return@LazyColumn
            }

            discovery()
        }
    }
}

/** An agent's open tickets, directly below it. Nothing when it has none. */
private fun LazyListScope.rosterRail(row: AgentWithPerformance, upcoming: RosterSelections, named: Boolean, onOpen: (RosterTicket) -> Unit) {
    val items = upcoming.byAgent[row.id.lowercase()] ?: return
    item("picks-${row.id}") { RosterPicks(row.agent, items, named, onOpen, Modifier.animateItem()) }
}

@Composable
private fun RosterMessage(text: String) {
    Text(
        text, color = AppColors.appTextSecondary, fontSize = 15.sp, lineHeight = 20.sp,
        modifier = Modifier.padding(horizontal = 18.dp, vertical = 12.dp),
    )
}

// ---------------------------------------------------------------------------
// Empty / error states
// ---------------------------------------------------------------------------

@Composable
private fun EmptyState(onCreate: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(top = 24.dp, bottom = 36.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            AgentMascot(1, "#3B82F6", 56.dp, floating = true)
            Box(Modifier.offset(y = (-16).dp)) { AgentMascot(0, "#22C55E", 84.dp, floating = true, showcase = true) }
            AgentMascot(4, "#F59E0B", 56.dp, floating = true)
        }
        Spacer(Modifier.height(4.dp))
        Text(
            "Create your first agent", fontSize = 24.sp, fontWeight = FontWeight.SemiBold,
            color = AppColors.appTextPrimary, textAlign = TextAlign.Center,
        )
        Text(
            "Pick your sports and strategy to get daily picks.", fontSize = 16.sp, lineHeight = 22.sp,
            modifier = Modifier.widthIn(max = 285.dp),
            color = AppColors.appTextSecondary, textAlign = TextAlign.Center,
        )
        Row(
            Modifier.padding(top = 8.dp).clip(CircleShape).background(AppColors.appTextPrimary)
                .clickable(role = Role.Button, onClick = onCreate).padding(horizontal = 24.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Icon(Icons.Filled.Add, contentDescription = null, tint = AppColors.appSurface, modifier = Modifier.size(20.dp))
            Text("New agent", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = AppColors.appSurface)
        }
    }
}

@Composable
private fun ErrorState(message: String, onRetry: () -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text("Couldn't load agents", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = AppColors.appTextPrimary)
        Text(message, fontSize = 13.sp, color = AppColors.appTextSecondary)
        Row(
            Modifier
                .clip(CircleShape)
                .background(AppColors.appTextPrimary)
                .clickable(onClick = onRetry)
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(agentSymbol("arrow.clockwise"), contentDescription = null, tint = AppColors.appSurface, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
            Text("Retry", color = AppColors.appSurface, fontWeight = FontWeight.SemiBold)
        }
    }
}

// ---------------------------------------------------------------------------
// Long-press action sheet
// ---------------------------------------------------------------------------

/**
 * Long-press menu for a hub row. iOS presents a bottom `confirmationDialog`
 * with a destructive Delete and a Cancel role (AgentsView.swift:272-280,
 * 1201-1218) — a centered AlertDialog with an empty confirm button was neither
 * the right affordance nor a valid Material dialog.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun LongPressActionSheet(
    owned: Boolean,
    agent: AgentWithPerformance,
    actions: List<RowSwipeAction>,
    onToggleAutopilot: () -> Unit,
    onDelete: () -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = AppColors.appSurfaceElevated,
    ) {
        Text(
            agent.agent.name,
            color = AppColors.appTextSecondary,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
        )
        HorizontalDivider(color = AppColors.appBorder.copy(alpha = 0.5f))
        actions.forEach { action ->
            SheetActionRow(action.title, onClick = {
                onDismiss()
                action.action()
            })
        }
        if (owned) SheetActionRow(
            if (agent.agent.autoGenerate) "Turn Autopilot Off" else "Turn Autopilot On",
            onToggleAutopilot,
        )
        if (owned) SheetActionRow("Delete Agent", onDelete, tint = AppColors.appLoss)
        HorizontalDivider(color = AppColors.appBorder.copy(alpha = 0.5f))
        SheetActionRow("Cancel", onDismiss, tint = AppColors.appTextSecondary)
        Spacer(Modifier.height(24.dp))
    }
}

@Composable
private fun SheetActionRow(label: String, onClick: () -> Unit, tint: Color = AppColors.appTextPrimary) {
    Text(
        label,
        color = tint,
        fontSize = 16.sp,
        textAlign = TextAlign.Center,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(vertical = 15.dp),
    )
}

// ---------------------------------------------------------------------------
// Swipe row (leading multi-action + trailing delete)
// ---------------------------------------------------------------------------

internal val SWIPE_BUTTON_WIDTH = 76.dp

/**
 * Hand-rolled swipe row standing in for SwiftUI's `.swipeActions`. Buttons grow
 * out from under the card in step with the finger, match the card's real height,
 * and — on the trailing edge — a hard swipe past [FULL_SWIPE_FRACTION] of the
 * row fires the first action outright, which is iOS's `allowsFullSwipe: true`
 * (AgentsView.swift:603-610). The action itself still routes through whatever
 * confirmation the caller wired up. [fullSwipe] off stops at the buttons.
 */
@Composable
internal fun AgentSwipeRow(
    leadingActions: List<RowSwipeAction>,
    trailingActions: List<RowSwipeAction>,
    modifier: Modifier = Modifier,
    fullSwipe: Boolean = true,
    content: @Composable () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    val offsetX = remember { Animatable(0f) }
    var rowWidthPx by remember { mutableFloatStateOf(0f) }
    val leadingWidthPx = with(density) { (SWIPE_BUTTON_WIDTH * leadingActions.size).toPx() }.coerceAtMost(rowWidthPx)
    val trailingWidthPx = with(density) { (SWIPE_BUTTON_WIDTH * trailingActions.size).toPx() }
    // Trailing drags run past the button strip so a full swipe is reachable;
    // leading ones stop at the strip (iOS uses allowsFullSwipe: false there).
    val maxTrailingPx = if (trailingActions.isEmpty()) 0f else if (fullSwipe) maxOf(trailingWidthPx, rowWidthPx) else trailingWidthPx

    fun reset() {
        scope.launch { offsetX.animateTo(0f) }
    }

    Box(
        modifier
            .fillMaxWidth()
            .clipToBounds()
            .onSizeChanged { rowWidthPx = it.width.toFloat() },
    ) {
        val revealed = offsetX.value
        if (revealed > 0f && leadingActions.isNotEmpty()) {
            // matchParentSize takes the height the card measured, so the buttons
            // stop being a hardcoded 96dp that clipped or floated on real rows.
            Row(Modifier.matchParentSize().clipToBounds()) {
                val buttonWidth = with(density) { (revealed / leadingActions.size).toDp() }
                leadingActions.forEach { a ->
                    SwipeButton(a, buttonWidth) { a.action(); reset() }
                }
            }
        }
        if (revealed < 0f && trailingActions.isNotEmpty()) {
            Row(
                Modifier.matchParentSize().clipToBounds(),
                horizontalArrangement = Arrangement.End,
            ) {
                val buttonWidth = with(density) { (-revealed / trailingActions.size).toDp() }
                trailingActions.forEach { a ->
                    SwipeButton(a, buttonWidth) { a.action(); reset() }
                }
            }
        }
        Box(
            Modifier
                .offset { androidx.compose.ui.unit.IntOffset(offsetX.value.roundToInt(), 0) }
                .pointerInput(leadingActions, trailingActions, maxTrailingPx) {
                    detectHorizontalDragGestures(
                        onHorizontalDrag = { _, dragAmount ->
                            // Read + coerce inside the launch — two pointer events can fire
                            // before the first coroutine dispatches, and reading .value out
                            // here would let the second overwrite the first's delta.
                            scope.launch {
                                val next = (offsetX.value + dragAmount).coerceIn(-maxTrailingPx, leadingWidthPx)
                                offsetX.snapTo(next)
                            }
                        },
                        onDragEnd = {
                            val v = offsetX.value
                            val swipedAway = fullSwipe && rowWidthPx > 0f &&
                                trailingActions.isNotEmpty() &&
                                v <= -rowWidthPx * FULL_SWIPE_FRACTION
                            scope.launch {
                                when {
                                    swipedAway -> {
                                        offsetX.animateTo(-rowWidthPx)
                                        trailingActions.first().action()
                                        // Snap home: the action opens a confirm
                                        // step, so the row must not stay parked
                                        // off-screen while that is answered.
                                        offsetX.snapTo(0f)
                                    }
                                    v > leadingWidthPx * 0.5f -> offsetX.animateTo(leadingWidthPx)
                                    v < -trailingWidthPx * 0.5f -> offsetX.animateTo(-trailingWidthPx)
                                    else -> offsetX.animateTo(0f)
                                }
                            }
                        },
                    )
                },
        ) { content() }
    }
}

@Composable
private fun SwipeButton(
    action: RowSwipeAction,
    width: androidx.compose.ui.unit.Dp,
    onClick: () -> Unit,
) {
    Column(
        Modifier
            .width(width)
            .fillMaxHeight()
            .clip(RoundedCornerShape(16.dp))
            .background(action.tint)
            .clickable(onClick = onClick)
            .clipToBounds()
            .padding(vertical = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(agentSymbol(action.systemImage), contentDescription = action.title, tint = Color.White, modifier = Modifier.size(20.dp))
        Spacer(Modifier.height(4.dp))
        Text(action.title, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

// ---------------------------------------------------------------------------
// Swipe action builders
// ---------------------------------------------------------------------------

private fun leadingSwipeActions(
    row: AgentWithPerformance,
    isPinned: Boolean,
    onToggleActive: () -> Unit,
    onTogglePin: () -> Unit,
    onEdit: () -> Unit,
    onDetails: () -> Unit,
): List<RowSwipeAction> {
    val a = row.agent
    return listOf(
        RowSwipeAction(
            id = "active",
            title = if (a.isActive) "Pause" else "Activate",
            systemImage = if (a.isActive) "pause.circle.fill" else "play.circle.fill",
            tint = if (a.isActive) Color(0xFFF97316) else AppColors.appWin,
        ) { onToggleActive() },
        RowSwipeAction(
            id = "pin",
            title = if (isPinned) "Unpin" else "Pin",
            systemImage = "pin.fill",
            tint = Color(0xFFEAB308),
        ) { onTogglePin() },
        RowSwipeAction(
            id = "edit", title = "Edit", systemImage = "slider.horizontal.3",
            tint = AppColors.appAccentBlue,
        ) { onEdit() },
        RowSwipeAction(
            id = "details", title = "Details", systemImage = "info.circle.fill",
            tint = Color(0xFF6366F1),
        ) { onDetails() },
    )
}

// ---------------------------------------------------------------------------
// Sorting
// ---------------------------------------------------------------------------

private fun sortedAgents(
    agents: List<AgentWithPerformance>,
    option: AgentSortOption,
    pinnedIds: Set<String>,
): List<AgentWithPerformance> {
    fun winPct(x: AgentWithPerformance): Double {
        val p = x.performance ?: return -1.0
        val settled = p.wins + p.losses
        if (settled <= 0) return -1.0
        return p.wins.toDouble() / settled
    }
    val base = when (option) {
        AgentSortOption.WinRate -> agents.sortedByDescending { winPct(it) }
        AgentSortOption.Units -> agents.sortedByDescending { it.performance?.netUnits ?: 0.0 }
        AgentSortOption.Streak -> agents.sortedByDescending { it.performance?.currentStreak ?: 0 }
        AgentSortOption.Name -> agents.sortedBy { it.agent.name.lowercase() }
        AgentSortOption.Newest -> agents.sortedByDescending { it.agent.createdAt }
    }
    if (pinnedIds.isEmpty()) return base
    return base.filter { pinnedIds.contains(it.agent.id) } + base.filter { !pinnedIds.contains(it.agent.id) }
}

@Composable
private fun RosterHeader(title: String, count: Int, expanded: Boolean, toggle: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = toggle).padding(horizontal = 18.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = AppColors.appTextPrimary)
        Text(count.toString(), color = AppColors.appTextSecondary)
        Spacer(Modifier.weight(1f))
        Icon(if (expanded) Icons.Filled.ExpandMore else Icons.Filled.ChevronRight,
            if (expanded) "Collapse" else "Expand", tint = AppColors.appTextSecondary)
    }
}
