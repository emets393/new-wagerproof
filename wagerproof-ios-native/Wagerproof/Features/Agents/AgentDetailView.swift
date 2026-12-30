import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores
#if canImport(UIKit)
import UIKit
#endif

struct AgentDetailView: View {
    @Environment(AchievementsStore.self) private var achievements
    let agentId: String
    let initialAgent: AgentWithPerformance?

    @Environment(AuthStore.self) private var auth
    @Environment(ProAccessStore.self) private var proAccess
    @Environment(SettingsStore.self) private var settings
    @State private var store: AgentDetailStore
    @State private var auditStore = AgentPickAuditStore()
    @State private var showHistorySheet: Bool = false
    @State private var showAutoPilotSheet: Bool = false
    /// Programmatic push into Settings (the weekly section's "turn it on" hint).
    @State private var pushSettings: Bool = false
    @State private var errorMessage: String? = nil
    @State private var swarm = AgentSwarmStore()
    /// How the last review seen on this page ended, shown above the picks.
    @State private var outcome: AgentReviewOutcome? = nil
    @State private var outcomeOrigin = AgentReviewOrigin.owner
    /// The daily review's steps. A weekly parlay pass can follow and replace them.
    @State private var finishedProgress: AgentReviewProgress? = nil
    /// "Check again" opened the research and swipe above picks that are live.
    @State private var isReviewOpen = false
    /// The app-open check ended here before the slower Home poll noticed.
    @State private var homeCheckSettled = false
    @State private var homeCheckPriorIDs: Set<String>? = nil
    @State private var focusStartIndex: Int?
    /// Count a fresh result as viewed once, when its ticket actually opens.
    @State private var unreadTickets = Set<String>()
    @Environment(\.scenePhase) private var scenePhase
    /// Keep the progress card visible between daily and weekly requests.
    @State private var isRunningGeneration: Bool = false
    /// The day whose tickets the focus pager shows.
    @State private var focusTickets: [AgentBetItem] = []
    /// Shows the new pause state while its write is in flight.
    @State private var activeOverride: Bool? = nil
    @State private var isTogglingActive = false
    @State private var refreshCount = 0
    init(agentId: String, initialAgent: AgentWithPerformance? = nil) {
        self.agentId = agentId
        self.initialAgent = initialAgent
        _store = State(initialValue: AgentDetailStore(agentId: agentId))
    }

    private var entitlements: AgentEntitlementsStore {
        AgentEntitlementsStore(proAccess: proAccess)
    }

    var body: some View {
        TieredAccessGate(minimum: .pro, title: "Agent Picks") { tierContent }
    }

