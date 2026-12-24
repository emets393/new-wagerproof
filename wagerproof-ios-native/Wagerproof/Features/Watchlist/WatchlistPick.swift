import Foundation

/// One saved bet. It stores everything its row needs, so the Watchlist still
/// reads correctly offline or after the pick has left the feed.
struct WatchlistPick: Codable, Identifiable, Equatable {
    /// `custom` keeps an agent's own words when the bet has no comparable market
    /// or side, such as first-half lines and team totals.
    enum Market: String, Codable { case spread, moneyline, total, prop, custom }
    enum Side: String, Codable { case away, home, over, under, undecided }

    struct Team: Codable, Equatable {
        let name: String
        let abbr: String
        var logoURL: String?
    }

    /// The bet itself (game, market, side and line), never who made it. The same
    /// bet from the feed and from an agent's ticket must share one id.
    let id: String
    let sport: String
    let sportLabel: String
    let gameKey: String
    let market: Market
    let side: Side
    let line: Double?
    /// Player and prop market, so two lines on one prop can be compared.
    let propKey: String?
    let title: String
    let matchup: String
    let away: Team?
    let home: Team?
    var price: Int?
    let savedPrice: Int?
    var priceAt: Date?
    var startsAt: Date?
    /// `yyyy-MM-dd` in Eastern Time. Used when the start time is unknown.
    let dateKey: String
    let savedAt: Date
    /// The user unticked it. It stays saved.
    var isExcluded = false
    /// Set when the user chose this over another pick from the same game.
    var chosenAt: Date?

    /// A posted prop with no side has nothing to win, so it has no odds to add.
    var canCount: Bool { price != nil && side != .undecided }

    func hasStarted(now: Date, today: String) -> Bool {
        if let startsAt { return startsAt <= now }
        return dateKey < today
    }

    /// True when this bet winning means `other` has also won: Chiefs ML covers
    /// Chiefs +3, and Over 48.5 covers Over 46.5.
    func covers(_ other: WatchlistPick) -> Bool {
        guard gameKey == other.gameKey, side == other.side else { return false }
        func isMargin(_ pick: WatchlistPick) -> Bool { pick.market == .spread || pick.market == .moneyline }
        if isMargin(self), isMargin(other) {
            // A moneyline is a spread of zero.
            let mine = market == .moneyline ? 0 : line, theirs = other.market == .moneyline ? 0 : other.line
            guard let mine, let theirs else { return false }
            return mine < theirs
        }
        guard market == other.market, market == .total || market == .prop, propKey == other.propKey,
              let line, let otherLine = other.line else { return false }
        return side == .over ? line > otherLine : side == .under && line < otherLine
    }

    /// American odds. Anything between −100 and +100 is not a price.
    static func price(_ raw: String?) -> Int? {
        guard let text = raw?.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "+", with: "")
            .trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        if text == "even" || text == "ev" { return 100 }
        return valid(Int(text))
    }

    static func valid(_ price: Int?) -> Int? { price.flatMap { abs($0) >= 100 && abs($0) <= 1_000_000 ? $0 : nil } }
}

/// The combined estimate. Multiplying prices is only fair for separate games,
/// so without a sportsbook's joint quote one pick per game counts.
struct WatchlistEstimate: Equatable {
    let countedIDs: Set<String>
    let decimal: Double

    init(_ picks: [WatchlistPick]) {
        let games = Dictionary(grouping: picks.filter { $0.canCount && !$0.isExcluded }, by: \.gameKey)
        let counted = games.values.compactMap(Self.winner)
        countedIDs = Set(counted.map(\.id))
        decimal = counted.reduce(1) { $0 * Self.decimal($1.price ?? 100) }
    }

    /// The user's own choice wins. Otherwise the pick saved first counts, unless
    /// a harder pick covers it.
    private static func winner(_ picks: [WatchlistPick]) -> WatchlistPick? {
        if let chosen = picks.filter({ $0.chosenAt != nil }).max(by: { $0.chosenAt! < $1.chosenAt! }) { return chosen }
        let ordered = picks.sorted { $0.savedAt == $1.savedAt ? $0.id < $1.id : $0.savedAt < $1.savedAt }
        guard var best = ordered.first else { return nil }
        for pick in ordered.dropFirst() where pick.covers(best) { best = pick }
        return best
    }

