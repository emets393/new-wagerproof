package com.wagerproof.core.stores

import com.wagerproof.core.services.AnalyticsService

import android.util.Log
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentGenerationRunSummary
import com.wagerproof.core.models.AgentParlay
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentDetailSnapshot
import com.wagerproof.core.models.AgentWithPerformance
import com.wagerproof.core.stores.homefeed.AgentActivityStore
import com.wagerproof.core.services.AgentActivityLedgerRow
import com.wagerproof.core.services.AgentActivityService
import com.wagerproof.core.services.AgentAuthorizedActionsService
import com.wagerproof.core.services.AgentPicksService
import com.wagerproof.core.services.AgentService
import com.wagerproof.core.services.BuildFlags
import com.wagerproof.core.services.NotificationService
import com.wagerproof.core.services.ServiceDates
import com.wagerproof.core.services.TriggerRunStatusService
import com.wagerproof.core.services.TriggerV3RunStatus
import com.wagerproof.core.services.runCatchingCancellable
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.time.Instant

/**
 * Source of truth for a single agent's detail screen (owner *or* public view).
 * Ports the React-Query trio in `hooks/useAgentPicks.ts`
 * (`useAgentDetailSnapshot`, `useAgentPicks`, `useGeneratePicks`) into one
 * observable store.
 *
 * The store fetches:
 *   - `snapshot` (agent + perf + today's picks + today's run + can_view +
 *     is_following) via `agent-authorized-action-v1 / detail_snapshot`.
 *   - `pickHistory` — recent preview for the history list.
 *   - `performancePicks` — full history for performance charts.
 *
 * Generation runs a two-nested-poll loop (trigger-run status → detail snapshot).
 * The ONLY entry points are [startGeneration] / [startResumeIfNeeded], which run
 * it on the STORE's scope so it outlives the detail composition. There is
 * deliberately no suspending `generatePicks()` for a screen to await: awaiting
 * from `rememberCoroutineScope()` is exactly the bug AND-082 fixed — the poll
 * died with the screen and the completion notification never fired. See
 * docs/inventory/03_stores.md §8.2.
 *
 * Because a run must outlive the screen, instances are cached app-wide by
 * [AgentDetailStoreRegistry] rather than `remember`ed per composition.
 */
@Stable
class AgentDetailStore internal constructor(agentId: String, private val backend: Backend) {
    constructor(agentId: String) : this(agentId, Backend())

    /** The server calls behind the snapshot, Activity and activation. Tests replace them. */
    internal class Backend(
        val viewerId: suspend () -> String? = { AgentActivityService.currentUserId() },
        val snapshot: suspend (agentId: String) -> AgentDetailSnapshot = { AgentPicksService.fetchDetailSnapshot(it) },
        val runs: suspend (agentId: String, ownerId: String, through: String?, limit: Int) -> List<AgentActivityLedgerRow> =
            { agent, owner, through, limit -> AgentActivityService.fetchRuns(agent, owner, through, limit) },
        val dailyRuns: suspend (agentId: String, ownerId: String, day: String) -> List<AgentActivityLedgerRow> =
            { agent, owner, day -> AgentActivityService.fetchDailyRuns(agent, owner, day) },
        val otherActiveAgents: suspend (ownerId: String, agentId: String) -> Int =
            { owner, agent -> AgentActivityService.activeAgentCount(owner, excluding = agent) },
        val setActive: suspend (agentId: String, isActive: Boolean) -> Unit =
            { agent, active -> AgentService.setActive(agentId = agent, isActive = active) },
    )

    /**
     * An empty view is not evidence that the owner needs a new run. A completed
     * review survives a missing or deleted ticket, and direct history can
     * provide tickets that the entitlement-filtered snapshot omitted.
     */
    enum class DailyReviewState { Loading, Unavailable, Running, Tickets, Passed, Reviewed, Ready }

    enum class PickFilter(val raw: String, val label: String) {
        All("all", "All"),
        Won("won", "Won"),
        Lost("lost", "Lost"),
    }

    enum class GenerationWindow { Day, Week }

    /** Result of watching a Trigger.dev run through to a terminal status. */
    private sealed interface TriggerPollOutcome {
        data object Succeeded : TriggerPollOutcome
        data class Failed(val message: String) : TriggerPollOutcome
        /** Never observed a terminal Trigger.dev status within budget. */
        data object TimedOutWaiting : TriggerPollOutcome
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    // MARK: - Identity / lifecycle
    var agentId by mutableStateOf(agentId); private set

    // MARK: - Snapshot state
    var snapshot by mutableStateOf<AgentDetailSnapshot?>(null); private set
    var snapshotLoadState by mutableStateOf<LoadState>(LoadState.Idle); private set

    // MARK: - History state
    var pickHistory by mutableStateOf<List<AgentPick>>(emptyList()); private set
    var parlayHistory by mutableStateOf<List<AgentParlay>>(emptyList()); private set
    var historyLoadState by mutableStateOf<LoadState>(LoadState.Idle); private set
    var performancePicks by mutableStateOf<List<AgentPick>>(emptyList()); private set
    var performanceParlays by mutableStateOf<List<AgentParlay>>(emptyList()); private set
    var performanceLoadState by mutableStateOf<LoadState>(LoadState.Idle); private set

    // MARK: - Activity state (owner's run history)
    /** Newest first. Stays on screen while a refresh or an older page loads, and after either fails. */
    var activityRuns by mutableStateOf<List<AgentActivityRun>>(emptyList()); private set
    var activityLoadState by mutableStateOf<LoadState>(LoadState.Idle); private set
    var hasMoreActivity by mutableStateOf(false); private set
    private var activityRows: List<AgentActivityLedgerRow> = emptyList()
    private var activityOwnerId: String? = null

    /** Identifies the newest request. A result from any earlier one is dropped. */
    private var activityRequest = 0

    private data class ManualBalance(val day: String, val used: Int)

    private var manualBalance by mutableStateOf<ManualBalance?>(null)
    private var balanceRequest = 0

    // MARK: - Activation state
    /** Why the last [setActive] returned false. */
    var lastActivationError by mutableStateOf<String?>(null); private set
    var isUpdatingActive by mutableStateOf(false); private set

    // MARK: - Generation state
    var isGenerating by mutableStateOf(false); private set
    var generatingWindow by mutableStateOf<GenerationWindow?>(null); private set
    var lastGenerationError by mutableStateOf<String?>(null); private set
    var liveRunState by mutableStateOf<TriggerV3RunStatus?>(null); private set