    @ViewBuilder
    private var tierContent: some View {
        Group {
            if let agent {
                AgentProfilePage(store: store, agent: agent, performance: store.snapshot?.performance ?? initialAgent?.performance,
                                 canSeePicks: canSeePicks, generating: isAnyGenerating, todayItems: feedItems,
                                 displayedPicks: store.activeBetItems, owner: isOwnAgent, refreshCount: refreshCount,
                                 checkAgain: checkAgain, heading: heading, message: profileMessage(for: agent),
                                 onHistory: { showHistorySheet = true },
                                 onSelect: { items, index in
                                     if items.indices.contains(index), unreadTickets.contains(items[index].id) {
                                         unreadTickets.removeAll()
                                         ReviewPromptCoordinator.shared.recordGeneratedPicksViewed()
                                     }
                                     focusTickets = items
                                     focusStartIndex = index
                                 }) {
                    if isOwnAgent {
                        AgentAutopilotControl(agent: agent, busy: isTogglingActive,
                                              onSchedule: { showAutoPilotSheet = true },
                                              onSetActive: { value in Task { await setActive(value) } })
                    } else if !agent.isActive {
                        AgentPausedLabel()
                    }
                } controls: {
                    EmptyView()
                } today: {
                    if isOwnAgent {
                        generationCard
                    } else {
                        ContentUnavailableView("No picks yet", systemImage: "calendar")
                    }
                } feedback: {
                    feedbackCard
                } footer: {
                    EmptyView()
                }
                .transformEnvironment(\.rosterMotionEnabled) { $0 = $0 && focusStartIndex == nil }
            } else if case .failed = store.snapshotLoadState {
                ContentUnavailableView {
                    Label("Couldn’t load agent", systemImage: "exclamationmark.circle")
                } actions: {
                    Button("Try again") { Task { await refresh() } }
                }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .preferredColorScheme(.dark)
        .toolbarBackground(Color.appSurface, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        // Once the tab bar is hidden, extend the detail surface through its
        // former bottom inset. The scroll shell already carries trailing
        // content clearance, so the home indicator does not cover the last row.
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(AgentProfileSharing(store: store, owner: isOwnAgent, canSeePicks: canSeePicks))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    AgentSettingsView(agentId: agentId, initialAgent: store.snapshot?.agent)
                } label: {
                    Image(systemName: "gearshape").accessibilityLabel("Agent settings")
                }
                // White, not the brand-green accent the toolbar tints controls with.
                .tint(.white)
            }
        }
        .refreshable {
            await refresh()
        }
        // A first-open job can start after the initial detail snapshot. The
        // shell already polls those runs. Refresh here when it observes an end.
        .onChange(of: homeCheckRunning) { wasRunning, running in
            guard wasRunning, !running else { return }
            let prior = homeCheckPriorIDs
            let followed = homeCheckSettled
            homeCheckPriorIDs = nil
            homeCheckSettled = false
            // The home observation task is cancelled on this transition. Its
            // defer may not have cleared isGenerating yet. Always reconcile.
            guard !followed, !isRunningGeneration, isOwnAgent, canSeePicks else { return }
            Task {
                await refresh()
                if let prior { showResult(since: prior, origin: .appOpen) }
            }
        }
        .task(id: homeCheckRunning) { await followHomeCheck() }
        .onChange(of: liveIDs) { old, new in
            if !new.isSubset(of: old) {
                isReviewOpen = false
                if case .pass = outcome { outcome = nil }
            }
        }
        .onChange(of: store.todaysGenerationRun?.id) { _, _ in isReviewOpen = false }
        .task(id: allowanceKey) {
            guard allowanceKey != nil else { return }
            #if DEBUG
            if AgentProfilePreview.enabled { return }
            #endif
            // Keep an open detail screen in sync across midnight, even with
            // no tickets or completed runs to trigger a snapshot change.
            let now = Date()
            let reset = AgentDetailStore.nextManualReset(after: now)
            await store.refreshManualBalance(now: now)
            do { try await Task.sleep(for: .seconds(max(0, reset.timeIntervalSinceNow))) }
            catch { return }
            guard !Task.isCancelled else { return }
            await store.refreshSnapshot()
            refreshCount += 1
        }
        .task(id: swarmKey) { await loadSwarm() }
        // Games start and boards refresh while the app is in the background.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            // Another device or the scheduler may have finished while away.
            guard isOwnAgent, store.snapshot != nil, !isAnyGenerating else {
                Task { await loadSwarm() }
                return
            }
            #if DEBUG
            if AgentProfilePreview.enabled { return }
            #endif
            Task { await refresh() }
        }
        // Re-sync when returning from a pushed screen (Settings saves through
        // its OWN store, so this view's snapshot goes stale after an edit).
        // Guarded so the initial load stays owned by the .task below. Also
        // resumes an in-flight generation run surfaced by the fresh snapshot.
        .onAppear {
            #if DEBUG
            if AgentProfilePreview.enabled { return }
            #endif
            guard !proAccess.isTierRestricted(.pro) else { return }
            ReviewPromptCoordinator.shared.recordAgentDetailViewed(agentID: agentId)
            guard store.snapshot != nil else { return }
            Task {
                await store.refreshSnapshot()
                clearActiveOverride()
                await followActiveRun()
            }
        }
        .task(id: historyReloadKey) {
            #if DEBUG
            if AgentProfilePreview.enabled {
                AgentProfilePreview.populate(store, publicProfile: false)
                AgentProfilePreview.populate(swarm)
                if AgentProfilePreview.startsReviewing { await runPreview(origin: .appOpen) }
                return
            }
            #endif
            guard !proAccess.isTierRestricted(.pro) else { return }
            if store.snapshot == nil {
                await store.refreshSnapshot()
            }
            if canSeePicks {
                async let history: Void = store.loadHistory(isOwner: isOwnAgent)
                async let performance: Void = store.loadPerformancePicks(isOwner: isOwnAgent)
                _ = await (history, performance)
            }
            // If a run is in flight (user left mid-run and came back), pick it
            // back up: shows the generating card + polls the SAME run instead
            // of leaving an idle screen that invites a racing re-trigger.
            await followActiveRun()
            if canSeePicks && !isAnyGenerating {
                let tickets = store.activeBetItems
                if let newest = tickets.map(\.createdAt).max(),
                   AgentPicksSeenStore.hasUnread(agentId: agentId, latestActivity: newest) {
                    unreadTickets = Set(tickets.map(\.id))
                    await achievements.refresh()
                }
                markPicksSeen()
            }
        }
        .sheet(isPresented: $showHistorySheet) {
            PickHistorySheet(
                items: AgentTally.items(in: store),
                agentName: agent?.name ?? "Agent",
                agentColor: agentTint, spriteIndex: agent?.spriteIndex ?? 0,
                ownerStore: isOwnAgent ? store : nil
            )
        }
        .sheet(isPresented: $showAutoPilotSheet) {
            AutoPilotBottomSheet(
                agentName: agent?.name ?? "This agent",
                accent: agentTint,
                canUseAutopilot: entitlements.canUseAutopilot,
                remaining: manualRunsLeft,
                maxDaily: 3,
                initialAutoOn: agent?.autoGenerate ?? false,
                initialTime: agent?.autoGenerateTime ?? "09:00",
                initialTimezone: agent?.autoGenerateTimezone ?? "America/New_York",
                notificationsEnabled: settings.notificationPermission.isEnabled,
                recentRuns: recentRuns,
                isPaused: agent?.isActive == false,
                onSetAuto: { value in
                    #if DEBUG
                    if AgentProfilePreview.enabled { return true }
                    #endif
                    return await store.setAutoGenerate(value)
                },
                onSaveTime: { time, tz in
                    #if DEBUG
                    if AgentProfilePreview.enabled { return true }
                    #endif
                    return await store.setAutoGenerateTime(time, timezone: tz)
                },
                onEnableNotifications: {
                    #if DEBUG
                    if AgentProfilePreview.enabled { return }
                    #endif
                    // App-level push permission (there's no per-agent flag). Enabling
                    // it is what lets autopilot's "picks are ready" alert reach the user.
                    let uid: UUID? = {
                        if case .authenticated(let u) = auth.phase { return u }
                        return nil
                    }()
                    _ = await settings.enableNotifications(userId: uid)
                }
            )
        }
        .sheet(isPresented: focusPresentationBinding) {
            if let start = focusStartIndex {
                AgentPickFocusView(
                    items: focusTickets,
                    agentName: agent?.name ?? "Agent",
                    accent: agentTint,
                    spriteIndex: agent?.spriteIndex ?? 0,
                    startIndex: start,
                    onAudit: { pick in auditStore.present(pick: pick) },
                    onClose: finishFocusPresentation
                )
                .sheet(isPresented: $auditStore.isPresented) {
                    if let pick = auditStore.selectedPick {
                        AgentPickPayloadAuditSheet(pick: pick, payload: auditStore.payload)
                    }
                }
            } else {
                Color.black.ignoresSafeArea()
            }
        }
        .alert("Error", isPresented: errorAlertBinding, presenting: errorMessage) { _ in
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { msg in
            Text(msg)
        }
        .navigationDestination(isPresented: $pushSettings) {
            AgentSettingsView(agentId: agentId, initialAgent: store.snapshot?.agent)
        }
    }

