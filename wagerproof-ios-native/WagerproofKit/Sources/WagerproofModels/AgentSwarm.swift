import Foundation

// Agent Swarm is WagerProof's own scheduled research: the model and signal
// boards published for each sport. It never reads other users' agents, the
// leaderboard or pick consensus.

/// One row from any research board. `AgentSwarmService` aliases each table's
/// columns to these names, so one lenient decoder covers every sport.
public struct AgentSwarmRow: Decodable, Sendable {
    public var game: String?
    public var start: String?
    public var season: Int?
    public var week: Int?
    /// Bet type for game boards, stat for prop boards.
    public var market: String?
    public var marketLabel: String?
    public var player: String?
    public var side: String?
    public var tier: String?
    public var rank: Int?
    public var recommendation: String?
    public var hasPlay: Bool?
    public var displayOnly: Bool?
    public var flags: [String]?
    public var status: String?
    /// The game is final or postponed.
    public var completed: Bool?
    public var postponed: Bool?
    public var updated: String?

    enum CodingKeys: String, CodingKey {
        case game, start, season, week, market, player, side, tier, rank, recommendation, flags, status, completed, postponed, updated
        case marketLabel = "market_label"
        case hasPlay = "has_play"
        case displayOnly = "display_only"
    }

    public init(game: String, market: String?, tier: String?, updated: String?) {
        self.game = game
        self.market = market
        self.tier = tier
        self.updated = updated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Ids are integers in some leagues and text in others.
        func id(_ key: CodingKeys) -> String? {
            if let text = try? c.decode(String.self, forKey: key) { return text }
            return (try? c.decode(Int.self, forKey: key)).map(String.init)
        }
        game = id(.game)
        player = id(.player)
        start = try c.decodeIfPresent(String.self, forKey: .start)
        season = try c.decodeIfPresent(Int.self, forKey: .season)
        week = try c.decodeIfPresent(Int.self, forKey: .week)
        market = try c.decodeIfPresent(String.self, forKey: .market)
        marketLabel = try c.decodeIfPresent(String.self, forKey: .marketLabel)
        side = try c.decodeIfPresent(String.self, forKey: .side)
        tier = try c.decodeIfPresent(String.self, forKey: .tier)
        rank = try c.decodeIfPresent(Int.self, forKey: .rank)
        recommendation = try c.decodeIfPresent(String.self, forKey: .recommendation)
        hasPlay = try c.decodeIfPresent(Bool.self, forKey: .hasPlay)
        displayOnly = try c.decodeIfPresent(Bool.self, forKey: .displayOnly)
        flags = try c.decodeIfPresent([String].self, forKey: .flags)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed)
        postponed = try c.decodeIfPresent(Bool.self, forKey: .postponed)
        updated = try c.decodeIfPresent(String.self, forKey: .updated)
    }
}

/// What came back for one board.
public enum AgentSwarmSource: Sendable {
    case rows([AgentSwarmRow])
    /// The request failed. Never shown as zero.
    case failed
    /// WagerProof publishes no such board for this sport.
    case notCovered

    var rows: [AgentSwarmRow] {
        if case .rows(let rows) = self { return rows }
        return []
    }
}

/// A named share of a total, such as "Rushing yards, 6".
public struct AgentSwarmLine: Identifiable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let count: Int
    /// "6 rushing yards", for one-line details.
    public let phrase: String
}

public struct AgentSwarmBoard: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        case ready
        /// Loaded, but nothing is published for these games yet.
        case notPosted
        case unavailable
        case notCovered
    }

    public let status: Status
    /// Distinct entries on the board for upcoming games.
    public let screened: [AgentSwarmLine]
    public let shortlisted: [AgentSwarmLine]
    /// When the backend last wrote this board.
    public let updatedAt: Date?

    public var screenedCount: Int? { status == .ready ? screened.reduce(0) { $0 + $1.count } : nil }
    public var shortlistedCount: Int? { status == .ready ? shortlisted.reduce(0) { $0 + $1.count } : nil }

    static let unavailable = AgentSwarmBoard(status: .unavailable, screened: [], shortlisted: [], updatedAt: nil)
}

