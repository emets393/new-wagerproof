import Foundation
import WagerproofModels

/// One row in the Home feed. Every field comes from a loaded slate or from one
/// of the signed-in user's own agent picks. A missing number stays nil and the
/// row simply shows less; nothing here is ever filled with a placeholder.
public struct HomePick: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case game, prop }

    public enum Market: String, CaseIterable, Sendable {
        case spread, moneyline, total, prop
    }

    public enum Side: String, Sendable {
        case away, home, over, under
        /// A posted prop whose record leans neither way. It is there to browse,
        /// so the row names the line and claims no side.
        case undecided
    }

    public struct Team: Equatable, Sendable {
        public let name: String
        public let abbr: String
        public let logoURL: String?

        public init(name: String, abbr: String, logoURL: String? = nil) {
            self.name = name
            self.abbr = abbr
            self.logoURL = logoURL
        }
    }

    /// A short fact shown under the title: `highlight` is the green figure and
    /// `detail` is what it is measured against.
    public struct Reason: Equatable, Sendable {
        public let highlight: String
        public let detail: String

        public init(_ highlight: String, _ detail: String) {
            self.highlight = highlight
            self.detail = detail
        }

        public var spoken: String { "\(highlight), \(detail)" }
    }

    /// One of the user's own agents that made exactly this pick.
    public struct AgentRef: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let color: String
        public let spriteIndex: Int?
        public internal(set) var confidence: Int?
        public internal(set) var rationale: String?
        public internal(set) var insights: [AgentInsight] = []
        public internal(set) var factors: [String] = []
        public internal(set) var explanation = ""
        public internal(set) var streak = 0
        public internal(set) var opponents: [Peer] = []

        public init(id: String, name: String, color: String, spriteIndex: Int?) {
            self.id = id
            self.name = name
            self.color = color
            self.spriteIndex = spriteIndex
        }
    }

    public struct Peer: Hashable, Sendable {
        public let id: String
        public let name: String
        public let color: String
        public let spriteIndex: Int?

        init(_ agent: AgentRef) {
            id = agent.id
            name = agent.name
            color = agent.color
            spriteIndex = agent.spriteIndex
        }
    }

    public enum TalkingPoint: Hashable, Sendable {
        case peer(Peer, opposed: Bool)
        case streak(Int)
        case insight(AgentInsight)
    }

    /// Allocate once per lineup, independently of the order in which views load.
    /// Prefer using the social slot for an agent without much evidence.
    public var talkingPoints: [String: TalkingPoint] {
        var result: [String: TalkingPoint] = [:]
        let seed = id.hashValue.magnitude
        let candidates = agents.filter { !$0.opponents.isEmpty || agents.count > 1 }
        // Save unique facts for the agent who can tell them. A peer mention
        // should never displace the only report of e.g. a ticket/money split.
        let eligible = candidates.filter { $0.streak < 3 }
        let counts = agents.flatMap { Set($0.insights.map(\.topic)) }.reduce(into: [String: Int]()) {
            $0[$1, default: 0] += 1
        }
        let spare = eligible.filter { agent in
            agent.insights.allSatisfy { counts[$0.topic, default: 0] > 1 }
        }
        let fewest = spare.map(\.insights.count).min()
        let pool = agents.count == 1 ? eligible : spare.filter { $0.insights.count == fewest }
        if !pool.isEmpty, agents.count > 1 || seed % 3 == 0 {
            let speaker = pool[Int(seed % UInt(pool.count))]
            let opposed = !speaker.opponents.isEmpty
            let peers = opposed ? speaker.opponents : agents.filter { $0.id != speaker.id }.map(Peer.init)
            if !peers.isEmpty {
                result[speaker.id] = .peer(peers[Int(seed % UInt(peers.count))], opposed: opposed)
            }
        }
        var used = Set<String>()
        var mentionedStreak = false
        for agent in agents where result[agent.id] == nil {
            let options = agents.count > 1 ? agent.insights.sorted {
                counts[$0.topic, default: 0] < counts[$1.topic, default: 0]
            } : agent.insights
            if let angle = AgentInsight.choose(from: options, sharing: agents.count > 1, used: &used) {
                result[agent.id] = .insight(angle)
            } else if agent.streak >= 3 && !mentionedStreak {
                result[agent.id] = .streak(agent.streak)
                mentionedStreak = true
            }
        }
        return result
    }

    public struct Prop: Equatable, Sendable {
        public let playerId: String
        public let playerName: String
        public let marketKey: String
        public let marketLabel: String
        /// Use only a confirmed team from this matchup. Unlisted batters may have no team yet.
        public let team: Team?
        public let headshotURL: String?
        /// Row id on the NBA board, which has no per-player page to look up.
        public let sourceRowId: String?
        /// The board published a signal, Spotlight pick or lean on this market.
        public let hasSignal: Bool

        public init(
            playerId: String, playerName: String, marketKey: String, marketLabel: String,
            sourceRowId: String? = nil, hasSignal: Bool = false, team: Team? = nil, headshotURL: String? = nil
        ) {
            self.hasSignal = hasSignal
            self.playerId = playerId
            self.playerName = playerName
            self.marketKey = marketKey
            self.marketLabel = marketLabel
            self.sourceRowId = sourceRowId
            self.team = team
            self.headshotURL = headshotURL
        }
    }

    public static let maxReasons = 4

    public let id: String
    public let sport: GamesStore.Sport
    /// Join key `avatar_picks.game_id` uses for this sport. Always a game on the
    /// loaded slate, so every row has a matchup page to open.
    public let gameId: String
    public let away: Team
    public let home: Team
    public let market: Market
    public let side: Side
    public let line: Double?
    public let title: String
    public internal(set) var price: Int?
    public let startsAt: Date?
    /// `yyyy-MM-dd` in Eastern Time.
    public let dateKey: String
    public let timeLabel: String
    /// 0...1. How far the pick sits from the market, on that market's own scale.
    public let strength: Double
    public private(set) var reasons: [Reason]
    public var agents: [AgentRef]
    public let prop: Prop?

    public var kind: Kind { prop == nil ? .game : .prop }
    // Strength is normalized by market. A full-strength game signal is
    // independent of agreement count, start time and the user’s sort order.
    public var hasMassiveSignal: Bool { kind == .game && strength >= 1 }
    public var matchup: String { "\(away.abbr) @ \(home.abbr)" }
    public var gameKey: String { HomeFeedStore.gameKey(sport, gameId) }

    public init(
        id: String, sport: GamesStore.Sport, gameId: String, away: Team, home: Team,
        market: Market, side: Side, line: Double?, title: String, price: Int?,
        startsAt: Date?, dateKey: String, timeLabel: String, strength: Double,
        reasons: [Reason], agents: [AgentRef] = [], prop: Prop? = nil
    ) {
        self.id = id
        self.sport = sport
        self.gameId = gameId
        self.away = away
        self.home = home
        self.market = market
        self.side = side
        self.line = line
        self.title = title
        self.price = price
        self.startsAt = startsAt
        self.dateKey = dateKey
        self.timeLabel = timeLabel
        self.strength = min(max(strength, 0), 1)
        self.reasons = Array(reasons.prefix(Self.maxReasons))
        self.agents = agents
        self.prop = prop
    }

    /// Adds a fact only while there is room. Never displaces an existing one.
    mutating func appendReason(_ reason: Reason) {
        guard reasons.count < Self.maxReasons, !reasons.contains(reason) else { return }
        reasons.append(reason)
    }

    public var accessibilityText: String {
        var parts = [title]
        if let price { parts.append("odds \(HomeFeedFormat.price(price))") }
        parts.append("\(away.name) at \(home.name)")
        if !timeLabel.isEmpty { parts.append(timeLabel) }
        parts.append(contentsOf: reasons.map(\.spoken))
        if hasMassiveSignal && !agents.isEmpty { parts.append("Full-strength model signal") }
        if !agents.isEmpty { parts.append("Picked by \(agents.map(\.name).joined(separator: ", "))") }
        return parts.joined(separator: ". ")
    }
}