    private var homeCheckRunning: Bool {
        AgentActivityStore.shared.serverActiveIds.contains(agentId.lowercased())
    }

    private var isAnyGenerating: Bool {
        store.isGenerating || isRunningGeneration || (homeCheckRunning && !homeCheckSettled)
    }

    private var isWeeklyGenerating: Bool {
        store.isGenerating && store.generatingWindow == .week
    }

    @ViewBuilder private var generationCard: some View {
        if reviewMode == .loading {
            ProgressView("Checking today’s picks…").frame(maxWidth: .infinity, minHeight: 90)
        } else if reviewMode == .unavailable {
            Button("Couldn’t load today’s picks. Try again") { Task { await refresh() } }
                .frame(maxWidth: .infinity, minHeight: 80)
        } else if let agent {
            AgentSwarmCard(
                agent: agent,
                accent: agentTint,
                mode: reviewMode,
                report: swarm.report,
                isLoading: swarm.isLoading,
                progress: reviewProgress,
                origin: isAnyGenerating ? runningOrigin : outcomeOrigin,
                budget: AgentReviewBudget(canReview: canRegenerate, lockedTitle: generationLabel,
                                          runsLeft: manualRunsLeft, includesWeekly: canGenerateWeekly),
                hasPicks: !feedItems.isEmpty,
                isRepeat: store.dailyReviewState != .ready && store.dailyReviewState != .running,
                onReview: {
                    guard reviewMode == .ready, canRegenerate else { return }
                    Task { await runGeneration() }
                },
                onOpen: { isReviewOpen = true },
                onReload: { Task { await loadSwarm(refresh: true) } }
            )
        }
    }

