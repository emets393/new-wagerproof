package com.wagerproof.app.features.agents

import android.app.Activity
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.runtime.key
import androidx.compose.ui.zIndex
import com.wagerproof.app.features.navigation.WagerProofWordmark
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.outlined.Business
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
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
import com.wagerproof.app.features.agents.components.AgentsOfficeHero
import com.wagerproof.app.features.agents.components.RowSwipeAction
import com.wagerproof.app.features.agents.components.TopAgentPicksFeed
import com.wagerproof.app.features.agents.creation.AgentBuilderScreen
import com.wagerproof.app.features.agents.creation.AgentCreationPreflight
import com.wagerproof.app.features.agents.creation.runAgentCreationPreflight
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.core.design.components.liquidGlassBackground
import com.wagerproof.core.design.pixeloffice.pixelOfficeIsNight
import com.wagerproof.core.design.pixeloffice.rememberPixelOfficeTimeMode
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentWithPerformance
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.services.AgentChatService
import com.wagerproof.core.services.AgentPerformanceService
import com.wagerproof.core.services.runCatchingCancellable
import com.wagerproof.core.stores.AgentCreationStore
import com.wagerproof.core.stores.AgentEntitlementsStore
import com.wagerproof.core.stores.AgentPicksSeenStore
import com.wagerproof.core.stores.AgentsStore
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.FollowedAgentsStore
import com.wagerproof.core.stores.LeaderboardStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.MainTabStore
import com.wagerproof.core.stores.StorePrefs
import com.wagerproof.core.stores.TopAgentPicksFeedStore
import kotlin.math.roundToInt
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

