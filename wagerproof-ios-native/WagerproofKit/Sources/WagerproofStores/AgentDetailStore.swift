import Foundation
import Observation
import WagerproofModels
import WagerproofServices

/// Source of truth for a single agent's detail screen (owner *or* public view).
/// Ports the React-Query trio in `hooks/useAgentPicks.ts`
/// (`useAgentDetailSnapshot`, `useAgentPicks`, `useGeneratePicks`) into one
/// observable store.
///
/// The store fetches:
///   - `snapshot` (agent + perf + today's picks + today's run + can_view +
///     is_following) via `agent-authorized-action-v1 / detail_snapshot`.
///   - `pickHistory` — recent preview for the history list.
///   - `performancePicks` — full history for performance charts.
@Observable
@MainActor
public final class AgentDetailStore {
    public static let pickHistoryPreviewLimit = 7

    public enum LoadState: Equatable, Sendable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    public enum PickFilter: String, CaseIterable, Sendable, Hashable {
        case all
        case won
        case lost

        public var label: String {
            switch self {
            case .all: return "All"
            case .won: return "Won"
            case .lost: return "Lost"
            }
        }
    }

    // MARK: - Identity / lifecycle
    public private(set) var agentId: String

    // MARK: - Snapshot state
    public private(set) var snapshot: AgentDetailSnapshot?
    public private(set) var snapshotLoadState: LoadState = .idle

    // MARK: - History state
    public private(set) var pickHistory: [AgentPick] = []
    public private(set) var parlayHistory: [AgentParlay] = []
    public private(set) var historyLoadState: LoadState = .idle
    public private(set) var performancePicks: [AgentPick] = []
    public private(set) var performanceParlays: [AgentParlay] = []
    public private(set) var performanceLoadState: LoadState = .idle

    // MARK: - Activity state (owner's run history)
    static let activityPageSize = 30
    /// Newest first. Kept on screen while a refresh or an older page loads, and
    /// after either one fails.
    public private(set) var activityRuns: [AgentActivityRun] = []
    public private(set) var activityLoadState: LoadState = .idle
    public private(set) var hasMoreActivity: Bool = false
    @ObservationIgnored private var activityRows: [AgentActivityLedgerRow] = []
    @ObservationIgnored private var activityOwnerId: String?
    /// Identifies the newest request. A result from any earlier one is dropped.
    @ObservationIgnored private var activityRequest = 0

    private var manualBalance: (day: String, used: Int)?
    @ObservationIgnored private var balanceRequest = 0

    // MARK: - Activation state
    /// Why the last `setActive` returned false.
    public private(set) var lastActivationError: String?
    @ObservationIgnored private var isUpdatingActive = false

    /// Which product a generation run builds: today's picks or the ONE
    /// week-long NFL/CFB parlay (separate server-side budgets).
    public enum GenerationWindow: String, Sendable {
        case day
        case week
    }

    // MARK: - Generation state
    public private(set) var isGenerating: Bool = false
    /// Non-nil while a run is live — tells the view WHICH section renders the
    /// live generation card (daily rail vs Week Long Parlays section).
    public private(set) var generatingWindow: GenerationWindow?
    public private(set) var lastGenerationError: String?
    public private(set) var liveRunState: TriggerV3RunStatus? {
        didSet { if let liveRunState { reviewProgress.update(liveRunState) } }
    }
    /// Steps of the newest run. Kept after it ends so its log stays readable.
    public private(set) var reviewProgress = AgentReviewProgress()
    /// The last run was still going when the app stopped waiting for it.
    public private(set) var lastRunTimedOut = false

    // MARK: - Deletion state
    /// Optimistic overlay for swipe-to-trash: `AgentBetItem.id`s removed
    /// locally while the server delete is in flight. Cleared on success (the
    /// refreshed data no longer contains them) or rollback on failure.
    public private(set) var locallyDeletedItemIds: Set<String> = []
    public var lastDeleteError: String?

    // MARK: - View-driven filter (history)
    public var pickFilter: PickFilter = .all

    #if DEBUG
    @ObservationIgnored private var isPreview = false

    public func debugSetPreview(
        snapshot: AgentDetailSnapshot,
        history: [AgentPick],
        working: Bool,
        activityRuns: [AgentActivityRun] = []
    ) {
        isPreview = true
        activityRequest += 1
        activityRows = []
        self.activityRuns = activityRuns
        activityLoadState = .loaded
        hasMoreActivity = false
        self.snapshot = snapshot
        snapshotLoadState = .loaded
        pickHistory = history
        performancePicks = history + snapshot.todaysPicks
        historyLoadState = .loaded
        performanceLoadState = .loaded
        isGenerating = working
        let sample = #"{"id":"fixture","status":"EXECUTING","metadata":{"currentTool":"Comparing lines","currentToolDetail":"NBA","turn":6,"maxTurns":12,"toolCalls":9,"picksAccepted":2}}"#
        liveRunState = working ? try? JSONDecoder().decode(TriggerV3RunStatus.self, from: Data(sample.utf8)) : nil
    }

    /// Plays one worker update in a fixture. Pass nil to end the run.
    public func debugSetRun(_ json: String?, automatic: Bool = false, error: String? = nil) {
        guard isPreview else { return }
        lastGenerationError = error
        guard let json else {
            isGenerating = false
            generatingWindow = nil
            liveRunState = nil
            return
        }
        if !isGenerating {
            isGenerating = true
            generatingWindow = .day
            reviewProgress = AgentReviewProgress(isAutomatic: automatic)
        }
        liveRunState = try? JSONDecoder().decode(TriggerV3RunStatus.self, from: Data(json.utf8))
    }
    #endif