/// Everything the user can narrow the feed by. One value drives both the Picks
/// list and the Matchups list so a pill means the same thing in either view.
public struct HomeFeedFilter: Equatable, Sendable {
    public enum Sort: String, CaseIterable, Sendable { case forYou, mostAgents, startingSoon }

    /// A market pill. Props are keyed by the board's own market key.
    public enum MarketFilter: Hashable, Sendable {
        case game(HomePick.Market)
        case prop(String)
    }

    public var kind: HomePick.Kind?
    public var sport: GamesStore.Sport?
    public var market: MarketFilter?
    /// 0 = any, 1 = picked by one of my agents, 2 = two or more agree.
    public var minimumAgents = 0
    /// Only props the board published a signal for.
    public var signalsOnly = false
    public var query = ""
    public var sort: Sort = .forYou

    public init() {}

    public var hasPill: Bool { kind != nil || sport != nil || market != nil || minimumAgents > 0 || signalsOnly }
    public var isNarrowed: Bool { hasPill || !normalizedQuery.isEmpty }
    /// True when something other than the league or the search text is set,
    /// which is when Matchups must hide games with no matching pick.
    public var needsMatchingPick: Bool { kind != nil || market != nil || minimumAgents > 0 || signalsOnly }
    public var normalizedQuery: String { HomeFeedFormat.fold(query) }