/// One sport's research for the games an agent can still bet.
public struct AgentSwarmSportReport: Identifiable, Sendable, Equatable {
    public var id: AgentSport { sport }
    public let sport: AgentSport
    /// "Week 16", or a date when the league is not organized by week.
    public let period: String
    /// Upcoming games by Eastern day. Nil when the schedule did not load.
    public let games: [AgentSwarmLine]?
    public let gameBoard: AgentSwarmBoard
    public let propBoard: AgentSwarmBoard

    public var scope: String { period.isEmpty ? sport.label : "\(sport.label) · \(period)" }
    public var gameCount: Int? { games.map { $0.reduce(0) { $0 + $1.count } } }
    public var isUnavailable: Bool { games == nil }

    public static func unavailable(_ sport: AgentSport) -> Self {
        .init(sport: sport, period: "", games: nil, gameBoard: .unavailable, propBoard: .unavailable)
    }

    /// Counts what is still bettable. A started, final or postponed game takes
    /// its picks and props with it, and repeated rows count once.
    public static func build(
        sport: AgentSport, slate: AgentSwarmSlate, picks: AgentSwarmSource, props: AgentSwarmSource,
        flagSides: [String: String] = [:], now: Date
    ) -> Self {
        let open = slate.openGames(now: now)
        let ids = Set(open.map(\.id))
        return Self(
            sport: sport,
            period: slate.period,
            games: lines(open.map { game in
                let day = game.start.map(AgentSwarmFormat.day) ?? slate.period
                let key = game.start.map(AgentSwarmFormat.dayKey) ?? "~"
                return (key: key, label: day, phrase: { "\($0) on \(day)" })
            }, sortedByKey: true),
            gameBoard: board(picks, games: ids, now: now) { row in
                guard let market = row.market, !market.isEmpty else { return nil }
                // A game can carry a team total for each side.
                let key = market == "team_total" ? "\(market)|\(row.side ?? "")" : market
                return Entry(key: key, market: AgentSwarmMarket.game(market),
                             shortlisted: AgentSwarmRules.isGamePick(row, sport: sport))
            },
            propBoard: board(props, games: ids, now: now) { row in
                guard let player = row.player, let market = row.market, !market.isEmpty else { return nil }
                return Entry(key: "\(player)|\(market)", market: AgentSwarmMarket.prop(market, label: row.marketLabel),
                             shortlisted: AgentSwarmRules.isPropPick(row, sport: sport, flagSides: flagSides))
            }
        )
    }

    private struct Entry {
        let key: String
        let market: AgentSwarmMarket
        let shortlisted: Bool
    }

    private static func board(_ source: AgentSwarmSource, games: Set<String>, now: Date,
                              entry: (AgentSwarmRow) -> Entry?) -> AgentSwarmBoard {
        switch source {
        case .failed: return .unavailable
        case .notCovered: return AgentSwarmBoard(status: .notCovered, screened: [], shortlisted: [], updatedAt: nil)
        case .rows: break
        }
        var markets: [String: AgentSwarmMarket] = [:]
        var picked = Set<String>()
        var updated: String?
        for row in source.rows {
            guard let game = row.game, games.contains(game), let item = entry(row) else { continue }
            if let start = AgentSwarmFormat.instant(row.start), start <= now { continue }
            let key = "\(game)|\(item.key)"
            markets[key] = item.market
            // Several signals can back the same bet.
            if item.shortlisted { picked.insert(key) }
            // PostgREST writes every timestamp in UTC, so text order is time order
            // and only the newest one needs parsing.
            if let stamp = row.updated, stamp > (updated ?? "") { updated = stamp }
        }
        func count(_ keys: some Sequence<String>) -> [AgentSwarmLine] {
            lines(keys.compactMap { markets[$0] }.map { market in
                (key: market.label, label: market.label, phrase: market.phrase)
            }, sortedByKey: false)
        }
        return AgentSwarmBoard(status: markets.isEmpty ? .notPosted : .ready, screened: count(markets.keys),
                               shortlisted: count(picked), updatedAt: AgentSwarmFormat.instant(updated))
    }

