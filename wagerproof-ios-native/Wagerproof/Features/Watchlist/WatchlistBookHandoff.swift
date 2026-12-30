#if DEBUG
import Foundation
import WagerproofModels

// DEBUG proof of concept: one link that asks a sportsbook to load several legs.
//
// Neither book documents a multi-leg link. The formats come from other people's
// phone tests, which disagree, so nothing here may claim the slip was loaded.
// Matching never guesses: one leg without an exact match blocks the whole link,
// because a link with fewer legs is a different bet.

enum WatchlistBook: String, CaseIterable, Identifiable {
    case draftkings, fanduel

    var id: String { rawValue }
    var name: String { self == .draftkings ? "DraftKings" : "FanDuel" }
    var host: String { "sportsbook.\(rawValue).com" }

    /// DraftKings unless FanDuel is the only one of the two the user picked in Settings.
    static func preferred(_ keys: Set<String>) -> WatchlistBook {
        keys.contains(fanduel.rawValue) && !keys.contains(draftkings.rawValue) ? .fanduel : .draftkings
    }
}

// MARK: - Sample file

/// A saved copy of The Odds API's `/odds` answer, bundled with a test build.
struct WatchlistBookSample: Decodable {
    struct Event: Decodable {
        let id: String
        let sportKey: String
        let commenceTime: String
        let homeTeam: String
        let awayTeam: String
        let bookmakers: [Bookmaker]

        var startsAt: Date? { WatchlistBookSample.instant(commenceTime) }

        enum CodingKeys: String, CodingKey {
            case id, bookmakers
            case sportKey = "sport_key", commenceTime = "commence_time", homeTeam = "home_team", awayTeam = "away_team"
        }
    }

    struct Bookmaker: Decodable {
        let key: String
        let markets: [Market]
    }

    struct Market: Decodable {
        let key: String
        let outcomes: [Outcome]
    }

    struct Outcome: Decodable, Equatable {
        let name: String
        /// The player, on props.
        let description: String?
        let price: Double?
        let point: Double?
        let link: String?
        let sid: String?
    }

    /// A capture from the existing odds tables can compare lines and prices
    /// but lacks sportsbook identifiers. Such a file can never generate a URL.
    let pricesOnly: Bool?
    let capturedAt: String
    let events: [Event]

    var capturedDate: Date? { Self.instant(capturedAt) }

    static let lifetime: TimeInterval = 12 * 60 * 60

    /// Nil when the sample may be used. A capture time in the future is as
    /// untrustworthy as an old one; five minutes allows for clock drift.
    func staleReason(now: Date) -> String? {
        guard let capturedDate else { return "The sample has no valid capture time." }
        let age = now.timeIntervalSince(capturedDate)
        if age < -300 { return "The sample’s capture time is in the future." }
        return age > Self.lifetime ? "This sample is over 12 hours old. Install a build with a new one." : nil
    }

    /// A new capture can be copied to this Debug app's cache between tests.
    /// Choose the most recent file at launch so an old override never wins.
    static let bundled: WatchlistBookSample? = {
        let bundledURL = Bundle.main.url(forResource: "WatchlistBookSample", withExtension: "json")
        let overrideURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("WatchlistBookSample.json")
        let snapshots = [bundledURL, overrideURL].compactMap { url -> WatchlistBookSample? in
            guard let url, let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(WatchlistBookSample.self, from: data)
        }
        return snapshots.max { ($0.capturedDate ?? .distantPast) < ($1.capturedDate ?? .distantPast) }
    }()

    static func instant(_ raw: String) -> Date? { try? Date(raw, strategy: .iso8601) }
}

// MARK: - Selections

/// The ids one book uses for one selection.
enum WatchlistBookSelection: Hashable {
    case draftkings(outcome: String)
    case fanduel(market: String, selection: String)