    private var reviewMode: AgentSwarmCard.Mode {
        if isAnyGenerating { return .reviewing }
        let state = store.dailyReviewState
        if state != .running, state != .loading, state != .unavailable, isReviewOpen { return .ready }
        if let outcome, state != .running || outcome == .delayed { return .finished(outcome) }
        switch state {
        case .tickets: return .compact
        case .passed: return .finished(.pass(noPicksConclusion))
        case .reviewed: return .reviewed
        case .ready: return .ready
        case .running: return .reviewing
        case .loading: return .loading
        case .unavailable: return .unavailable
        }
    }

    /// The home check can run before its run id reaches the snapshot. Older
    /// steps in the store belong to another run until then.
    private var reviewProgress: AgentReviewProgress {
        if store.isGenerating || isRunningGeneration { return store.reviewProgress }
        if isAnyGenerating { return AgentReviewProgress(isAutomatic: true) }
        return finishedProgress ?? store.reviewProgress
    }

    private var runningOrigin: AgentReviewOrigin {
        if isRunningGeneration || (store.isGenerating && !store.reviewProgress.isAutomatic) { return previewOrigin ?? .owner }
        return homeCheckRunning ? .appOpen : .automatic
    }

    /// One league with games gets its own heading, such as "NFL · Week 16".
    private var heading: AgentSlateHeading {
        guard isOwnAgent else { return AgentSlateHeading() }
        let status: String? = if isAnyGenerating {
            switch runningOrigin {
            case .owner: "In review"
            case .automatic: "On Autopilot"
            case .appOpen: "On app open"
            }
        } else { nil }
        return AgentSlateHeading(title: swarm.report?.scope ?? "Today’s picks", status: status)
    }

    /// Use the same gates as the card below. In particular, a previous weekly
    /// ticket can still be active after a daily review passes or fails.
    private func profileMessage(for agent: Agent) -> AgentVoice.Message? {
        guard isOwnAgent, canSeePicks, store.snapshot?.agent != nil else { return nil }
        if case .failed = store.snapshotLoadState { return nil }
        let tone = AgentVoice.Tone(agent)
        let log = tone("See my recent reviews in Activity.", professional: "Review the log in Activity.", cheeky: "Want receipts? Check Activity.")
        if !agent.isActive && reviewMode != .reviewing {
            return .init(tone("I’m paused.", professional: "Reviews paused.", cheeky: "On the bench for now."),
                         tone("Use the switch to wake me.", professional: "Turn on Autopilot to resume.", cheeky: "Flip the switch. Put me in."), agent: agent)
        }
        switch reviewMode {
        case .loading, .unavailable: return nil
        case .reviewing:
            return .init(tone("I’m checking the board.", professional: "Review in progress.", cheeky: "Let’s see what the board’s hiding."),
                         tone("Follow my progress below.", professional: "Review steps are below.", cheeky: "You can peek below."), agent: agent)
        case .finished(.failed):
            return .init(tone("I couldn’t finish that review.", professional: "Review incomplete.", cheeky: "Hit a snag mid-review."),
                         "See what happened below.", agent: agent)
        case .finished(.delayed):
            return .init(tone("I’m waiting for an update.", professional: "Awaiting an update.", cheeky: "Still waiting. I’ve got time."),
                         "Pull down to check my status.", agent: agent)
        case .finished(.pass):
            let run = hasPassedToday ? store.todaysGenerationRun : nil
            let reason = run?.noGames == true
                ? tone("No games in my sports.", professional: "No eligible games.", cheeky: "My leagues took the day off.")
                : run?.weakSlate == true
                ? tone("I passed on a weak slate.", professional: "No picks met my criteria.", cheeky: "Even I’m passing on this board.")
                : tone("No new picks this time.", professional: "No picks added.", cheeky: "Nothing new made the cut.")
            return .init(reason, log, agent: agent)
        case .reviewed:
            return .init(tone("I checked today’s board.", professional: "Today’s review is complete.", cheeky: "Board checked. Your move."), log, agent: agent)
        case .ready:
            guard canRegenerate else { return nil }
            return .init(tone("Ready to check the board.", professional: "Ready for review.", cheeky: "Let me at that board."),
                         tone("Swipe below to start.", professional: "Swipe to begin the review.", cheeky: "One swipe and I’m on it."), agent: agent)
        case .compact, .finished(.picks):
            let streak = store.snapshot?.performance?.currentStreak ?? 0
            if streak >= 3 {
                return .init(AgentVoice.celebration(streak), log, agent: agent)
            }
            if store.performanceLoadState == .loaded {
                var seen = Set<String>()
                let decisions = store.performancePicks
                    .filter { ($0.result == .won || $0.result == .lost) && seen.insert($0.id).inserted }
                    .sorted { ($0.gameDate, $0.createdAt, $0.id) > ($1.gameDate, $1.createdAt, $1.id) }
                    .prefix(10)
                let wins = decisions.filter { $0.result == .won }.count
                if decisions.count == 10, wins >= 7 {
                    return .init("I won \(wins) of my last 10 singles. Just saying.", log, agent: agent)
                }
            }
            let items = feedItems
            guard !items.isEmpty else { return nil }
            let pending = items.filter { $0.result == .pending }
            // Quote only a real selection and its recorded confidence. For a long
            // prop name, prefer a count over a truncated line or direction.
            if let strongest = pending.max(by: { $0.confidence < $1.confidence }),
               (4...5).contains(strongest.confidence), case .pick(let pick) = strongest,
               !pick.pickSelection.isEmpty, pick.pickSelection.count <= 24 {
                let name = pick.pickSelection, rating = "\(strongest.confidence)/5"
                return .init(tone("I rated \(name) \(rating).", professional: "\(name) · \(rating) confidence",
                                  cheeky: "Oh, hello. \(name) · \(rating)"),
                             tone("Tap the pick for my reasons.", professional: "Tap to review the evidence.", cheeky: "Tap it. I can explain."), agent: agent)
            }
            let count = pending.count
            if count == 0 {
                return .init(tone("My tickets have settled.", professional: "All tickets settled.", cheeky: "Final whistle. Grades are in."),
                             "See results in Performance.", agent: agent)
            }
            let sport = pending.first?.sportForFilter.flatMap { league in
                pending.allSatisfy { $0.sportForFilter == league } ? " \(league.label)" : nil
            } ?? ""
            let tickets = "\(count) open\(sport) \(count == 1 ? "ticket" : "tickets")"
            return .init(tone("I have \(tickets).", professional: "\(tickets) pending.", cheeky: "\(tickets). Care to peek?"),
                         tone("Tap for my reasoning.", professional: "Tap to review each pick.", cheeky: "Go on. Check my work."), agent: agent)
        }
    }

