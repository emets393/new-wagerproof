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
    @State private var isFollowing: Bool = false
    @State private var followBusy: Bool = false
    @State private var showHistorySheet: Bool = false
    @State private var errorMessage: String? = nil
    /// "Copy build" CTA — opens the agent-creation wizard prefilled from this
    /// public agent's readable profile fields. Only ever shown for agents the
    /// viewer doesn't own; the resulting agent is a brand-new one they own.
    @State private var showCopyBuild: Bool = false
    /// Use the same daily list for both public rows and their focus pager.
    @State private var focusStartIndex: Int? = nil
    init(agentId: String) {
        self.agentId = agentId
        _store = State(initialValue: AgentDetailStore(agentId: agentId))
    }

    private var entitlements: AgentEntitlementsStore {
        AgentEntitlementsStore(proAccess: proAccess)
    }

    private var agent: Agent? { store.snapshot?.agent }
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
    /// Owners can always view their own agent's picks/charts (web parity).
    private var canSeePicks: Bool { canViewPicks || isOwnAgent }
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
        TieredAccessGate(minimum: .pro, title: "Agent Picks") { tierContent }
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
        // While the pick focus overlay is up, hide the nav bar so the only control
        // is the overlay's own chevron (mirrors AgentDetailView).
        .toolbar(focusStartIndex == nil ? .visible : .hidden, for: .navigationBar)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }
        .task(id: historyReloadKey) {
            #if DEBUG
            if AgentProfilePreview.enabled {
                AgentProfilePreview.populate(store, publicProfile: true)
                isFollowing = store.isFollowingFromSnapshot ?? false
                return
            }
            #endif
            if store.snapshot == nil {
                await store.refreshSnapshot()
            }
            if let following = store.isFollowingFromSnapshot {
                isFollowing = following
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
                items: store.fullBetHistory,
                agentName: agent?.name ?? "Agent",
                agentColor: agentTint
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
        .fullScreenCover(isPresented: focusPresentationBinding) {
            if let start = focusStartIndex {
                AgentPickFocusView(
                    items: store.todaysBetItems,
                    accent: agentTint,
                    spriteIndex: agent?.spriteIndex ?? 0,
                    startIndex: start,
                    printIntro: false,
                    onAudit: { pick in auditStore.present(pick: pick) },
                    onClose: { focusStartIndex = nil }
                )
                .interactiveDismissDisabled()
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
            AgentProfilePage(store: store, agent: agent, performance: store.snapshot?.performance,
                             canSeePicks: canSeePicks, generating: false, displayedPicks: store.todaysBetItems,
                             onHistory: { showHistorySheet = true }) {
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
                    }
                }
            } picks: {
                if store.todaysBetItems.isEmpty {
                    ContentUnavailableView("No picks yet", systemImage: "calendar",
                                           description: Text("Check back after the next run."))
                } else {
                    AgentProfilePicks(items: store.todaysBetItems, accent: agentTint) { focusStartIndex = $0 }
                }
            } feedback: {
                if canSeePicks { feedbackCard }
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
        if let following = store.isFollowingFromSnapshot {
            isFollowing = following
        }
    }

    private func toggleFollow() async {
        #if DEBUG
        if AgentProfilePreview.enabled { isFollowing.toggle(); return }
        #endif
        guard let userId = currentUserId else {
            errorMessage = "Sign in to follow agents."
            return
        }
        followBusy = true
        defer { followBusy = false }
        let nextValue = !isFollowing
        isFollowing = nextValue
        do {
            try await AgentChatService.setFollow(userId: userId, agentId: agentId, follow: nextValue)
            // B1 — keep the shared FollowedAgentsStore in sync so the "My
            // Agents" hub's Following section reflects this change the next
            // time it appears, without waiting on its own poll/refresh.
            followedAgentsStore.bind(userId: userId)
            await followedAgentsStore.refresh()
            await achievements.refresh()
        } catch {
            isFollowing = !nextValue
            errorMessage = (error as NSError).localizedDescription
        }
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}