    /** The last run was still going when the app stopped waiting for it. */
    var lastRunTimedOut by mutableStateOf(false); private set

    /**
     * Set the instant a run is REQUESTED, before [isGenerating] flips inside the
     * launched coroutine, so the card morphs on the tap rather than a frame later.
     * Store-owned (not screen-local) so it survives leaving the detail screen.
     */
    var isGenerationRequested by mutableStateOf(false); private set

    /**
     * Monotonic counter bumped once per finished run (success OR failure). An
     * attached screen keys off it to play the printer overlay / surface
     * [lastGenerationError]; the run itself does not depend on anyone watching.
     */
    var generationCompletions by mutableStateOf(0); private set

    /**
     * The live run's coroutine. Runs on the STORE's scope, never the caller's,
     * so an ~11-minute poll budget keeps running — and still fires its
     * completion notification — after the detail screen is disposed by a
     * back-press or tab switch. Mirrors iOS's unstructured `Task`
     * (AgentDetailView:403). Requires the store to outlive the composition,
     * which is what [AgentDetailStoreRegistry] provides.
     */
    private var generationJob: Job? = null

    /**
     * Plain (non-Compose) view of "a run is in flight" for lifecycle owners.
     * Deliberately NOT derived from [isGenerating]: reading Compose state from
     * the registry would subscribe whatever composition happens to be running
     * to every cached store.
     */
    val hasRunInFlight: Boolean get() = generationJob?.isActive == true

    // Optimistic overlay for owner-only pending ticket deletion.
    var locallyDeletedItemIds by mutableStateOf<Set<String>>(emptySet()); private set
    var lastDeleteError by mutableStateOf<String?>(null); private set

    // MARK: - View-driven filter (history)
    /** Offline visual host only. Never start a poll or replace a real agent's state. */
    var isVisualFixture = false
        private set

    fun debugSet(
        detail: AgentDetailSnapshot,
        history: List<AgentPick>,
        run: TriggerV3RunStatus? = null,
        activityRuns: List<AgentActivityRun> = emptyList(),
    ) {
        if (!BuildFlags.isDebugBuild || !agentId.startsWith("visual-")) return
        isVisualFixture = true
        activityRequest += 1
        activityRows = emptyList()
        this.activityRuns = activityRuns
        activityLoadState = LoadState.Loaded
        hasMoreActivity = false
        snapshot = detail
        snapshotLoadState = LoadState.Loaded
        pickHistory = history
        performancePicks = history + detail.todaysPicks
        performanceParlays = detail.todaysParlays
        historyLoadState = LoadState.Loaded
        performanceLoadState = LoadState.Loaded
        if (isGenerating && run == null) generationCompletions++
        isGenerating = run != null
        liveRunState = run
    }

    var pickFilter by mutableStateOf(PickFilter.All)

    // MARK: - Derived

    /**
     * The Agent + Performance pair, surfaced as `AgentWithPerformance` so
     * view code can reuse the existing helpers (`AgentSparkline`, etc.).
     */
    val agentWithPerformance: AgentWithPerformance?
        get() {
            val agent = snapshot?.agent ?: return null
            return AgentWithPerformance(agent = agent, performance = snapshot?.performance)
        }

    val todaysPicks: List<AgentPick>
        get() {
            val fromSnapshot = snapshot?.todaysPicks.orEmpty()
            // Deleting the last ticket leaves an empty day. Falling back here would
            // bring the deleted slate's stale copy back.
            if (fromSnapshot.isNotEmpty()) return fromSnapshot.filterNot(::isDeleted)
            // Snapshot only includes today's picks when the server grants Pro
            // entitlement. Owners on the free tier still load history via direct
            // reads — surface today's slice from that cache when available.
            // >= today, not ==: football picks target games days out and the strict
            // match hid them (mirrors get_agent_detail_snapshot_v3's rail).
            val todayStr = slateDate()
            return performancePicks.filter { it.gameDate >= todayStr && !isDeleted(it) }
        }

    /**
     * Today's parlay tickets — same snapshot-first / direct-read-fallback
     * shape as `todaysPicks`.
     */
    val todaysParlays: List<AgentParlay>
        get() {
            val fromSnapshot = snapshot?.todaysParlays.orEmpty().filter { !it.isWeekly }
            if (fromSnapshot.isNotEmpty()) return fromSnapshot.filterNot(::isDeleted)
            val todayStr = slateDate()
            return performanceParlays.filter { !it.isWeekly && it.displayDate >= todayStr && !isDeleted(it) }
        }

    /** Active weekly tickets remain in the unified rail through the football week. */
    val weeklyParlays: List<AgentParlay>
        get() {
            val fromSnapshot = (snapshot?.weeklyParlays ?: emptyList()).filterNot(::isDeleted)
            if (fromSnapshot.isNotEmpty()) return fromSnapshot
            val todayStr = slateDate()
            return performanceParlays.filter {
                it.isWeekly && !isDeleted(it) &&
                    (it.result == AgentPick.PickResultStatus.PENDING || it.displayDate >= todayStr)
            }
        }

    val weeklyBetItems: List<AgentBetItem>
        get() = weeklyParlays.map { AgentBetItem.Parlay(it) }.sortedByDescending { it.createdAt }

    /**
     * Today's picks + parlays interleaved (newest first) — feeds the unified
     * Today's Picks rail.
     */
    val todaysBetItems: List<AgentBetItem>
        get() {
            val items = todaysPicks.map { AgentBetItem.Pick(it) } +
                todaysParlays.map { AgentBetItem.Parlay(it) }
            return items.sortedByDescending { it.createdAt }
        }

    /** Today's picks/daily parlays plus the active week-long football ticket. */
    val activeBetItems: List<AgentBetItem>
        get() = (
            todaysPicks.map { AgentBetItem.Pick(it) } +
                todaysParlays.map { AgentBetItem.Parlay(it) } +
                weeklyParlays.map { AgentBetItem.Parlay(it) }
            ).sortedByDescending { it.createdAt }