    /// Nil unless the ids are well formed and the outcome's link and `sid` agree.
    init?(_ outcome: WatchlistBookSample.Outcome, book: WatchlistBook) {
        let link = outcome.link.flatMap { $0.isEmpty ? nil : $0 }, sid = outcome.sid.flatMap { $0.isEmpty ? nil : $0 }
        // A link to anywhere else means the data is not what it claims to be.
        if let link, !Self.isBookLink(link, book: book) { return nil }
        switch book {
        case .draftkings:
            let linked = link.flatMap(Self.draftKingsOutcome)
            if let linked, let sid, linked != sid { return nil }
            guard let id = sid ?? linked, Self.isDraftKingsID(id) else { return nil }
            self = .draftkings(outcome: id)
        case .fanduel:
            // The market id is only in the link. The sid is the selection alone.
            guard let link, let items = URLComponents(string: link)?.queryItems else { return nil }
            func only(_ name: String) -> String? {
                let values = items.filter { $0.name == name || $0.name == "\(name)[0]" }
                return values.count == 1 ? values[0].value : nil
            }
            func isWhole(_ text: String, _ pattern: String) -> Bool {
                text.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
            }
            guard let market = only("marketId"), let selection = only("selectionId"),
                  isWhole(market, #"[0-9]{1,6}\.[0-9]{1,20}"#), isWhole(selection, "[0-9]{1,20}"),
                  sid == nil || sid == selection else { return nil }
            self = .fanduel(market: market, selection: selection)
        }
    }

    private static func isBookLink(_ link: String, book: WatchlistBook) -> Bool {
        // The host ends at the first of these, so an id's `#` cannot confuse it.
        guard link.hasPrefix("https://") else { return false }
        let host = link.dropFirst("https://".count).prefix { !"/?#".contains($0) }.lowercased()
        return host == book.host || host.hasSuffix(".\(book.host)")
    }

    /// Read as text, because an id may hold a bare `#` that a URL parser drops.
    private static func draftKingsOutcome(_ link: String) -> String? {
        guard let start = link.range(of: "?outcomes=") ?? link.range(of: "&outcomes=") else { return nil }
        return String(link[start.upperBound...].prefix { $0 != "&" }).removingPercentEncoding
    }

    private static let draftKingsCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-#.:|~=")

    /// Anything that could separate two ids is refused rather than escaped.
    private static func isDraftKingsID(_ id: String) -> Bool {
        (4...200).contains(id.count) && id.unicodeScalars.allSatisfy(draftKingsCharacters.contains)
    }
}

/// One slip link for one book.
struct WatchlistBookLink: Equatable {
    /// What the app opens. Every reserved character is escaped.
    let url: URL
    /// The same link with FanDuel's brackets written out. Foundation always
    /// escapes them, and one developer's FanDuel app then opened an empty slip,
    /// so a tester can compare the two from Notes or Messages.
    let text: String

    /// Nil for fewer than two legs, a repeated leg, or legs from another book.
    init?(_ legs: [WatchlistBookSelection], book: WatchlistBook) {
        guard legs.count >= 2, Set(legs).count == legs.count else { return nil }
        var escaped: [String] = [], plain: [String] = []
        for (index, leg) in legs.enumerated() {
            switch (book, leg) {
            case (.draftkings, .draftkings(let outcome)):
                guard let id = outcome.addingPercentEncoding(withAllowedCharacters: Self.unreserved) else { return nil }
                escaped.append(id)
            case (.fanduel, .fanduel(let market, let selection)):
                escaped.append("marketId%5B\(index)%5D=\(market)&selectionId%5B\(index)%5D=\(selection)")
                plain.append("marketId[\(index)]=\(market)&selectionId[\(index)]=\(selection)")
            default: return nil
            }
        }
        let start = "https://\(book.host)"
        let link: String
        switch book {
        case .draftkings:
            // `%2B`, since a bare `+` can be read as a space.
            link = "\(start)/?outcomes=\(escaped.joined(separator: "%2B"))"
            text = link
        case .fanduel:
            link = "\(start)/addToBetslip?\(escaped.joined(separator: "&"))"
            text = "\(start)/addToBetslip?\(plain.joined(separator: "&"))"
        }
        guard let url = URL(string: link), Self.selections(in: url, book: book) == legs else { return nil }
        self.url = url
    }