    /// The server calls behind Activity and activation. Tests replace them.
    struct Backend: Sendable {
        var viewerId: @Sendable () async -> String? = { await AgentActivityService.currentUserId() }
        var snapshot: @Sendable (_ agentId: String) async throws -> AgentDetailSnapshot = {
            try await AgentPicksService.fetchDetailSnapshot(agentId: $0)
        }
        var runs: @Sendable (_ agentId: String, _ ownerId: String, _ through: String?, _ limit: Int) async throws -> [AgentActivityLedgerRow] = {
            try await AgentActivityService.fetchRuns(agentId: $0, ownerId: $1, through: $2, limit: $3)
        }
        var dailyRuns: @Sendable (_ agentId: String, _ ownerId: String, _ day: String) async throws -> [AgentActivityLedgerRow] = {
            try await AgentActivityService.fetchDailyRuns(agentId: $0, ownerId: $1, day: $2)
        }
        var otherActiveAgents: @Sendable (_ ownerId: String, _ agentId: String) async throws -> Int = {
            try await AgentService.activeAgentCount(userId: $0, excluding: $1)
        }
        var setActive: @Sendable (_ agentId: String, _ isActive: Bool) async throws -> Void = {
            try await AgentService.setActive(agentId: $0, isActive: $1)
        }
    }

    @ObservationIgnored private let backend: Backend

    public convenience init(agentId: String) {
        self.init(agentId: agentId, backend: Backend())
    }

    init(agentId: String, backend: Backend) {
        self.agentId = agentId
        self.backend = backend
    }

    // MARK: - Derived

    /// The Agent + Performance pair, surfaced as `AgentWithPerformance` so
    /// view code can reuse the existing helpers (`AgentSparkline`, etc.).
    public var agentWithPerformance: AgentWithPerformance? {
        guard let agent = snapshot?.agent else { return nil }
        return AgentWithPerformance(agent: agent, performance: snapshot?.performance)
    }

    public var todaysPicks: [AgentPick] {
        let fromSnapshot = snapshot?.todaysPicks ?? []
        if !fromSnapshot.isEmpty { return fromSnapshot.filter { !isDeleted(pickId: $0.id) } }
        // Snapshot only includes today's picks when the server grants Pro
        // entitlement. Owners on the free tier still load history via direct
        // reads — surface today's slice from that cache when available.
        // >= today, not ==: football picks target games days out and the strict
        // match hid them (mirrors get_agent_detail_snapshot_v3's rail).
        let todayStr = HomeFeedFormat.dateKey(Date())
        return performancePicks.filter { $0.gameDate >= todayStr && !isDeleted(pickId: $0.id) }
    }

    /// Today's parlay tickets — same snapshot-first / direct-read-fallback
    /// shape as `todaysPicks` (the snapshot only carries them when the server
    /// grants pick visibility). Weekly-scope tickets are excluded here; they are
    /// merged into the single rail via `activeBetItems` (see `weeklyParlays`).
    public var todaysParlays: [AgentParlay] {
        let fromSnapshot = (snapshot?.todaysParlays ?? []).filter { !$0.isWeekly }
        if !fromSnapshot.isEmpty { return fromSnapshot.filter { !isDeleted(parlayId: $0.id) } }
        let todayStr = HomeFeedFormat.dateKey(Date())
        return performanceParlays.filter { !$0.isWeekly && $0.displayDate >= todayStr && !isDeleted(parlayId: $0.id) }
    }

    /// Active week-long parlay tickets for the current football week —
    /// snapshot-first, with a direct-read fallback for free-tier owners.
    /// The ticket persists here through Monday night (server keys the window
    /// by `week_key`; the fallback approximates it with displayDate >= today,
    /// since a weekly ticket's target_date is the week's Monday).
    public var weeklyParlays: [AgentParlay] {
        let fromSnapshot = (snapshot?.weeklyParlays ?? []).filter { !isDeleted(parlayId: $0.id) }
        if !fromSnapshot.isEmpty { return fromSnapshot }
        let todayStr = HomeFeedFormat.dateKey(Date())
        return performanceParlays.filter {
            $0.isWeekly && !isDeleted(parlayId: $0.id)
                && ($0.result == .pending || $0.displayDate >= todayStr)
        }
    }

    /// Weekly tickets as bet items (newest first). Retained for callers that
    /// want the weekly slice on its own; the detail screen now folds these into
    /// `activeBetItems` (one unified rail) rather than a separate section.
    public var weeklyBetItems: [AgentBetItem] {
        weeklyParlays.map(AgentBetItem.parlay).sorted { $0.createdAt > $1.createdAt }
    }

    /// Today's picks + parlays interleaved (newest first) — feeds the unified
    /// Today's Picks rail.
    public var todaysBetItems: [AgentBetItem] {
        let items = todaysPicks.map(AgentBetItem.pick) + todaysParlays.map(AgentBetItem.parlay)
        return items.sorted { $0.createdAt > $1.createdAt }
    }

    /// EVERY active bet item — today's picks, today's parlays, AND week-long
    /// parlays — interleaved newest-first. Week-long tickets are no longer broken
    /// out into their own section; they live in the single unified picks rail.
    public var activeBetItems: [AgentBetItem] {
        let items = todaysPicks.map(AgentBetItem.pick)
            + todaysParlays.map(AgentBetItem.parlay)
            + weeklyParlays.map(AgentBetItem.parlay)
        return items.sorted { $0.createdAt > $1.createdAt }
    }

    private func isDeleted(pickId: String) -> Bool {
        locallyDeletedItemIds.contains("pick_\(pickId)")
    }

    private func isDeleted(parlayId: String) -> Bool {
        locallyDeletedItemIds.contains("parlay_\(parlayId)")
    }

    /// An empty view is not evidence that the owner needs a new run. A
    /// completed review survives a missing/deleted ticket, and direct history
    /// can provide tickets that the entitlement-filtered snapshot omitted.
    public enum DailyReviewState: Equatable {
        case loading, unavailable, running, tickets, passed, reviewed, ready
    }

