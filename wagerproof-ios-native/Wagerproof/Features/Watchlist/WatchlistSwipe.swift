import SwiftUI
import WagerproofDesign
import WagerproofStores

/// SwiftUI owns the reveal, full-swipe threshold, haptics and cancellation.
/// Keep Save first so a full swipe can never invoke a destructive action.
struct WatchlistAction: View {
    let saved: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Label(saved ? "Unsave" : "Save", systemImage: saved ? "bookmark.slash" : "bookmark.fill")
        }
        .tint(Color.appAccentBlue)
        .accessibilityLabel(saved ? "Remove from Watchlist" : "Save to Watchlist")
    }

    @MainActor static func apply(_ picks: [WatchlistPick], user: String) {
        guard !picks.isEmpty else { return }
        let saved = WatchlistStore.shared.toggle(picks, for: user)
        AccessibilityNotification.Announcement(saved ? "Saved to Watchlist" : "Removed from Watchlist").post()
    }
}

struct WatchlistSwipe: ViewModifier {
    let pick: HomePick
    @Environment(AuthStore.self) private var auth: AuthStore?
    @Environment(GamesStore.self) private var games: GamesStore?

    func body(content: Content) -> some View {
        let user = WatchlistStore.user(auth)
        let saved = WatchlistStore.shared.containsAll([WatchlistPick.id(pick)], for: user)
        let action = WatchlistAction(saved: saved) {
            WatchlistAction.apply([WatchlistPick(pick, priceAt: games?.lastFetched[pick.sport])], user: user)
        }
        content
            .swipeActions(edge: .leading) { action }
            .swipeActions(edge: .trailing) { action }
    }
}

extension View {
    /// Direct list rows allow native actions and cell reuse without a second
    /// scroll view inside each pick. The app draws its own dividers.
    func pickListRow(inset: CGFloat) -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    // A button style inherited from the List suppresses native swipe actions.
    // Apply button styles on individual row labels only.
    func pickListStyle() -> some View {
        listStyle(.plain)
            .listRowSpacing(0)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 1)
    }
}

/// Bookmark beside the gear on Picks and Agents. Takes the store explicitly:
/// the environment does not reliably reach toolbar content.
struct WatchlistToolbarButton: View {
    let auth: AuthStore

    var body: some View {
        let count = WatchlistStore.shared.upcomingCount(for: WatchlistStore.user(auth))
        Button { WatchlistStore.shared.isPresented = true } label: {
            HStack(spacing: 3) {
                Image(systemName: count > 0 ? "bookmark.fill" : "bookmark")
                    .symbolEffect(.bounce, value: count)
                if count > 0 {
                    Text("\(count)").font(.footnote.weight(.bold)).monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            .foregroundStyle(count > 0 ? Color.appPrimary : Color.appTextPrimary)
            .animation(.snappy, value: count)
        }
        .tint(Color.appTextPrimary)
        .accessibilityLabel("Watchlist")
        .accessibilityValue(count == 0 ? "Empty" : "\(count) saved")
        .accessibilityIdentifier("watchlist.open")
    }
}
