package com.wagerproof.app.features.agents

import com.wagerproof.core.services.AnalyticsService

import android.Manifest
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.windowInsetsBottomHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.components.AgentAutopilotControl
import com.wagerproof.app.features.agents.components.AgentGenerationCard
import com.wagerproof.app.features.agents.components.AgentPausedLabel
import com.wagerproof.app.features.agents.components.AgentPickFeedbackCard
import com.wagerproof.app.features.agents.components.AgentPickPayloadAuditWidget
import com.wagerproof.app.features.agents.components.AgentTicketFocus
import com.wagerproof.app.features.agents.components.PickHistorySheet
import com.wagerproof.app.features.agents.components.ProfileLoading
import com.wagerproof.app.features.agents.sheets.AgentRunSummaryRow
import com.wagerproof.app.features.agents.sheets.AgentSharePreview
import com.wagerproof.app.features.agents.sheets.AgentShareSheet
import com.wagerproof.app.features.agents.sheets.AutoPilotBottomSheet
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentPickAuditPayload
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.services.NotificationService
import com.wagerproof.core.stores.AgentDetailStore
import com.wagerproof.core.stores.AgentDetailStore.DailyReviewState
import com.wagerproof.core.stores.AgentEntitlementsStore
import com.wagerproof.core.stores.AgentPicksSeenStore
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.LoadState
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal val AgentDetailBase = AppColors.appSurface

@Composable
fun AgentDetailScreen(agentId: String, isPublic: Boolean, modifier: Modifier = Modifier) {
    LaunchedEffect(agentId) {
        AnalyticsService.track("Agent Profile Opened", mapOf("agent_id" to agentId,
            "relationship" to if (isPublic) "public" else "own"))
    }
    if (isPublic) {
        PublicAgentDetailScreen(agentId, modifier)
    } else {
        AgentMotionProvider(enabled = !LocalFeatureGatePreview.current) {
            OwnerAgentDetail(agentId, modifier)
        }
    }
}

/** How the last review seen on this page ended, when it left no new tickets. */
internal enum class ReviewOutcome { Passed, Failed, Delayed }

/** A dialog's title and text. */
internal class AgentNotice(val title: String, val text: String)

/**
 * What a finished run left behind. [previousIds] and [previousRun] were read
 * before it started, so tickets that were already live are never called new.
 */
internal class ReviewResult(val fresh: Set<String>, val outcome: ReviewOutcome?, val note: String?) {
    companion object {
        fun of(
            liveIds: Set<String>, previousIds: Set<String>, run: String?, previousRun: String?, passedToday: Boolean,
            startedByOwner: Boolean, stillRunning: Boolean, timedOut: Boolean, error: String?,
        ): ReviewResult {
            val fresh = liveIds - previousIds
            // The daily pass can land and the weekly parlay check after it fail.
            // Report both instead of hiding either.
            val landed = fresh.isNotEmpty() || (run != null && run != previousRun)
            return when {
                error != null && !landed -> ReviewResult(emptySet(), if (timedOut) ReviewOutcome.Delayed else ReviewOutcome.Failed, error)
                stillRunning && !landed -> ReviewResult(emptySet(), ReviewOutcome.Delayed, null)
                else -> ReviewResult(
                    fresh,
                    // An automatic run that left no record has nothing to report.
                    if (fresh.isEmpty() && (startedByOwner || passedToday)) ReviewOutcome.Passed else null,
                    error?.let { "The weekly parlay check didn’t finish. $it" },
                )
            }
        }
    }
}

/** What the page shows for today, from the run in progress down to the store's own state. */
internal fun ownerReviewMode(
    generating: Boolean, state: DailyReviewState, outcome: ReviewOutcome?, canReview: Boolean,
    noGames: Boolean = false, weakSlate: Boolean = false,
): AgentReviewMode {
    if (generating) return AgentReviewMode.Reviewing
    // A slow run stays "delayed" even though the server still lists it as live.
    if (outcome != null && (state != DailyReviewState.Running || outcome == ReviewOutcome.Delayed)) {
        return when (outcome) {
            ReviewOutcome.Passed -> AgentReviewMode.Passed(noGames, weakSlate)
            ReviewOutcome.Failed -> AgentReviewMode.Failed
            ReviewOutcome.Delayed -> AgentReviewMode.Delayed
        }
    }
    return when (state) {
        DailyReviewState.Tickets -> AgentReviewMode.Tickets
        DailyReviewState.Passed -> AgentReviewMode.Passed(noGames, weakSlate)
        DailyReviewState.Reviewed -> AgentReviewMode.Reviewed
        DailyReviewState.Ready -> AgentReviewMode.Ready(canReview)
        DailyReviewState.Running -> AgentReviewMode.Reviewing
        DailyReviewState.Loading -> AgentReviewMode.Loading
        DailyReviewState.Unavailable -> AgentReviewMode.Unavailable
    }
}

