import SwiftUI
import WagerproofModels
import WagerproofStores

extension View {
    /// Shows newly settled results and new medals when the user comes back to the app.
    func agentResultsRecap(userId: String?, agents: AgentsStore, tabs: MainTabStore) -> some View {
        modifier(AgentResultsRecapHost(userId: userId, agentsStore: agents, tabs: tabs))
    }
}

private struct AgentResultsRecapHost: ViewModifier {
    let userId: String?
    let agentsStore: AgentsStore
    let tabs: MainTabStore

    @Environment(\.scenePhase) private var scenePhase
    @Environment(RootRouter.self) private var rootRouter
    @Environment(ProAccessStore.self) private var access
    @Environment(AchievementsStore.self) private var achievements
    #if DEBUG
    @Environment(DebugDataModeStore.self) private var debugDataMode
    #endif
    @State private var store = AgentResultsRecapStore(medals: .init(isKnown: { AgentMedalCatalog.shared.contains($0) }))
    @State private var presented: Presentation?
    @State private var agentToOpen: String?

    /// Agents are copied so a roster refresh can't change an open recap.
    private struct Presentation: Identifiable {
        let recap: AgentResultsRecap
        let agents: [String: Agent]
        var id: UUID { recap.id }
    }
    private struct CheckKey: Equatable { let userId: String?; let isReady: Bool; let foreground: Bool }
    private struct PresentKey: Equatable { let recapID: UUID?; let foreground: Bool }

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { store.enteredBackground() }
            }
            .onChange(of: userId) { _, _ in
                agentToOpen = nil
                presented = nil
            }
            .task(id: CheckKey(userId: checkedUserId, isReady: isReady, foreground: scenePhase != .background)) {
                store.bind(userId: checkedUserId)
                guard access.isPro, scenePhase != .background, isReady, presented == nil else { return }
                // A plan without agent results can't see what its medals say about them.
                await store.check(agentIDs: agentsStore.agents.map(\.id), includesMedals: access.isPro)
            }
            .task(id: PresentKey(recapID: store.pending?.id, foreground: scenePhase != .background)) {
                guard access.isPro, scenePhase != .background, store.pending != nil else { return }
                await presentWhenClear()
            }
            .sheet(item: $presented, onDismiss: openRequestedAgent) { item in
                AgentResultsRecapSheet(recap: item.recap, agents: item.agents,
                                       onMedalsSeen: { store.markMedalsSeen($0) }) { agentID in
                    agentToOpen = agentID
                    presented = nil
                }
                .onAppear { store.markPresented(item.recap) }
            }
    }

    /// Nil for fixtures, plan previews and signed-out sessions, so none of them
    /// can read or record real results.
    private var checkedUserId: String? {
        guard rootRouter.phase == .ready, !access.isPreviewing, !HomeFeedEnvironment.isFixture else { return nil }
        #if DEBUG
        if debugDataMode.enabled || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return nil }
        #endif
        return userId
    }

    /// Waits for the plan too, since it decides whether medals can show.
    private var isReady: Bool {
        !access.isLoading && userId != nil && agentsStore.userId == userId && agentsStore.lastRefreshedAt != nil
    }

    /// Waits for any other sheet and for medal celebrations, which go first.
    /// After 30 seconds the recap waits for the next return instead of
    /// interrupting whatever the user is doing.
    private func presentWhenClear() async {
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let recap = store.pending else { return }
            let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first { $0.isKeyWindow }
            if presented == nil, achievements.pendingCelebrations.isEmpty,
               UIApplication.shared.applicationState == .active,
               let root = window?.rootViewController, root.presentedViewController == nil {
                presented = Presentation(
                    recap: recap,
                    agents: Dictionary(agentsStore.agents.map { ($0.id.lowercased(), $0.agent) }, uniquingKeysWith: { first, _ in first })
                )
                return
            }
        }
    }

    private func openRequestedAgent() {
        guard let agentID = agentToOpen else { return }
        agentToOpen = nil
        tabs.selected = .agents
        tabs.pendingAgentRoute = .init(agentId: agentID, isPublic: false)
    }
}