    public mutating func clear() { self = HomeFeedFilter() }

    /// True when the list should include every posted prop, not only the ones
    /// with a clear lean: while browsing props, or searching for a player.
    public var browsesProps: Bool {
        if kind == .game || minimumAgents > 0 { return false }
        if case .game? = market { return false }
        return kind == .prop || market != nil || signalsOnly || !normalizedQuery.isEmpty
    }

    var propMarketKey: String? {
        if case .prop(let key)? = market { return key }
        return nil
    }

    /// Pill taps. Tapping an active pill turns it off, and filters that only
    /// make sense for the other kind go with it.
    public mutating func toggle(kind new: HomePick.Kind) {
        kind = kind == new ? nil : new
        market = nil
        if kind != .prop { signalsOnly = false }
    }

    public mutating func toggle(market new: MarketFilter) {
        market = market == new ? nil : new
        if case .prop = new { kind = .prop } else {
            kind = market == nil ? nil : .game
            signalsOnly = false
        }
    }

    public func accepts(_ pick: HomePick) -> Bool {
        accepts(pick, needle: normalizedQuery)
    }

    func accepts(_ pick: HomePick, needle: String) -> Bool {
        if let kind, pick.kind != kind { return false }
        if let sport, pick.sport != sport { return false }
        if pick.agents.count < minimumAgents { return false }
        if signalsOnly, pick.prop?.hasSignal != true { return false }
        switch market {
        case .game(let wanted)?: if pick.kind != .game || pick.market != wanted { return false }
        case .prop(let key)?: if pick.prop?.marketKey != key { return false }
        case nil: break
        }
        return needle.isEmpty || HomeFeedFormat.fold(Self.haystack(pick)).contains(needle)
    }

    private static func haystack(_ pick: HomePick) -> String {
        ([pick.title, pick.away.name, pick.away.abbr, pick.home.name, pick.home.abbr, pick.sport.label,
          pick.prop?.playerName, pick.prop?.marketLabel] + pick.agents.map { Optional($0.name) })
            .compactMap { $0 }
            .joined(separator: " ")
    }
}

/// What a link to player props asks for: `wagerproof://props`, a WagerBot prop
/// card, or any other former route to the props page. All of them land on Home
/// with Props selected, narrowed by whatever the link names.
public struct HomePropsLink: Equatable, Sendable {
    public var sport: String?
    public var player: String?
    public var market: String?
    /// WagerBot's id for a prop. It carries the board's player id and market.
    public var propId: String?