/** Another agent-page visit, or the scheduler, can finish a run without a handle to follow. */
private const val FOLLOW_POLL_MS = 10_000L
private const val MAX_FOLLOW_POLLS = 72

@Composable
private fun OwnerAgentDetail(agentId: String, modifier: Modifier) {
    val graph = appGraph()
    val auth = graph.auth
    val nav = LocalAppNavigator.current
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val featurePreview = LocalFeatureGatePreview.current

    val entitlements = AgentEntitlementsStore(graph.proAccess)
    // App-scoped, NOT remembered: a generation run polls for minutes and must
    // survive this screen being disposed by a back-press or tab switch (AND-082).
    val store = remember(agentId) { graph.agentDetailStores.store(agentId) }
    // Neither the blurred paywall preview nor a fixture may reach the network.
    val offline = featurePreview || store.isVisualFixture

    var showHistorySheet by remember { mutableStateOf(false) }
    var showAutoPilotSheet by remember { mutableStateOf(false) }
    var sharing by remember { mutableStateOf<AgentSharePreview?>(null) }
    var notice by remember { mutableStateOf<AgentNotice?>(null) }
    // Fixed at the tap, so a refresh can't move the page under the reader.
    var focus by remember { mutableStateOf<Pair<List<AgentBetItem>, Int>?>(null) }
    var isRefreshing by remember { mutableStateOf(false) }
    var refreshCount by remember { mutableIntStateOf(0) }
    /** A fresh result counts as viewed once, when one of its tickets opens. */
    var unreadTickets by remember(agentId) { mutableStateOf(emptySet<String>()) }
    /** The new pause state while its write is in flight. */
    var activeOverride by remember(agentId) { mutableStateOf<Boolean?>(null) }

    var outcome by remember(agentId) { mutableStateOf<ReviewOutcome?>(null) }
    var startedHere by remember(agentId) { mutableStateOf(false) }
    // What was already live when the current run began.
    var idsBefore by remember(agentId) { mutableStateOf<Set<String>?>(null) }
    var runBefore by remember(agentId) { mutableStateOf<String?>(null) }
    /** This page saw the app-open check end before the slower Home poll did. */
    var homeCheckSettled by remember(agentId) { mutableStateOf(false) }

    // --- Derived -------------------------------------------------------------

    val currentUserId = (auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase()
    val agent: Agent? = store.snapshot?.agent?.let { remote ->
        // A locally selected shape may still be awaiting the account-scoped retry.
        val sprite = if (remote.spriteIndexOverride == null && remote.userId.equals(currentUserId, true)) {
            graph.agents.agents.firstOrNull { it.id == remote.id }?.agent?.spriteIndexOverride
        } else null
        remote.copy(spriteIndexOverride = sprite ?: remote.spriteIndexOverride, isActive = activeOverride ?: remote.isActive)
    }
    val isOwnAgent = store.isVisualFixture || (currentUserId != null && agent?.userId?.lowercase() == currentUserId)
    val canViewPicks = entitlements.canViewAgentPicks
    // Owning an agent does not unlock its picks.
    val canSeePicks = canViewPicks
    val accent = agent?.let { AgentColorPalette.primary(it.avatarColor) } ?: AppColors.brandGreenBright

    val homeCheckRunning = agentId.lowercase() in graph.agentActivity.serverActiveIds
    val followingRun = store.isGenerating || store.isGenerationRequested
    val generating = followingRun || (homeCheckRunning && !homeCheckSettled)
    val isWeeklyGenerating = store.isGenerating && store.generatingWindow == AgentDetailStore.GenerationWindow.Week

    val runsLeft = if (entitlements.isAdmin) null else store.regenerationsRemaining()
    val canRegenerate = entitlements.isAdmin || (canViewPicks && runsLeft != 0)
    // Weekly parlays are NFL and CFB only.
    val hasFootball = agent?.preferredSports.orEmpty().any { it == AgentSport.NFL || it == AgentSport.CFB }
    val canGenerateWeekly = canViewPicks && agent?.personalityParams?.weeklyParlayEnabled == true && hasFootball &&
        (entitlements.isAdmin || store.weeklyGenerationsRemaining() > 0)

    val liveIds = store.activeBetItems.mapTo(HashSet()) { it.id }
    val todaysRun = store.todaysGenerationRun
    // A new result or a run started elsewhere closes the repeat-review prompt.
    var reviewOpen by remember(agentId, liveIds, todaysRun?.id, generating) { mutableStateOf(false) }
    val passedToday = todaysRun?.picksGenerated == 0
    val mode = ownerReviewMode(
        generating, store.dailyReviewState, outcome, canRegenerate,
        noGames = passedToday && todaysRun?.noGames == true, weakSlate = passedToday && todaysRun?.weakSlate == true,
    )

    // --- Actions -------------------------------------------------------------

    /** Clears the agents list's unread dot up to everything visible here. */
    fun markPicksSeen() {
        if (offline) return
        val newest = store.activeBetItems.map { it.createdAt }.filter(String::isNotEmpty).maxOrNull()
        AgentPicksSeenStore.markSeen(agentId, listOfNotNull(newest, store.snapshot?.agent?.lastGeneratedAt).maxOrNull())
    }

    /** Pass [followed] as false for a run this store never polled, so an older run's error is not read as its own. */
    fun showResult(previousIds: Set<String>, previousRun: String?, startedByOwner: Boolean, followed: Boolean = true) {
        val result = ReviewResult.of(
            liveIds = store.activeBetItems.mapTo(HashSet()) { it.id }, previousIds = previousIds,
            run = store.todaysGenerationRun?.id, previousRun = previousRun,
            passedToday = store.todaysGenerationRun?.picksGenerated == 0, startedByOwner = startedByOwner,
            stillRunning = store.activeGenerationRun != null, timedOut = store.lastRunTimedOut,
            error = store.lastGenerationError.takeIf { followed },
        )
        outcome = result.outcome
        unreadTickets = unreadTickets + result.fresh
        val note = result.note ?: return
        notice = when (result.outcome) {
            ReviewOutcome.Delayed -> AgentNotice("Still checking", note)
            ReviewOutcome.Failed -> AgentNotice("Review didn’t finish", note)
            else -> AgentNotice("Weekly parlay", note)
        }
    }

    // Fire-and-forget: the run lives on the app-scoped store, not on this
    // composition's scope, so it keeps polling (and still posts the "picks are
    // ready" notification) if the user backs out or switches tabs mid-run.
    // Outcome arrives via the store.generationCompletions effect below.
    fun startGeneration() {
        if (offline || generating || store.activeGenerationRun != null || !canRegenerate) return
        reviewOpen = false
        startedHere = true
        store.startGeneration(includeWeekly = canGenerateWeekly)
    }

    suspend fun loadHistory() = coroutineScope {
        if (canSeePicks) {
            launch { store.loadHistory(isOwner = isOwnAgent) }
            launch { store.loadPerformancePicks(isOwner = isOwnAgent) }
        }
    }

    suspend fun refresh() {
        if (offline) return
        val previousIds = store.activeBetItems.mapTo(HashSet()) { it.id }
        val previousRun = store.todaysGenerationRun?.id
        store.refreshSnapshot()
        val loaded = store.snapshotLoadState == LoadState.Loaded
        // A failed read proves nothing about what was saved.
        if (loaded && !store.isUpdatingActive) activeOverride = null
        if (outcome == ReviewOutcome.Delayed && loaded) {
            // A slow review may have finished while the owner was away.
            val run = store.todaysGenerationRun
            val finished = run != null && run.id != previousRun && run.picksGenerated == 0
            if (finished || store.activeBetItems.any { it.id !in previousIds }) {
                outcome = null
                unreadTickets = unreadTickets + store.activeBetItems.map { it.id }.filter { it !in previousIds }
            }
        }
        store.startResumeIfNeeded()
        refreshCount++
        loadHistory()
    }

    fun pullToRefresh() {
        if (isRefreshing) return
        scope.launch {
            isRefreshing = true
            try { refresh() } finally { isRefreshing = false }
        }
    }

    /**
     * Pause or resume. The schedule is left alone, so a resumed agent returns to
     * Autopilot or manual as it was.
     */
    fun setActive(value: Boolean) {
        if (offline || store.isUpdatingActive) return
        if (value && entitlements.isTierRestricted) {
            notice = AgentNotice("Upgrade to Pro", "Your plan doesn’t include active agents.")
            return
        }
        activeOverride = value
        scope.launch {
            if (!store.setActive(value)) {
                activeOverride = null
                notice = AgentNotice("Couldn’t update agent", store.lastActivationError ?: "Couldn’t update this agent. Try again.")
            } else if (store.snapshot?.agent?.isActive == value) {
                // If the follow-up refresh failed, keep showing what was saved.
                activeOverride = null
            }
        }
    }

    // --- Loading and following runs ------------------------------------------

    // Long-lived effects start before the snapshot says who owns this agent.
    val latestRefresh by rememberUpdatedState<suspend () -> Unit> { refresh() }
    val latestOwner by rememberUpdatedState(isOwnAgent)

    LaunchedEffect(agentId, offline, canSeePicks) { if (!offline && canSeePicks) graph.reviewPrompts.recordAgentDetailViewed(agentId) }

    // The first snapshot changes who can see what, which runs the loader again. It
    // should not fetch that same snapshot twice.
    var isFresh by remember(agentId, currentUserId) { mutableStateOf(false) }
    // Sole loader. Runs again when picks visibility, ownership or identity change.
    LaunchedEffect(agentId, canSeePicks, isOwnAgent, currentUserId, offline) {
        if (offline) return@LaunchedEffect
        // The store is app-scoped, so its snapshot usually survives from a previous
        // visit. Fetch again on entry instead of showing stale picks. Skipped while
        // a run is live: that poll owns the snapshot until it finishes.
        if (!isFresh && !store.hasRunInFlight) {
            store.refreshSnapshot()
            isFresh = store.snapshotLoadState == LoadState.Loaded
        }
        loadHistory()
        store.startResumeIfNeeded()
        if (canSeePicks && !store.isGenerating && !store.isGenerationRequested) {
            val tickets = store.activeBetItems
            val newest = tickets.map { it.createdAt }.filter(String::isNotEmpty).maxOrNull()
            if (AgentPicksSeenStore.hasUnread(agentId, newest)) unreadTickets = tickets.mapTo(HashSet()) { it.id }
            markPicksSeen()
        }
    }

    // Games start, schedules run and other devices finish checks while this app is
    // in the background. The first resume belongs to the loader above.
    LaunchedEffect(lifecycle, agentId, offline) {
        if (offline) return@LaunchedEffect
        var first = true
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            if (first) first = false
            else if (store.snapshot != null && !store.isGenerating && !store.isGenerationRequested) latestRefresh()
        }
    }

    // Declared before the completion effect, so a run's starting point is always set first.
    LaunchedEffect(followingRun) {
        if (followingRun) {
            outcome = null
            idsBefore = store.activeBetItems.mapTo(HashSet()) { it.id }
            runBefore = store.todaysGenerationRun?.id
        }
    }
    // Reports a run that finishes while this page is open. Seeded from the store, so
    // coming back after an off-screen finish does not replay it.
    var seenCompletions by remember(agentId) { mutableIntStateOf(store.generationCompletions) }
    LaunchedEffect(store.generationCompletions) {
        if (store.generationCompletions == seenCompletions) return@LaunchedEffect
        seenCompletions = store.generationCompletions
        if (homeCheckRunning) homeCheckSettled = true
        showResult(idsBefore ?: store.activeBetItems.mapTo(HashSet()) { it.id }, runBefore, startedHere)
        startedHere = false
        idsBefore = null
        refreshCount++
        markPicksSeen()
    }

    // The app-open check reports only that it is running. Its run id arrives with a
    // later snapshot, which gives the review card something real to show.
    var homeCheckBefore by remember(agentId) { mutableStateOf<Pair<Set<String>, String?>?>(null) }
    var wasHomeCheckRunning by remember(agentId) { mutableStateOf(false) }
    LaunchedEffect(homeCheckRunning, offline) {
        if (offline) return@LaunchedEffect
        if (homeCheckRunning) {
            wasHomeCheckRunning = true
            while (!homeCheckSettled) {
                if (!store.isGenerating && !store.isGenerationRequested) {
                    store.refreshSnapshot()
                    if (homeCheckBefore == null && store.snapshot != null) {
                        homeCheckBefore = store.activeBetItems.mapTo(HashSet<String>()) { it.id } to store.todaysGenerationRun?.id
                    }
                    store.startResumeIfNeeded()
                }
                delay(FOLLOW_POLL_MS)
            }
        } else if (wasHomeCheckRunning) {
            wasHomeCheckRunning = false
            val before = homeCheckBefore
            val alreadyShown = homeCheckSettled
            homeCheckBefore = null
            homeCheckSettled = false
            if (alreadyShown || store.isGenerating || store.isGenerationRequested || !latestOwner) return@LaunchedEffect
            latestRefresh()
            if (before != null) showResult(before.first, before.second, startedByOwner = false, followed = false)
            markPicksSeen()
        }
    }

    // A scheduled run can be live before its handle is saved, and can finish
    // without ever saving one. Home already polls the runs it started.
    val runWithoutHandle = store.activeGenerationRun?.takeIf { it.triggerRunId == null }?.id
    LaunchedEffect(runWithoutHandle, homeCheckRunning, followingRun, offline) {
        if (offline || runWithoutHandle == null || homeCheckRunning || followingRun || !isOwnAgent) return@LaunchedEffect
        repeat(MAX_FOLLOW_POLLS) {
            delay(FOLLOW_POLL_MS)
            store.refreshSnapshot()
            store.startResumeIfNeeded()
        }
        outcome = ReviewOutcome.Delayed
    }

    // New tickets replace "no new picks".
    var knownIds by remember(agentId) { mutableStateOf<Set<String>>(liveIds) }
    LaunchedEffect(liveIds) {
        if (!knownIds.containsAll(liveIds) && outcome == ReviewOutcome.Passed) outcome = null
        knownIds = liveIds
    }

    // The daily allowance resets at midnight, and a failed run can spend from it
    // without ever appearing as today's review.
    val watchesAllowance = !offline && isOwnAgent && canViewPicks && !entitlements.isAdmin && store.serverCanViewAgentPicks && !generating
    LaunchedEffect(watchesAllowance, currentUserId, refreshCount, todaysRun?.id, store.activeGenerationRun?.id, lifecycle) {
        if (!watchesAllowance) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            val now = Instant.now()
            val reset = AgentDetailStore.nextManualReset(now)
            store.refreshManualBalance(now)
            delay(Duration.between(Instant.now(), reset).toMillis().coerceAtLeast(0) + 500)
            store.refreshSnapshot()
            refreshCount++
        }
    }

    // --- Page ----------------------------------------------------------------

    Box(modifier.fillMaxSize().background(AgentDetailBase)) {
        if (agent == null) {
            AgentDetailStateScaffold { AgentLoadStatus(store.snapshotLoadState is LoadState.Failed, "Couldn’t load agent", ::pullToRefresh) }
        } else {
            val tickets = store.activeBetItems
            AgentDetailScaffold(
                agent = agent, store = store, owner = isOwnAgent, canSeePicks = canSeePicks, accent = accent,
                todayItems = if (canSeePicks) tickets else emptyList(), generating = generating,
                isRefreshing = isRefreshing, onRefresh = ::pullToRefresh, refreshCount = refreshCount,
                message = if (isOwnAgent && canSeePicks && store.snapshotLoadState !is LoadState.Failed) {
                    remember(agent, mode, tickets) { agentProfileMessage(agent, mode, tickets) }
                } else null,
                reviewStatus = if (!isOwnAgent || !generating) null else {
                    val type = store.activeGenerationRun?.generationType
                    when {
                        startedHere || type.equals("manual", ignoreCase = true) -> "In review"
                        homeCheckRunning -> "On app open"
                        type != null -> "On Autopilot"
                        else -> "In review"
                    }
                },
                // Without tickets, the review card below has its own way to check again.
                checkAgain = if (isOwnAgent && (tickets.isNotEmpty() || reviewOpen) && store.activeGenerationRun == null &&
                    mode != AgentReviewMode.Reviewing && mode != AgentReviewMode.Loading && mode != AgentReviewMode.Unavailable
                ) AgentCheckAgain(if (canViewPicks) runsLeft else null, reviewOpen) { reviewOpen = !reviewOpen } else null,
                onHistory = { showHistorySheet = true },
                onSelect = { items, index ->
                    if (items[index].id in unreadTickets) {
                        unreadTickets = emptySet()
                        if (!offline) graph.reviewPrompts.recordGeneratedPicksViewed()
                    }
                    focus = items to index
                },
                onShare = if (isOwnAgent || agent.isPublic) ({ sharing = sharePreview(store, agent, canSeePicks) }) else null,
                canShare = store.snapshotLoadState == LoadState.Loaded,
                onSettings = { nav.openAgentEdit(agentId) },
                status = when {
                    isOwnAgent -> ({ AgentAutopilotControl(agent, store.isUpdatingActive, { showAutoPilotSheet = true }, ::setActive) })
                    !agent.isActive -> ({ AgentPausedLabel() })
                    else -> null
                },
                today = {
                    when {
                        !isOwnAgent -> NoPicksYet()
                        mode == AgentReviewMode.Loading -> ProfileLoading(90, "Checking today’s picks…")
                        mode == AgentReviewMode.Unavailable -> Box(Modifier.fillMaxWidth().heightIn(min = 80.dp), contentAlignment = Alignment.Center) {
                            TextButton(onClick = ::pullToRefresh) { Text("Couldn’t load today’s picks. Try again", color = AppColors.appTextPrimary) }
                        }
                        else -> AgentGenerationCard(
                            spriteIndex = agent.spriteIndex, accent = accent,
                            state = if (store.isGenerating) store.liveRunState else null,
                            // Never offer a second review while the server still lists one.
                            isGenerating = generating || store.activeGenerationRun != null, canGenerate = canRegenerate,
                            lockedLabel = when {
                                !canViewPicks -> "Generate Picks Locked"
                                isWeeklyGenerating -> "Agent is busy…"
                                runsLeft == 0 -> "Daily limit reached"
                                else -> "Generate Today's Picks"
                            },
                            conclusion = noPicksConclusion(store), onGenerate = ::startGeneration,
                            remaining = runsLeft, includesWeekly = canGenerateWeekly,
                            agent = agent, hasPicks = tickets.isNotEmpty(),
                            reviewOpen = reviewOpen, outcome = outcome, onOpenReview = { reviewOpen = true },
                            automatic = !startedHere && store.activeGenerationRun?.generationType?.equals("manual", ignoreCase = true) == false,
                            // The daily counter can arrive before the run summary, or outlive deleted tickets.
                            reviewed = todaysRun != null || store.dailyReviewState == DailyReviewState.Reviewed,
                            preview = store.isVisualFixture, weekly = isWeeklyGenerating,
                        )
                    }
                },
                feedback = { AgentPickFeedbackCard(currentUserId, agent, tickets.ifEmpty { store.fullBetHistory.take(20) }) },
            )
        }
    }

    // --- Sheets --------------------------------------------------------------

    focus?.takeIf { canSeePicks }?.let { (items, index) -> AgentTicketFocus(items, index, agent, accent) { focus = null } }
    sharing?.let { AgentShareSheet(it, onDismiss = { sharing = null }) }
    if (showHistorySheet && canSeePicks) {
        PickHistorySheet(AgentTally.items(store), agent, accent, ownerStore = if (isOwnAgent) store else null) { showHistorySheet = false }
    }
    if (showAutoPilotSheet) AutopilotSheet(store, agent, accent, entitlements, runsLeft, currentUserId) { showAutoPilotSheet = false }
    notice?.let { AgentNoticeDialog(it) { notice = null } }
}

