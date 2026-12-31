import WagerproofServices
import Foundation
import Observation
import WagerproofStores

/// Saved picks, kept on this device under the account that saved them. Every
/// call names the account, so signing out can never show someone else's list.
@Observable
@MainActor
final class WatchlistStore {
    static let shared = WatchlistStore()

    struct Undo: Equatable {
        let id = UUID()
        let user: String
        let picks: [WatchlistPick]
        let message: String
    }

    /// Drives the one Watchlist sheet, which the tab shell presents.
    var isPresented = false
    private(set) var undo: Undo?
    private var byUser: [String: [WatchlistPick]]
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "watchlist.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        byUser = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String: [WatchlistPick]].self, from: $0) } ?? [:]
    }

    static func user(_ auth: AuthStore?) -> String {
        if case .authenticated(let id)? = auth?.phase { return id.uuidString.lowercased() }
        return "guest"
    }

    func picks(for user: String) -> [WatchlistPick] { byUser[user] ?? [] }

    /// What the toolbar shows: saved picks that have not started.
    func upcomingCount(for user: String) -> Int {
        let now = Date(), today = HomeFeedFormat.dateKey(now)
        return picks(for: user).filter { !$0.hasStarted(now: now, today: today) }.count
    }

    func containsAll(_ ids: [String], for user: String) -> Bool {
        guard !ids.isEmpty, let saved = byUser[user], !saved.isEmpty else { return false }
        return ids.allSatisfy { id in saved.contains { $0.id == id } }
    }

    /// Saves every pick that is not saved yet, or removes them all when each one
    /// already is. Returns true when something is now saved.
    @discardableResult
    func toggle(_ picks: [WatchlistPick], for user: String, source: String = "feed") -> Bool {
        guard !picks.isEmpty else { return false }
        if containsAll(picks.map(\.id), for: user) {
            let ids = Set(picks.map(\.id))
            let removed = self.picks(for: user).filter { ids.contains($0.id) }
            write(self.picks(for: user).filter { !ids.contains($0.id) }, for: user)
            record("Watchlist Removed", removed, for: user, source: source)
            if self.picks(for: user).isEmpty { AnalyticsService.shared.track("Watchlist Emptied") }
            return false
        }
        var saved = self.picks(for: user)
        let initial = saved.count
        for pick in picks where !saved.contains(where: { $0.id == pick.id }) { saved.append(pick) }
        write(saved, for: user)
        record("Watchlist Added", Array(saved.dropFirst(initial)), for: user, source: source)
        return true
    }

    func remove(_ ids: Set<String>, for user: String) {
        let old = picks(for: user), kept = old.filter { !ids.contains($0.id) }
        guard kept.count < old.count else { return }
        write(kept, for: user)
        record("Watchlist Removed", old.filter { ids.contains($0.id) }, for: user)
        if kept.isEmpty { AnalyticsService.shared.track("Watchlist Emptied") }
        let count = old.count - kept.count
        undo = Undo(user: user, picks: old, message: count == 1 ? "Pick removed" : "\(count) picks removed")
    }

    func restore() {
        guard let last = undo else { return }
        write(last.picks, for: last.user)
        AnalyticsService.shared.track("Watchlist Removal Undone")
    }

    func dismissUndo(_ id: UUID) { if undo?.id == id { undo = nil } }

    func setCounted(_ pick: WatchlistPick, _ counted: Bool, for user: String) {
        guard pick.sameGameTicket == nil, pick.side != .undecided else { return }
        var saved = picks(for: user)
        WatchlistPick.select(pick, counted: counted, in: &saved)
        AnalyticsService.shared.track("Watchlist Selection Changed", properties: [
            "selection_id": AnalyticsService.selectionKey(pick.id), "included": counted,
        ])
        write(saved, for: user)
    }

    /// Brings prices and start times up to date from the loaded feed. Only the
    /// identical bet may update a price; a new line is a different bet.
    func sync(feed: HomeFeedStore, games: GamesStore, for user: String) {
        var saved = picks(for: user)
        guard !saved.isEmpty else { return }
        let now = Date(), today = HomeFeedFormat.dateKey(now)
        let keys = Set(saved.map(\.gameKey))
        let rows = (feed.picks + feed.visible + feed.otherProps).filter { keys.contains($0.gameKey) }
        let live = Dictionary(rows.map { (WatchlistPick.id($0), $0) }, uniquingKeysWith: { first, _ in first })
        let starts = Dictionary(rows.compactMap { row in row.startsAt.map { (row.gameKey, $0) } }, uniquingKeysWith: { first, _ in first })
        for index in saved.indices {
            if let start = starts[saved[index].gameKey] { saved[index].startsAt = start }
            guard saved[index].sameGameTicket == nil, !saved[index].hasStarted(now: now, today: today),
                  let row = live[saved[index].id],
                  let price = WatchlistPick.valid(row.price) else { continue }
            saved[index].price = price
            saved[index].priceAt = games.lastFetched[row.sport] ?? now
        }
        if saved != picks(for: user) { write(saved, for: user) }
    }

    private func record(_ name: String, _ changed: [WatchlistPick], for user: String, source: String = "watchlist") {
        for pick in changed {
            AnalyticsService.shared.track(name, properties: [
                "selection_id": AnalyticsService.selectionKey(pick.id), "market": pick.market.rawValue,
                "source": source, "sport": pick.sport, "list_size": picks(for: user).count,
            ])
        }
    }

    /// Any later change makes an older undo wrong, so writing always drops it.
    private func write(_ picks: [WatchlistPick], for user: String) {
        undo = nil
        byUser[user] = picks.isEmpty ? nil : picks
        if let data = try? JSONEncoder().encode(byUser) { defaults.set(data, forKey: Self.key) }
    }
}