/** The shell owns deep links. All three tabs share the same toolbar and contextual filter. */
@Composable
fun AgentsScreen(modifier: Modifier = Modifier) {
    TieredAccessGate(SubscriptionTier.PRO, "AI Agents & Leaderboard") {
        val visible = appGraph().mainTab.selected == MainTabStore.Tab.Agents
        AgentMotionProvider(enabled = visible && !LocalFeatureGatePreview.current) {
            AgentFormProvider { AgentsScreenContent(modifier) }
        }
    }
}

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun AgentsScreenContent(modifier: Modifier = Modifier) {
    val featurePreview = LocalFeatureGatePreview.current
    val graph = appGraph()
    val auth = graph.auth
    val proAccess = graph.proAccess
    val nav = LocalAppNavigator.current
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current

    // Pause the office while the shell animates this tab away.
    val animationsActive = graph.mainTab.selected == MainTabStore.Tab.Agents

    val currentUserId = (auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase()
    // Per-render facade — reads live ProAccessStore state (matches iOS).
    val entitlements = AgentEntitlementsStore(proAccess)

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

    var sortOption by rememberSaveable { mutableStateOf(AgentSortOption.WinRate) }
    var listOnly by remember { mutableStateOf(StorePrefs.standard.getBoolean(LIST_ONLY_KEY, false)) }
    var pendingDeleteId by remember { mutableStateOf<String?>(null) }
    var pendingLongPress by remember { mutableStateOf<AgentWithPerformance?>(null) }
    var activeCapAlert by remember { mutableStateOf(false) }
    var unreadRefreshToken by remember { mutableIntStateOf(0) }
    var followingActionError by remember { mutableStateOf<String?>(null) }
    var copyBuildDraft by remember { mutableStateOf<AgentCreationStore.Draft?>(null) }
    var copyBuildPreflightBusy by remember { mutableStateOf(false) }

    var reordering by remember(currentUserId, store.activeTab, animationsActive) { mutableStateOf(false) }
    var gridBounds by remember { mutableStateOf(androidx.compose.ui.geometry.Rect.Zero) }
    var rootOffset by remember { mutableStateOf(androidx.compose.ui.geometry.Offset.Zero) }
    BackHandler(enabled = reordering) { reordering = false }
    val pinKey = "$PINNED_IDS_KEY.$currentUserId"
    var savedPins by remember(pinKey) {
        mutableStateOf(StorePrefs.standard.getString(pinKey, null)
            ?: StorePrefs.standard.getString(PINNED_IDS_KEY, null)?.takeIf { it.isNotEmpty() })
    }
    fun savePins(ids: List<String>) {
        val value = ids.joinToString(",")
        savedPins = value
        StorePrefs.standard.edit { putString(pinKey, value) }
    }
    val available = store.agents.map { it.id }.toSet() + followedAgents.follows.map { it.avatarId }
    val rawPins = savedPins?.split(",")?.filter { it.isNotBlank() }?.distinct()
        ?: sortedAgents(store.agents, AgentSortOption.WinRate, emptySet()).take(3).map { it.id }
    LaunchedEffect(currentUserId, store.agents) {
        if (savedPins == null && store.userId == currentUserId && rawPins.isNotEmpty()) savePins(rawPins)
    }
    val pinnedIds = rawPins.filter { it in available }.take(6).toSet()
    val editable = if (followedAgents.loadState is LoadState.Loaded && store.loadState is LoadState.Loaded)
        pinnedIds.toList() else rawPins.take(6)
    fun togglePin(id: String) {
        if (id in editable) savePins(editable - id)
        else if (editable.size < 6) savePins(editable + id)
        else followingActionError = "Unpin one of your six pinned agents to make room for another."
    }

    // Bind + first refresh; rebind whenever the signed-in user changes. The
    // guard matters now that the store outlives this screen: without it every
    // return to the tab refetched a list we already have. `bind` resets to Idle
    // on a user change, so a real account switch still refreshes — and
    // `needsInitialLoad` also retries a store the shell prefetch left Failed.
    LaunchedEffect(currentUserId) {
        if (featurePreview) return@LaunchedEffect
        store.bind(currentUserId)
        if (store.loadState.needsInitialLoad) store.refresh()
        topPicksStore.bind(currentUserId)
        followedAgents.bind(currentUserId)
        // Unconditional, unlike the agents list above: the rail has to pick up a
        // follow/unfollow made on a public detail page, and iOS refreshes it on
        // every appear for the same reason. The store coalesces concurrent calls.
        followedAgents.refresh()
        unreadRefreshToken += 1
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

    // Lazily refresh the Top Picks feed the first time that tab is opened.
    LaunchedEffect(store.activeTab) {
        if (featurePreview) return@LaunchedEffect
        if (store.activeTab == AgentsStore.InnerTab.TopPicks &&
            topPicksStore.loadState is LoadState.Idle
        ) {
            topPicksStore.refresh()
        }
    }

    val canCreate = entitlements.canCreateAnotherAgent(store.activeCount, store.totalCount)

    fun toggleActive(row: AgentWithPerformance) {
        val willActivate = !row.agent.isActive
        if (willActivate && store.activeCount >= AgentEntitlementsStore.MAX_CONCURRENT_ACTIVE_AGENTS) {
            activeCapAlert = true
            return
        }
        scope.launch { store.setActive(row.id, willActivate) }
    }

    fun unfollowAgent(agentId: String) {
        val userId = currentUserId
        if (userId == null) {
            followingActionError = "Sign in to unfollow agents."
            return
        }
        scope.launch {
            // Optimistic drop first so the row leaves under the finger; the
            // refresh below is the authority if the call fails.
            followedAgents.removeLocally(agentId)
            runCatchingCancellable { AgentChatService.setFollow(userId, agentId, follow = false) }
                .onFailure { followingActionError = it.message ?: "Couldn't unfollow that agent." }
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
                        followingActionError = preflight.message
                        return@launch
                    }
                }
            // The rail row carries only display columns — the full build
            // (personality + insights) needs the detail snapshot.
                val detail = graph.agentDetailStores.store(agentId)
                if (detail.snapshot?.agent == null) detail.refreshSnapshot()
                val source = detail.snapshot?.agent
                if (source == null) {
                    followingActionError = "That agent's build couldn't be loaded."
                    return@launch
                }
                copyBuildDraft = AgentCreationStore.Draft.copying(fromPublicAgent = source)
            } finally {
                copyBuildPreflightBusy = false
            }
        }
    }

    fun leadingActions(row: AgentWithPerformance) = leadingSwipeActions(
        row = row,
        isPinned = row.id in pinnedIds,
        onToggleActive = { toggleActive(row) },
        onTogglePin = { togglePin(row.id) },
        onEdit = { nav.openAgentEdit(row.id) },
        onDetails = { nav.openAgentDetail(row.id, isPublic = false) },
    )

    fun createAgent() {
        if (!canCreate) return
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        nav.openAgentCreate()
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
                Row(Modifier.weight(1f), horizontalArrangement = Arrangement.End) {
                    if (reordering) {
                        TextButton(onClick = { reordering = false }) { Text("Done") }
                    } else {
                    ToolbarButton(Icons.Outlined.Settings, "Settings") { graph.mainTab.isSettingsPresented = true }
                    ToolbarButton(Icons.Filled.Add, "Create new agent") {
                        if (canCreate) createAgent() else followingActionError = "Your current plan has no open agent slots."
                    }
                    }
                }
            }
            TabPicker(
                selected = store.activeTab,
                onSelect = {
                    store.activeTab = it
                },
            ) { onClose ->
                FilterMenuContent(
                    tab = store.activeTab,
                    sortOption = sortOption,
                    onSortOption = { sortOption = it },
                    listOnly = listOnly,
                    onListOnly = {
                        listOnly = it
                        StorePrefs.standard.edit { putBoolean(LIST_ONLY_KEY, it) }
                    },
                    leaderboardStore = leaderboardStore,
                    topPicksStore = topPicksStore,
                    onClose = onClose,
                )
            }

            when (store.activeTab) {
                AgentsStore.InnerTab.MyAgents -> MyAgentsBody(
                    store = store,
                    sortedAgents = sortedAgents(store.agents, sortOption, pinnedIds),
                    sortOption = sortOption,
                    listOnly = listOnly,
                    animationsActive = animationsActive,
                    pinnedIds = pinnedIds,
                    unreadToken = unreadRefreshToken,
                    follows = followedAgents.follows,
                    reordering = reordering,
                    reportBounds = { gridBounds = it },
                    onMove = { id, delta -> savePins(movePinned(editable, id, delta)) },
                    onOpenFollowed = { nav.openAgentDetail(it, isPublic = true) },
                    onOpenDetail = { nav.openAgentDetail(it, isPublic = false) },
                    onLongPress = { pendingLongPress = it },
                    onCreate = ::createAgent,
                    onRetry = { scope.launch { store.refresh() } },
                    onRefresh = {
                        scope.launch { store.refresh() }
                        scope.launch { followedAgents.refresh() }
                    },
                    leadingActions = ::leadingActions,
                    trailingActions = { row ->
                        listOf(
                            RowSwipeAction(
                                id = "delete", title = "Delete", systemImage = "trash.fill",
                                tint = AppColors.appLoss,
                            ) { pendingDeleteId = row.id },
                        )
                    },
                )

                AgentsStore.InnerTab.Leaderboard -> AgentLeaderboard(
                    store = leaderboardStore,
                    entitlements = entitlements,
                    showsFilters = false,
                    onRowTap = { entry -> nav.openAgentDetail(entry.avatarId, isPublic = true) },
                )

                AgentsStore.InnerTab.TopPicks -> TopAgentPicksFeed(
                    store = topPicksStore,
                    favorites = topPicksFavorites,
                    showsFilters = false,
                    onAgentTap = { id -> nav.openAgentDetail(id, isPublic = true) },
                    // No public pick-detail sheet yet — open the picking agent.
                    onPickTap = { row -> nav.openAgentDetail(row.avatarId, isPublic = true) },
                )
            }
        }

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
                    nav.openAgentDetail(created.id, isPublic = false)
                },
                onCancel = { copyBuildDraft = null },
            )
        }
    }

    followingActionError?.let { message ->
        AlertDialog(
            onDismissRequest = { followingActionError = null },
            title = { Text("Error") },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = { followingActionError = null }) { Text("OK") } },
            containerColor = AppColors.appSurfaceElevated,
        )
    }

    // --- Dialogs -----------------------------------------------------------

    pendingLongPress?.let { row ->
        val owned = store.agents.any { it.id == row.id }
        LongPressActionSheet(
            agent = row,
            owned = owned,
            actions = listOfNotNull(
                if (!listOnly && row.id in pinnedIds && pinnedIds.size > 1)
                    RowSwipeAction("reorder", "Reorder", "arrow.up.arrow.down", AppColors.appPrimary) { reordering = true }
                else null
            ) + if (owned) leadingActions(row) else listOf(
                RowSwipeAction("pin", if (row.id in pinnedIds) "Unpin" else "Pin", "pin", AppColors.appPrimary) { togglePin(row.id) },
                RowSwipeAction("details", "Details", "info.circle", AppColors.appPrimary) { nav.openAgentDetail(row.id, isPublic = true) },
                RowSwipeAction("copy", "Copy", "doc.on.doc", AppColors.appPrimary) { copyFollowedAgent(row.id) },
                RowSwipeAction("unfollow", "Unfollow", "person.badge.minus", AppColors.appLoss) { unfollowAgent(row.id) },
            ),
            onToggleAutopilot = {
                scope.launch { store.setAutoGenerate(row.id, !row.agent.autoGenerate) }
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

    if (activeCapAlert) {
        AlertDialog(
            onDismissRequest = { activeCapAlert = false },
            title = { Text("Active limit reached") },
            text = {
                Text(
                    "You can have up to ${AgentEntitlementsStore.MAX_CONCURRENT_ACTIVE_AGENTS} " +
                        "agents active at once. Pause one to activate another.",
                )
            },
            confirmButton = { TextButton(onClick = { activeCapAlert = false }) { Text("OK") } },
            containerColor = AppColors.appSurfaceElevated,
        )
    }
}

// ---------------------------------------------------------------------------
// Tab picker + filter menu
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

@Composable
private fun TabPicker(
    selected: AgentsStore.InnerTab,
    onSelect: (AgentsStore.InnerTab) -> Unit,
    filterMenuContent: @Composable (onClose: () -> Unit) -> Unit,
) {
    var menuOpen by remember { mutableStateOf(false) }
    val haptics = LocalHapticFeedback.current
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Let larger type scroll horizontally without splitting a tab label.
        BoxWithConstraints(Modifier.weight(1f)) {
            Row(
                Modifier.horizontalScroll(rememberScrollState()).widthIn(min = maxWidth).selectableGroup(),
                horizontalArrangement = Arrangement.SpaceAround,
            ) {
                AgentsStore.InnerTab.entries.forEach { tab ->
                    val active = tab == selected
                    val requester = remember { BringIntoViewRequester() }
                    LaunchedEffect(active) { if (active) requester.bringIntoView() }
                    Box(
                        Modifier.bringIntoViewRequester(requester)
                            .selectable(active, role = Role.Tab, onClick = {
                                if (!active) haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                onSelect(tab)
                            })
                            .heightIn(min = 48.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            tab.label,
                            modifier = Modifier.padding(horizontal = 6.dp, vertical = 10.dp),
                            color = if (active) AppColors.appTextPrimary else AppColors.appTextSecondary,
                            fontSize = 15.sp, lineHeight = 20.sp,
                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                            textAlign = TextAlign.Center,
                        )
                        if (active) {
                            Spacer(Modifier.align(Alignment.BottomCenter).size(24.dp, 2.dp)
                                .background(AppColors.appTextPrimary, CircleShape))
                        }
                    }
                }
            }
        }
        Box {
            IconButton(onClick = { menuOpen = true }) {
                Icon(Icons.Filled.FilterList, contentDescription = "Filter", tint = AppColors.appTextPrimary)
            }
            DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                filterMenuContent { menuOpen = false }
            }
        }
    }
}