    private static func lines(_ items: [(key: String, label: String, phrase: (Int) -> String)],
                              sortedByKey: Bool) -> [AgentSwarmLine] {
        Dictionary(grouping: items, by: \.key).map { key, group in
            AgentSwarmLine(id: key, label: group[0].label, count: group.count, phrase: group[0].phrase(group.count))
        }
        .sorted { sortedByKey || $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
    }
}

/// The games one review can cover, on the same dates the agent engine uses:
/// football takes the earliest Tuesday-to-Monday Eastern week with games left,
/// every other sport takes today in Eastern time.
public struct AgentSwarmSlate: Sendable {
    public struct Game: Sendable, Equatable {
        public let id: String
        public let start: Date?
        let closed: Bool
    }

    public struct Week: Hashable, Sendable {
        public let season: Int
        public let week: Int
    }

    public let period: String
    public let games: [Game]
    /// The season weeks the games belong to, for reading week-keyed boards.
    public let weeks: [Week]

    public static func football(_ rows: [AgentSwarmRow], now: Date) -> Self {
        let upcoming = rows.compactMap { row -> (row: AgentSwarmRow, start: Date)? in
            guard let start = AgentSwarmFormat.instant(row.start), start > now else { return nil }
            return (row, start)
        }.sorted { $0.start < $1.start }
        guard let first = upcoming.first else { return Self(period: "", games: [], weeks: []) }
        let calendar = AgentSwarmFormat.eastern
        let day = calendar.startOfDay(for: first.start)
        // Weekday 3 is Tuesday.
        let sinceTuesday = (calendar.component(.weekday, from: day) + 4) % 7
        let opens = calendar.date(byAdding: .day, value: -sinceTuesday, to: day) ?? day
        let closes = calendar.date(byAdding: .day, value: 7, to: opens) ?? day
        let inWeek = upcoming.filter { $0.start < closes }
        let weeks = Set(inWeek.compactMap { item -> Week? in
            guard let season = item.row.season, let week = item.row.week else { return nil }
            return Week(season: season, week: week)
        }).sorted { ($0.season, $0.week) < ($1.season, $1.week) }
        // Bowl season files several calendar weeks under one week number. The
        // number would then promise games this review cannot reach.
        let spillsOver = upcoming.contains { item in
            item.start >= closes && weeks.contains { $0.season == item.row.season && $0.week == item.row.week }
        }
        let period: String
        if weeks.count == 1, let week = weeks.first, !spillsOver {
            period = "Week \(week.week)"
        } else {
            period = AgentSwarmFormat.range(inWeek.first?.start, inWeek.last?.start)
        }
        return Self(period: period, games: unique(inWeek.map(\.row)), weeks: weeks)
    }

    public static func today(_ rows: [AgentSwarmRow], now: Date) -> Self {
        Self(period: AgentSwarmFormat.range(now, now), games: unique(rows), weeks: [])
    }

    func openGames(now: Date) -> [Game] {
        games.filter { !$0.closed && ($0.start.map { $0 > now } ?? true) }
    }

    private static func unique(_ rows: [AgentSwarmRow]) -> [Game] {
        var seen = Set<String>()
        return rows.compactMap { row in
            guard let id = row.game, seen.insert(id).inserted else { return nil }
            return Game(id: id, start: AgentSwarmFormat.instant(row.start),
                        closed: row.completed == true || row.postponed == true)
        }
    }
}

/// Which published rows are actual plays. These mirror what each board calls a
/// pick; everything else is a lean, a display row or a signal being tracked.
enum AgentSwarmRules {
    static func isGamePick(_ row: AgentSwarmRow, sport: AgentSport) -> Bool {
        switch sport {
        case .nfl, .cfb:
            return row.hasPlay == true && row.displayOnly == false
                && row.recommendation?.trimmingCharacters(in: .whitespaces).lowercased() != "no bet"
        case .nba, .ncaab:
            return row.tier == "active"
        case .mlb:
            // The daily report also lists "watch" games it does not suggest.
            return row.tier != "watch"
        }
    }