    public init(sport: String? = nil, player: String? = nil, market: String? = nil, propId: String? = nil) {
        func clean(_ text: String?) -> String? {
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        self.sport = clean(sport)?.lowercased()
        self.player = clean(player)
        self.market = clean(market)
        self.propId = clean(propId)
    }
}

public enum HomeFeedRanking {
    /// "For you" is a sum of three visible facts, so the order can be explained:
    /// up to 45 points for the user's own agents (15 each), up to 40 for how far
    /// the pick is from the market, and up to 20 for how soon the game starts.
    public static func score(_ pick: HomePick, now: Date) -> Double {
        Double(min(pick.agents.count, 3)) * 15 + pick.strength * 40 + startScore(pick, now: now)
    }

    static func startScore(_ pick: HomePick, now: Date) -> Double {
        if let start = pick.startsAt {
            let hours = start.timeIntervalSince(now) / 3600
            if hours <= 6 { return 20 }
            if hours <= 24 { return 14 }
            return hours <= 48 ? 7 : 0
        }
        return pick.dateKey == HomeFeedFormat.dateKey(now) ? 14 : 0
    }

    /// Points taken off each further pick from a game already listed above, so
    /// one busy game cannot fill the first screen. It reorders; it never hides.
    static let repeatedGamePenalty = 12.0

    public static func sorted(_ picks: [HomePick], by sort: HomeFeedFilter.Sort, now: Date) -> [HomePick] {
        func soonest(_ a: HomePick, _ b: HomePick) -> Bool? {
            let left = startKey(a), right = startKey(b)
            return left == right ? nil : left < right
        }
        let base = picks
            .map { (pick: $0, score: score($0, now: now)) }
            .sorted { a, b in
                switch sort {
                case .forYou: break
                case .mostAgents:
                    if a.pick.agents.count != b.pick.agents.count { return a.pick.agents.count > b.pick.agents.count }
                case .startingSoon:
                    if let earlier = soonest(a.pick, b.pick) { return earlier }
                }
                if a.score != b.score { return a.score > b.score }
                return soonest(a.pick, b.pick) ?? (a.pick.id < b.pick.id)
            }
        guard sort == .forYou else { return base.map(\.pick) }

        var seen: [String: Int] = [:]
        let spread = base.map { item -> (pick: HomePick, score: Double) in
            let earlier = seen[item.pick.gameKey, default: 0]
            seen[item.pick.gameKey] = earlier + 1
            return (item.pick, item.score - Double(earlier) * repeatedGamePenalty)
        }
        return spread.enumerated()
            .sorted { a, b in a.element.score == b.element.score ? a.offset < b.offset : a.element.score > b.element.score }
            .map(\.element.pick)
    }