    /// Reads a finished link back, so nothing opens unless it is an https link to
    /// the book that holds exactly the legs on screen, in order.
    static func selections(in url: URL, book: WatchlistBook) -> [WatchlistBookSelection]? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme == "https",
              parts.host == book.host, parts.user == nil, parts.password == nil, parts.port == nil,
              parts.fragment == nil, let items = parts.queryItems else { return nil }
        switch book {
        case .draftkings:
            guard parts.path == "/", items.count == 1, items[0].name == "outcomes", let value = items[0].value else { return nil }
            return value.components(separatedBy: "+").map { .draftkings(outcome: $0) }
        case .fanduel:
            guard parts.path == "/addToBetslip", items.count.isMultiple(of: 2) else { return nil }
            var legs: [WatchlistBookSelection] = []
            for index in 0..<(items.count / 2) {
                let market = items[index * 2], selection = items[index * 2 + 1]
                guard market.name == "marketId[\(index)]", selection.name == "selectionId[\(index)]",
                      let marketID = market.value, let selectionID = selection.value else { return nil }
                legs.append(.fanduel(market: marketID, selection: selectionID))
            }
            return legs
        }
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}

// MARK: - Review

/// Every leg checked against one book, and the link only when all of them match.
struct WatchlistHandoff: Equatable {
    struct Match: Equatable {
        let eventID: String
        let marketGroup: String
        let selection: WatchlistBookSelection?
        /// The book's own words for the bet, so a wrong match is easy to spot.
        let wording: String
        let price: Int
    }

    enum Problem: Error, Equatable {
        case unsupported, started, noGame, differentTime, severalGames, noBook, noMarket, noSelection
        case differentLine([Double]), severalSelections, noPrice, noLink

        func text(_ book: WatchlistBook) -> String {
            switch self {
            case .unsupported: return "This kind of bet can’t be matched yet."
            case .started: return "This game has started."
            case .noGame: return "This game isn’t in the sample."
            case .differentTime: return "The sample has these teams at a different time."
            case .severalGames: return "More than one game in the sample could be this one."
            case .noBook: return "\(book.name) has no odds for this game in the sample."
            case .noMarket: return "\(book.name) doesn’t have this market in the sample."
            case .noSelection: return "\(book.name) doesn’t have this side or player in the sample."
            case .differentLine(let lines):
                let list = lines.map { $0.formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: ", ")
                return "Different line. \(book.name) has \(list)."
            case .severalSelections: return "\(book.name) lists this bet more than once, so the right one isn’t clear."
            case .noPrice: return "\(book.name) has no price for this bet in the sample."
            case .noLink: return "\(book.name) has no usable link for this bet in the sample."
            }
        }
    }

    struct Leg: Equatable, Identifiable {
        let id: String
        let title: String
        let context: String
        let startsAt: Date?
        /// Nil on the link test, which has no saved picks.
        let savedPrice: Int?
        let result: Result<Match, Problem>

        var match: Match? { try? result.get() }
    }

    let book: WatchlistBook
    let legs: [Leg]
    /// Why nothing can be opened. Nil exactly when `link` is set.
    let blocker: String?
    let link: WatchlistBookLink?

    private init(book: WatchlistBook, legs: [Leg], sample: WatchlistBookSample, now: Date) {
        self.book = book
        self.legs = legs
        let matches = legs.compactMap(\.match)
        func problem() -> String? {
            if let stale = sample.staleReason(now: now) { return stale }
            if legs.count < 2 { return "Count at least two picks to build a parlay." }
            let missing = legs.count - matches.count
            if missing > 0 {
                return "\(missing) of \(legs.count) legs \(missing == 1 ? "doesn’t" : "don’t") match, so there is no link. A link with fewer legs would be a different bet."
            }
            if sample.pricesOnly == true {
                return "Price preview only. This snapshot has no sportsbook IDs, so it can’t preload a betslip."
            }
            let markets = matches.map { [$0.eventID, $0.marketGroup] }
            if Set(markets).count < matches.count { return "Two legs compete in the same market." }
            return nil
        }
        let blocker = problem()
        let selections = matches.compactMap(\.selection)
        link = blocker == nil && selections.count == legs.count ? WatchlistBookLink(selections, book: book) : nil
        self.blocker = blocker ?? (link == nil ? "A safe link couldn’t be built from these legs." : nil)
    }

    /// `picks` are the Watchlist's counted legs, in the order it shows them.
    static func review(_ picks: [WatchlistPick], book: WatchlistBook, sample: WatchlistBookSample, now: Date) -> WatchlistHandoff {
        let legs = picks.map { pick in
            Leg(id: pick.id, title: pick.title, context: [pick.matchup, pick.sportLabel].filter { !$0.isEmpty }.joined(separator: " · "),
                startsAt: pick.startsAt, savedPrice: pick.price,
                result: Result { () throws(Problem) in try match(pick, book: book, sample: sample, now: now) })
        }
        return WatchlistHandoff(book: book, legs: legs, sample: sample, now: now)
    }