    static func decimal(_ american: Int) -> Double {
        american > 0 ? 1 + Double(american) / 100 : 1 + 100 / Double(-american)
    }

    var count: Int { countedIDs.count }
    var impliedChance: Double { 1 / decimal }
    /// What the bet would win on top of the wager, which is how a sportsbook
    /// words "to win". The wager itself comes back separately.
    func profit(wager: Int) -> Double { Double(wager) * (decimal - 1) }

    /// What the prices alone imply, with the sportsbook's margin still inside.
    /// Never rounds to a certain win or loss.
    var chanceText: String {
        if impliedChance < 0.001 { return "under 0.1%" }
        if impliedChance > 0.99 { return "over 99%" }
        return impliedChance.formatted(.percent.precision(.fractionLength(impliedChance < 0.1 ? 1 : 0)))
    }

    /// Rounded only here. Capped because a very long list outgrows Int.
    var american: Int? {
        guard count > 0, decimal > 1 else { return nil }
        let value = decimal >= 2 ? (decimal - 1) * 100 : -100 / (decimal - 1)
        return Int(min(max(value.rounded(), -1_000_000_000), 1_000_000_000))
    }
}

/// The amounts the wager slider stops at. Steps widen as they grow, so small
/// wagers stay easy to hit and $1,000 is still one drag away.
enum WatchlistWager {
    static let stops = [1, 2, 5, 10, 15, 20, 25, 30, 40, 50, 75, 100, 150, 200, 250, 300, 400, 500, 750, 1_000]

    /// Any number becomes a valid position, including one the slider reports
    /// mid-drag and a stored amount that is no longer a stop.
    static func amount(at position: Double) -> Int {
        guard position.isFinite else { return stops[0] }
        return stops[Int(min(max(position.rounded(), 0), Double(stops.count - 1)))]
    }
    static func position(of amount: Int) -> Int {
        stops.indices.min { abs(stops[$0] - amount) < abs(stops[$1] - amount) } ?? 0
    }

    /// Cents matter on small wins and only add noise from $1,000 up.
    static func money(_ value: Double) -> String {
        let isWhole = value == value.rounded() || value >= 1_000
        return value.formatted(.currency(code: "USD").precision(.fractionLength(isWhole ? 0 : 2)))
    }
}

/// The text a user shares or copies. It holds the bets and the estimate only:
/// no account, agent, saved time or anything else about who saved them.
enum WatchlistShare {
    /// `when` must always name the day, because the text is read later.
    static func text(_ picks: [WatchlistPick], estimate: WatchlistEstimate, wager: Int,
                     price: (Int) -> String, when: (WatchlistPick) -> String) -> String {
        func leg(_ pick: WatchlistPick, _ mark: String) -> String {
            let odds = pick.price.map { " (\(price($0)))" } ?? ""
            let context = [pick.matchup, pick.sportLabel, when(pick)].filter { !$0.isEmpty }.joined(separator: " · ")
            return "\(mark) \(pick.title)\(odds)" + (context.isEmpty ? "" : "\n   \(context)")
        }
        let counted = picks.filter { estimate.countedIDs.contains($0.id) }
        let others = picks.filter { !estimate.countedIDs.contains($0.id) }
        var parts = ["WagerProof Watchlist"]
        if !counted.isEmpty {
            parts.append(counted.enumerated().map { leg($1, "\($0 + 1).") }.joined(separator: "\n"))
            if let odds = estimate.american {
                parts.append("""
                \(counted.count == 1 ? "Odds" : "Combined odds"): \(price(odds)) (estimate)
                \(WatchlistWager.money(Double(wager))) to win \(WatchlistWager.money(estimate.profit(wager: wager)))
                Implied chance: \(estimate.chanceText)
                """)
            }
        }
        if !others.isEmpty {
            let heading = counted.isEmpty ? "Saved picks" : "Also saved, not in these odds"
            parts.append("\(heading):\n" + others.map { leg($0, "•") }.joined(separator: "\n"))
        }
        parts.append(counted.isEmpty ? "Check current prices at your sportsbook."
            : "Worked out from saved prices. Not a sportsbook quote or a prediction. Check current prices at your sportsbook.")
        return parts.joined(separator: "\n\n")
    }
}