    private var feedItems: [AgentBetItem] { store.activeBetItems }

    /// Opens the research and its swipe in place. The first review of the day
    /// already shows both, so it needs no second control.
    private var checkAgain: AgentCheckAgain? {
        guard isOwnAgent, store.activeGenerationRun == nil,
              ![.loading, .unavailable, .reviewing].contains(reviewMode),
              isReviewOpen || reviewMode != .ready else { return nil }
        return AgentCheckAgain(runsLeft: manualRunsLeft, isOpen: isReviewOpen) { isReviewOpen.toggle() }
    }

    /// The agent's recent runs, derived from its picks (grouped by publication date) +
    /// today's run summary. Deduped across the performance + today's pick sets so
    /// a pick loaded by both paths counts once.
    private var recentRuns: [AgentRunSummaryRow] {
        var seen = Set<String>()
        var merged: [AgentPick] = []
        for pick in store.performancePicks + store.todaysPicks where seen.insert(pick.id).inserted {
            merged.append(pick)
        }
        return AgentRunSummaryRow.derive(
            picks: merged,
            todaysRun: store.todaysGenerationRun,
            todayStr: AgentRunSummaryRow.todayString()
        )
    }

    @ViewBuilder
    private var feedbackCard: some View {
        if let agent {
            AgentPickFeedbackCard { description in
                #if DEBUG
                if AgentProfilePreview.enabled { return }
                #endif
                guard let userId = currentUserId else { throw AgentPickFeedbackError.notSignedIn }
                let items = store.activeBetItems.isEmpty
                    ? Array(store.fullBetHistory.prefix(20))
                    : store.activeBetItems
                try await AgentPickFeedbackService.submit(
                    userId: userId,
                    agent: agent,
                    items: items,
                    userDescription: description
                )
            }

        }
    }

    private var noPicksConclusion: String? {
        guard let run = store.todaysGenerationRun, run.picksGenerated == 0 else { return nil }
        if run.noGames {
            return "No games were available in this agent's preferred sports today."
        }
        if run.weakSlate {
            return "This agent skipped today because the slate was too weak for its settings."
        }
        return run.slateNote
    }