    /// Two real moneylines from two upcoming games, to test the link itself
    /// without touching anyone's Watchlist. Nil unless the sample is current and
    /// holds two that work. The home side is taken because it needs no opinion.
    static func linkTest(book: WatchlistBook, sample: WatchlistBookSample, now: Date) -> WatchlistHandoff? {
        guard sample.staleReason(now: now) == nil else { return nil }
        var legs: [Leg] = [], teams: Set<String> = []
        let games = Dictionary(grouping: sample.events, by: \.id).values.compactMap { rows -> (start: Date, rows: [WatchlistBookSample.Event])? in
            // Ten minutes leaves time to run the test before kickoff.
            guard let start = rows.compactMap(\.startsAt).min(), start > now.addingTimeInterval(600) else { return nil }
            return (start, rows)
        }
        for game in games.sorted(by: { $0.start == $1.start ? $0.rows[0].id < $1.rows[0].id : $0.start < $1.start }) {
            let event = game.rows[0]
            guard teams.isDisjoint(with: [event.homeTeam, event.awayTeam]),
                  let match = try? find(in: game.rows, pricesOnly: sample.pricesOnly == true, book: book, market: "h2h", line: nil, isSide: { $0.name == event.homeTeam })
            else { continue }
            teams.formUnion([event.homeTeam, event.awayTeam])
            legs.append(Leg(id: event.id, title: "\(event.homeTeam) to win", context: "\(event.awayTeam) @ \(event.homeTeam)",
                            startsAt: game.start, savedPrice: nil, result: .success(match)))
            if legs.count == 2 { return WatchlistHandoff(book: book, legs: legs, sample: sample, now: now) }
        }
        return nil
    }

    // MARK: - Matching

    private static let sportKeys = [
        "nfl": "americanfootball_nfl", "cfb": "americanfootball_ncaaf", "nba": "basketball_nba",
        "ncaab": "basketball_ncaab", "mlb": "baseball_mlb",
    ]

    /// Feeds disagree by minutes about a start. A doubleheader is hours apart.
    private static let startTolerance: TimeInterval = 60 * 60

    private static func match(_ pick: WatchlistPick, book: WatchlistBook, sample: WatchlistBookSample,
                              now: Date) throws(Problem) -> Match {
        let day = easternDay(now)
        guard !pick.hasStarted(now: now, today: day) else { throw .started }
        // The snapshot only contains individual outcomes, never an SGP quote.
        guard pick.sameGameTicket == nil, let sportKey = sportKeys[pick.sport],
              let away = pick.away, let home = pick.home else { throw .unsupported }

        let sameTeams = sample.events.filter {
            $0.sportKey == sportKey && WatchlistBookNames.isTeam($0.awayTeam, away.name, sport: pick.sport)
                && WatchlistBookNames.isTeam($0.homeTeam, home.name, sport: pick.sport)
        }
        guard !sameTeams.isEmpty else { throw .noGame }
        let rows = sameTeams.filter { event in
            guard let start = event.startsAt else { return false }
            if let expected = pick.startsAt { return abs(start.timeIntervalSince(expected)) <= startTolerance }
            return easternDay(start) == pick.dateKey
        }
        guard !rows.isEmpty else { throw .differentTime }
        guard Set(rows.map(\.id)).count == 1 else { throw .severalGames }
        guard rows.allSatisfy({ $0.startsAt.map { $0 > now } ?? false }) else { throw .started }

        switch (pick.market, pick.side) {
        case (.moneyline, .away), (.moneyline, .home), (.spread, .away), (.spread, .home):
            let isSpread = pick.market == .spread
            if isSpread, pick.line == nil { throw .unsupported }
            let team = pick.side == .home ? home.name : away.name
            return try find(in: rows, pricesOnly: sample.pricesOnly == true, book: book, market: isSpread ? "spreads" : "h2h", line: isSpread ? pick.line : nil) {
                WatchlistBookNames.isTeam($0.name, team, sport: pick.sport)
            }
        case (.total, .over), (.total, .under):
            guard let line = pick.line else { throw .unsupported }
            return try find(in: rows, pricesOnly: sample.pricesOnly == true, book: book, market: "totals", line: line) { $0.name.lowercased() == pick.side.rawValue }
        case (.prop, .over), (.prop, .under):
            // `player|market`, and the market is already The Odds API's own key.
            guard let parts = pick.propKey?.split(separator: "|", omittingEmptySubsequences: false).map(String.init),
                  parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { throw .unsupported }
            let isTouchdown = parts[1] == "player_anytime_td"
            // An anytime touchdown is a yes and has no line. Anything else needs one.
            guard isTouchdown ? pick.side == .over && pick.line == nil : pick.line != nil else { throw .unsupported }
            let side = isTouchdown ? "yes" : pick.side.rawValue
            return try find(in: rows, pricesOnly: sample.pricesOnly == true, book: book, market: parts[1], line: pick.line) {
                $0.name.lowercased() == side && WatchlistBookNames.plain($0.description ?? "") == WatchlistBookNames.plain(parts[0])
            }
        default: throw .unsupported
        }
    }