    val dailyReviewState: DailyReviewState
        get() {
            if (isGenerating || activeGenerationRun != null) return DailyReviewState.Running
            if (activeBetItems.isNotEmpty()) return DailyReviewState.Tickets
            todaysGenerationRun?.let {
                return if (it.picksGenerated == 0) DailyReviewState.Passed else DailyReviewState.Reviewed
            }
            if (snapshotLoadState is LoadState.Failed) return DailyReviewState.Unavailable
            if (snapshotLoadState != LoadState.Loaded) return DailyReviewState.Loading
            val agent = snapshot?.agent ?: return DailyReviewState.Unavailable
            if (!serverCanViewAgentPicks) {
                if (performanceLoadState is LoadState.Failed) return DailyReviewState.Unavailable
                if (performanceLoadState != LoadState.Loaded) return DailyReviewState.Loading
            }
            return if (agent.lastGenerationDate == slateDate() && agent.dailyGenerationCount > 0) {
                DailyReviewState.Reviewed
            } else {
                DailyReviewState.Ready
            }
        }

    val todaysGenerationRun: AgentGenerationRunSummary?
        get() = snapshot?.todaysGenerationRun

    /**
     * A run that's live RIGHT NOW (queued/processing, per the snapshot).
     * Non-null ⇒ the UI should show the generating state and resume polling
     * rather than offering a fresh trigger.
     */
    val activeGenerationRun: AgentGenerationRunSummary?
        get() = snapshot?.activeGenerationRun

    /**
     * Server-reported visibility flag. Kept here for callers that want raw
     * access — the UI gates on the local entitlements store.
     */
    val serverCanViewAgentPicks: Boolean
        get() = snapshot?.canViewAgentPicks ?: false

    val isFollowingFromSnapshot: Boolean?
        get() = snapshot?.isFollowing

    /**
     * Filtered slice of `pickHistory` matching `pickFilter`. Driven entirely
     * from local state so flipping filters never re-hits the network.
     */
    val filteredPickHistory: List<AgentPick>
        get() = when (pickFilter) {
            PickFilter.All -> pickHistory
            PickFilter.Won -> pickHistory.filter { it.result == AgentPick.PickResultStatus.WON }
            PickFilter.Lost -> pickHistory.filter { it.result == AgentPick.PickResultStatus.LOST }
        }

    /**
     * The COMPLETE graded pick history (prior-date won/lost/push picks),
     * newest first. Falls back to the loaded preview when performance picks
     * haven't arrived yet, so the folder is never empty while history exists.
     */
    val fullPickHistory: List<AgentPick>
        get() {
            val todayStr = slateDate()
            val graded = performancePicks.filter { isPickHistoryEligible(it, todayStr) && !isDeleted(it) }
            val base = if (graded.isEmpty()) pickHistory.filterNot(::isDeleted) else graded
            return base.sortedWith(
                compareByDescending<AgentPick> { it.gameDate }.thenByDescending { it.createdAt },
            )
        }

    /**
     * The graded pick history interleaved with graded parlay tickets, newest
     * first — backs the unified Pick History folder/rolodex.
     */
    val fullBetHistory: List<AgentBetItem>
        get() {
            val todayStr = slateDate()
            val gradedParlays = (if (performanceParlays.isEmpty()) parlayHistory else performanceParlays)
                .filter { isParlayHistoryEligible(it, todayStr) }
                .filterNot(::isDeleted)
            val items = fullPickHistory.map { AgentBetItem.Pick(it) } +
                gradedParlays.map { AgentBetItem.Parlay(it) }
            return items.sortedWith(
                compareByDescending<AgentBetItem> { it.gameDate }.thenByDescending { it.createdAt },
            )
        }

    /**
     * Manual checks left today, or null when the balance is unknown. An unknown
     * balance never displays three unused runs or blocks an entitled owner: the
     * enqueue RPC still enforces the actual limit.
     */
    fun regenerationsRemaining(maxDaily: Int = 5, now: Instant = Instant.now()): Int? {
        val day = ServiceDates.etDateString(now)
        if (isVisualFixture) {
            // Screenshot fixtures carry the simulated balance on the agent.
            val agent = snapshot?.agent ?: return maxDaily
            return maxOf(0, maxDaily - if (agent.lastGenerationDate == day) agent.dailyGenerationCount else 0)
        }
        return manualBalance?.takeIf { it.day == day }?.let { maxOf(0, maxDaily - it.used) }
    }

    /**
     * Mirror `enqueue_manual_generation_run_v3_trigger`. A completed pass, queued
     * run or retry occupies one slot. Terminal failures release it. Never infer
     * usage from ticket count, profile counters or recent activity.
     */
    suspend fun refreshManualBalance(now: Instant = Instant.now()) {
        if (isVisualFixture) return
        val request = ++balanceRequest
        val day = ServiceDates.etDateString(now)
        val viewer = backend.viewerId()
        if (request != balanceRequest) return
        if (viewer == null || snapshot?.agent?.userId?.lowercase() != viewer || !serverCanViewAgentPicks) {
            manualBalance = null
            return
        }
        val rows = runCatchingCancellable { backend.dailyRuns(agentId, viewer, day) }.getOrNull()
        if (request != balanceRequest) return
        manualBalance = rows?.let { all ->
            val charged = all.filter {
                it.generationType == "manual" && it.runScope == "daily" && it.targetDate == day &&
                    it.status != "canceled" && it.status != "failed_terminal"
            }
            ManualBalance(day, charged.distinctBy { it.id }.size)
        }
    }

    /** Weekly-parlay budget left this football week, computed by the server. */
    fun weeklyGenerationsRemaining(maxWeekly: Int = 3): Int =
        snapshot?.weeklyGenerationsRemaining ?: maxWeekly

    private fun isDeleted(pick: AgentPick): Boolean = "pick_${pick.id}" in locallyDeletedItemIds
    private fun isDeleted(parlay: AgentParlay): Boolean = "parlay_${parlay.id}" in locallyDeletedItemIds

    // MARK: - Loaders

    private var snapshotRequest = 0

    /**
     * Refresh the snapshot. Always re-runs; the view drives debouncing. An older
     * request (the initial load) must never overwrite the snapshot fetched when
     * the home check finished.
     */
    suspend fun refreshSnapshot() {
        if (isVisualFixture) return
        val request = ++snapshotRequest
        snapshotLoadState = LoadState.Loading
        try {
            val fetched = backend.snapshot(agentId)
            if (request != snapshotRequest) return
            snapshot = fetched
            snapshotLoadState = LoadState.Loaded
        } catch (cancellation: CancellationException) {
            // Leaving the screen is not a failure. Keep what was already loaded.
            if (request == snapshotRequest) snapshotLoadState = if (snapshot == null) LoadState.Idle else LoadState.Loaded
            throw cancellation
        } catch (t: Throwable) {
            if (request == snapshotRequest) snapshotLoadState = LoadState.Failed(message(t))
        }
    }