    private var hasPassedToday: Bool { store.todaysGenerationRun?.picksGenerated == 0 }

    // MARK: - Actions

    private func refresh() async {
        #if DEBUG
        if AgentProfilePreview.enabled { return }
        #endif
        let previousIDs = liveIDs
        let previousRun = store.todaysGenerationRun?.id
        await store.refreshSnapshot()
        clearActiveOverride()
        // A timed-out review may have finished while the owner was away.
        // Preserve the delayed state on failed or inconclusive reads.
        if outcome == .delayed, store.snapshotLoadState == .loaded,
           !liveIDs.subtracting(previousIDs).isEmpty ||
           (store.todaysGenerationRun != nil && store.todaysGenerationRun?.id != previousRun && hasPassedToday) {
            showResult(since: previousIDs, origin: outcomeOrigin)
        }
        // The run can take minutes, so the pull to refresh does not wait for it.
        Task { await followActiveRun() }
        await loadSwarm(refresh: true)
        // Reloads the run ledger only if the Activity tab is on screen.
        refreshCount += 1
        if canSeePicks {
            async let history: Void = store.loadHistory(isOwner: isOwnAgent)
            async let performance: Void = store.loadPerformancePicks(isOwner: isOwnAgent)
            _ = await (history, performance)
        }
    }

    /// Pause or resume. The schedule (`autoGenerate`) is left alone, so a
    /// resumed agent returns to Autopilot or Manual as it was.
    private func setActive(_ value: Bool) async {
        guard !isTogglingActive else { return }
        isTogglingActive = true
        activeOverride = value
        let saved = await store.setActive(value)
        isTogglingActive = false
        if !saved {
            activeOverride = nil
            errorMessage = store.lastActivationError ?? "Couldn’t update this agent. Try again."
        } else if store.snapshot?.agent?.isActive == value {
            // If the follow-up refresh failed, keep showing what was saved.
            activeOverride = nil
        }
    }

    private func clearActiveOverride() {
        guard !isTogglingActive, store.snapshotLoadState == .loaded else { return }
        activeOverride = nil
    }

    private var focusPresentationBinding: Binding<Bool> {
        Binding(
            get: { focusStartIndex != nil },
            set: { isPresented in
                if !isPresented {
                    finishFocusPresentation()
                }
            }
        )
    }

    private func finishFocusPresentation() {
        focusStartIndex = nil
    }

    // MARK: - Agent Swarm research

    /// Changes when a different set of boards is needed.
    private var swarmKey: String {
        guard isOwnAgent, canViewPicks || entitlements.isAdmin else { return "" }
        return (agent?.preferredSports ?? []).map(\.rawValue).joined(separator: ",")
    }

    private func loadSwarm(refresh: Bool = false) async {
        guard !swarmKey.isEmpty, let sports = agent?.preferredSports else { return }
        await swarm.load(sports: sports, refresh: refresh)
    }

    // MARK: - Reviews

    private func runGeneration() async {
        guard !isAnyGenerating, reviewMode == .ready, canRegenerate else { return }
        #if DEBUG
        if AgentProfilePreview.enabled { return await runPreview(origin: .owner) }
        #endif
        // Keep progress visible across the daily and weekly checks, while
        // letting confirmed tickets appear inline as each snapshot arrives.
        let priorIDs = liveIDs
        beginReview()
        isRunningGeneration = true
        defer { isRunningGeneration = false }
        guard await store.generatePicks() else {
            showFailure(origin: .owner)
            return
        }
        finishedProgress = store.reviewProgress
        // The daily pass can succeed while the follow-up weekly pass fails
        // (timeout, quota edge, no football entitlement path, etc.). Don't
        // hide that failure just because daily picks were written.
        let weeklySucceeded = await maybeAutoBuildWeeklyParlay()
        let note = weeklySucceeded ? nil : store.lastGenerationError.map { "The weekly parlay check didn’t finish. \($0)" }
        // Prior weekly parlays may remain active even when the daily run finds
        // no picks. Never announce them as new.
        showResult(since: priorIDs, origin: .owner, note: note)
        markPicksSeen()
    }