    static func isPropPick(_ row: AgentSwarmRow, sport: AgentSport, flagSides: [String: String]) -> Bool {
        switch sport {
        case .nfl:
            return row.tier == "A-validated" && row.rank != nil
        case .nba:
            let status = row.status?.trimmingCharacters(in: .whitespaces).lowercased()
            guard status != "out", status != "doubtful" else { return false }
            // Signals that disagree on the side are not a play.
            return Set((row.flags ?? []).compactMap { side($0, flagSides) }).count == 1
        case .mlb:
            return ["elite", "strong", "lean"].contains(row.tier)
        case .cfb, .ncaab:
            return false
        }
    }

    private static func side(_ flag: String, _ sides: [String: String]) -> String? {
        switch sides[flag]?.lowercased() {
        case "over", "o": return "over"
        case "under", "u": return "under"
        default: break
        }
        if flag.hasSuffix("_over") { return "over" }
        return flag.hasSuffix("_under") ? "under" : nil
    }
}

/// Reader-facing market names.
struct AgentSwarmMarket {
    let label: String
    let phrase: (Int) -> String

    private init(_ one: String, _ many: String) {
        label = many.prefix(1).uppercased() + many.dropFirst()
        phrase = { "\($0) \($0 == 1 ? one : many)" }
    }

    static func game(_ key: String) -> Self {
        switch key {
        case "spread": return .init("spread", "spreads")
        case "total", "full_ou": return .init("total", "totals")
        case "moneyline", "full_ml": return .init("moneyline", "moneylines")
        case "team_total", "team_total_home", "team_total_away": return .init("team total", "team totals")
        case "h1_spread": return .init("first-half spread", "first-half spreads")
        case "h1_total": return .init("first-half total", "first-half totals")
        case "h1_ml": return .init("first-half moneyline", "first-half moneylines")
        case "f5_ml": return .init("first-five moneyline", "first-five moneylines")
        case "f5_ou": return .init("first-five total", "first-five totals")
        default:
            let name = key.replacingOccurrences(of: "_", with: " ")
            return .init(name, name)
        }
    }

    static func prop(_ key: String, label: String?) -> Self {
        switch key {
        case "player_anytime_td": return .init("anytime touchdown", "anytime touchdowns")
        case "player_receptions": return .init("reception total", "receptions")
        case "player_reception_yds": return .init("receiving yards", "receiving yards")
        case "player_rush_yds": return .init("rushing yards", "rushing yards")
        case "player_rush_attempts": return .init("rushing attempts", "rushing attempts")
        case "player_pass_yds": return .init("passing yards", "passing yards")
        case "player_pass_tds": return .init("passing touchdown", "passing touchdowns")
        case "player_pass_completions": return .init("pass completions", "pass completions")
        case "player_pass_attempts": return .init("pass attempts", "pass attempts")
        default:
            let name = label ?? key.replacingOccurrences(of: "player_", with: "").replacingOccurrences(of: "_", with: " ")
            return .init(name, name)
        }
    }
}

/// Everything the swarm card shows, across the agent's sports.
public struct AgentSwarmReport: Sendable, Equatable {
    public let sports: [AgentSwarmSportReport]

    public init(sports: [AgentSwarmSportReport]) { self.sports = sports }

    /// Nil means no source answered, which is different from zero.
    public var gamesCovered: Int? { Self.sum(sports.map(\.gameCount)) }
    public var propsScreened: Int? { Self.sum(sports.map(\.propBoard.screenedCount)) }
    public var gamePicks: Int? { Self.sum(sports.map(\.gameBoard.shortlistedCount)) }
    public var propPicks: Int? { Self.sum(sports.map(\.propBoard.shortlistedCount)) }
    /// Qualifying game picks plus qualifying props.
    public var shortlisted: Int? { Self.sum([gamePicks, propPicks]) }

    /// Nothing loaded for any sport.
    public var isUnavailable: Bool { sports.allSatisfy(\.isUnavailable) }
    /// At least one source failed, so the counts leave something out.
    public var isPartial: Bool {
        sports.contains { $0.isUnavailable || $0.gameBoard.status == .unavailable || $0.propBoard.status == .unavailable }
    }