    /** Silent fetch for the run polls, so [snapshotLoadState] doesn't flicker under the card. */
    private suspend fun fetchSnapshotQuietly(): AgentDetailSnapshot? {
        val fetched = runCatchingCancellable { backend.snapshot(agentId) }.getOrNull() ?: return null
        // A slower regular refresh must not put the older snapshot back.
        snapshotRequest += 1
        snapshotLoadState = LoadState.Loaded
        snapshot = fetched
        return fetched
    }

    // MARK: - Activity

    /**
     * Load the signed-in owner's run history. The default call loads or
     * refreshes the newest page and replaces any request in flight, so a run
     * that just ended is never missed. [older] appends the next page and does
     * nothing while a request is running or when no rows remain.
     */
    suspend fun loadActivity(older: Boolean = false) {
        if (isVisualFixture) return
        if (older && (!hasMoreActivity || activityLoadState == LoadState.Loading)) return
        val request = ++activityRequest
        activityLoadState = LoadState.Loading
        try {
            val viewerId = backend.viewerId()
            if (request != activityRequest) return
            if (viewerId == null) {
                clearActivity()
                throw AgentAuthorizedActionsService.ActionException.NoSession()
            }
            // Never leave one account's runs on screen for another.
            if (activityOwnerId != viewerId) {
                clearActivity()
                activityOwnerId = viewerId
            }

            // The snapshot carries the server's entitlement decision. The
            // ledger's RLS only checks who owns the row.
            if (snapshot == null) {
                refreshSnapshot()
                if (request != activityRequest) return
                (snapshotLoadState as? LoadState.Failed)?.let {
                    throw AgentAuthorizedActionsService.ActionException.Server(it.message)
                }
            }
            val current = snapshot
            if (current == null || !current.canViewAgentPicks || current.agent?.userId?.lowercase() != viewerId) {
                clearActivity()
                throw AgentAuthorizedActionsService.ActionException.Server("Activity is only available to this agent's owner.")
            }

            // One extra row tells us whether another page exists.
            val through = if (older) activityRows.lastOrNull()?.createdAt else null
            // The timestamp cursor is inclusive. Reserve room for all repeated
            // boundary rows so a batch at the same instant cannot stall paging.
            val overlap = if (through == null) 0 else activityRows.takeLastWhile { it.createdAt == through }.size
            val limit = ACTIVITY_PAGE_SIZE + overlap
            val fetched = backend.runs(agentId, viewerId, through, limit + 1)
            if (request != activityRequest) return
            currentCoroutineContext().ensureActive()
            mergeActivity(fetched, isFirstPage = through == null, limit = limit)
            activityLoadState = LoadState.Loaded
        } catch (cancellation: CancellationException) {
            // The user left the tab. The next visit loads again.
            if (request == activityRequest) {
                activityLoadState = if (activityRows.isEmpty()) LoadState.Idle else LoadState.Loaded
            }
            throw cancellation
        } catch (t: Throwable) {
            if (request == activityRequest) activityLoadState = LoadState.Failed(message(t))
        }
    }

    private fun mergeActivity(fetched: List<AgentActivityLedgerRow>, isFirstPage: Boolean, limit: Int) {
        val hasMore = fetched.size > limit
        val page = fetched.take(limit)
        if (isFirstPage) {
            val ids = page.mapTo(mutableSetOf()) { it.id }
            val oldest = page.lastOrNull()?.createdAt
            // Older pages stay only if the new first page reaches them. Otherwise
            // there is a gap, and paging restarts from the top.
            if (hasMore && oldest != null && activityRows.any { it.id in ids }) {
                val older = activityRows.filter { it.id !in ids && it.createdAt <= oldest }
                activityRows = page + older
                // With no older rows kept, this page alone decides.
                if (older.isEmpty()) hasMoreActivity = true
            } else {
                activityRows = page
                hasMoreActivity = hasMore
            }
        } else {
            // The cursor is inclusive, so the first rows repeat.
            val known = activityRows.mapTo(mutableSetOf()) { it.id }
            val new = page.filter { it.id !in known }
            activityRows = activityRows + new
            hasMoreActivity = hasMore && new.isNotEmpty()
        }
        activityRuns = activityRows.map(::AgentActivityRun)
    }

    private fun clearActivity() {
        activityRows = emptyList()
        activityRuns = emptyList()
        activityOwnerId = null
        hasMoreActivity = false
    }

    /**
     * Load the recent pick-history preview plus the parlay preview. Both
     * fetches run concurrently; a parlay failure never blanks the pick
     * history (parlays are additive).
     */
    suspend fun loadHistory(isOwner: Boolean = false) {
        historyLoadState = LoadState.Loading
        try {
            coroutineScope {
                val parlaysDeferred = async {
                    runCatchingCancellable {
                        if (isOwner) loadParlayHistoryPreviewPreferringDirectRead()
                        else loadParlayHistoryPreviewPreferringAuthorizedPage()
                    }.getOrNull()
                }
                val preview = if (isOwner) loadHistoryPreviewPreferringDirectRead()
                else loadHistoryPreviewPreferringAuthorizedPage()
                parlaysDeferred.await()?.let { parlayHistory = it }
                pickHistory = preview
            }
            historyLoadState = LoadState.Loaded
        } catch (cancellation: CancellationException) {
            historyLoadState = LoadState.Idle
            throw cancellation
        } catch (t: Throwable) {
            historyLoadState = LoadState.Failed(message(t))
        }
    }

    /** Load the full pick + parlay sets used by performance charts. */
    suspend fun loadPerformancePicks(isOwner: Boolean = false) {
        performanceLoadState = LoadState.Loading
        try {
            coroutineScope {
                val parlaysDeferred = async {
                    runCatchingCancellable {
                        if (isOwner) loadAllParlaysPreferringDirectRead()
                        else loadAllParlaysPreferringAuthorizedPage()
                    }.getOrNull()
                }
                val allPicks = if (isOwner) loadAllPicksPreferringDirectRead()
                else loadAllPicksPreferringAuthorizedPage()
                parlaysDeferred.await()?.let { performanceParlays = it }
                performancePicks = allPicks
            }
            performanceLoadState = LoadState.Loaded
        } catch (cancellation: CancellationException) {
            performanceLoadState = LoadState.Idle
            throw cancellation
        } catch (t: Throwable) {
            performanceLoadState = LoadState.Failed(message(t))
        }
    }

