package com.wagerproof.app.features.agents

import android.Manifest
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.windowInsetsBottomHeight
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.components.AgentDetailAction
import com.wagerproof.app.features.agents.components.AgentGenerationCard
import com.wagerproof.app.features.agents.components.AgentPickFocusView
import com.wagerproof.app.features.agents.components.AgentPickPayloadAuditWidget
import com.wagerproof.app.features.agents.components.PickHistorySheet
import com.wagerproof.app.features.agents.sheets.AgentRunSummaryRow
import com.wagerproof.app.features.agents.sheets.AutoPilotBottomSheet
import com.wagerproof.app.features.agents.sheets.RegenerateBottomSheet
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentPickAuditPayload
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.services.NotificationService
import com.wagerproof.core.stores.AgentDetailStore
import com.wagerproof.core.stores.AgentEntitlementsStore
import com.wagerproof.core.stores.AgentPicksSeenStore
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.LoadState
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch

internal val AgentDetailBase = AppColors.appSurface

@Composable
fun AgentDetailScreen(agentId: String, isPublic: Boolean, modifier: Modifier = Modifier) {
    if (isPublic) {
        PublicAgentDetailScreen(agentId, modifier)
    } else {
        TieredAccessGate(SubscriptionTier.PRO, "Agent Picks") {
            AgentMotionProvider(enabled = !LocalFeatureGatePreview.current) {
                OwnerAgentDetail(agentId, modifier)
            }
        }
    }
}