    public var dailyReviewState: DailyReviewState {
        if isGenerating || activeGenerationRun != nil { return .running }
        if !activeBetItems.isEmpty { return .tickets }
        if let run = todaysGenerationRun { return run.picksGenerated == 0 ? .passed : .reviewed }
        if case .failed = snapshotLoadState { return .unavailable }
        guard snapshotLoadState == .loaded, let agent = snapshot?.agent else {
            return snapshotLoadState == .loaded ? .unavailable : .loading
        }
        if !serverCanViewAgentPicks {
            if case .failed = performanceLoadState { return .unavailable }
            guard performanceLoadState == .loaded else { return .loading }
        }
        let day = HomeFeedFormat.dateKey(Date())
        if agent.lastGenerationDate == day && agent.dailyGenerationCount > 0 { return .reviewed }
        return .ready
    }

    public var todaysGenerationRun: AgentGenerationRunSummary? {
        snapshot?.todaysGenerationRun
    }

    /// A run that's live RIGHT NOW (queued/processing, per the snapshot).
    /// Non-nil ⇒ the UI should show the generating state and resume polling
    /// rather than offering a fresh trigger.
    public var activeGenerationRun: AgentGenerationRunSummary? {
        snapshot?.activeGenerationRun
    }

    /// Server-reported visibility flag. We deliberately keep this here for
    /// callers that want raw access — the UI gates on the local entitlements
    /// store, mirroring the RN screen's "trust local RC SDK" comment.
    public var serverCanViewAgentPicks: Bool {
        snapshot?.canViewAgentPicks ?? false
    }

    public var isFollowingFromSnapshot: Bool? {
        snapshot?.isFollowing
    }

    /// Filtered slice of `pickHistory` matching `pickFilter`. Driven entirely
    /// from local state so flipping filters never re-hits the network.
    public var filteredPickHistory: [AgentPick] {
        switch pickFilter {
        case .all: return pickHistory
        case .won: return pickHistory.filter { $0.result == .won }
        case .lost: return pickHistory.filter { $0.result == .lost }
        }
    }

    /// The COMPLETE graded pick history (prior-date won/lost/push picks),
    /// newest first. Backs the Pick History folder + its browse sheet. Derived
    /// from the full `performancePicks` set; falls back to the loaded preview
    /// when performance picks haven't arrived yet, so the folder is never empty
    /// while history exists.
    public var fullPickHistory: [AgentPick] {
        let todayStr = HomeFeedFormat.dateKey(Date())
        let graded = performancePicks.filter { Self.isPickHistoryEligible($0, todayStr: todayStr) }
        let base = graded.isEmpty ? pickHistory : graded
        return base.sorted { lhs, rhs in
            if lhs.gameDate != rhs.gameDate { return lhs.gameDate > rhs.gameDate }
            return lhs.createdAt > rhs.createdAt
        }
    }

    /// The graded pick history interleaved with graded parlay tickets, newest
    /// first — backs the unified Pick History folder/rolodex.
    public var fullBetHistory: [AgentBetItem] {
        let todayStr = HomeFeedFormat.dateKey(Date())
        let gradedParlays = (performanceParlays.isEmpty ? parlayHistory : performanceParlays)
            .filter { Self.isParlayHistoryEligible($0, todayStr: todayStr) }
        let items = fullPickHistory.map(AgentBetItem.pick) + gradedParlays.map(AgentBetItem.parlay)
        return items.sorted { lhs, rhs in
            if lhs.gameDate != rhs.gameDate { return lhs.gameDate > rhs.gameDate }
            return lhs.createdAt > rhs.createdAt
        }
    }

    /// Graded picks from prior game dates only — excludes today and pending rows.
    static func isPickHistoryEligible(_ pick: AgentPick, todayStr: String) -> Bool {
        guard pick.gameDate < todayStr else { return false }
        switch pick.result {
        case .won, .lost, .push: return true
        case .pending: return false
        }
    }

    /// Parlay mirror of `isPickHistoryEligible`, keyed on the ticket's
    /// target/display date and rolled-up result.
    static func isParlayHistoryEligible(_ parlay: AgentParlay, todayStr: String) -> Bool {
        let date = parlay.displayDate
        guard !date.isEmpty, date < todayStr else { return false }
        switch parlay.result {
        case .won, .lost, .push: return true
        case .pending: return false
        }
    }

    static func filterPickHistoryPreview(_ picks: [AgentPick], limit: Int) -> [AgentPick] {
        let todayStr = HomeFeedFormat.dateKey(Date())
        return Array(
            picks
                .filter { isPickHistoryEligible($0, todayStr: todayStr) }
                .prefix(limit)
        )
    }

    /// The enqueue RPC uses New York calendar days. The interval can be 23
    /// or 25 hours when daylight saving changes.
    public static func nextManualReset(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = HomeFeedFormat.eastern
        return calendar.dateInterval(of: .day, for: date)!.end
    }

    /// An unavailable balance should never display three unused runs or block
    /// an entitled owner. The enqueue RPC still enforces the actual limit.
    public func regenerationsRemaining(maxDaily: Int = 5, now: Date = Date()) -> Int? {
        let day = HomeFeedFormat.dateKey(now)
        #if DEBUG
        // Screenshot fixtures carry the simulated balance on the agent.
        if isPreview, let agent = snapshot?.agent {
            return max(0, maxDaily - (agent.lastGenerationDate == day ? agent.dailyGenerationCount : 0))
        }
        #endif
        guard let manualBalance, manualBalance.day == day else { return nil }
        return max(0, maxDaily - manualBalance.used)
    }