    /// The one selection that fits, or why there isn't one. The same game or
    /// market may arrive in several pieces, so identical copies count once.
    private static func find(in rows: [WatchlistBookSample.Event], pricesOnly: Bool, book: WatchlistBook, market: String, line: Double?,
                             isSide: (WatchlistBookSample.Outcome) -> Bool) throws(Problem) -> Match {
        let markets = rows.flatMap(\.bookmakers).filter { $0.key == book.rawValue }.flatMap(\.markets)
        guard !markets.isEmpty else { throw .noBook }
        let outcomes = markets.filter { $0.key == market }.flatMap(\.outcomes)
        guard !outcomes.isEmpty else { throw .noMarket }
        let side = outcomes.filter(isSide)
        guard !side.isEmpty else { throw .noSelection }
        let exact = side.filter { outcome in
            guard let line else { return true }
            return outcome.point.map { abs($0 - line) < 0.001 } ?? false
        }
        guard let outcome = exact.first else { throw .differentLine(Array(Set(side.compactMap(\.point))).sorted()) }
        guard exact.allSatisfy({ $0 == outcome }) else { throw .severalSelections }
        guard let raw = outcome.price, abs(raw) < 1_000_001, let price = WatchlistPick.valid(Int(raw.rounded())) else { throw .noPrice }
        let selection = pricesOnly ? nil : WatchlistBookSelection(outcome, book: book)
        guard pricesOnly || selection != nil else { throw .noLink }
        let point = outcome.point.map {
            $0.formatted(.number.precision(.fractionLength(0...2)).sign(strategy: market == "spreads" ? .always(includingZero: false) : .automatic))
        }
        let group = market == "spreads" || market == "h2h" ? "result" : market
        return Match(eventID: rows[0].id, marketGroup: group + "|" + (outcome.description ?? "").lowercased(),
                     selection: selection,
                     wording: [outcome.description, outcome.name, point].compactMap { $0 }.joined(separator: " "), price: price)
    }

    private static func easternDay(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
}

/// Is the book's name the same team or player? Only listed names count, never
/// part of a name: "Tennessee State" is not "Tennessee".
enum WatchlistBookNames {
    static func isTeam(_ odds: String, _ saved: String, sport: String) -> Bool {
        switch sport {
        case "nfl":
            guard let team = NFLTeams.slug(for: odds) else { return false }
            return team == NFLTeams.slug(for: saved)
        case "cfb", "ncaab":
            if plain(odds) == plain(saved) { return true }
            // Basketball shortens "State". The alias table still has to know the
            // full name, so this cannot turn one school into another.
            let full = odds.replacingOccurrences(of: " St ", with: " State ")
            return [odds, full].contains { CFBSportsbookTeamAliases.matches(oddsAPIName: $0, canonicalName: saved) }
        default:
            func name(_ raw: String) -> String {
                let text = plain(raw)
                return renamed[text] ?? text
            }
            return name(odds) == name(saved)
        }
    }

    static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { !".'’".contains($0) }
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let renamed = ["la clippers": "los angeles clippers", "oakland athletics": "athletics"]
}
#endif