@Composable
private fun OwnerAgentDetail(agentId: String, modifier: Modifier) {
    val graph = appGraph()
    val auth = graph.auth
    val proAccess = graph.proAccess
    val nav = LocalAppNavigator.current
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    var notificationDeniedAlert by remember { mutableStateOf(false) }
    // Bridges the launcher's callback (fires later, off the composition that
    // requested it) back to the suspend call the AutoPilot sheet is awaiting —
    // without this, onEnableNotifications returns the instant .launch() fires
    // and the sheet's busy spinner clears before the OS dialog is even answered.
    val pendingPermissionResult = remember { mutableStateOf<CompletableDeferred<Boolean>?>(null) }

    // POST_NOTIFICATIONS runtime request (Android 13+) for the AutoPilot sheet's
    // notifications card — mirrors SettingsScreen's launcher (the store only
    // reads the OS status; the actual request must come from the UI).
    val notificationPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        scope.launch {
            graph.settings.refreshNotificationPermission()
            if (granted) {
                (auth.phase as? AuthStore.Phase.Authenticated)?.userId?.let { graph.settings.enableNotifications(it) }
            } else {
                notificationDeniedAlert = true
            }
        }
        pendingPermissionResult.value?.complete(granted)
        pendingPermissionResult.value = null
    }
    LaunchedEffect(Unit) { graph.settings.refreshNotificationPermission() }

    val entitlements = AgentEntitlementsStore(proAccess)
    // App-scoped, NOT remembered: a generation run polls for minutes and must
    // survive this screen being disposed by a back-press or tab switch (AND-082).
    val store = remember(agentId) { graph.agentDetailStores.store(agentId) }
    // The app-graph store, NOT a local one: PickHistoryFolder presents through the
    // singleton, so a second instance here could hold a divergent selected pick.
    val auditStore = graph.agentPickAudit

    var showHistorySheet by remember { mutableStateOf(false) }
    var showRegenSheet by remember { mutableStateOf(false) }
    var showAutoPilotSheet by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    val snackbarHostState = remember { SnackbarHostState() }
    var focusStartIndex by remember { mutableStateOf<Int?>(null) }
    var focusPrintIntro by remember { mutableStateOf(false) }
    var lastGenerationResultItems by remember { mutableStateOf<List<AgentBetItem>>(emptyList()) }
    var pendingDeleteItem by remember { mutableStateOf<AgentBetItem?>(null) }
    var isRefreshing by remember { mutableStateOf(false) }

    val currentUserId = (auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase()
    // A locally selected shape may still be awaiting the account-scoped retry.
    val agent: Agent? = store.snapshot?.agent?.let { remote ->
        val local = if (remote.spriteIndexOverride == null && remote.userId.equals(currentUserId, true)) {
            graph.agents.agents.firstOrNull { it.id == remote.id }?.agent?.spriteIndexOverride
        } else null
        if (local != null) remote.copy(spriteIndexOverride = local) else remote
    }
    val isOwnAgent = store.isVisualFixture || (currentUserId != null && agent?.userId?.lowercase() == currentUserId)
    val canViewPicks = entitlements.canViewAgentPicks
    val canSeePicks = canViewPicks || isOwnAgent
    val canRegenerate = if (!canViewPicks) entitlements.isAdmin else store.regenerationsRemaining() > 0
    val agentTint = agent?.let { AgentColorPalette.primary(it.avatarColor) } ?: AppColors.brandGreenBright
    val isAnyGenerating = store.isGenerating || store.isGenerationRequested
    // The weekly pass hogs the agent: while it runs, a daily regenerate must stay
    // blocked even though the daily quota still has runs left (iOS AgentDetailView:175).
    val isWeeklyGenerating = store.isGenerating &&
        store.generatingWindow == AgentDetailStore.GenerationWindow.Week
    val hasFootball = agent?.preferredSports?.any {
        it == com.wagerproof.core.models.AgentSport.NFL || it == com.wagerproof.core.models.AgentSport.CFB
    } == true
    val canGenerateWeekly = (canViewPicks || entitlements.isAdmin) &&
        store.weeklyGenerationsRemaining() > 0 &&
        agent?.personalityParams?.weeklyParlayEnabled == true &&
        hasFootball

    fun markPicksSeen() {
        if (store.isVisualFixture) return
        val newest = store.activeBetItems.mapNotNull { it.createdAt.ifEmpty { null } }.maxOrNull()
        val upTo = listOfNotNull(newest, agent?.lastGeneratedAt).maxOrNull()
        AgentPicksSeenStore.markSeen(agentId, upTo)
    }

    fun maybeAutoplayUnreadPicks() {
        if (!canSeePicks || focusStartIndex != null || isAnyGenerating) return
        val items = store.activeBetItems
        val newest = items.mapNotNull { it.createdAt.ifEmpty { null } }.maxOrNull()
        if (newest == null) {
            markPicksSeen()
            return
        }
        if (AgentPicksSeenStore.hasUnread(agentId, newest)) {
            lastGenerationResultItems = items
            focusPrintIntro = true
            focusStartIndex = 0
        }
        markPicksSeen()
    }

    // Fire-and-forget: the run lives on the app-scoped store, not on this
    // composition's scope, so it keeps polling (and still posts the "picks are
    // ready" notification) if the user backs out or switches tabs mid-run.
    // Outcome arrives via the store.generationCompletions effect below.
    fun startGeneration() {
        if (!store.isVisualFixture) store.startGeneration(includeWeekly = canGenerateWeekly)
    }

    fun finishFocusPresentation() {
        val viewedFreshGeneration = focusPrintIntro && lastGenerationResultItems.isNotEmpty()
        focusStartIndex = null
        focusPrintIntro = false
        // The audit store is app-scoped now, so leaving it presented would hand a
        // stale sheet to the next surface that reads it (PickHistoryFolder).
        auditStore.dismiss()
        if (viewedFreshGeneration && !store.isVisualFixture) {
            graph.reviewPrompts.recordGeneratedPicksViewed()
        }
    }

    suspend fun refreshDetail() {
        if (store.isVisualFixture) return
        isRefreshing = true
        try {
            store.refreshSnapshot()
            if (canSeePicks) {
                store.loadHistory(isOwner = isOwnAgent)
                store.loadPerformancePicks(isOwner = isOwnAgent)
            }
        } finally {
            isRefreshing = false
        }
    }

    // Sole loader — re-runs when picks-visibility / ownership / user identity flip.
    val historyReloadKey = "$agentId-$canSeePicks-$isOwnAgent-${currentUserId ?: ""}"
    LaunchedEffect(agentId) {
        if (!store.isVisualFixture) graph.reviewPrompts.recordAgentDetailViewed(agentId)
    }
    LaunchedEffect(historyReloadKey) {
        if (store.isVisualFixture) return@LaunchedEffect
        // The store is app-scoped, so `snapshot` usually survives from a previous
        // visit — re-fetch on entry rather than showing stale picks. Skipped while
        // a run is live: that poll owns the snapshot until it finishes.
        if (!store.hasRunInFlight) store.refreshSnapshot()
        if (canSeePicks) {
            store.loadHistory(isOwner = isOwnAgent)
            store.loadPerformancePicks(isOwner = isOwnAgent)
        }
        store.startResumeIfNeeded()
        maybeAutoplayUnreadPicks()
    }

    // React to a run FINISHING while we happen to be on screen. Seeded from the
    // store's current value so re-entering after an off-screen completion doesn't
    // replay the printer overlay — `maybeAutoplayUnreadPicks` owns that case.
    var seenCompletions by remember(agentId) { mutableStateOf(store.generationCompletions) }
    LaunchedEffect(store.generationCompletions) {
        if (store.generationCompletions == seenCompletions) return@LaunchedEffect
        seenCompletions = store.generationCompletions
        val failure = store.lastGenerationError
        failure?.let { errorMessage = it }
        val fresh = store.activeBetItems
        // Only a SUCCESSFUL run earns the printer cinematic (iOS reveals inside the
        // `succeeded` branch). Otherwise a failed run replays the whole reveal over
        // pre-existing picks while the error dialog sits on top of it.
        if (failure == null && fresh.isNotEmpty()) {
            lastGenerationResultItems = fresh
            focusPrintIntro = true
            focusStartIndex = 0
        } else if (failure == null && fresh.isEmpty()) {
            snackbarHostState.showSnackbar("No picks to display for today or this week.")
        }
        markPicksSeen()
    }

    Box(modifier.fillMaxSize().background(AgentDetailBase)) {
        if (agent == null) {
            AgentDetailStateScaffold {
                val load = store.snapshotLoadState
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    AgentStatusGlyph(blocked = load is LoadState.Failed)
                    if (load is LoadState.Failed) {
                        Spacer(Modifier.height(12.dp))
                        Text("Couldn't load this agent", color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                        Spacer(Modifier.height(4.dp))
                        Text(load.message, color = AppColors.appTextSecondary, fontSize = 13.sp)
                        androidx.compose.material3.TextButton(onClick = { scope.launch { refreshDetail() } }) { Text("Try Again") }
                    }
                }
            }
        } else {
            AgentDetailScaffold(
                agent = agent, store = store, public = false, userId = currentUserId,
                canSeePicks = canSeePicks, accent = agentTint, isRefreshing = isRefreshing,
                onRefresh = { scope.launch { refreshDetail() } },
                onHistory = { showHistorySheet = true },
                onTapItem = { idx -> focusPrintIntro = false; focusStartIndex = idx },
                onSettings = { nav.openAgentEdit(agentId) },
                controls = {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (isOwnAgent) {
                            AgentDetailAction("Autopilot", Icons.Outlined.Bolt, { showAutoPilotSheet = true },
                                Modifier.weight(1f), active = agent.autoGenerate)
                        }
                        if (canSeePicks && store.activeBetItems.isNotEmpty()) {
                            val remaining = store.regenerationsRemaining()
                            AgentDetailAction(
                                "Regenerate · $remaining", if (canRegenerate) Icons.Outlined.Refresh else Icons.Outlined.Lock,
                                { showRegenSheet = true }, Modifier.weight(1f), enabled = !isAnyGenerating,
                            )
                        }
                    }
                },
                generation = {
                    AgentGenerationCard(
                        spriteIndex = agent.spriteIndex, accent = agentTint,
                        state = if (store.isGenerating) store.liveRunState else null,
                        isGenerating = isAnyGenerating, canGenerate = canRegenerate,
                        lockedLabel = when {
                            !canViewPicks -> "Generate Picks Locked"
                            isWeeklyGenerating -> "Agent is busy…"
                            store.regenerationsRemaining() == 0 -> "Daily limit reached"
                            else -> "Generate Today's Picks"
                        },
                        conclusion = noPicksConclusion(store), onGenerate = ::startGeneration,
                        remaining = store.regenerationsRemaining(), includesWeekly = canGenerateWeekly,
                        weekly = isWeeklyGenerating,
                        modifier = Modifier.padding(horizontal = 20.dp),
                    )
                },
            )
        }

        SnackbarHost(
            snackbarHostState,
            Modifier
                .align(Alignment.TopCenter)
                .windowInsetsPadding(WindowInsets.statusBars)
                .padding(top = 8.dp),
        )

        // Full-screen focus / printer overlay.
        focusStartIndex?.let { start ->
            // The printer reveal freezes lastGenerationResultItems' order, but a ticket
            // deleted mid-overlay must still disappear — filter the snapshot against the
            // live store by id instead of trusting it outright.
            val items = if (focusPrintIntro) {
                val liveIds = store.activeBetItems.mapTo(HashSet()) { it.id }
                lastGenerationResultItems.filter { it.id in liveIds }
            } else {
                store.activeBetItems
            }
            AgentPickFocusView(
                agent = agent,
                items = items,
                accent = agentTint,
                startIndex = start,
                printIntro = focusPrintIntro,
                onAudit = { pick -> auditStore.present(pick) },
                onDelete = if (isOwnAgent) ({ item -> pendingDeleteItem = item }) else null,
                onClose = ::finishFocusPresentation,
            )
        }
    }

    // --- Sheets --------------------------------------------------------------

    // Scoped to the focus overlay, which is this screen's ONLY audit presenter (iOS
    // hangs the same sheet off the fullScreenCover). PickHistoryFolder renders its own
    // sheet from the shared store, so an unscoped one here would double up — also gate on
    // the history sheet being closed, since a generation can complete (arming the focus
    // overlay's audit) while the history sheet is still the one on screen.
    if (focusStartIndex != null && auditStore.isPresented && !showHistorySheet) {
        auditStore.selectedPick?.let { pick ->
            AgentPickPayloadAuditSheet(pick = pick, payload = auditStore.payload, onDismiss = { auditStore.dismiss() })
        }
    }

    if (showHistorySheet) {
        PickHistorySheet(
            items = store.fullBetHistory,
            agentName = agent?.name ?: "Agent",
            agentColor = agentTint,
            onDismiss = { showHistorySheet = false },
        )
    }

    if (showRegenSheet) {
        RegenerateBottomSheet(
            remaining = store.regenerationsRemaining(),
            maxDaily = 3,
            accent = agentTint,
            canRegenerate = canRegenerate && !isWeeklyGenerating,
            onRequest = { showRegenSheet = false; startGeneration() },
            onDismiss = { showRegenSheet = false },
        )
    }

    if (showAutoPilotSheet) {
        val recentRuns = remember(store.performancePicks, store.todaysPicks, store.todaysGenerationRun) {
            val seen = HashSet<String>()
            val merged = (store.performancePicks + store.todaysPicks).filter { seen.add(it.id) }
            AgentRunSummaryRow.derive(picks = merged, todaysRun = store.todaysGenerationRun, todayStr = AgentRunSummaryRow.todayString())
        }
        AutoPilotBottomSheet(
            agentName = agent?.name ?: "This agent",
            accent = agentTint,
            canUseAutopilot = entitlements.canUseAutopilot,
            remaining = store.regenerationsRemaining(),
            maxDaily = 3,
            initialAutoOn = agent?.autoGenerate ?: false,
            initialTime = agent?.autoGenerateTime ?: "09:00",
            initialTimezone = agent?.autoGenerateTimezone ?: "America/New_York",
            notificationsEnabled = graph.settings.notificationPermission.isEnabled,
            recentRuns = recentRuns,
            onSetAuto = { value -> store.setAutoGenerate(value) },
            onSaveTime = { time, tz -> store.setAutoGenerateTime(time, tz) },
            onEnableNotifications = {
                val granted = NotificationService.permissionStatus() == NotificationService.PermissionStatus.GRANTED
                when {
                    granted -> currentUserId?.let { graph.settings.enableNotifications(it) }
                    Build.VERSION.SDK_INT >= 33 -> {
                        // Await the launcher's callback so the sheet's busy spinner stays up
                        // for the actual duration of the OS permission dialog.
                        val deferred = CompletableDeferred<Boolean>()
                        pendingPermissionResult.value = deferred
                        notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                        deferred.await()
                    }
                    else -> {
                        // Pre-13: nothing to request at runtime — blocked at the
                        // channel level, so send the user to system settings.
                        notificationDeniedAlert = true
                    }
                }
            },
            onDismiss = { showAutoPilotSheet = false },
        )
    }

    if (notificationDeniedAlert) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { notificationDeniedAlert = false },
            title = { Text("Notifications Disabled") },
            text = { Text("Push notifications are blocked. Open Settings to enable them.") },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = {
                    notificationDeniedAlert = false
                    val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    runCatching { context.startActivity(intent) }
                }) { Text("Open Settings") }
            },
            dismissButton = {
                androidx.compose.material3.TextButton(onClick = { notificationDeniedAlert = false }) { Text("Cancel") }
            },
            containerColor = AppColors.appSurfaceElevated,
        )
    }

    errorMessage?.let { msg ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { errorMessage = null },
            title = { Text("Error") },
            text = { Text(msg) },
            confirmButton = { androidx.compose.material3.TextButton(onClick = { errorMessage = null }) { Text("OK") } },
            containerColor = AppColors.appSurfaceElevated,
        )
    }

    pendingDeleteItem?.let { item ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { pendingDeleteItem = null },
            title = { Text(if (item is AgentBetItem.Parlay) "Delete this parlay?" else "Delete this pick?") },
            text = { Text("It will be removed from ${agent?.name ?: "this agent"}'s record.") },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = {
                    pendingDeleteItem = null
                    // The focus overlay stays up on the remaining plays — deleting one
                    // ticket shouldn't eject the user from the pager (iOS:230-236).
                    scope.launch {
                        if (!store.deleteBetItem(item)) errorMessage = store.lastDeleteError
                    }
                }) { Text("Delete", color = AppColors.appLoss) }
            },
            dismissButton = {
                androidx.compose.material3.TextButton(onClick = { pendingDeleteItem = null }) { Text("Cancel") }
            },
            containerColor = AppColors.appSurfaceElevated,
        )
    }
}