    /// Mirror enqueue_manual_generation_run_v3_trigger. A completed pass,
    /// queued run or retry occupies one slot. Terminal failures release it.
    /// Never infer usage from ticket count, profile counters or recent activity.
    public func refreshManualBalance(now: Date = Date()) async {
        #if DEBUG
        if isPreview { return }
        #endif
        balanceRequest += 1
        let request = balanceRequest
        let day = HomeFeedFormat.dateKey(now)
        let viewer = await backend.viewerId()
        guard request == balanceRequest, !Task.isCancelled else { return }
        guard let viewer, snapshot?.agent?.userId.lowercased() == viewer, serverCanViewAgentPicks else {
            manualBalance = nil
            return
        }
        let rows = try? await backend.dailyRuns(agentId, viewer, day)
        guard request == balanceRequest, !Task.isCancelled else { return }
        manualBalance = rows.map { rows in
            let charged = rows.filter {
                $0.generationType == "manual" && $0.runScope == "daily" && $0.targetDate == day &&
                $0.status != "canceled" && $0.status != "failed_terminal"
            }
            return (day, Set(charged.map(\.id)).count)
        }
    }

    /// Weekly-parlay budget left this football week. Server-computed in the
    /// snapshot (the client never replicates the Tue→Mon week math); optimistic
    /// default before the snapshot lands.
    public func weeklyGenerationsRemaining(maxWeekly: Int = 3) -> Int {
        snapshot?.weeklyGenerationsRemaining ?? maxWeekly
    }

    // MARK: - Loaders

    @ObservationIgnored private var snapshotRequest = 0

    /// An older request (e.g. the initial detail load) must never overwrite
    /// the snapshot fetched when the home check finished.
    public func refreshSnapshot() async {
        snapshotRequest += 1
        let request = snapshotRequest
        snapshotLoadState = .loading
        do {
            let snap = try await backend.snapshot(agentId)
            guard request == snapshotRequest else { return }
            self.snapshot = snap
            self.snapshotLoadState = .loaded
        } catch {
            guard request == snapshotRequest else { return }
            self.snapshotLoadState = .failed(Self.message(from: error))
        }
    }

    /// Load the recent pick-history preview (last `pickHistoryPreviewLimit`
    /// picks) plus the parlay preview. Both fetches run concurrently; a parlay
    /// failure never blanks the pick history (parlays are additive).
    public func loadHistory(isOwner: Bool = false) async {
        historyLoadState = .loading
        do {
            let preview: [AgentPick]
            if isOwner {
                async let parlaysTask = loadParlayHistoryPreviewPreferringDirectRead()
                preview = try await loadHistoryPreviewPreferringDirectRead()
                self.parlayHistory = (try? await parlaysTask) ?? self.parlayHistory
            } else {
                async let parlaysTask = loadParlayHistoryPreviewPreferringAuthorizedPage()
                preview = try await loadHistoryPreviewPreferringAuthorizedPage()
                self.parlayHistory = (try? await parlaysTask) ?? self.parlayHistory
            }
            self.pickHistory = preview
            self.historyLoadState = .loaded
        } catch {
            self.historyLoadState = .failed(Self.message(from: error))
        }
    }

    /// Load the full pick + parlay sets used by performance charts.
    public func loadPerformancePicks(isOwner: Bool = false) async {
        performanceLoadState = .loading
        do {
            let allPicks: [AgentPick]
            if isOwner {
                async let parlaysTask = loadAllParlaysPreferringDirectRead()
                allPicks = try await loadAllPicksPreferringDirectRead()
                self.performanceParlays = (try? await parlaysTask) ?? self.performanceParlays
            } else {
                async let parlaysTask = loadAllParlaysPreferringAuthorizedPage()
                allPicks = try await loadAllPicksPreferringAuthorizedPage()
                self.performanceParlays = (try? await parlaysTask) ?? self.performanceParlays
            }
            self.performancePicks = allPicks
            self.performanceLoadState = .loaded
        } catch {
            self.performanceLoadState = .failed(Self.message(from: error))
        }
    }

    // MARK: - Activity

    /// Load the signed-in owner's run history. The default call loads or
    /// refreshes the newest page and replaces any request in flight, so a run
    /// that just ended is never missed. `older: true` appends the next page and
    /// does nothing while a request is running or when no rows remain.
    public func loadActivity(older: Bool = false) async {
        #if DEBUG
        if isPreview { return }
        #endif
        if older {
            guard hasMoreActivity, activityLoadState != .loading else { return }
        }
        activityRequest += 1
        let request = activityRequest
        activityLoadState = .loading
        do {
            guard let viewerId = await backend.viewerId() else {
                guard request == activityRequest else { return }
                clearActivity()
                throw AgentAuthorizedActionsService.ActionError.noSession
            }
            guard request == activityRequest else { return }
            // Never leave one account's runs on screen for another.
            if activityOwnerId != viewerId {
                clearActivity()
                activityOwnerId = viewerId
            }

            // The snapshot carries the server's entitlement decision. The
            // ledger's RLS only checks who owns the row.
            if snapshot == nil {
                await refreshSnapshot()
                guard request == activityRequest else { return }
                try Task.checkCancellation()
                if case .failed(let message) = snapshotLoadState {
                    throw AgentAuthorizedActionsService.ActionError.server(message)
                }
            }
            guard let current = snapshot, current.canViewAgentPicks,
                  current.agent?.userId.lowercased() == viewerId else {
                clearActivity()
                throw AgentAuthorizedActionsService.ActionError.server("Activity is only available to this agent's owner.")
            }

            // One extra row tells us whether another page exists.
            let through = older ? activityRows.last?.createdAt : nil
            // The timestamp cursor is inclusive. Reserve room for all repeated
            // boundary rows so a batch at the same instant cannot stall paging.
            let overlap = through.map { time in
                activityRows.reversed().prefix { $0.createdAt == time }.count
            } ?? 0
            let limit = Self.activityPageSize + overlap
            let fetched = try await backend.runs(agentId, viewerId, through, limit + 1)
            guard request == activityRequest else { return }
            try Task.checkCancellation()
            mergeActivity(fetched, isFirstPage: through == nil, limit: limit)
            activityLoadState = .loaded
        } catch {
            guard request == activityRequest else { return }
            if error is CancellationError || Task.isCancelled {
                // The user left the tab. The next visit loads again.
                activityLoadState = activityRows.isEmpty ? .idle : .loaded
            } else {
                activityLoadState = .failed(Self.message(from: error))
            }
        }
    }