/** Only what this viewer may see goes into the card. */
internal fun sharePreview(store: AgentDetailStore, agent: Agent, canSeePicks: Boolean): AgentSharePreview = AgentSharePreview.of(
    agent, performance = store.snapshot?.performance?.takeIf { canSeePicks },
    history = if (canSeePicks && store.performanceLoadState == LoadState.Loaded) AgentTally.items(store) else emptyList(),
)

@Composable
private fun AutopilotSheet(
    store: AgentDetailStore, agent: Agent?, accent: androidx.compose.ui.graphics.Color,
    entitlements: AgentEntitlementsStore, runsLeft: Int?, currentUserId: String?, onDismiss: () -> Unit,
) {
    val graph = appGraph()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var notificationsBlocked by remember { mutableStateOf(false) }
    // Bridges the launcher's callback back to the suspend call the sheet awaits.
    // Without this, onEnableNotifications returns the instant .launch() fires and
    // the sheet's busy spinner clears before the OS dialog is even answered.
    val pendingPermission = remember { mutableStateOf<CompletableDeferred<Boolean>?>(null) }
    // POST_NOTIFICATIONS runtime request (Android 13+), like SettingsScreen's
    // launcher. The store only reads the OS status; the request comes from the UI.
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        AnalyticsService.track("Push Permission Result", mapOf("granted" to granted))
        scope.launch {
            graph.settings.refreshNotificationPermission(currentUserId)
            if (granted) currentUserId?.let { graph.settings.enableNotifications(it) } else notificationsBlocked = true
        }
        pendingPermission.value?.complete(granted)
        pendingPermission.value = null
    }
    LaunchedEffect(Unit) { graph.settings.refreshNotificationPermission(currentUserId) }

    val recentRuns = remember(store.performancePicks, store.todaysPicks, store.todaysGenerationRun, entitlements.canViewAgentPicks) {
        // The store outlives the page and may still hold picks from before a plan lapsed.
        if (!entitlements.canViewAgentPicks) return@remember emptyList()
        val picks = (store.performancePicks + store.todaysPicks).distinctBy { it.id }
        AgentRunSummaryRow.derive(picks = picks, todaysRun = store.todaysGenerationRun, todayStr = AgentRunSummaryRow.todayString())
    }
    AutoPilotBottomSheet(
        agentName = agent?.name ?: "This agent",
        accent = accent,
        canUseAutopilot = entitlements.canUseAutopilot,
        remaining = runsLeft,
        maxDaily = 5,
        isPaused = agent?.isActive == false,
        initialAutoOn = agent?.autoGenerate ?: false,
        initialTime = agent?.autoGenerateTime ?: "09:00",
        initialTimezone = agent?.autoGenerateTimezone ?: "America/New_York",
        notificationsEnabled = graph.settings.notificationPermission.isEnabled,
        recentRuns = recentRuns,
        onSetAuto = { value -> store.isVisualFixture || store.setAutoGenerate(value) },
        onSaveTime = { time, zone -> store.isVisualFixture || store.setAutoGenerateTime(time, zone) },
        onEnableNotifications = {
            when {
                store.isVisualFixture -> Unit
                NotificationService.permissionStatus() == NotificationService.PermissionStatus.GRANTED ->
                    currentUserId?.let { graph.settings.enableNotifications(it) }
                Build.VERSION.SDK_INT >= 33 -> {
                    val answer = CompletableDeferred<Boolean>()
                    pendingPermission.value = answer
                    AnalyticsService.track("Push Permission Requested")
                    permissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                    answer.await()
                }
                // Before 13 there is nothing to request, so system settings is the only way.
                else -> notificationsBlocked = true
            }
        },
        onDismiss = onDismiss,
    )
    if (notificationsBlocked) {
        AlertDialog(
            onDismissRequest = { notificationsBlocked = false },
            title = { Text("Notifications Disabled") },
            text = { Text("Push notifications are blocked. Open Settings to enable them.") },
            confirmButton = {
                TextButton(onClick = {
                    notificationsBlocked = false
                    val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    runCatching { context.startActivity(intent) }
                }) { Text("Open Settings") }
            },
            dismissButton = { TextButton(onClick = { notificationsBlocked = false }) { Text("Cancel") } },
            containerColor = AppColors.appSurfaceElevated,
        )
    }
}

@Composable
internal fun AgentNoticeDialog(notice: AgentNotice, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(notice.title) },
        text = { Text(notice.text) },
        confirmButton = { TextButton(onClick = onDismiss) { Text("OK") } },
        containerColor = AppColors.appSurfaceElevated,
    )
}

/** Shown while there is no profile to draw. [onRetry] is null when retrying can't help. */
@Composable
internal fun AgentLoadStatus(failed: Boolean, title: String, onRetry: (() -> Unit)?) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        AgentStatusGlyph(blocked = failed)
        if (!failed) return@Column
        Spacer(Modifier.height(12.dp))
        Text(title, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        if (onRetry != null) TextButton(onClick = onRetry) { Text("Try again") }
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

internal fun noPicksConclusion(store: AgentDetailStore): String? {
    val run = store.todaysGenerationRun ?: return null
    if (run.picksGenerated != 0) return null
    if (run.noGames) return "No games were available in this agent's preferred sports today."
    if (run.weakSlate) return "This agent skipped today because the slate was too weak for its settings."
    return run.slateNote ?: "The agent completed its analysis and passed on the slate."
}
