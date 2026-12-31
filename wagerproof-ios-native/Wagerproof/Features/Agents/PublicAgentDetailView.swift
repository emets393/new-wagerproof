import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores
#if canImport(UIKit)
import UIKit
#endif

struct PublicAgentDetailView: View {
    @Environment(AchievementsStore.self) private var achievements
    let agentId: String

    @Environment(AuthStore.self) private var auth
    @Environment(ProAccessStore.self) private var proAccess
    // B-follow-ux: shared app-wide follow list, so the "My Agents" hub's
    // Following section updates immediately after a follow/unfollow here —
    // no separate fetch/poll needed on the list side.
    @Environment(FollowedAgentsStore.self) private var followedAgentsStore
    @State private var store: AgentDetailStore
    @State private var auditStore = AgentPickAuditStore()
    @State private var followOverride: Bool?
    // The detail snapshot can lack viewer-specific follow information. The
    // signed-in viewer’s roster is authoritative once loaded, including pins.
    private var isFollowing: Bool {
        if let followOverride { return followOverride }
        if let currentUserId, followedAgentsStore.userId == currentUserId {
            if followedAgentsStore.follows.contains(where: { $0.avatarId.caseInsensitiveCompare(agentId) == .orderedSame }) {
                return true
            }
            if followedAgentsStore.loadState == .loaded { return false }
        }
        return store.isFollowingFromSnapshot ?? false
    }
    @State private var followBusy: Bool = false
    @State private var showHistorySheet: Bool = false
    @State private var errorMessage: String? = nil
    /// "Copy build" CTA — opens the agent-creation wizard prefilled from this
    /// public agent's readable profile fields. Only ever shown for agents the
    /// viewer doesn't own; the resulting agent is a brand-new one they own.
    @State private var showCopyBuild: Bool = false
    /// The tapped day's tickets, shared by its rows and the focus pager.
    @State private var focusTickets: [AgentBetItem] = []
    @State private var focusStartIndex: Int? = nil
    private let initialAgent: AgentWithPerformance?

    init(agentId: String, initialAgent: AgentWithPerformance? = nil) {
        self.initialAgent = initialAgent
        self.agentId = agentId
        _store = State(initialValue: AgentDetailStore(agentId: agentId))
    }

    private var entitlements: AgentEntitlementsStore {
        AgentEntitlementsStore(proAccess: proAccess)
    }

    private var agent: Agent? {
        if let snapshot = store.snapshot { return snapshot.agent }
        if case .failed = store.snapshotLoadState { return nil }
        return initialAgent?.agent
    }
    /// Brand tint for the focused play and history filters.
    private var agentTint: Color {
        agent.map { AgentColorPalette.primary(for: $0.avatarColor) } ?? Color(hex: 0x00E676)
    }
    private var canViewPicks: Bool {
        #if DEBUG
        if AgentProfilePreview.enabled && AgentProfilePreview.scene == "locked" { return false }
        #endif
        return entitlements.canViewAgentPicks
    }
    private var canSeePicks: Bool { canViewPicks }
    private var isOwnAgent: Bool {
        guard let uid = currentUserId, let ownerId = agent?.userId else { return false }
        return uid == ownerId.lowercased()
    }
    private var historyReloadKey: String {
        "\(agentId)-\(canSeePicks)-\(isOwnAgent)-\(currentUserId ?? "")"
    }
    private var currentUserId: String? {
        if case .authenticated(let userId) = auth.phase {
            return userId.uuidString.lowercased()
        }
        return nil
    }

    var body: some View {
        tierContent
    }