    /// The oldest of the boards behind these counts. A newer board must not
    /// make an older one look fresh.
    public var asOf: Date? {
        sports.flatMap { [$0.gameBoard, $0.propBoard] }.filter { $0.status == .ready }.compactMap(\.updatedAt).min()
    }

    /// "NFL · Week 16" when the agent follows one league with games.
    public var scope: String? {
        guard sports.count == 1, let only = sports.first, (only.gameCount ?? 0) > 0 else { return nil }
        return only.scope
    }

    public var headline: String {
        if isUnavailable { return "Agent Swarm research is unavailable" }
        guard let count = shortlisted else {
            return gamesCovered == 0 ? "No upcoming games to research" : "Agent Swarm research isn’t posted yet"
        }
        return count == 0 ? "Agent Swarm has nothing shortlisted" : "Agent Swarm shortlisted \(Self.plural(count, "pick"))"
    }

    public func summary(agentName: String) -> String {
        if isUnavailable { return "\(agentName) can still check today’s games and prices." }
        guard let count = shortlisted else {
            return gamesCovered == 0
                ? "There are no upcoming games in \(agentName)’s sports right now."
                : "\(agentName) can still check the games and prices that are available."
        }
        if count == 0 { return "WagerProof’s models flagged no plays on the remaining games. \(agentName) can still look for one." }
        let parts = [gamePicks.flatMap { $0 > 0 ? Self.plural($0, "game pick") : nil },
                     propPicks.flatMap { $0 > 0 ? Self.plural($0, "player prop") : nil }].compactMap { $0 }
        return "WagerProof’s models flagged \(parts.joined(separator: " and ")) for \(agentName) to review."
    }

    /// "28 matchups · 996 player props · Dec 23, 4:12 PM CT". A part that did not
    /// load is left out rather than shown as zero. Nil when no part is known.
    public func coverage(timeZone: TimeZone = .current, locale: Locale = .current) -> String? {
        let parts = [gamesCovered.map { $0 == 0 ? "No upcoming matchups" : "\($0.formatted(.number.locale(locale))) matchup\($0 == 1 ? "" : "s")" },
                     propsScreened.map { "\($0.formatted(.number.locale(locale))) player prop\($0 == 1 ? "" : "s")" },
                     asOf.map { AgentSwarmFormat.stamp($0, timeZone: timeZone, locale: locale) }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func plural(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }

    private static func sum(_ values: [Int?]) -> Int? {
        let known = values.compactMap { $0 }
        return known.isEmpty ? nil : known.reduce(0, +)
    }
}

public enum AgentSwarmFormat {
    /// Slates, weeks and game days follow Eastern time everywhere in the product.
    public static let eastern: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        return calendar
    }()

    /// Reads a backend timestamp. The fraction has a variable number of digits,
    /// so it is dropped first.
    public static func instant(_ text: String?) -> Date? {
        guard let text else { return nil }
        let whole = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return try? Date(whole, strategy: .iso8601)
    }

    /// "Dec 23, 4:12 PM CT" in the viewer's time zone.
    public static func stamp(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        // Joined here because the system puts "at" between a date and a time.
        return ["MMMd", "jmmv"].map { template in
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date)
        }.joined(separator: ", ")
    }

    static func dayKey(_ date: Date) -> String { easternFormatter("yyyy-MM-dd").string(from: date) }
    static func day(_ date: Date) -> String { easternFormatter("EEE, MMM d").string(from: date) }

    public static func today(_ now: Date) -> String { dayKey(now) }

    static func range(_ first: Date?, _ last: Date?) -> String {
        guard let first, let last else { return "" }
        let start = easternFormatter("MMM d").string(from: first)
        guard dayKey(first) != dayKey(last) else { return start }
        let sameMonth = eastern.component(.month, from: first) == eastern.component(.month, from: last)
        return "\(start)–\(easternFormatter(sameMonth ? "d" : "MMM d").string(from: last))"
    }

    private static func easternFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = eastern.timeZone
        formatter.dateFormat = format
        return formatter
    }
}