    private func mergeActivity(_ fetched: [AgentActivityLedgerRow], isFirstPage: Bool, limit: Int) {
        let hasMore = fetched.count > limit
        let page = Array(fetched.prefix(limit))
        if isFirstPage {
            let ids = Set(page.map(\.id))
            // Older pages stay only if the new first page reaches them.
            // Otherwise there is a gap, and paging restarts from the top.
            if hasMore, let oldest = page.last?.createdAt, activityRows.contains(where: { ids.contains($0.id) }) {
                let older = activityRows.filter { !ids.contains($0.id) && $0.createdAt <= oldest }
                activityRows = page + older
                // With no older rows kept, this page alone decides.
                if older.isEmpty { hasMoreActivity = true }
            } else {
                activityRows = page
                hasMoreActivity = hasMore
            }
        } else {
            // The cursor is inclusive, so the first rows repeat.
            let known = Set(activityRows.map(\.id))
            let new = page.filter { !known.contains($0.id) }
            activityRows += new
            hasMoreActivity = hasMore && !new.isEmpty
        }
        activityRuns = activityRows.map(AgentActivityRun.init(row:))
    }

    private func clearActivity() {
        activityRows = []
        activityRuns = []
        activityOwnerId = nil
        hasMoreActivity = false
    }

    private func loadHistoryPreviewPreferringDirectRead() async throws -> [AgentPick] {
        let limit = Self.pickHistoryPreviewLimit
        let direct = try await AgentPicksService.fetchGradedPickHistory(agentId: agentId, limit: limit)
        if !direct.isEmpty { return direct }
        return try await loadHistoryPage(limit: limit)
    }

    private func loadHistoryPreviewPreferringAuthorizedPage() async throws -> [AgentPick] {
        let limit = Self.pickHistoryPreviewLimit
        let paged = try await loadHistoryPage(limit: limit)
        if !paged.isEmpty { return paged }
        return try await AgentPicksService.fetchGradedPickHistory(agentId: agentId, limit: limit)
    }

    private func loadAllPicksPreferringDirectRead() async throws -> [AgentPick] {
        let direct = try await AgentPicksService.fetchPicks(agentId: agentId)
        if !direct.isEmpty { return direct }
        return try await loadAllPicksViaAuthorizedPage()
    }

    private func loadAllPicksPreferringAuthorizedPage() async throws -> [AgentPick] {
        let paged = try await loadAllPicksViaAuthorizedPage()
        if !paged.isEmpty { return paged }
        return try await AgentPicksService.fetchPicks(agentId: agentId)
    }

    private func loadHistoryPage(limit: Int) async throws -> [AgentPick] {
        let page = try await AgentPicksService.fetchPicksPage(
            agentId: agentId,
            filter: "all",
            pageSize: 50,
            cursor: nil,
            includeOverlap: false
        )
        return Self.filterPickHistoryPreview(page.picks, limit: limit)
    }

    private func loadAllPicksViaAuthorizedPage() async throws -> [AgentPick] {
        var allPicks: [AgentPick] = []
        var cursor: String? = nil
        repeat {
            let page = try await AgentPicksService.fetchPicksPage(
                agentId: agentId,
                filter: "all",
                pageSize: 50,
                cursor: cursor,
                includeOverlap: false
            )
            allPicks.append(contentsOf: page.picks)
            guard page.hasMore, let next = page.nextCursor, !next.isEmpty else { break }
            cursor = next
        } while true
        return allPicks
    }

    // MARK: - Parlay loaders (same dual-path shape as the pick loaders)

    private func loadParlayHistoryPreviewPreferringDirectRead() async throws -> [AgentParlay] {
        let limit = Self.pickHistoryPreviewLimit
        let direct = try await AgentPicksService.fetchGradedParlayHistory(agentId: agentId, limit: limit)
        if !direct.isEmpty { return direct }
        return try await loadParlayHistoryPage(limit: limit)
    }

    private func loadParlayHistoryPreviewPreferringAuthorizedPage() async throws -> [AgentParlay] {
        let limit = Self.pickHistoryPreviewLimit
        let paged = try await loadParlayHistoryPage(limit: limit)
        if !paged.isEmpty { return paged }
        return try await AgentPicksService.fetchGradedParlayHistory(agentId: agentId, limit: limit)
    }

    private func loadAllParlaysPreferringDirectRead() async throws -> [AgentParlay] {
        let direct = try await AgentPicksService.fetchParlays(agentId: agentId)
        if !direct.isEmpty { return direct }
        return try await loadParlaysViaAuthorizedPage()
    }

    private func loadAllParlaysPreferringAuthorizedPage() async throws -> [AgentParlay] {
        let paged = try await loadParlaysViaAuthorizedPage()
        if !paged.isEmpty { return paged }
        return try await AgentPicksService.fetchParlays(agentId: agentId)
    }

    private func loadParlayHistoryPage(limit: Int) async throws -> [AgentParlay] {
        let todayStr = HomeFeedFormat.dateKey(Date())
        return Array(
            try await loadParlaysViaAuthorizedPage()
                .filter { Self.isParlayHistoryEligible($0, todayStr: todayStr) }
                .prefix(limit)
        )
    }

    /// The picks-page RPC carries parlays on the FIRST page only (tickets are
    /// few — they don't join the pick cursor), so one uncursored fetch is the
    /// complete set.
    private func loadParlaysViaAuthorizedPage() async throws -> [AgentParlay] {
        let page = try await AgentPicksService.fetchPicksPage(
            agentId: agentId,
            filter: "all",
            pageSize: 50,
            cursor: nil,
            includeOverlap: false
        )
        return page.parlays
    }

    // MARK: - Mutations