    private suspend fun loadHistoryPreviewPreferringDirectRead(): List<AgentPick> {
        val limit = pickHistoryPreviewLimit
        val direct = AgentPicksService.fetchGradedPickHistory(agentId = agentId, limit = limit)
        if (direct.isNotEmpty()) return direct
        return loadHistoryPage(limit)
    }

    private suspend fun loadHistoryPreviewPreferringAuthorizedPage(): List<AgentPick> {
        val limit = pickHistoryPreviewLimit
        val paged = loadHistoryPage(limit)
        if (paged.isNotEmpty()) return paged
        return AgentPicksService.fetchGradedPickHistory(agentId = agentId, limit = limit)
    }

    private suspend fun loadAllPicksPreferringDirectRead(): List<AgentPick> {
        val direct = AgentPicksService.fetchPicks(agentId = agentId)
        if (direct.isNotEmpty()) return direct
        return loadAllPicksViaAuthorizedPage()
    }

    private suspend fun loadAllPicksPreferringAuthorizedPage(): List<AgentPick> {
        val paged = loadAllPicksViaAuthorizedPage()
        if (paged.isNotEmpty()) return paged
        return AgentPicksService.fetchPicks(agentId = agentId)
    }

    private suspend fun loadHistoryPage(limit: Int): List<AgentPick> {
        val page = AgentPicksService.fetchPicksPage(
            agentId = agentId,
            filter = "all",
            pageSize = 50,
            cursor = null,
            includeOverlap = false,
        )
        return filterPickHistoryPreview(page.picks, limit)
    }

    private suspend fun loadAllPicksViaAuthorizedPage(): List<AgentPick> {
        val allPicks = mutableListOf<AgentPick>()
        var cursor: String? = null
        while (true) {
            val page = AgentPicksService.fetchPicksPage(
                agentId = agentId,
                filter = "all",
                pageSize = 50,
                cursor = cursor,
                includeOverlap = false,
            )
            allPicks.addAll(page.picks)
            val next = page.nextCursor
            if (!page.hasMore || next.isNullOrEmpty()) break
            cursor = next
        }
        return allPicks
    }

    // MARK: - Parlay loaders (same dual-path shape as the pick loaders)

    private suspend fun loadParlayHistoryPreviewPreferringDirectRead(): List<AgentParlay> {
        val limit = pickHistoryPreviewLimit
        val direct = AgentPicksService.fetchGradedParlayHistory(agentId = agentId, limit = limit)
        if (direct.isNotEmpty()) return direct
        return loadParlayHistoryPage(limit)
    }

    private suspend fun loadParlayHistoryPreviewPreferringAuthorizedPage(): List<AgentParlay> {
        val limit = pickHistoryPreviewLimit
        val paged = loadParlayHistoryPage(limit)
        if (paged.isNotEmpty()) return paged
        return AgentPicksService.fetchGradedParlayHistory(agentId = agentId, limit = limit)
    }

    private suspend fun loadAllParlaysPreferringDirectRead(): List<AgentParlay> {
        val direct = AgentPicksService.fetchParlays(agentId = agentId)
        if (direct.isNotEmpty()) return direct
        return loadParlaysViaAuthorizedPage()
    }

    private suspend fun loadAllParlaysPreferringAuthorizedPage(): List<AgentParlay> {
        val paged = loadParlaysViaAuthorizedPage()
        if (paged.isNotEmpty()) return paged
        return AgentPicksService.fetchParlays(agentId = agentId)
    }

    private suspend fun loadParlayHistoryPage(limit: Int): List<AgentParlay> {
        val todayStr = slateDate()
        return loadParlaysViaAuthorizedPage()
            .filter { isParlayHistoryEligible(it, todayStr) }
            .take(limit)
    }

    /**
     * The picks-page RPC carries parlays on the FIRST page only (tickets are
     * few — they don't join the pick cursor), so one uncursored fetch is the
     * complete set.
     */
    private suspend fun loadParlaysViaAuthorizedPage(): List<AgentParlay> {
        val page = AgentPicksService.fetchPicksPage(
            agentId = agentId,
            filter = "all",
            pageSize = 50,
            cursor = null,
            includeOverlap = false,
        )
        return page.parlays
    }

    // MARK: - Generation

    /**
     * Trigger a fresh generation run (or resume an in-flight one). Sets
     * `isGenerating` while the run executes; on success the snapshot is
     * refreshed so today's picks appear. If the snapshot reports a run in
     * flight, ride the EXISTING run to completion instead of racing a new one.
     */
    suspend fun resumeActiveGenerationIfNeeded() {
        if (isGenerating) return
        val active = activeGenerationRun ?: return
        val runId = active.triggerRunId ?: return
        val window = if (active.runScope == "weekly") GenerationWindow.Week else GenerationWindow.Day
        isGenerating = true
        // Lights the thinking bubble on the Agents tab for as long as this run is followed.
        val runningAgentId = agentId
        AgentActivityStore.shared.setFollowing(true, runningAgentId)
        generatingWindow = window
        lastGenerationError = null
        lastRunTimedOut = false
        liveRunState = null
        try {
            // priorRunId: the last SUCCEEDED run — completion is detected by a
            // new succeeded id appearing, exactly like a fresh trigger.
            val priorRunId = todaysGenerationRun?.id
            val priorWeeklyIds = weeklyParlays.mapTo(mutableSetOf()) { it.id }
            val outcome = pollTriggerRunUntilComplete(runId = runId, priorRunId = priorRunId)
            when (outcome) {
                is TriggerPollOutcome.Succeeded -> {
                    if (window == GenerationWindow.Week) {
                        pollUntilWeeklyParlayAppears(priorWeeklyIds)
                    } else {
                        pollUntilGenerationCompletes(priorRunId)
                    }
                }
                is TriggerPollOutcome.Failed -> {
                    lastGenerationError = outcome.message
                    // The snapshot still lists the dead run as live. Trying again
                    // would rejoin it instead of starting a new one.
                    fetchSnapshotQuietly()
                }
                is TriggerPollOutcome.TimedOutWaiting -> fetchSnapshotQuietly()
            }
            loadHistory(isOwner = true)
            loadPerformancePicks(isOwner = true)
            when (outcome) {
                // Without the finished run in hand, neither outcome can be claimed.
                is TriggerPollOutcome.Succeeded -> if (!lastRunTimedOut) notifyGenerationFinished(succeeded = true)
                is TriggerPollOutcome.Failed -> notifyGenerationFinished(succeeded = false, note = outcome.message)
                is TriggerPollOutcome.TimedOutWaiting -> {
                    val succeeded = if (window == GenerationWindow.Week) {
                        weeklyParlays.any { it.id !in priorWeeklyIds }
                    } else {
                        todaysGenerationRun?.id != priorRunId
                    }
                    if (succeeded) notifyGenerationFinished(succeeded = true) else reportTimeout(window)
                }
            }
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            lastGenerationError = message(t)
            notifyGenerationFinished(succeeded = false, note = lastGenerationError)
        } finally {
            isGenerating = false
            AgentActivityStore.shared.setFollowing(false, runningAgentId)
            generatingWindow = null
            liveRunState = null
        }
    }

