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
            Label(saved ? "Unsave" : "Save", systemImage: saved ? "bolt.slash.fill" : "bolt.fill")
        }
        .tint(Color.appAccentBlue)
        .accessibilityLabel(saved ? "Remove from Watchlist" : "Save to Watchlist")
    }

    @MainActor static func apply(_ picks: [WatchlistPick], user: String,
                                 source: WatchlistFeedback.Source = .picks, rowY: CGFloat? = nil,
                                 analyticsSource: String? = nil) {
        guard !picks.isEmpty else { return }
        let saved = WatchlistStore.shared.toggle(picks, for: user, source: analyticsSource ?? (source == .picks ? "feed" : "agent"))
        WatchlistFeedback.shared.save = saved ? .init(user: user, source: source, rowY: rowY) : nil
        AccessibilityNotification.Announcement(saved ? WatchlistToast.savedMessage : "Removed from Watchlist").post()
    }
}

struct WatchlistSwipe: ViewModifier {
    // Reading the row position only at commit keeps scroll updates out of SwiftUI state.
    private final class RowPosition { var midY: CGFloat? }
    @State private var position = RowPosition()

    let pick: HomePick
    @Environment(AuthStore.self) private var auth: AuthStore?
    @Environment(GamesStore.self) private var games: GamesStore?

    func body(content: Content) -> some View {
        let user = WatchlistStore.user(auth)
        let saved = WatchlistStore.shared.containsAll([WatchlistPick.id(pick)], for: user)
        let action = WatchlistAction(saved: saved) {
            let selection = WatchlistPick(pick, priceAt: games?.lastFetched[pick.sport])
            WatchlistAction.apply([selection], user: user, rowY: position.midY)
        }
        content
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midY } action: { position.midY = $0 }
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

/// Charge indicator beside the gear on Picks and Agents. Takes the store explicitly:
/// the environment does not reliably reach toolbar content.
struct WatchlistToolbarButton: View {
    let auth: AuthStore
    var anchorsLightning = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let count = WatchlistStore.shared.upcomingCount(for: WatchlistStore.user(auth))
        Button { WatchlistStore.shared.isPresented = true } label: {
            HStack(spacing: 3) {
                WatchlistBolt(count: count)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        if anchorsLightning { WatchlistFeedback.shared.boltFrame = frame }
                    }
                if count > 0 {
                    Text("\(count)").font(.footnote.weight(.bold)).monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            .foregroundStyle(count > 0 ? Color.appPrimary : Color.appTextPrimary)
            .animation(reduced ? nil : .snappy, value: count)
        }
        .tint(Color.appTextPrimary)
        .accessibilityLabel("Watchlist")
        .accessibilityValue(count == 0 ? "Empty" : "\(count) saved")
        .accessibilityIdentifier("watchlist.open")
    }
}

/// The secondary gesture belongs to the pick, never to the horizontal pager.
private struct MatchupSave: ViewModifier {
    let open: (() -> Void)?
    let pick: @MainActor () -> WatchlistPick?
    var isTicket = false
    var saveButton = false
    @Environment(\.isFeatureGatePreview) private var lockedPreview
    @Environment(AuthStore.self) private var auth: AuthStore?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var message: String?
    @State private var revision = 0

    func body(content: Content) -> some View {
        interactive(content.contentShape(Rectangle()))
            .accessibilityAction(named: "Add to Watchlist", save)
            .overlay {
                if let message {
                    WatchlistToast(message: message)
                        .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                        .allowsHitTesting(false)
                        .task(id: revision) {
                            let delay = message == WatchlistToast.savedMessage ? WatchlistToast.duration : .milliseconds(1250)
                            do { try await Task.sleep(for: delay) } catch { return }
                            withAnimation(.easeOut(duration: 0.15)) { self.message = nil }
                        }
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: revision)
    }

    @ViewBuilder private func interactive<V: View>(_ view: V) -> some View {
        if saveButton {
            Button(action: save) { view }.buttonStyle(.plain)
        } else if let open {
            view.gesture(TapGesture(count: 2).onEnded { save() }
                .exclusively(before: TapGesture().onEnded { open() }))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open() }
        } else {
            view.onTapGesture(count: 2) { save() }
        }
    }

    #if DEBUG
    private static let previewStore = WatchlistStore(defaults: UserDefaults(suiteName: "matchup-qa." + UUID().uuidString)!)
    #endif

    private func save() {
        guard !lockedPreview else { return }
        guard let selection = pick() else {
            announce(isTicket ? "Ticket unavailable" : "No line available")
            return
        }
        #if DEBUG
        let store = ScreenshotHarness.isActive ? Self.previewStore : WatchlistStore.shared
        #else
        let store = WatchlistStore.shared
        #endif
        let user = WatchlistStore.user(auth)
        if store.containsAll([selection.id], for: user) { announce("Already on Watchlist"); return }
        if selection.hasStarted(now: Date(), today: HomeFeedFormat.dateKey(Date())) {
            announce("Game already started")
            return
        }
        guard store.toggle([selection], for: user, source: "detail") else { announce("Couldn’t save"); return }
        announce(WatchlistToast.savedMessage)
    }

    private func announce(_ text: String) {
        revision += 1
        withAnimation(.spring(duration: 0.25, bounce: 0.2)) { message = text }
        AccessibilityNotification.Announcement(text).post()
    }
}

extension View {
    func sameGameSave(open: (() -> Void)? = nil, saveButton: Bool = false,
                      pick: @escaping @MainActor () -> WatchlistPick?) -> some View {
        modifier(MatchupSave(open: open, pick: pick, isTicket: true, saveButton: saveButton))
    }

    func matchupSave(open: (() -> Void)? = nil, pick: @escaping @MainActor () -> WatchlistPick?) -> some View {
        modifier(MatchupSave(open: open, pick: pick))
    }
}