@Composable
internal fun AgentDetailStateScaffold(content: @Composable () -> Unit) {
    Column(Modifier.fillMaxSize().background(AgentDetailBase)) {
        AgentDetailTopBar()
        Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) { content() }
        Spacer(Modifier.windowInsetsBottomHeight(WindowInsets.navigationBars))
    }
}

/** Modal wrapper around [AgentPickPayloadAuditWidget] (iOS `AgentPickPayloadAuditSheet`). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AgentPickPayloadAuditSheet(pick: AgentPick, payload: AgentPickAuditPayload, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = AgentDetailBase) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp)) {
            Text("Pick Audit", color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(12.dp))
            AgentPickPayloadAuditWidget(pick = pick, payload = payload)
            Spacer(Modifier.height(24.dp))
        }
    }
}

internal fun isHistoryLoading(store: AgentDetailStore): Boolean =
    store.historyLoadState is LoadState.Loading || store.performanceLoadState is LoadState.Loading

/** First-load skeleton gate: empty perf + idle/loading = still settling. */
internal fun isPerformanceSettling(store: AgentDetailStore): Boolean {
    if (store.performancePicks.isNotEmpty() || store.performanceParlays.isNotEmpty()) return false
    return when (store.performanceLoadState) {
        is LoadState.Idle, is LoadState.Loading -> true
        else -> false
    }
}

internal fun noPicksConclusion(store: AgentDetailStore): String? {
    val run = store.todaysGenerationRun ?: return null
    if (run.picksGenerated != 0) return null
    if (run.noGames) return "No games were available in this agent's preferred sports today."
    if (run.weakSlate) return "This agent skipped today because the slate was too weak for its settings."
    return run.slateNote ?: "The agent completed its analysis and passed on the slate."
}