    /**
     * Local "run finished" banner — only shows when the app is backgrounded
     * (the service gates on application state), so the on-screen live card
     * never doubles up with a notification.
     */
    private fun notifyGenerationFinished(succeeded: Boolean, note: String? = null) {
        val owner = snapshot?.agent ?: return
        if (NotificationService.pushDisabled(owner.userId)) return
        val name = owner.name
        NotificationService.postGenerationFinishedNotification(
            agentId = agentId,
            agentName = name,
            picksGenerated = todaysGenerationRun?.picksGenerated ?: todaysPicks.size,
            parlaysGenerated = todaysParlays.size,
            succeeded = succeeded,
            note = note ?: todaysGenerationRun?.slateNote,
        )
    }

    /**
     * Kick off today's run (plus the week-long football parlay when
     * [includeWeekly]) on the store's own scope.
     *
     * Fire-and-forget by design: the caller is a composable that
     * `MainScaffold`'s AnimatedContent will dispose on any back-press or tab
     * switch. Launching from `rememberCoroutineScope()` cancelled the 440×1.5s
     * poll mid-run, so the `finally` cleared `isGenerating` and
     * `notifyGenerationFinished()` never fired — the promised "picks are ready"
     * notification simply never arrived. Watch [generationCompletions] /
     * [lastGenerationError] for the outcome instead of awaiting.
     */
    fun startGeneration(includeWeekly: Boolean = false) {
        if (generationJob?.isActive == true || isGenerating) return
        isGenerationRequested = true
        generationJob = scope.launch {
            try {
                val succeeded = runGeneration(GenerationWindow.Day)
                // Weekly is additive: only attempt it when the daily run landed,
                // matching the screen's old sequencing.
                if (succeeded && includeWeekly) runGeneration(GenerationWindow.Week)
            } finally {
                isGenerationRequested = false
                generationCompletions += 1
            }
        }
    }

    /**
     * Re-attach to a run the snapshot says is already in flight (the user came
     * back mid-run, or the app restarted). Same app-scoped lifetime as
     * [startGeneration] — a resumed poll must survive leaving the screen too.
     */
    fun startResumeIfNeeded() {
        if (generationJob?.isActive == true || isGenerating) return
        if (activeGenerationRun?.triggerRunId == null) return
        isGenerationRequested = true
        generationJob = scope.launch {
            try {
                resumeActiveGenerationIfNeeded()
            } finally {
                isGenerationRequested = false
                generationCompletions += 1
            }
        }
    }

    /** The run may still finish. Say so on screen, and send no result notification. */
    private fun reportTimeout(window: GenerationWindow) {
        lastRunTimedOut = true
        val what = if (window == GenerationWindow.Week) "weekly parlay" else "picks"
        lastGenerationError = "This is taking longer than usual — check back in a few minutes for your $what."
    }

    internal suspend fun runGeneration(window: GenerationWindow): Boolean {
        if (isGenerating) return false
        // A run is already live (e.g. re-entered the page mid-run) — join it
        // rather than triggering a duplicate. The server coalesces too.
        activeGenerationRun?.let { active ->
            // A claim can be visible before dispatch saves its Trigger handle.
            if (active.triggerRunId == null) return false
            resumeActiveGenerationIfNeeded()
            return !lastRunTimedOut && lastGenerationError == null
        }
        AnalyticsService.track("Manual Generation Tapped", mapOf("agent_id" to agentId, "scope" to window.name.lowercase()))
        isGenerating = true
        // Lights the thinking bubble on the Agents tab for as long as this run is followed.
        val runningAgentId = agentId
        AgentActivityStore.shared.setFollowing(true, runningAgentId)
        generatingWindow = window
        lastGenerationError = null
        lastRunTimedOut = false
        liveRunState = null
        try {
            // This client is V3-only: generation always runs on the Trigger.dev
            // agentic engine. `model`/`dryRun` are DEBUG tuning knobs.
            val v3 = AgentV3SettingsStore()
            // Generation runs ASYNC on the server (enqueue → Trigger.dev queue →
            // worker). Capture the current run id so we can poll until a NEW
            // completed run lands — otherwise the spinner clears in ~1s.
            val priorRunId = todaysGenerationRun?.id
            val priorWeeklyIds = weeklyParlays.mapTo(mutableSetOf()) { it.id }
            val trigger = AgentPicksService.requestTriggerV3Generation(
                agentId = agentId,
                dryRun = v3.simulateOnly,
                modelName = v3.model,
                window = if (window == GenerationWindow.Week) "week" else null,
            )
            if (BuildFlags.isDebugBuild) {
                Log.d("V3Gen", "triggered runId=${trigger.runId ?: "nil"}")
            }
            val runId = trigger.runId
            val outcome = if (runId != null) {
                pollTriggerRunUntilComplete(runId = runId, priorRunId = priorRunId)
            } else {
                TriggerPollOutcome.Succeeded
            }
            return when (outcome) {
                is TriggerPollOutcome.Succeeded -> {
                    // The ledger only surfaces `status='succeeded'` runs, so this
                    // picks up the freshly-written picks/no-picks note.
                    if (window == GenerationWindow.Week) {
                        pollUntilWeeklyParlayAppears(priorWeeklyIds)
                    } else {
                        pollUntilGenerationCompletes(priorRunId)
                    }
                    loadHistory(isOwner = true)
                    loadPerformancePicks(isOwner = true)
                    if (!lastRunTimedOut) notifyGenerationFinished(succeeded = true)
                    !lastRunTimedOut
                }
                is TriggerPollOutcome.Failed -> {
                    // A failed run's ledger row never flips to 'succeeded', so
                    // pollUntilGenerationCompletes would burn its full budget —
                    // surface the failure immediately instead.
                    lastGenerationError = outcome.message
                    loadHistory(isOwner = true)
                    loadPerformancePicks(isOwner = true)
                    notifyGenerationFinished(succeeded = false, note = outcome.message)
                    false
                }
                is TriggerPollOutcome.TimedOutWaiting -> {
                    // Never saw a terminal Trigger.dev status within budget. Do
                    // one quiet snapshot check in case it finished right at the
                    // edge, then give up rather than blocking on a second long poll.
                    fetchSnapshotQuietly()
                    loadHistory(isOwner = true)
                    loadPerformancePicks(isOwner = true)
                    val succeeded = if (window == GenerationWindow.Week) {
                        weeklyParlays.any { it.id !in priorWeeklyIds }
                    } else {
                        todaysGenerationRun?.id != priorRunId
                    }
                    if (succeeded) notifyGenerationFinished(succeeded = true) else reportTimeout(window)
                    succeeded
                }
            }
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            lastGenerationError = message(t)
            notifyGenerationFinished(succeeded = false, note = lastGenerationError)
            return false
        } finally {
            isGenerating = false
            AgentActivityStore.shared.setFollowing(false, runningAgentId)
            generatingWindow = null
            liveRunState = null
        }
    }

