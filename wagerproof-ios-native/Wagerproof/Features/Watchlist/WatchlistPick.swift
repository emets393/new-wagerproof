import Foundation
#if canImport(WagerproofModels)
import WagerproofModels
#endif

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
    /// Set when the user chose this over another pick in this market.
    var chosenAt: Date?

    /// An SGP is a single saved item. Its leg prices are historical references,
    /// never a joint quote. Older saves decode with this field absent.
    var sameGameTicket: SameGameTicket?
    /// Period bets remain custom for identity and sportsbook filtering.
    var periodMarket: Market?

    var canCount: Bool { sameGameTicket == nil && price != nil && side != .undecided }

    func hasStarted(now: Date, today: String) -> Bool {
        if let startsAt { return startsAt <= now }
        // A future ticket without a verified time leaves the active list
        // on game day until the feed can verify a kickoff.
        return sameGameTicket == nil ? dateKey < today : dateKey <= today
    }

    /// A result (moneyline or spread), a total and each player/stat are
    /// independent selections. Alternate lines and opposing sides compete
    /// within that selection, even if the book moves both to the same line.
    struct SelectionGroup: Hashable {
        let game: String
        let period: String
        let market: String
    }

    var selectionGroup: SelectionGroup {
        if market == .prop {
            return SelectionGroup(game: gameKey, period: "full", market: "prop:" + (propKey?.lowercased() ?? id))
        }
        let text = title.lowercased()
        let half = text.range(of: #"\b(1h|h1|1st half|first half)\b"#, options: .regularExpression) != nil
        let firstFive = text.range(of: #"\b(f5|1st 5|first 5)\b"#, options: .regularExpression) != nil
        let period = half ? "half" : firstFive ? "five" : "full"
        let kind: String
        switch periodMarket ?? market {
        case .spread, .moneyline: kind = "result"
        case .total: kind = "total"
        default:
            // Legacy period picks predate periodMarket.
            kind = half || firstFive ? (side == .over || side == .under ? "total" : "result") : "custom"
        }
        return SelectionGroup(game: gameKey, period: period, market: kind)
    }

    /// Do not silently replace an unticked selection with an alternate.
    /// Preserve every unrelated market, including those on the same game.
    static func select(_ pick: Self, counted: Bool, in saved: inout [Self]) {
        let group = pick.selectionGroup
        for index in saved.indices where saved[index].gameKey == pick.gameKey &&
            saved[index].sameGameTicket == nil && saved[index].selectionGroup == group {
            if !counted {
                saved[index].isExcluded = true
                saved[index].chosenAt = nil
            } else if saved[index].id == pick.id {
                saved[index].isExcluded = false
                saved[index].chosenAt = Date()
            }
        }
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

    static func valid(_ price: Int?) -> Int? { price.flatMap { (100...1_000_000).contains($0.magnitude) ? $0 : nil } }
}

extension WatchlistPick {
    struct SameGameLeg: Codable, Equatable {
        let gameID: String
        let market: String
        let side: Side
        let title: String
        let odds: Int
        var line: Double?
        var playerID: String?

        fileprivate var key: String { market.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        fileprivate var player: String { playerID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "" }

        /// The identity includes the exact line, never the price or display
        /// wording. Length-prefixed fields let source IDs contain punctuation.
        fileprivate var identity: String {
            let number = line.map { $0 == 0 ? "0" : String($0) } ?? ""
            return [key, player, side.rawValue, number]
                .map { "\($0.utf8.count):\($0)" }.joined()
        }
    }

    struct SameGameTicket: Codable, Equatable {
        let legs: [SameGameLeg]
        let book: String?

        init?(gameID: String, legs: [SameGameLeg], book: String?) {
            func present(_ text: String) -> Bool {
                !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard present(gameID), (2...4).contains(legs.count) else { return nil }
            var teamSide: Side?
            var markets: Set<[String]> = []
            for leg in legs {
                guard leg.gameID == gameID, present(leg.title), present(leg.market),
                      WatchlistPick.valid(leg.odds) != nil, leg.line?.isFinite != false else { return nil }
                // Duplicate, opposite and alternate lines on the same market
                // for the same subject are all unsafe to treat as distinct legs.
                guard markets.insert([leg.key, leg.player]).inserted else { return nil }
                switch leg.key {
                case "moneyline", "f5_moneyline", "spread", "f5_spread":
                    guard leg.playerID == nil, leg.side == .away || leg.side == .home,
                          teamSide == nil || teamSide == leg.side,
                          leg.key.hasSuffix("moneyline") == (leg.line == nil) else { return nil }
                    teamSide = leg.side
                case "total", "f5_total":
                    guard leg.playerID == nil, leg.side == .over || leg.side == .under,
                          let line = leg.line, line > 0 else { return nil }
                default:
                    guard !leg.player.isEmpty, leg.side == .over || leg.side == .under,
                          leg.line != nil || leg.key == "player_anytime_td" else { return nil }
                }
            }
            self.legs = legs
            self.book = book.flatMap { present($0) ? $0 : nil }
        }

        func id(gameKey: String) -> String {
            gameKey + "|sgp|" + legs.map(\.identity).sorted().joined(separator: "|")
        }
    }
}

/// Selection is separate from pricing. The sportsbook must quote correlated legs.
struct WatchlistEstimate: Equatable {
    let selectableIDs: Set<String>
    let countedIDs: Set<String>
    let sameGame: Bool
    let decimal: Double?

    init(_ picks: [WatchlistPick], quotedIDs: Set<String> = []) {
        let selectable = picks.filter { $0.canCount || quotedIDs.contains($0.id) }
        selectableIDs = Set(selectable.map(\.id))
        let groups = Dictionary(grouping: selectable.filter { !$0.isExcluded }, by: \.selectionGroup)
        let counted = groups.values.compactMap(Self.winner)
        countedIDs = Set(counted.map(\.id))
        sameGame = Set(counted.map(\.gameKey)).count < counted.count
        let prices = counted.compactMap(\.price)
        decimal = !sameGame && prices.count == counted.count && !prices.isEmpty
            ? prices.reduce(1) { $0 * Self.decimal($1) } : nil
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
    var impliedChance: Double? { decimal.map { 1 / $0 } }
    /// What the bet would win on top of the wager, which is how a sportsbook
    /// words "to win". The wager itself comes back separately.
    func profit(wager: Int) -> Double? { decimal.map { Double(wager) * ($0 - 1) } }

    /// What the prices alone imply, with the sportsbook's margin still inside.
    /// Never rounds to a certain win or loss.
    var chanceText: String {
        guard let impliedChance else { return "—" }
        if impliedChance < 0.001 { return "under 0.1%" }
        if impliedChance > 0.99 { return "over 99%" }
        return impliedChance.formatted(.percent.precision(.fractionLength(impliedChance < 0.1 ? 1 : 0)))
    }

    /// Rounded only here. Capped because a very long list outgrows Int.
    var american: Int? {
        guard let decimal, decimal > 1 else { return nil }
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
                     price: (Int) -> String, lineChanges: [String: String] = [:],
                     priceSource: String = "saved prices", when: (WatchlistPick) -> String) -> String {
        func leg(_ pick: WatchlistPick, _ mark: String) -> String {
            let context = [pick.matchup, pick.sportLabel, when(pick)].filter { !$0.isEmpty }.joined(separator: " · ")
            if let ticket = pick.sameGameTicket {
                let lines = ticket.legs.map { "   • \($0.title) (\(price($0.odds)))" }.joined(separator: "\n")
                let source = ticket.book.map { " at \($0)" } ?? ""
                return "\(mark) \(pick.title)\n   \(context)\n\(lines)\n   Individual prices\(source). No combined quote."
            }
            let odds = pick.price.map { " (\(price($0)))" } ?? ""
            let change = lineChanges[pick.id].map { " → now \($0)" } ?? ""
            return "\(mark) \(pick.title)\(change)\(odds)" + (context.isEmpty ? "" : "\n   \(context)")
        }
        let counted = picks.filter { estimate.countedIDs.contains($0.id) }
        let others = picks.filter { !estimate.countedIDs.contains($0.id) }
        var parts = ["WagerProof Watchlist"]
        if !counted.isEmpty {
            parts.append(counted.enumerated().map { leg($1, "\($0 + 1).") }.joined(separator: "\n"))
            if let odds = estimate.american, let profit = estimate.profit(wager: wager) {
                parts.append("""
                \(counted.count == 1 ? "Odds" : "Combined odds"): \(price(odds)) (estimate)
                \(WatchlistWager.money(Double(wager))) to win \(WatchlistWager.money(profit))
                Implied chance: \(estimate.chanceText)
                """)
            } else {
                parts.append("Check the sportsbook for eligibility and combined odds.")
            }
        }
        if !others.isEmpty {
            let heading = counted.isEmpty ? "Saved picks" : estimate.decimal == nil ? "Also saved" : "Also saved, not in these odds"
            parts.append("\(heading):\n" + others.map { leg($0, "•") }.joined(separator: "\n"))
        }
        if estimate.decimal != nil || counted.isEmpty {
            parts.append(counted.isEmpty ? "Check current prices at your sportsbook."
                : "Worked out from \(priceSource). Not a sportsbook quote or a prediction. Check current prices at your sportsbook.")
        }
        return parts.joined(separator: "\n\n")
    }
}

extension WatchlistPick {
    enum Outcome: String {
        case won = "Won", lost = "Lost", push = "Push", void = "Void"
        case pending = "Pending", ungraded = "Ungraded"

        fileprivate static func compare(_ margin: Double) -> Self {
            margin > 0 ? .won : margin < 0 ? .lost : .push
        }
    }

    var needsPlayerStats: Bool {
        market == .prop || sameGameTicket?.legs.contains { $0.playerID != nil } == true
    }

    func outcome(_ final: WatchlistFinal?) -> Outcome {
        guard let final else { return .pending }
        func team(_ market: Market, _ side: Side, _ line: Double?, partial: Bool = false) -> Outcome {
            guard let home = partial ? final.partialHome : final.home,
                  let away = partial ? final.partialAway : final.away else { return .ungraded }
            switch market {
            case .spread, .moneyline:
                guard side == .home || side == .away, let offset = market == .moneyline ? 0 : line else { return .ungraded }
                return .compare(Double(side == .home ? home - away : away - home) + offset)
            case .total:
                guard let line, side == .over || side == .under else { return .ungraded }
                return .compare((Double(home + away) - line) * (side == .over ? 1 : -1))
            default: return .ungraded
            }
        }

        func prop(_ market: String, _ side: Side, _ line: Double?, matches: (WatchlistFinal.Stat) -> Bool) -> Outcome {
            let rows = final.stats.filter { $0.market == market && matches($0) }
            guard let row = rows.first, side == .over || side == .under,
                  rows.allSatisfy({ $0.playerID == row.playerID && $0.value == row.value && $0.voided == row.voided })
            else { return .ungraded }
            if row.voided { return .void }
            guard let actual = row.value, let target = market == "player_anytime_td" ? 0.5 : line else { return .ungraded }
            return .compare((actual - target) * (side == .over ? 1 : -1))
        }

        if let ticket = sameGameTicket {
            let legs = ticket.legs.map { leg -> Outcome in
                if let player = leg.playerID {
                    return prop(leg.market, leg.side, leg.line) { $0.playerID == player }
                }
                let f5 = leg.market.hasPrefix("f5_")
                guard let market = Market(rawValue: f5 ? String(leg.market.dropFirst(3)) : leg.market) else { return .ungraded }
                return team(market, leg.side, leg.line, partial: f5)
            }
            if legs.contains(.lost) { return .lost }
            if legs.contains(.ungraded) { return .ungraded }
            if legs.contains(.won) { return .won }
            return legs.contains(.push) ? .push : .void
        }
        if market == .prop {
            guard let parts = propKey?.split(separator: "|", maxSplits: 1), parts.count == 2 else { return .ungraded }
            return prop(String(parts[1]), side, line) {
                $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                    .trimmingCharacters(in: .whitespacesAndNewlines) == parts[0]
            }
        }
        if market == .custom {
            if let periodMarket { return team(periodMarket, side, line, partial: true) }
            // Prior matchup saves retain their exact qualifier and line. Agent free text
            // has no structured line, so never guess its market from the title.
            guard let line else { return .ungraded }
            if title.hasPrefix(sport == "mlb" ? "1st 5 " : "1st Half ") {
                return team(side == .over || side == .under ? .total : .spread, side, line, partial: true)
            }
            if side == .over || side == .under, let away, let home, away.abbr != home.abbr {
                let score: Int
                if title.hasPrefix("\(home.abbr) total ") { score = final.home }
                else if title.hasPrefix("\(away.abbr) total ") { score = final.away }
                else { return .ungraded }
                return .compare((Double(score) - line) * (side == .over ? 1 : -1))
            }
        }
        return team(market, side, line)
    }
}