    @ViewBuilder
    private var tierContent: some View {
        Group {
            if agent != nil {
                detailScroll
            } else if store.snapshotLoadState == .loading || store.snapshotLoadState == .idle {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                notFoundView
            }
        }
        .preferredColorScheme(.dark)
        .toolbarBackground(Color.appSurface, for: .navigationBar)
        // Hide the app tab bar on the detail page (pushed from the Agents tab).
        .toolbar(.hidden, for: .tabBar)
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(AgentProfileSharing(store: store, owner: isOwnAgent, canSeePicks: canSeePicks))
        .refreshable { await refresh() }
        .onAppear {
            AnalyticsService.shared.track("Agent Profile Opened", properties: ["agent_id": agentId])
        }
        .onChange(of: currentUserId) { followOverride = nil }
        .task(id: historyReloadKey) {
            #if DEBUG
            if AgentProfilePreview.enabled {
                AgentProfilePreview.populate(store, publicProfile: true)
                return
            }
            #endif
            if store.snapshot == nil {
                await store.refreshSnapshot()
            }
            if canSeePicks {
                async let history: Void = store.loadHistory(isOwner: isOwnAgent)
                async let performance: Void = store.loadPerformancePicks(isOwner: isOwnAgent)
                _ = await (history, performance)
            }
            AgentPicksSeenStore.markSeen(
                agentId: agentId,
                upTo: store.snapshot?.agent?.lastGeneratedAt
            )
        }
        .sheet(isPresented: $showHistorySheet) {
            PickHistorySheet(
                items: AgentTally.items(in: store),
                agentName: agent?.name ?? "Agent",
                agentColor: agentTint,
                spriteIndex: agent?.spriteIndex ?? 0
            )
        }
        // "Copy build" — full-screen (not a sheet) to match how `.createAgent`
        // presents the same `AgentBuilderView` pixelwave carousel elsewhere.
        .fullScreenCover(isPresented: $showCopyBuild) {
            if let agent {
                AgentBuilderView(
                    initialDraft: .copying(fromPublicAgent: agent),
                    copySourceAgent: agent,
                    startAtStartingPoint: true,
                    onCreated: { _ in showCopyBuild = false }
                )
            }
        }
        .sheet(isPresented: focusPresentationBinding) {
            if let start = focusStartIndex {
                AgentPickFocusView(
                    items: focusTickets,
                    agentName: agent?.name ?? "Agent",
                    accent: agentTint,
                    spriteIndex: agent?.spriteIndex ?? 0,
                    startIndex: start,
                    relationship: isOwnAgent ? "own" : isFollowing ? "followed" : "public",
                    onAudit: { pick in auditStore.present(pick: pick) },
                    onClose: { focusStartIndex = nil }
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
        } message: { msg in Text(msg) }
    }

    @ViewBuilder private var detailScroll: some View {
        if let agent {
            AgentProfilePage(store: store, agent: agent, performance: store.snapshot?.performance ?? initialAgent?.performance,
                             canSeePicks: canSeePicks, generating: false, todayItems: store.todaysBetItems,
                             displayedPicks: store.todaysBetItems, onHistory: { showHistorySheet = true },
                             onSelect: { items, index in
                                 focusTickets = items
                                 focusStartIndex = index
                             }) {
                // Read-only. Schedule and pause controls stay on the owner's page.
                if !agent.isActive { AgentPausedLabel() }
            } controls: {
                if isOwnAgent {
                    Label("Your public profile", systemImage: "person.crop.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    AgentProfileActions {
                        AgentProfileAction(title: isFollowing ? "Following" : "Follow",
                                           icon: isFollowing ? "checkmark" : "plus",
                                           prominent: !isFollowing, busy: followBusy) {
                            Task { await toggleFollow() }
                        }
                        AgentProfileAction(title: "Copy build", icon: "square.on.square") { showCopyBuild = true }
                            .disabled(store.snapshot?.agent == nil)
                    }
                }
            } today: {
                ContentUnavailableView("No picks yet", systemImage: "calendar",
                                       description: Text("Check back after the next run."))
            } feedback: {
                feedbackCard
            } footer: {
                disclaimer
            }
            .transformEnvironment(\.rosterMotionEnabled) { $0 = $0 && focusStartIndex == nil && !showCopyBuild }
        }
    }

    private var focusPresentationBinding: Binding<Bool> {
        Binding(
            get: { focusStartIndex != nil },
            set: { if !$0 { focusStartIndex = nil } }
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
                let items = store.todaysBetItems.isEmpty
                    ? Array(store.fullBetHistory.prefix(20))
                    : store.todaysBetItems
                try await AgentPickFeedbackService.submit(
                    userId: userId,
                    agent: agent,
                    items: items,
                    userDescription: description
                )
            }

        }
    }

    private var notFoundView: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 36))
                .foregroundStyle(Color.appTextSecondary)
            Text("Agent not found").font(.system(size: 15, weight: .semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var disclaimer: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle").font(.system(size: 12))
                .foregroundStyle(Color.appTextSecondary)
            Text("AI agents analyze data — they do not constitute betting advice. Verify independently and wager responsibly.")
                .font(.caption)
                .foregroundStyle(Color.appTextSecondary)
        }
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

    private func toggleFollow() async {
        #if DEBUG
        if AgentProfilePreview.enabled { followOverride = !isFollowing; return }
        #endif
        guard let userId = currentUserId else {
            errorMessage = "Sign in to follow agents."
            return
        }
        followBusy = true
        defer { followBusy = false }
        let nextValue = !isFollowing
        followOverride = nextValue
        do {
            try await AgentChatService.setFollow(userId: userId, agentId: agentId, follow: nextValue)
            // B1 — keep the shared FollowedAgentsStore in sync so the "My
            // Agents" hub's Following section reflects this change the next
            // time it appears, without waiting on its own poll/refresh.
            guard userId == currentUserId else { return }
            followedAgentsStore.bind(userId: userId)
            await followedAgentsStore.refresh()
            if followedAgentsStore.loadState == .loaded { followOverride = nil }
            await achievements.refresh()
        } catch {
            followOverride = nil
            errorMessage = (error as NSError).localizedDescription
        }
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}