    /**
     * Poll the run's live status + metadata until it reaches a terminal status
     * or the budget runs out. Budget: 440 attempts × 1.5s (~11 min; task
     * maxDuration is 600s). Cancellation flows from the caller's coroutine.
     */
    private suspend fun pollTriggerRunUntilComplete(
        runId: String,
        priorRunId: String?,
    ): TriggerPollOutcome {
        val maxAttempts = 440
        repeat(maxAttempts) { attempt ->
            if (currentCoroutineContext()[Job]?.isActive == false) return TriggerPollOutcome.TimedOutWaiting
            try {
                val state = TriggerRunStatusService.fetch(runId = runId)
                liveRunState = state
                if (BuildFlags.isDebugBuild) {
                    val m = state.metadata
                    Log.d(
                        "V3Poll",
                        "#$attempt status=${state.status} turn=${m.turn ?: -1}/${m.maxTurns ?: -1} " +
                            "tools=${m.toolCalls ?: -1} picks=${m.picksAccepted ?: -1}",
                    )
                }
                if (state.isTerminal) {
                    return if (state.isSuccessful) {
                        TriggerPollOutcome.Succeeded
                    } else {
                        TriggerPollOutcome.Failed(
                            state.metadata.note ?: "Generation failed (${state.status}). Please try again.",
                        )
                    }
                }
            } catch (cancellation: CancellationException) {
                throw cancellation
            } catch (t: Throwable) {
                // Surface the failure in debug (the poll used to swallow it,
                // hiding that the direct-to-Trigger fetch was 401'ing).
                if (BuildFlags.isDebugBuild) Log.d("V3Poll", "#$attempt fetch FAILED: $t")
            }
            delay(1_500)
        }
        return TriggerPollOutcome.TimedOutWaiting
    }

    /**
     * Poll the detail snapshot until a NEW succeeded run appears (its id differs
     * from `priorRunId`) or we hit the cap (60 attempts × 4s ~4 min). The
     * snapshot RPC only surfaces `status='succeeded'` runs, so a changed id ==
     * "this generation finished". Uses a silent fetch so `snapshotLoadState`
     * doesn't flicker under the spinner.
     */
    private suspend fun pollUntilGenerationCompletes(priorRunId: String?) {
        val maxAttempts = 60
        repeat(maxAttempts) {
            val cur = fetchSnapshotQuietly()?.todaysGenerationRun?.id
            if (cur != null && cur != priorRunId) return
            delay(4_000)
        }
        // A missing snapshot cannot prove that the agent passed on all picks.
        reportTimeout(GenerationWindow.Day)
    }

    /** Weekly completion is a new ticket, not a daily generation-ledger id. */
    private suspend fun pollUntilWeeklyParlayAppears(priorIds: Set<String>) {
        repeat(15) {
            if (fetchSnapshotQuietly()?.weeklyParlays?.any { it.id !in priorIds } == true) return
            delay(2_000)
        }
    }

    // MARK: - Mutations

    /**
     * Activate or pause the agent, then refresh the snapshot. Pausing is always
     * allowed, and activating stops at the plan's cap. RLS enforces the plan's
     * own limit on the write. On false, [lastActivationError] says why.
     */
    suspend fun setActive(value: Boolean): Boolean {
        if (isVisualFixture) {
            setActiveLocally(value)
            return true
        }
        if (isUpdatingActive) return false
        isUpdatingActive = true
        lastActivationError = null
        try {
            if (value && snapshot?.agent?.isActive != true) {
                val viewer = backend.viewerId() ?: throw AgentAuthorizedActionsService.ActionException.NoSession()
                val cap = AgentEntitlementsStore.MAX_CONCURRENT_ACTIVE_AGENTS
                if (backend.otherActiveAgents(viewer, agentId) >= cap) {
                    lastActivationError = "You can have $cap active agents. Pause one first."
                    return false
                }
            }
            backend.setActive(agentId, value)
            refreshSnapshot()
            if (snapshotLoadState != LoadState.Loaded) {
                // The write went through and only the re-read failed.
                setActiveLocally(value)
                return true
            }
            // An update that RLS matches to no row succeeds without changing
            // anything, so trust the re-read value.
            if (snapshot?.agent?.isActive != value) {
                lastActivationError = "The change was not saved. Please try again."
                return false
            }
            return true
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            lastActivationError = message(t)
            return false
        } finally {
            isUpdatingActive = false
        }
    }

    private fun setActiveLocally(value: Boolean) {
        snapshot = snapshot?.let { it.copy(agent = it.agent?.copy(isActive = value)) }
    }