    /// Result of watching a Trigger.dev run through to a terminal status.
    private enum TriggerPollOutcome {
        case succeeded
        case failed(String)
        /// Never observed a terminal Trigger.dev status within budget.
        case timedOutWaiting
    }

    /// Trigger a fresh generation run. Sets `isGenerating` while the edge
    /// function executes; the view shows ThinkingAnimation during that time.
    /// On success, the snapshot is refreshed so today's picks appear.
    /// If the snapshot reports a run in flight (user left the page mid-run and
    /// came back), flip into the generating state and ride the EXISTING run to
    /// completion instead of leaving the page idle — an idle page invites a
    /// second trigger that would race the live run. Call after snapshot loads.
    public func resumeActiveGenerationIfNeeded() async {
        guard !isGenerating,
              let active = activeGenerationRun,
              let runId = active.triggerRunId
        else { return }
        isGenerating = true
        // Lights the thinking bubble on the Agents tab for as long as this run is followed.
        let runningAgentId = agentId
        AgentActivityStore.shared.setFollowing(true, agentId: runningAgentId)
        // Light up the RIGHT section's live card on re-entry: the ledger row
        // carries run_scope, so a weekly run resumes in the weekly section.
        generatingWindow = active.runScope == "weekly" ? .week : .day
        lastGenerationError = nil
        lastRunTimedOut = false
        reviewProgress = AgentReviewProgress(isWeekly: generatingWindow == .week,
                                             isAutomatic: active.generationType.map { $0 != "manual" } ?? false)
        liveRunState = nil
        defer {
            isGenerating = false
            AgentActivityStore.shared.setFollowing(false, agentId: runningAgentId)
            generatingWindow = nil
            liveRunState = nil
        }
        // priorRunId: the last SUCCEEDED run — completion is detected by a new
        // succeeded id appearing, exactly like a fresh trigger.
        let priorRunId = todaysGenerationRun?.id
        let priorWeeklyIds = Set(weeklyParlays.map(\.id))
        let outcome = await pollTriggerRunUntilComplete(runId: runId, priorRunId: priorRunId)
        guard !Task.isCancelled else { return }
        switch outcome {
        case .succeeded:
            // Weekly tickets never advance the daily ledger. Resume the same
            // completion check as a fresh run, even after leaving this page.
            if generatingWindow == .week {
                await pollUntilWeeklyParlayAppears(priorIds: priorWeeklyIds)
            } else {
                await pollUntilGenerationCompletes(priorRunId: priorRunId)
            }
        case .failed(let reason):
            lastGenerationError = reason
            // The snapshot still lists the dead run as live. Trying again would
            // rejoin it instead of starting a new one.
            if let snap = try? await AgentPicksService.fetchDetailSnapshot(agentId: agentId) {
                self.snapshot = snap
            }
        case .timedOutWaiting:
            lastRunTimedOut = true
            if let snap = try? await AgentPicksService.fetchDetailSnapshot(agentId: agentId) {
                self.snapshot = snap
            }
        }
        guard !Task.isCancelled, !lastRunTimedOut else { return }
        await loadHistory(isOwner: true)
        await loadPerformancePicks(isOwner: true)
        switch outcome {
        case .succeeded: await notifyGenerationFinished(succeeded: true)
        case .failed(let reason): await notifyGenerationFinished(succeeded: false, note: reason)
        case .timedOutWaiting: break // uncertain — don't claim an outcome
        }
    }

    /// Local "run finished" banner — only shows when the app is backgrounded
    /// (the service gates on application state), so the on-screen live card
    /// never doubles up with a notification.
    private func notifyGenerationFinished(succeeded: Bool, note: String? = nil) async {
        let name = snapshot?.agent?.name ?? "Your agent"
        await NotificationService.shared.postGenerationFinishedNotification(
            agentId: agentId,
            agentName: name,
            picksGenerated: todaysGenerationRun?.picksGenerated ?? todaysPicks.count,
            parlaysGenerated: todaysParlays.count,
            succeeded: succeeded,
            note: note ?? todaysGenerationRun?.slateNote
        )
    }

    @discardableResult
    public func generatePicks() async -> Bool {
        await runGeneration(window: .day)
    }

    /// Build the ONE week-long NFL/CFB parlay for the current football week.
    /// Same Trigger.dev run + polling machinery as daily; the server routes it
    /// through the separate weekly enqueue RPC (3/football-week budget).
    @discardableResult
    public func generateWeeklyParlay() async -> Bool {
        await runGeneration(window: .week)
    }