    /// Joins a run that is already live and reports how it ended. Never starts one.
    private func followActiveRun() async {
        guard !store.isGenerating, let run = store.activeGenerationRun else { return }
        // A scheduled run may be queued before its handle is persisted. The
        // scheduler can also complete it without ever writing a handle.
        if run.triggerRunId == nil {
            guard !homeCheckRunning else { return } // The shell already polls.
            for _ in 0..<72 {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard !homeCheckRunning, !store.isGenerating, store.activeGenerationRun?.id == run.id else { return }
                await store.refreshSnapshot()
                if store.activeGenerationRun?.triggerRunId != nil { break }
                if store.activeGenerationRun == nil { return }
            }
            guard store.activeGenerationRun?.triggerRunId != nil else {
                outcome = .delayed
                return
            }
        }
        guard !Task.isCancelled, !store.isGenerating else { return }
        let priorIDs = liveIDs
        beginReview()
        await store.resumeActiveGenerationIfNeeded()
        // Leaving the page stops the polling, not the run.
        guard !Task.isCancelled else { return }
        let origin: AgentReviewOrigin = !store.reviewProgress.isAutomatic ? .owner : homeCheckRunning ? .appOpen : .automatic
        finishedProgress = store.reviewProgress
        if homeCheckRunning { homeCheckSettled = true }
        if store.lastRunTimedOut || store.lastGenerationError != nil {
            showFailure(origin: origin)
        } else {
            showResult(since: priorIDs, origin: origin)
        }
    }

    /// The app-open check reports only that it is running. Its run id arrives
    /// with a later snapshot, which gives the steps something real to show.
    private func followHomeCheck() async {
        #if DEBUG
        if AgentProfilePreview.enabled { return }
        #endif
        while homeCheckRunning, !homeCheckSettled, !Task.isCancelled {
            if !store.isGenerating, !isRunningGeneration, !proAccess.isTierRestricted(.pro) {
                await store.refreshSnapshot()
                if homeCheckPriorIDs == nil, store.snapshot != nil { homeCheckPriorIDs = liveIDs }
                await followActiveRun()
            }
            try? await Task.sleep(for: .seconds(10))
        }
    }

    private var liveIDs: Set<String> { Set(store.activeBetItems.map(\.id)) }

    private func beginReview() {
        outcome = nil
        finishedProgress = nil
        isReviewOpen = false
    }

    private func showResult(since priorIDs: Set<String>, origin: AgentReviewOrigin, note: String? = nil) {
        let fresh = store.activeBetItems.filter { !priorIDs.contains($0.id) }
        isReviewOpen = false
        outcomeOrigin = origin
        if !fresh.isEmpty {
            unreadTickets.formUnion(fresh.map(\.id))
            Task { await achievements.refresh() }
            outcome = .picks(fresh.count, note: note)
        } else if origin == .owner || hasPassedToday {
            let reasons = [noPicksConclusion, note].compactMap { $0 }
            outcome = .pass(reasons.isEmpty ? nil : reasons.joined(separator: " "))
        }
        // Otherwise an automatic run left no record to describe.
    }

    private func showFailure(origin: AgentReviewOrigin) {
        isReviewOpen = false
        outcomeOrigin = origin
        finishedProgress = store.reviewProgress
        outcome = store.lastRunTimedOut ? .delayed : .failed(store.lastGenerationError)
    }

    private var previewOrigin: AgentReviewOrigin? {
        #if DEBUG
        if AgentProfilePreview.enabled, AgentProfilePreview.startsReviewing, store.reviewProgress.isAutomatic { return .appOpen }
        #endif
        return nil
    }

    #if DEBUG
    /// Plays a scripted run against the fixture store. No request is made.
    private func runPreview(origin: AgentReviewOrigin) async {
        let priorIDs = liveIDs
        beginReview()
        isRunningGeneration = true
        defer { isRunningGeneration = false }
        await AgentProfilePreview.playReview(store, automatic: origin != .owner)
        guard !Task.isCancelled else { return }
        finishedProgress = store.reviewProgress
        if store.lastGenerationError != nil { showFailure(origin: origin) } else { showResult(since: priorIDs, origin: origin) }
    }
    #endif

    /// Week-long parlays have no separate user-facing control. If the agent is
    /// opted in and still has weekly budget, the main "Generate Today's Picks"
    /// flow also asks the weekly engine for tickets; they land in the same rail.
    private func maybeAutoBuildWeeklyParlay() async -> Bool {
        guard canGenerateWeekly else { return true }
        return await store.generateWeeklyParlay()
    }

    /// Advance the device-local read receipt past everything currently visible
    /// (newest active bet item + the agent's lastGeneratedAt, whichever is later)
    /// so the agents-list unread dot clears.
    private func markPicksSeen() {
        #if DEBUG
        if AgentProfilePreview.enabled { return }
        #endif
        let newestItem = store.activeBetItems.map(\.createdAt).max()
        let candidates = [newestItem, agent?.lastGeneratedAt].compactMap { $0 }
        AgentPicksSeenStore.markSeen(agentId: agentId, upTo: candidates.max())
    }

