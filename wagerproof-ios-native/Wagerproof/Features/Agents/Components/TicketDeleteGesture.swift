import SwiftUI
import WagerproofModels
import WagerproofStores
import WagerproofDesign

extension AgentBetItem {
    var rowReasons: [HomePick.Reason] {
        switch self {
        case .pick(let p):
            HomeFeedFormat.ticketReasons(factors: p.keyFactors, summary: p.reasoningText, trace: p.aiDecisionTrace)
        case .parlay(let p):
            HomeFeedFormat.ticketReasons(factors: p.keyFactors, summary: p.reasoningText, trace: p.aiDecisionTrace)
        }
    }
}

/// Save is the only full-swipe action. A ticket that cannot be saved
/// requires an explicit tap on Delete and confirmation by its owner.
struct AgentTicketSwipe<Content: View>: View {
    let item: AgentBetItem
    let ownerStore: AgentDetailStore?
    let inHistory: Bool
    let onSelect: () -> Void
    @ViewBuilder let content: Content
    @State private var confirm = false
    @State private var bets: [WatchlistPick] = []
    @Environment(AuthStore.self) private var auth: AuthStore?
    @Environment(HomeFeedStore.self) private var feed: HomeFeedStore?
    @Environment(GamesStore.self) private var games: GamesStore?

    private var user: String { WatchlistStore.user(auth) }
    private var canDelete: Bool { ownerStore != nil && item.result == .pending }

    @ViewBuilder private var saveAction: some View {
        if !bets.isEmpty {
            WatchlistAction(saved: WatchlistStore.shared.containsAll(bets.map(\.id), for: user)) {
                // Recheck at commit in case a leg started while the menu was open.
                bets = WatchlistPick.from(item, feed: feed, games: games)
                WatchlistAction.apply(bets, user: user)
            }
        }
    }

    var body: some View {
        Button(action: onSelect) { content }
            .buttonStyle(.plain)
            .accessibilityIdentifier((inHistory ? "history.ticket." : "agent.ticket.") + item.id)
            .task(id: item) { bets = WatchlistPick.from(item, feed: feed, games: games) }
            .swipeActions(edge: .leading) { saveAction }
            .swipeActions(edge: .trailing, allowsFullSwipe: !bets.isEmpty) {
                saveAction
                if canDelete {
                    // Destructive roles remove the cell before the user confirms.
                    Button { confirm = true } label: { Label("Delete", systemImage: "trash") }
                        .tint(.red)
                }
            }
            .alert("Delete this ticket?", isPresented: $confirm) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    guard canDelete, let ownerStore else { return }
                    Task { await ownerStore.deleteBetItem(item) }
                }
            } message: {
                switch item {
                case .pick(let pick): Text("Remove \(pick.pickSelection) from this agent’s picks?")
                case .parlay(let parlay): Text("Remove this \(parlay.displayLegsCount)-leg parlay from this agent’s picks?")
                }
            }
    }
}

/// An optimistic delete can unmount its row. Keep failures on the presenting
/// surface so rollback and the error message are both visible.
struct TicketDeleteFailure: ViewModifier {
    let store: AgentDetailStore?
    func body(content: Content) -> some View {
        content.alert("Couldn’t delete ticket", isPresented: Binding(
            get: { store?.lastDeleteError != nil },
            set: { if !$0 { store?.lastDeleteError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: { Text(store?.lastDeleteError ?? "") }
    }
}