    private func runGeneration(window: GenerationWindow) async -> Bool {
        guard !isGenerating else { return false }
        // A run is already live (e.g. re-entered the page mid-run) — join it
        // rather than triggering a duplicate. The server coalesces too; this
        // just keeps the UI on the existing run without a round-trip.
        if let active = activeGenerationRun {
            // A claim can be visible before dispatch saves its Trigger handle.
            guard active.triggerRunId != nil else { return false }
            await resumeActiveGenerationIfNeeded()
            return !Task.isCancelled && !lastRunTimedOut && lastGenerationError == nil
        }
        AnalyticsService.shared.track("Manual Generation Tapped", properties: ["agent_id": agentId, "scope": window.rawValue])
        isGenerating = true
        // Lights the thinking bubble on the Agents tab for as long as this run is followed.
        let runningAgentId = agentId
        AgentActivityStore.shared.setFollowing(true, agentId: runningAgentId)
        generatingWindow = window
        lastGenerationError = nil
        lastRunTimedOut = false
        reviewProgress = AgentReviewProgress(isWeekly: window == .week)
        liveRunState = nil
        defer {
            isGenerating = false
            AgentActivityStore.shared.setFollowing(false, agentId: runningAgentId)
            generatingWindow = nil
            liveRunState = nil
        }
        do {
            // This client is V3-only: generation always runs on the Trigger.dev
            // agentic engine. `model`/`simulateOnly` are DEBUG tuning knobs (Secret
            // Settings); defaults are used when unset.
            let v3 = AgentV3SettingsStore()
            // Generation runs ASYNC on the server (enqueue → Trigger.dev queue →
            // worker, ~2 min for deepseek). Capture the current run id so we can
            // poll until a NEW completed run lands — otherwise the spinner would
            // clear in ~1s and the user sees nothing.
            let priorRunId = todaysGenerationRun?.id
            // Weekly completion is detected by a NEW ticket appearing (the
            // snapshot's todays_generation_run is daily-scoped).
            let priorWeeklyIds = Set(weeklyParlays.map(\.id))
            let trigger = try await AgentPicksService.requestTriggerV3Generation(
                agentId: agentId,
                simulateOnly: v3.simulateOnly,
                modelName: v3.model,
                window: window == .week ? "week" : nil
            )
            #if DEBUG
            NSLog("%@", "[V3Gen] triggered runId=\(trigger.runId ?? "nil") window=\(window.rawValue)")
            #endif
            let outcome: TriggerPollOutcome
            if let runId = trigger.runId {
                outcome = await pollTriggerRunUntilComplete(runId: runId, priorRunId: priorRunId)
            } else {
                outcome = .succeeded
            }
            switch outcome {
            case .succeeded:
                // The ledger only surfaces `status='succeeded'` runs, so this is
                // still needed to pick up the freshly-written picks/no-picks note.
                if window == .week {
                    await pollUntilWeeklyParlayAppears(priorIds: priorWeeklyIds)
                } else {
                    await pollUntilGenerationCompletes(priorRunId: priorRunId)
                }
                guard !Task.isCancelled, !lastRunTimedOut else { return false }
                await loadHistory(isOwner: true)
                await loadPerformancePicks(isOwner: true)
                await notifyGenerationFinished(succeeded: true)
                return true
            case .failed(let reason):
                // A failed run's ledger row never flips to 'succeeded', so
                // pollUntilGenerationCompletes would just burn its full 4-minute
                // budget for nothing — surface the failure immediately instead.
                lastGenerationError = reason
                await loadHistory(isOwner: true)
                await loadPerformancePicks(isOwner: true)
                await notifyGenerationFinished(succeeded: false, note: reason)
                return false
            case .timedOutWaiting:
                // Never saw a terminal Trigger.dev status within budget. Do one
                // quiet snapshot check in case it actually finished right at the
                // edge, then give up rather than blocking on a second long poll.
                if let snap = try? await AgentPicksService.fetchDetailSnapshot(agentId: agentId) {
                    self.snapshot = snap
                }
                await loadHistory(isOwner: true)
                await loadPerformancePicks(isOwner: true)
                if window == .week {
                    guard weeklyParlays.contains(where: { !priorWeeklyIds.contains($0.id) }) else {
                        lastRunTimedOut = true
                        lastGenerationError = "This is taking longer than usual — check back in a few minutes for your weekly parlay."
                        return false
                    }
                    return true
                }
                guard todaysGenerationRun?.id != priorRunId else {
                    lastRunTimedOut = true
                    lastGenerationError = "This is taking longer than usual — check back in a few minutes for your picks."
                    return false
                }
                return true
            }
        } catch {
            lastGenerationError = Self.message(from: error)
            return false
        }
    }

    /// Poll the run's live status + metadata (via the `trigger-run-status` edge
    /// function, which uses the Trigger secret key server-side) until it reaches
    /// a terminal status or the budget runs out.
    private func pollTriggerRunUntilComplete(runId: String, priorRunId: String?) async -> TriggerPollOutcome {
        let maxAttempts = 440 // ~11 min at 1.5s; task maxDuration is 600s
        let intervalNanos: UInt64 = 1_500_000_000
        for attempt in 0..<maxAttempts {
            if Task.isCancelled { return .timedOutWaiting }
            do {
                let state = try await TriggerRunStatusService.fetch(runId: runId)
                liveRunState = state
                #if DEBUG
                let m = state.metadata
                NSLog("%@", "[V3Poll] #\(attempt) status=\(state.status) turn=\(m.turn ?? -1)/\(m.maxTurns ?? -1) tools=\(m.toolCalls ?? -1) picks=\(m.picksAccepted ?? -1)")
                #endif
                if state.isTerminal {
                    if state.isSuccessful { return .succeeded }
                    return .failed(state.metadata.note ?? "Generation failed (\(state.status)). Please try again.")
                }
            } catch {
                // Surface the failure (the poll used to swallow it silently, which
                // hid that the direct-to-Trigger fetch was 401'ing).
                #if DEBUG
                NSLog("%@", "[V3Poll] #\(attempt) fetch FAILED: \(error)")
                #endif
            }
            try? await Task.sleep(nanoseconds: intervalNanos)
        }
        return .timedOutWaiting
    }

    /// Poll the detail snapshot until a NEW succeeded run appears (its id differs
    /// from `priorRunId`) or we hit the cap. The snapshot RPC only surfaces
    /// `status='succeeded'` runs, so a changed id == "this generation finished".
    /// Failed runs never surface here, so we also cap the wait (~4 min) to cover
    /// the V3 worst case (210s wall-clock + dispatch/lease latency). Uses a
    /// silent fetch so `snapshotLoadState` doesn't flicker under the spinner.
    private func pollUntilGenerationCompletes(priorRunId: String?) async {
        let maxAttempts = 60
        let intervalNanos: UInt64 = 4_000_000_000 // 4s
        for _ in 0..<maxAttempts {
            guard !Task.isCancelled else { return }
            if let snap = try? await AgentPicksService.fetchDetailSnapshot(agentId: agentId) {
                self.snapshot = snap
                if let cur = snap.todaysGenerationRun?.id, cur != priorRunId { return }
            }
            try? await Task.sleep(nanoseconds: intervalNanos)
        }
        // A missing snapshot cannot prove that the agent passed on all picks.
        lastRunTimedOut = true
    }