    private static func startKey(_ pick: HomePick) -> Date {
        pick.startsAt ?? HomeFeedFormat.day(pick.dateKey) ?? .distantFuture
    }
}

public enum HomeFeedFormat {
    /// Keep an agent's structured half in both the displayed selection and its Watchlist identity.
    public static func periodTitle(_ title: String, period: String?) -> String {
        guard ["1h", "h1"].contains(period?.lowercased() ?? ""),
              title.range(of: #"\b(1h|h1|first half|1st half)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
        else { return title }
        return title + " 1H"
    }

    /// Keep the agent's units and qualifiers. A historical rate is not a
    /// forecast, and the projection may actually disagree with the selection.
    public static func ticketReasons(factors: [String]?, summary: String, trace: JSONValue?) -> [HomePick.Reason] {
        var result: [HomePick.Reason] = []
        var seen = Set<String>()
        var shownValues: [String] = []
        for metric in trace?["leaned_metrics"]?.arrayValue ?? [] {
            guard let key = metric["metric_key"]?.stringValue,
                  let value = metric["metric_value"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  value.contains(where: \.isNumber) else { continue }
            let line: HomePick.Reason
            switch key {
            case "signal_season_record": line = .init(value, "Signal this season")
            case "signal_backtest": line = .init("Backtest", value)
            case "model_spread_edge": line = .init("Model spread edge", value)
            case "home_ats_record": line = .init("Home ATS", value)
            case "away_ats_record": line = .init("Away ATS", value)
            case "model_away_pred": line = .init("Away projection", value)
            case "model_home_pred": line = .init("Home projection", value)
            case "market_team_total_under_price": line = .init("Team total under", value)
            case "market_team_total_over_price": line = .init("Team total over", value)
            default: continue
            }
            guard seen.insert(fold(line.spoken)).inserted else { continue }
            result.append(line)
            if result.count == 4 { return result }
            if value.count >= 3 { shownValues.append(fold(value)) }
        }

        // Older tickets and parlays can have only prose. Prefer a useful
        // sentence to cycling through bare category names such as "Form".
        for factor in factors ?? [] {
            let text = factor.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = fold(text)
            guard text.contains(where: \.isNumber) || text.split(whereSeparator: \.isWhitespace).count >= 3,
                  !shownValues.contains(where: { normalized.contains($0) }),
                  seen.insert(normalized).inserted else { continue }
            if let split = text.range(of: ": "), (1...22).contains(text[..<split.lowerBound].count) {
                result.append(.init(String(text[..<split.lowerBound]), String(text[split.upperBound...])))
            } else {
                result.append(.init("Why", text))
            }
            if result.count == 4 { break }
        }
        if result.isEmpty, let line = summary.split(separator: "\n").first {
            let first = String(line).components(separatedBy: ". ")[0].trimmingCharacters(in: .whitespaces)
            if !first.isEmpty { result.append(.init("Why", first)) }
        }
        return result
    }

    static let eastern = TimeZone(identifier: "America/New_York") ?? .current

    public static func price(_ value: Int) -> String { value > 0 ? "+\(value)" : "\(value)".replacingOccurrences(of: "-", with: "−") }

    /// `-3.5` → `−3.5`, `3` → `+3`, `0` → `PK`.
    public static func spread(_ value: Double) -> String {
        if value == 0 { return "PK" }
        return (value > 0 ? "+" : "−") + number(abs(value))
    }

    public static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }

    public static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Home-open checks write last_auto_generated_at even when a manual
    /// timestamp already exists. Count each agent at most once per Eastern day.
    public static func checked(_ agent: Agent, day: String) -> Bool {
        [agent.lastGeneratedAt, agent.lastAutoGeneratedAt]
            .compactMap(instant).max().map(dateKey) == day
    }

    public static func dateKey(_ date: Date) -> String { dayFormatter.string(from: date) }

    public static func day(_ key: String) -> Date? { dayFormatter.date(from: key) }

    /// An exact start time. Strings without a zone return nil, because guessing
    /// one could mark a game as started when it has not.
    public static func instant(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let key = raw as NSString
        if let cached = instants.object(forKey: key) { return cached as Date }
        guard let value = isoFractional.date(from: raw) ?? isoPlain.date(from: raw) else { return nil }
        instants.setObject(value as NSDate, forKey: key)
        return value
    }

    // Every prop for a matchup carries the same start time.
    private static let instants: NSCache<NSString, NSDate> = {
        let cache = NSCache<NSString, NSDate>()
        cache.countLimit = 1024
        return cache
    }()

    public static func timeLabel(_ date: Date, now: Date) -> String {
        let today = dateKey(now)
        let key = dateKey(date)
        // Every other card in the app states Eastern Time.
        let time = timeFormatter.string(from: date) + " ET"
        if key == today { return time }
        return "\(weekdayFormatter.string(from: date)) \(time)"
    }

    public static func dayLabel(_ key: String, now: Date) -> String {
        if key == dateKey(now) { return "Today" }
        return day(key).map { weekdayFormatter.string(from: $0) } ?? ""
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let isoPlain = ISO8601DateFormatter()
    private static let dayFormatter = formatter("yyyy-MM-dd")
    private static let timeFormatter = formatter("h:mm a")
    private static let weekdayFormatter = formatter("EEE, MMM d")

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = eastern
        formatter.dateFormat = format
        return formatter
    }
}