    // MARK: - Derived

    private var agent: Agent? {
        var agent = store.snapshot?.agent ?? initialAgent?.agent
        if let activeOverride { agent?.isActive = activeOverride }
        return agent
    }
    /// Brand tint for the focused play and history filters.
    private var agentTint: Color {
        agent.map { AgentColorPalette.primary(for: $0.avatarColor) } ?? Color(hex: 0x00E676)
    }
    private var canViewPicks: Bool { entitlements.canViewAgentPicks }
    /// Owners can always view their own agent's picks/charts (web parity).
    private var isOwnAgent: Bool {
        guard let uid = currentUserId, let ownerId = agent?.userId else { return false }
        return uid == ownerId.lowercased()
    }
    private var canSeePicks: Bool { canViewPicks || isOwnAgent }
    private var historyReloadKey: String {
        "\(agentId)-\(canSeePicks)-\(isOwnAgent)-\(currentUserId ?? "")"
    }
    private var currentUserId: String? {
        if case .authenticated(let userId) = auth.phase {
            return userId.uuidString.lowercased()
        }
        return nil
    }
    /// A failed or timed-out request can change usage without ever
    /// appearing as today's most recent successful review.
    private var allowanceKey: [String]? {
        guard scenePhase == .active, isOwnAgent, canViewPicks, !entitlements.isAdmin,
              store.serverCanViewAgentPicks, !isAnyGenerating else { return nil }
        return [agentId, currentUserId ?? "", String(refreshCount),
                store.todaysGenerationRun?.id ?? "", store.activeGenerationRun?.id ?? ""]
    }

    private var manualRunsLeft: Int? {
        guard isOwnAgent, canViewPicks, !entitlements.isAdmin else { return nil }
        return store.regenerationsRemaining()
    }

    private var canRegenerate: Bool {
        canViewPicks && manualRunsLeft != 0
    }

    private var generationLabel: String {
        if !canViewPicks { return "Generate Picks Locked" }
        if isWeeklyGenerating { return "Agent is busy…" }
        if manualRunsLeft == 0 { return "Daily limit reached" }
        return "Generate Today's Picks"
    }

    // MARK: - Weekly parlay derived state

    /// Weekly parlays are NFL/CFB-only — the section needs football coverage.
    private var hasFootball: Bool {
        let sports = agent?.preferredSports ?? []
        return sports.contains(.nfl) || sports.contains(.cfb)
    }

    private var weeklyParlayEnabled: Bool {
        agent?.personalityParams.weeklyParlayEnabled == true
    }

    private var canGenerateWeekly: Bool {
        canViewPicks && weeklyParlayEnabled && hasFootball &&
            (entitlements.isAdmin || store.weeklyGenerationsRemaining() > 0)
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}

/// Section header for the inline (container-less) detail sections — Today's
/// Picks, Performance, Recent Activity. Matches the Search page's section
/// headers exactly: a small bold leading icon + an uppercased, secondary-color
/// title (footnote weight). Carries no internal horizontal padding, so it sits
/// flush at the section's outer `WidgetCard.hInset` and every header on the
/// page shares one left edge with the content beneath it — the same uniform,
/// low-key section labeling Search uses.
struct AgentSectionHeader<Trailing: View>: View {
    let title: String
    let systemImage: String
    /// Optional trailing accessory (e.g. the AutoPilot status button opposite the
    /// "Today's Picks" title). Defaults to nothing so Performance / Recent
    /// Activity headers stay title-only.
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        systemImage: String,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 6) {
            // Icon inherits the header's secondary label color so it matches the title.
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
            Text(title)
                .font(.footnote.weight(.semibold))
                .textCase(.uppercase)
            Spacer(minLength: 8)
            // Trailing accessory renders at full color — it sits outside the
            // `.secondary` tint so an action button keeps its own styling.
            trailing()
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Modal sheet wrapper around `AgentPickPayloadAuditWidget`.
struct AgentPickPayloadAuditSheet: View {
    let pick: AgentPick
    let payload: AgentPickAuditPayload

    var body: some View {
        NavigationStack {
            ScrollView {
                AgentPickPayloadAuditWidget(pick: pick, payload: payload)
                    .padding(16)
            }
            .background(Color(hex: 0x0B1011))
            .navigationTitle("Pick Audit")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
    }
}