    /// Weekly analogue of `pollUntilGenerationCompletes`: the snapshot's
    /// `todays_generation_run` is daily-scoped, so weekly completion is
    /// detected by a NEW weekly ticket landing in `weekly_parlays`. Short
    /// budget — the Trigger run already reached a terminal status; this only
    /// covers ledger→read replication lag (and a legit zero-ticket outcome).
    private func pollUntilWeeklyParlayAppears(priorIds: Set<String>) async {
        let maxAttempts = 15
        let intervalNanos: UInt64 = 2_000_000_000 // 2s
        for _ in 0..<maxAttempts {
            guard !Task.isCancelled else { return }
            guard let snap = try? await AgentPicksService.fetchDetailSnapshot(agentId: agentId) else {
                try? await Task.sleep(nanoseconds: intervalNanos)
                continue
            }
            self.snapshot = snap
            if snap.weeklyParlays.contains(where: { !priorIds.contains($0.id) }) { return }
            try? await Task.sleep(nanoseconds: intervalNanos)
        }
    }

    /// Activate or pause the agent, then refresh the snapshot. Same rules as the
    /// Agents list: pausing is always allowed, and activating stops at
    /// `AgentEntitlementsStore.maxConcurrentActiveAgents`. RLS enforces the
    /// plan's own limit on the write. On false, `lastActivationError` says why.
    @discardableResult
    public func setActive(_ value: Bool) async -> Bool {
        #if DEBUG
        if isPreview {
            snapshot?.agent?.isActive = value
            return true
        }
        #endif
        guard !isUpdatingActive else { return false }
        isUpdatingActive = true
        lastActivationError = nil
        defer { isUpdatingActive = false }
        do {
            if value, snapshot?.agent?.isActive != true {
                guard let viewerId = await backend.viewerId() else {
                    throw AgentAuthorizedActionsService.ActionError.noSession
                }
                let cap = AgentEntitlementsStore.maxConcurrentActiveAgents
                guard try await backend.otherActiveAgents(viewerId, agentId) < cap else {
                    lastActivationError = "You can have \(cap) active agents. Pause one first."
                    return false
                }
            }
            try await backend.setActive(agentId, value)
        } catch {
            lastActivationError = Self.message(from: error)
            return false
        }
        await refreshSnapshot()
        guard snapshotLoadState == .loaded else {
            // The write went through and only the re-read failed.
            snapshot?.agent?.isActive = value
            return true
        }
        // An update that RLS matches to no row succeeds without changing
        // anything, so trust the re-read value.
        guard snapshot?.agent?.isActive == value else {
            lastActivationError = "The change was not saved. Please try again."
            return false
        }
        return true
    }

    /// Toggle autopilot via the granular service. Optimistic — refresh on
    /// failure restores truth.
    @discardableResult
    public func setAutoGenerate(_ value: Bool) async -> Bool {
        do {
            try await AgentService.setAutoGenerate(agentId: agentId, autoGenerate: value)
            await refreshSnapshot()
            return true
        } catch {
            return false
        }
    }

    /// Persist just the autopilot schedule (partial `update_agent`). Used by the
    /// AutoPilot bottom sheet on the detail page so the user can retime autopilot
    /// without opening full Settings. Refreshes the snapshot on success.
    @discardableResult
    public func setAutoGenerateTime(_ time: String, timezone: String) async -> Bool {
        await saveSettings(payload: [
            "auto_generate_time": AnyEncodable(time),
            "auto_generate_timezone": AnyEncodable(timezone)
        ])
    }

    /// Full-form save (called from AgentSettingsView). Routes through the
    /// `update_agent` action. On success, refreshes the snapshot.
    @discardableResult
    public func saveSettings(payload: [String: AnyEncodable]) async -> Bool {
        do {
            _ = try await AgentAuthorizedActionsService.updateAgent(
                agentId: agentId,
                payload: payload
            )
            await refreshSnapshot()
            return true
        } catch {
            lastGenerationError = Self.message(from: error)
            return false
        }
    }

    /// Swipe-to-trash: delete one pending pick or parlay ticket. Optimistic —
    /// the item vanishes immediately via `locallyDeletedItemIds`; on success
    /// the refreshed server data (which no longer contains it, and whose
    /// performance was recalculated synchronously by the delete RPC) takes
    /// over; on failure the overlay rolls back and `lastDeleteError` is set.
    @discardableResult
    public func deleteBetItem(_ item: AgentBetItem) async -> Bool {
        guard item.result == .pending, !locallyDeletedItemIds.contains(item.id) else { return false }
        locallyDeletedItemIds.insert(item.id)
        lastDeleteError = nil
        #if DEBUG
        // Fixture deletes exercise the same optimistic UI without writing to a real account.
        if isPreview { return true }
        #endif
        do {
            switch item {
            case .pick(let pick):
                try await AgentAuthorizedActionsService.deletePick(agentId: agentId, pickId: pick.id)
            case .parlay(let parlay):
                try await AgentAuthorizedActionsService.deleteParlay(agentId: agentId, parlayId: parlay.id)
            }
            await refreshSnapshot()
            await loadPerformancePicks(isOwner: true)
            locallyDeletedItemIds.remove(item.id)
            return true
        } catch {
            locallyDeletedItemIds.remove(item.id) // rollback — the ticket reappears
            lastDeleteError = Self.message(from: error)
            return false
        }
    }

    /// Delete the agent. Mirrors RN's destroy path. View navigates back.
    @discardableResult
    public func delete() async -> Bool {
        do {
            try await AgentService.delete(agentId: agentId)
            return true
        } catch {
            lastGenerationError = Self.message(from: error)
            return false
        }
    }

    // MARK: - Helpers

    private static func message(from error: Error) -> String {
        let raw = (error as NSError).localizedDescription
        return raw.isEmpty ? "Unknown error" : raw
    }
}