@Composable
private fun FilterMenuContent(
    tab: AgentsStore.InnerTab,
    sortOption: AgentSortOption,
    onSortOption: (AgentSortOption) -> Unit,
    listOnly: Boolean,
    onListOnly: (Boolean) -> Unit,
    leaderboardStore: LeaderboardStore,
    topPicksStore: TopAgentPicksFeedStore,
    onClose: () -> Unit,
) {
    when (tab) {
        AgentsStore.InnerTab.MyAgents -> {
            AgentSortOption.entries.forEach { opt ->
                DropdownMenuItem(
                    text = { Text(opt.label) },
                    leadingIcon = { Icon(agentSymbol(opt.icon), contentDescription = null, modifier = Modifier.size(18.dp)) },
                    trailingIcon = { if (opt == sortOption) Icon(agentSymbol("checkmark"), contentDescription = null, modifier = Modifier.size(16.dp)) },
                    onClick = { onSortOption(opt); onClose() },
                )
            }
            HorizontalDivider(color = AppColors.appBorder)
            DropdownMenuItem(
                text = { Text("List only") },
                trailingIcon = { Checkbox(checked = listOnly, onCheckedChange = null) },
                onClick = { onListOnly(!listOnly); onClose() },
            )
        }
        AgentsStore.InnerTab.Leaderboard -> {
            AgentPerformanceService.LeaderboardSortMode.entries.forEach { mode ->
                DropdownMenuItem(
                    text = { Text(mode.label) },
                    trailingIcon = { if (mode == leaderboardStore.sortMode) Icon(agentSymbol("checkmark"), contentDescription = null, modifier = Modifier.size(16.dp)) },
                    onClick = { leaderboardStore.setSortMode(mode); onClose() },
                )
            }
            HorizontalDivider(color = AppColors.appBorder)
            AgentPerformanceService.LeaderboardTimeframe.entries.forEach { tf ->
                DropdownMenuItem(
                    text = { Text(tf.label) },
                    trailingIcon = { if (tf == leaderboardStore.timeframe) Icon(agentSymbol("checkmark"), contentDescription = null, modifier = Modifier.size(16.dp)) },
                    onClick = { leaderboardStore.setTimeframe(tf); onClose() },
                )
            }
            HorizontalDivider(color = AppColors.appBorder)
            DropdownMenuItem(
                text = { Text("10+ picks only") },
                trailingIcon = {
                    Checkbox(
                        checked = leaderboardStore.excludeUnder10Picks,
                        onCheckedChange = null,
                    )
                },
                onClick = { leaderboardStore.setExcludeUnder10Picks(!leaderboardStore.excludeUnder10Picks) },
            )
        }
        AgentsStore.InnerTab.TopPicks -> {
            TopAgentPicksFeedStore.FilterMode.entries.forEach { mode ->
                DropdownMenuItem(
                    text = { Text(mode.label) },
                    trailingIcon = { if (mode == topPicksStore.filterMode) Icon(agentSymbol("checkmark"), contentDescription = null, modifier = Modifier.size(16.dp)) },
                    onClick = { topPicksStore.filterMode = mode; onClose() },
                )
            }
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

@Composable
@OptIn(ExperimentalMaterial3Api::class)
private fun MyAgentsBody(
    store: AgentsStore,
    sortedAgents: List<AgentWithPerformance>,
    sortOption: AgentSortOption,
    listOnly: Boolean,
    animationsActive: Boolean,
    pinnedIds: Set<String>,
    unreadToken: Int,
    follows: List<FollowedAgentsStore.FollowedAgent>,
    reordering: Boolean,
    reportBounds: (androidx.compose.ui.geometry.Rect) -> Unit,
    onMove: (String, Int) -> Unit,
    onOpenFollowed: (String) -> Unit,
    onOpenDetail: (String) -> Unit,
    onLongPress: (AgentWithPerformance) -> Unit,
    onCreate: () -> Unit,
    onRetry: () -> Unit,
    onRefresh: () -> Unit,
    leadingActions: (AgentWithPerformance) -> List<RowSwipeAction>,
    trailingActions: (AgentWithPerformance) -> List<RowSwipeAction>,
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
    val roster = agentRoster(sortedAgents, follows, useRows, null, pinnedIds.toList())
    var mineOpen by rememberSaveable { mutableStateOf(true) }
    var followingOpen by rememberSaveable { mutableStateOf(true) }
    val listState = rememberLazyListState()
    LaunchedEffect(reordering) { if (reordering) listState.scrollToItem(0) }
    var officeExpanded by rememberSaveable { mutableStateOf(false) }
    // Seen state lives in SharedPreferences. Re-read after a detail visit.
    val unread = remember(sortedAgents, unreadToken) {
        sortedAgents.filter { AgentPicksSeenStore.hasUnread(it.id, it.agent.lastGeneratedAt) }
            .mapTo(mutableSetOf()) { it.id }
    }
    val pull = rememberPullToRefreshState()
    val tickets = appGraph().homeFeed.agentPicks
    val latestPicks = remember(tickets) {
        tickets.filter { it.result == com.wagerproof.core.models.AgentPick.PickResultStatus.PENDING }
            .groupBy { it.avatarId.lowercase() }.mapValues { (_, picks) -> picks.maxOf { it.createdAt } }
    }
    val refreshing = state is LoadState.Loading && !empty
    PullToRefreshBox(
        isRefreshing = refreshing,
        onRefresh = onRefresh,
        state = pull,
        modifier = Modifier.fillMaxSize().imePadding(),
        indicator = {
            // Keep drag feedback native. Once released, leave every face visible.
            if (refreshing) {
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
            contentPadding = PaddingValues(top = 12.dp, bottom = 96.dp),
        ) {
            when (bodyMode) {
                MyAgentsBodyMode.INITIAL_LOADING, MyAgentsBodyMode.FAILED_EMPTY -> {
                    item("roster-status") {
                        Column(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            AgentStatusGlyph(blocked = bodyMode == MyAgentsBodyMode.FAILED_EMPTY)
                            if (state is LoadState.Failed) ErrorState(message = state.message, onRetry = onRetry)
                            else AgentRosterShimmer(showFeatured = !useRows)
                        }
                    }
                }
                else -> {
                    if (roster.featured.isNotEmpty()) {
                        item("featured") {
                            BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 10.dp)
                                .onGloballyPositioned { reportBounds(it.boundsInRoot()) }) {
                                val columns = if (maxWidth >= 700.dp) 6 else 3
                                val width = maxWidth / columns
                                val height = if (roster.featured.size > 3) 136.dp else 156.dp
                                val rowCount = (roster.featured.size + columns - 1) / columns
                                Spacer(Modifier.height(height * rowCount))
                                roster.featured.forEachIndexed { index, row ->
                                    key(row.id) {
                                        val follow = follows.find { it.avatarId == row.id }
                                        var drag by remember { mutableStateOf(androidx.compose.ui.geometry.Offset.Zero) }
                                        val pinClock = LocalAgentClock.current
                                        val move by androidx.compose.runtime.rememberUpdatedState(onMove)
                                        RosterAgent(
                                            row = row, unread = follow?.let { hasUnreadPicks(it, unreadToken) } ?: (row.id in unread),
                                            followed = follow != null, compactPins = roster.featured.size > 3,
                                            sortOption = sortOption, featured = true, latestPick = latestPicks[row.id.lowercase()],
                                            onTap = if (reordering) null else { { if (follow == null) onOpenDetail(row.id) else onOpenFollowed(row.id) } },
                                            onLongPress = { onLongPress(row) },
                                            modifier = Modifier.width(width).height(height)
                                                .zIndex(if (drag == androidx.compose.ui.geometry.Offset.Zero) 0f else 1f)
                                                .offset(width * (index % columns), height * (index / columns))
                                                .offset { androidx.compose.ui.unit.IntOffset(drag.x.roundToInt(), drag.y.roundToInt()) }
                                                .graphicsLayer {
                                                    val t = if (reordering) pinClock.time.longValue else -1L
                                                    rotationZ = if (t < 0 || drag != androidx.compose.ui.geometry.Offset.Zero) 0f
                                                        else 2.2f * kotlin.math.sin(t / 1000f * (26 + index % 3) + index * 2.1f)
                                                }
                                                .pointerInput(row.id, index, columns, rowCount, reordering) {
                                                    if (!reordering) return@pointerInput
                                                    detectDragGestures(
                                                        onDragCancel = { drag = androidx.compose.ui.geometry.Offset.Zero },
                                                        onDragEnd = {
                                                            val col = (index % columns + (drag.x / size.width).roundToInt()).coerceIn(0, columns - 1)
                                                            val targetRow = (index / columns + (drag.y / size.height).roundToInt()).coerceIn(0, rowCount - 1)
                                                            move(row.id, targetRow * columns + col - index)
                                                            drag = androidx.compose.ui.geometry.Offset.Zero
                                                        },
                                                    ) { change, amount -> change.consume(); drag += amount }
                                                },
                                        )
                                    }
                                }
                            }
                        }
                    }
                    item("mine-header") { RosterHeader("My Agents", roster.rows.size, mineOpen) { mineOpen = !mineOpen } }
                    if (mineOpen) items(roster.rows, key = { it.id }) { row ->
                        AgentSwipeRow(
                            leadingActions = leadingActions(row),
                            trailingActions = trailingActions(row),
                            modifier = Modifier.animateItem().padding(horizontal = 18.dp),
                        ) {
                            RosterAgent(
                                row = row, unread = row.id in unread, pinned = row.id in pinnedIds, sortOption = sortOption,
                                latestPick = latestPicks[row.id.lowercase()],
                                onTap = { onOpenDetail(row.id) }, onLongPress = { onLongPress(row) },
                            )
                        }
                    }
                    if (mineOpen && empty) item { EmptyState(onCreate = onCreate) }
                    item("following-header") {
                        RosterHeader("Following", roster.following.size, followingOpen) { followingOpen = !followingOpen }
                    }
                    if (followingOpen) {
                        if (follows.isEmpty()) item {
                            Text("Follow agents on the leaderboard to see them here.", color = AppColors.appTextSecondary,
                                modifier = Modifier.padding(horizontal = 18.dp, vertical = 8.dp))
                        }
                        items(roster.following, key = { "follow-" + it.avatarId }) { follow ->
                            RosterAgent(
                                row = follow.agentWithPerformance, followed = true, pinned = follow.avatarId in pinnedIds,
                                unread = hasUnreadPicks(follow, unreadToken), modifier = Modifier.padding(horizontal = 18.dp),
                                onTap = { onOpenFollowed(follow.avatarId) },
                                onLongPress = { onLongPress(follow.agentWithPerformance) },
                            )
                        }
                    }
                    if (!empty) {
                        item("office") {
                            OfficeDisclosure(
                                agents = store.agents, animationsActive = animationsActive,
                                expanded = officeExpanded, onToggle = { officeExpanded = !officeExpanded },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun OfficeDisclosure(
    agents: List<AgentWithPerformance>,
    animationsActive: Boolean,
    expanded: Boolean,
    onToggle: () -> Unit,
) {
    Column(Modifier.padding(horizontal = 18.dp)) {
        Row(
            Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onToggle)
                .semantics { stateDescription = if (expanded) "Expanded" else "Collapsed" }
                .padding(vertical = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(Icons.Outlined.Business, null, Modifier.size(20.dp), tint = AppColors.appTextSecondary)
            Text("Agent HQ", fontSize = 15.sp, fontWeight = FontWeight.Medium, color = AppColors.appTextSecondary)
            Spacer(Modifier.weight(1f))
            Text("${agents.count { it.agent.isActive }} active", fontSize = 14.sp, color = AppColors.appTextSecondary)
            Icon(
                if (expanded) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore,
                contentDescription = null, tint = AppColors.appTextSecondary,
            )
        }
        if (expanded) {
            val requester = remember { BringIntoViewRequester() }
            Box(Modifier.bringIntoViewRequester(requester)) { OfficeHero(agents, animationsActive) }
            LaunchedEffect(requester) { requester.bringIntoView() }
        }
    }
}

@Composable
private fun OfficeHero(agents: List<AgentWithPerformance>, isActive: Boolean) {
    Box {
        AgentsOfficeHero(agents = agents, isActive = isActive, modifier = Modifier.fillMaxWidth())
        AgentHQStatusPill(Modifier.align(Alignment.TopStart).padding(10.dp))
        AgencyStatsPill(agents = agents, modifier = Modifier.align(Alignment.TopEnd).padding(10.dp))
    }
}

@Composable
private fun AgentHQStatusPill(modifier: Modifier = Modifier) {
    // Reads the office's OWN persisted toggle through the shared observable, so
    // tapping its Auto/Day/Night chip flips this label too. A keyless `remember`
    // over a different prefs file used to latch whatever was true at first
    // composition (iOS reads the same @AppStorage per render — AgentsView:929-954).
    val night = pixelOfficeIsNight(rememberPixelOfficeTimeMode())
    Row(
        modifier
            .liquidGlassBackground(CircleShape)
            .padding(horizontal = 11.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(6.dp).clip(CircleShape).background(Color(0xFF22C55E)))
        Spacer(Modifier.width(5.dp))
        Text(
            "Agent HQ — ${if (night) "Night Shift" else "Live"}",
            fontSize = 11.sp,
            fontWeight = FontWeight.Bold,
            color = Color.White,
        )
    }
}

// ---------------------------------------------------------------------------
// Empty / error states
// ---------------------------------------------------------------------------

@Composable
private fun EmptyState(onCreate: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(top = 96.dp, bottom = 36.dp),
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
 * confirmation the caller wired up.
 */
@Composable
internal fun AgentSwipeRow(
    leadingActions: List<RowSwipeAction>,
    trailingActions: List<RowSwipeAction>,
    modifier: Modifier = Modifier,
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
    val maxTrailingPx = if (trailingActions.isEmpty()) 0f else maxOf(trailingWidthPx, rowWidthPx)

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
                            val fullSwipe = rowWidthPx > 0f &&
                                trailingActions.isNotEmpty() &&
                                v <= -rowWidthPx * FULL_SWIPE_FRACTION
                            scope.launch {
                                when {
                                    fullSwipe -> {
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
            systemImage = if (isPinned) "pin.slash.fill" else "pin.fill",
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
        Icon(if (expanded) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore,
            if (expanded) "Collapse" else "Expand", tint = AppColors.appTextSecondary)
    }
}