    /** Toggle autopilot via the granular service. Optimistic — refresh on failure restores truth. */
    suspend fun setAutoGenerate(value: Boolean): Boolean {
        return try {
            AgentService.setAutoGenerate(agentId = agentId, autoGenerate = value)
            snapshot = snapshot?.let { it.copy(agent = it.agent?.copy(autoGenerate = value)) }
            refreshSnapshot()
            true
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            false
        }
    }

    /**
     * Persist just the autopilot schedule (partial `update_agent`). Used by the
     * AutoPilot bottom sheet so the user can retime autopilot without opening
     * full Settings. Refreshes the snapshot on success.
     */
    suspend fun setAutoGenerateTime(time: String, timezone: String): Boolean =
        saveSettings(
            buildJsonObject {
                put("auto_generate_time", time)
                put("auto_generate_timezone", timezone)
            },
        )

    /**
     * Full-form save (called from AgentSettingsView). Routes through the
     * `update_agent` action. On success, refreshes the snapshot.
     */
    suspend fun saveSettings(payload: JsonObject): Boolean {
        return try {
            val saved = AgentAuthorizedActionsService.updateAgent(agentId = agentId, payload = payload)
            // The update returns the full profile. Keep that acknowledged edit even
            // when the subsequent snapshot refresh loses connectivity.
            snapshot = (snapshot ?: AgentDetailSnapshot()).copy(agent = saved)
            refreshSnapshot()
            true
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            lastGenerationError = message(t)
            false
        }
    }

    /** Optimistically delete a pending pick/parlay; server enforces settlement rules. */
    suspend fun deleteBetItem(item: AgentBetItem): Boolean {
        if (item.result != AgentPick.PickResultStatus.PENDING || item.id in locallyDeletedItemIds) return false
        if (isVisualFixture) {
            locallyDeletedItemIds = locallyDeletedItemIds + item.id
            return true
        }
        locallyDeletedItemIds = locallyDeletedItemIds + item.id
        lastDeleteError = null
        return try {
            when (item) {
                is AgentBetItem.Pick -> AgentAuthorizedActionsService.deletePick(agentId, item.pick.id)
                is AgentBetItem.Parlay -> AgentAuthorizedActionsService.deleteParlay(agentId, item.parlay.id)
            }
            refreshSnapshot()
            loadPerformancePicks(isOwner = true)
            removeDeletedItemFromCaches(item)
            locallyDeletedItemIds = locallyDeletedItemIds - item.id
            true
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            locallyDeletedItemIds = locallyDeletedItemIds - item.id
            lastDeleteError = message(t)
            false
        }
    }

    fun clearDeleteError() {
        lastDeleteError = null
    }

    /**
     * Keep a successful server delete gone even when the follow-up refresh
     * fails and leaves an older snapshot/cache in memory. The optimistic
     * tombstone can then be released without briefly resurrecting the ticket.
     */
    private fun removeDeletedItemFromCaches(item: AgentBetItem) {
        when (item) {
            is AgentBetItem.Pick -> {
                val id = item.pick.id
                pickHistory = pickHistory.filterNot { it.id == id }
                performancePicks = performancePicks.filterNot { it.id == id }
                snapshot = snapshot?.copy(todaysPicks = snapshot?.todaysPicks.orEmpty().filterNot { it.id == id })
            }
            is AgentBetItem.Parlay -> {
                val id = item.parlay.id
                parlayHistory = parlayHistory.filterNot { it.id == id }
                performanceParlays = performanceParlays.filterNot { it.id == id }
                snapshot = snapshot?.copy(
                    todaysParlays = snapshot?.todaysParlays.orEmpty().filterNot { it.id == id },
                    weeklyParlays = snapshot?.weeklyParlays.orEmpty().filterNot { it.id == id },
                )
            }
        }
    }

    /**
     * Delete the agent. Mirrors RN's destroy path. View navigates back.
     *
     * Server-only — prefer [AgentsStore.delete] from a screen that can reach the
     * shared list store: this one cannot drop the row, so the Agents tab keeps
     * rendering a deleted (and still tappable) agent until it refetches.
     */
    suspend fun delete(): Boolean {
        return try {
            AgentService.delete(agentId = agentId)
            true
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            lastGenerationError = message(t)
            false
        }
    }

    // MARK: - Lifecycle teardown

    fun close() = scope.cancel()

    companion object {
        const val pickHistoryPreviewLimit = 7
        internal const val ACTIVITY_PAGE_SIZE = 30

        /** Graded picks from prior game dates only — excludes today and pending rows. */
        fun isPickHistoryEligible(pick: AgentPick, todayStr: String): Boolean {
            if (pick.gameDate >= todayStr) return false
            return when (pick.result) {
                AgentPick.PickResultStatus.WON,
                AgentPick.PickResultStatus.LOST,
                AgentPick.PickResultStatus.PUSH -> true
                AgentPick.PickResultStatus.PENDING -> false
            }
        }

        /** Parlay mirror of [isPickHistoryEligible], keyed on the ticket's display date + rolled-up result. */
        fun isParlayHistoryEligible(parlay: AgentParlay, todayStr: String): Boolean {
            val date = parlay.displayDate
            if (date.isEmpty() || date >= todayStr) return false
            return when (parlay.result) {
                AgentPick.PickResultStatus.WON,
                AgentPick.PickResultStatus.LOST,
                AgentPick.PickResultStatus.PUSH -> true
                AgentPick.PickResultStatus.PENDING -> false
            }
        }

        fun filterPickHistoryPreview(picks: List<AgentPick>, limit: Int): List<AgentPick> {
            val todayStr = slateDate()
            return picks.filter { isPickHistoryEligible(it, todayStr) }.take(limit)
        }

        private fun message(t: Throwable): String =
            t.message?.takeIf { it.isNotEmpty() } ?: "Unknown error"

        /** Today's Eastern slate date, the same day the snapshot RPC uses. */
        private fun slateDate(): String = ServiceDates.todayET()

        /**
         * When today's manual checks reset. The enqueue RPC uses New York calendar
         * days, which last 23 or 25 hours when daylight saving changes.
         */
        fun nextManualReset(after: Instant): Instant =
            after.atZone(ServiceDates.ET).toLocalDate().plusDays(1).atStartOfDay(ServiceDates.ET).toInstant()
    }
}
