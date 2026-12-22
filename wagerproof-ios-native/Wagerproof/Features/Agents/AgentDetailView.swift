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
    @State private var showRegenSheet: Bool = false
    @State private var showAutoPilotSheet: Bool = false
    /// Programmatic push into Settings (the weekly section's "turn it on" hint).
    @State private var pushSettings: Bool = false
    @State private var errorMessage: String? = nil
    /// Informational toast after a successful run that wrote nothing displayable
    /// for today or this football week (picks can exist on a later kickoff).
    @State private var emptySlateToast: String? = nil
    /// Only newly generated or unread tickets open with the mascot reveal.
    @State private var focusStartIndex: Int? = nil
    @State private var focusPrintIntro: Bool = false
    @State private var lastGenerationResultItems: [AgentBetItem] = []
    /// True for the WHOLE "Generate Today's Picks" flow, which runs the daily
    /// pass then the weekly-parlay pass back-to-back. `store.isGenerating` dips
    /// false in the gap between the two passes; this keeps the generation card up
    /// across the gap so the rail doesn't flash the daily picks mid-run.
    @State private var isRunningGeneration: Bool = false
    /// Which item set the focus pager shows: the daily rail or the weekly section.
    private enum FocusSource { case daily, weekly }
    @State private var focusSource: FocusSource = .daily
    /// Swipe-to-trash confirmation target — non-nil presents the destructive dialog.
    @State private var pendingDeleteItem: AgentBetItem? = nil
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
                                 canSeePicks: canSeePicks, generating: isAnyGenerating,
                                 displayedPicks: store.activeBetItems, owner: isOwnAgent, onHistory: { showHistorySheet = true }) {
                    if isOwnAgent {
                        AgentProfileActions {
                            AgentProfileAction(title: "Autopilot", icon: agent.autoGenerate ? "bolt.fill" : "bolt.slash", status: agent.autoGenerate) {
                                showAutoPilotSheet = true
                            }
                            .accessibilityValue(agent.autoGenerate ? "On" : "Off")
                            if !store.activeBetItems.isEmpty {
                                AgentProfileAction(title: "Regenerate · \(store.regenerationsRemaining())", icon: "arrow.clockwise") {
                                    showRegenSheet = true
                                }
                                .disabled(isAnyGenerating)
                                .opacity(isAnyGenerating ? 0.5 : 1)
                                .accessibilityValue("\(store.regenerationsRemaining()) runs left")
                            }
                        }
                    }
                } picks: {
                    if !isAnyGenerating && !store.activeBetItems.isEmpty {
                        AgentProfilePicks(items: store.activeBetItems, accent: agentTint) { index in
                            focusPrintIntro = false
                            focusSource = .daily
                            focusStartIndex = index
                        }
                    } else if isOwnAgent {
                        generationCard
                    } else {
                        ContentUnavailableView("No picks yet", systemImage: "calendar")
                    }
                } feedback: { if canSeePicks { feedbackCard } }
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
        .overlay(alignment: .top) {
            if let emptySlateToast {
                emptySlateToastBanner(emptySlateToast)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .toolbarBackground(Color.appSurface, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        // Once the tab bar is hidden, extend the detail surface through its
        // former bottom inset. The scroll shell already carries trailing
        // content clearance, so the home indicator does not cover the last row.
        .ignoresSafeArea(.container, edges: .bottom)
        // While the pick focus/print overlay is up, hide the whole nav bar (the
        // system back button + the settings gear) so the ONLY control is the
        // overlay's own chevron, which just dismisses the focused view. Otherwise
        // there'd be two competing back buttons.
        .toolbar(focusStartIndex == nil ? .visible : .hidden, for: .navigationBar)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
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
                await store.resumeActiveGenerationIfNeeded()
            }
        }
        .task(id: historyReloadKey) {
            #if DEBUG
            if AgentProfilePreview.enabled {
                AgentProfilePreview.populate(store, publicProfile: false)
                if AgentProfilePreview.scene == "reveal" {
                    lastGenerationResultItems = store.activeBetItems
                    focusPrintIntro = true
                    focusStartIndex = 0
                }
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
            await store.resumeActiveGenerationIfNeeded()
            // Unseen picks (autopilot / finished-while-away) → agent celebration.
            maybeAutoplayUnreadPicks()
        }
        .sheet(isPresented: $showHistorySheet) {
            PickHistorySheet(
                items: store.fullBetHistory,
                agentName: agent?.name ?? "Agent",
                agentColor: agentTint
            )
        }
        .sheet(isPresented: $showRegenSheet) {
            RegenerateBottomSheet(
                remaining: store.regenerationsRemaining(),
                maxDaily: 3,
                accent: agentTint,
                lockedTitle: generationLabel,
                canRegenerate: canRegenerate && !isAnyGenerating,
                onRequest: {
                    showRegenSheet = false
                    Task { await runGeneration() }
                }
            )
        }
        .sheet(isPresented: $showAutoPilotSheet) {
            AutoPilotBottomSheet(
                agentName: agent?.name ?? "This agent",
                accent: agentTint,
                canUseAutopilot: entitlements.canUseAutopilot,
                remaining: store.regenerationsRemaining(),
                maxDaily: 3,
                initialAutoOn: agent?.autoGenerate ?? false,
                initialTime: agent?.autoGenerateTime ?? "09:00",
                initialTimezone: agent?.autoGenerateTimezone ?? "America/New_York",
                notificationsEnabled: settings.notificationPermission.isEnabled,
                recentRuns: recentRuns,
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
        .fullScreenCover(isPresented: focusPresentationBinding) {
            if let start = focusStartIndex {
                AgentPickFocusView(
                    items: focusItems,
                    accent: agentTint,
                    spriteIndex: agent?.spriteIndex ?? 0,
                    startIndex: start,
                    printIntro: focusPrintIntro,
                    onAudit: { pick in auditStore.present(pick: pick) },
                    onDelete: isOwnAgent ? { item in pendingDeleteItem = item } : nil,
                    onClose: finishFocusPresentation
                )
                .interactiveDismissDisabled()
                .sheet(isPresented: $auditStore.isPresented) {
                    if let pick = auditStore.selectedPick {
                        AgentPickPayloadAuditSheet(pick: pick, payload: auditStore.payload)
                    }
                }
                .alert(
                    deleteDialogTitle,
                    isPresented: deleteDialogBinding,
                    presenting: pendingDeleteItem
                ) { item in
                    Button("Delete", role: .destructive) {
                        pendingDeleteItem = nil
                        finishFocusPresentation()
                        #if DEBUG
                        if AgentProfilePreview.enabled { return }
                        #endif
                        Task {
                            let ok = await store.deleteBetItem(item)
                            if !ok, let err = store.lastDeleteError { errorMessage = err }
                        }
                    }
                    Button("Cancel", role: .cancel) { pendingDeleteItem = nil }
                } message: { _ in
                    Text("It will be removed from \(agent?.name ?? "this agent")'s record.")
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

    private var isAnyGenerating: Bool {
        store.isGenerating || isRunningGeneration
    }

    private var isWeeklyGenerating: Bool {
        store.isGenerating && store.generatingWindow == .week
    }

    private var generationCard: some View {
        AgentGenerationCard(
            spriteIndex: agent?.spriteIndex ?? 0,
            accent: agentTint,
            state: store.isGenerating ? store.liveRunState : nil,
            isGenerating: isAnyGenerating,
            canGenerate: canRegenerate,
            lockedLabel: generationLabel,
            conclusion: noPicksConclusion,
            remaining: store.regenerationsRemaining(),
            includesWeekly: canGenerateWeekly,
            weekly: isWeeklyGenerating,
            onGenerate: { Task { await runGeneration() } }
        )
    }

    /// The agent's recent runs, derived from its picks (grouped by slate date) +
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
        return run.slateNote ?? "The agent completed its analysis and passed on the slate."
    }

    // MARK: - Actions

    private func refresh() async {
        #if DEBUG
        if AgentProfilePreview.enabled { return }
        #endif
        await store.refreshSnapshot()
        if canSeePicks {
            async let history: Void = store.loadHistory(isOwner: isOwnAgent)
            async let performance: Void = store.loadPerformancePicks(isOwner: isOwnAgent)
            _ = await (history, performance)
        }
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

    /// Only the fresh pick reveal counts as completed value. Tapping an old
    /// ticket later opens the same focus UI with `focusPrintIntro == false` and
    /// must not inflate review eligibility.
    private func finishFocusPresentation() {
        let viewedFreshGeneration = focusPrintIntro && !focusItems.isEmpty
        focusStartIndex = nil
        focusPrintIntro = false
        #if DEBUG
        if AgentProfilePreview.enabled { return }
        #endif
        if viewedFreshGeneration {
            ReviewPromptCoordinator.shared.recordGeneratedPicksViewed()
            Task { await achievements.refresh() }
        }
    }

    private func runGeneration() async {
        #if DEBUG
        if AgentProfilePreview.enabled {
            isRunningGeneration = true
            try? await Task.sleep(for: .seconds(1))
            AgentProfilePreview.populate(store, publicProfile: false, generated: true)
            isRunningGeneration = false
            lastGenerationResultItems = store.activeBetItems
            focusPrintIntro = true
            focusStartIndex = 0
            return
        }
        #endif
        // Hold the generation card up across BOTH passes (daily then weekly), so
        // the rail can't flash the daily picks in the gap where store.isGenerating
        // dips between the two runs.
        isRunningGeneration = true
        defer { isRunningGeneration = false }
        let priorIDs = Set(store.activeBetItems.map(\.id))
        let succeeded = await store.generatePicks()
        if succeeded {
            let weeklySucceeded = await maybeAutoBuildWeeklyParlay()
            // Prior weekly parlays may remain active even when the
            // daily run finds no picks. Never announce them as new.
            let fresh = store.activeBetItems.filter { !priorIDs.contains($0.id) }
            if !fresh.isEmpty {
                lastGenerationResultItems = fresh
                focusPrintIntro = true
                focusSource = .daily
                focusStartIndex = 0
            } else {
                presentEmptySlateToast()
            }
            // The daily pass can succeed while the follow-up weekly pass fails
            // (timeout, quota edge, no football entitlement path, etc.). Don't
            // hide that failure just because daily picks were written.
            if !weeklySucceeded, let err = store.lastGenerationError {
                errorMessage = err
            }
            markPicksSeen()
        } else if let err = store.lastGenerationError {
            errorMessage = err
        }
    }

    /// Week-long parlays have no separate user-facing control. If the agent is
    /// opted in and still has weekly budget, the main "Generate Today's Picks"
    /// flow also asks the weekly engine for tickets; they land in the same rail.
    private func maybeAutoBuildWeeklyParlay() async -> Bool {
        guard canGenerateWeekly else { return true }
        return await store.generateWeeklyParlay()
    }

    /// Items backing the focus overlay: the just-generated set during the print
    /// reveal, otherwise the full active set (one unified rail).
    private var focusItems: [AgentBetItem] {
        if focusPrintIntro { return lastGenerationResultItems }
        return store.activeBetItems
    }

    /// If this agent produced picks the device hasn't seen yet (autopilot ran, or
    /// a manual run finished while the user was elsewhere), open straight into
    /// the agent celebration — the same reveal a live generation gets.
    private func maybeAutoplayUnreadPicks() {
        guard canSeePicks, focusStartIndex == nil, !isAnyGenerating else { return }
        let items = store.activeBetItems
        guard let newest = items.map(\.createdAt).max(), !newest.isEmpty else {
            markPicksSeen() // no items — still clear the lastGeneratedAt-driven badge
            return
        }
        if AgentPicksSeenStore.hasUnread(agentId: agentId, latestActivity: newest) {
            lastGenerationResultItems = items
            focusPrintIntro = true
            focusStartIndex = 0
        }
        markPicksSeen()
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

    private var agent: Agent? { store.snapshot?.agent ?? initialAgent?.agent }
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
    private var canRegenerate: Bool {
        guard canViewPicks else { return entitlements.isAdmin }
        return store.regenerationsRemaining() > 0
    }

    private var generationLabel: String {
        if !canViewPicks { return "Generate Picks Locked" }
        if isWeeklyGenerating { return "Agent is busy…" }
        if store.regenerationsRemaining() == 0 { return "Daily limit reached" }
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
        guard canViewPicks else { return entitlements.isAdmin }
        return store.weeklyGenerationsRemaining() > 0 && weeklyParlayEnabled && hasFootball
    }

    private var deleteDialogTitle: String {
        if case .parlay = pendingDeleteItem { return "Delete this parlay?" }
        return "Delete this pick?"
    }

    private var deleteDialogBinding: Binding<Bool> {
        Binding(
            get: { pendingDeleteItem != nil },
            set: { if !$0 { pendingDeleteItem = nil } }
        )
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private static let emptySlateToastText = "No new picks for today or this week."

    /// Glass pill under the nav bar — same pattern as the historical-analysis chat toast.
    private func presentEmptySlateToast() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            emptySlateToast = Self.emptySlateToastText
        }
        Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if emptySlateToast == Self.emptySlateToastText {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    emptySlateToast = nil
                }
            }
        }
    }

    private func emptySlateToastBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.appTextPrimary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .liquidGlassBackground(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 6)
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .safeAreaPadding(.top)
        .onTapGesture {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { emptySlateToast = nil }
        }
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
