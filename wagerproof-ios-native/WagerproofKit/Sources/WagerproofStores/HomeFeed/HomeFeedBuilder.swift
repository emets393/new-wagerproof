import Foundation
import WagerproofModels

/// Turns the slates the app already loads into one list of picks.
///
/// Pure and synchronous: no fetching, no clock reads and no store access, so
/// the rules below can be tested on their own. It is main-actor bound only
/// because the team reference tables it reads for names and logos are.
///
/// Rules:
///   - A game market is listed only when the model sits a meaningful distance
///     from the posted number (`Scale`). A model lean on every market of every
///     game is what the Matchups view is for.
///   - A prop is a pick only when its own history leans clearly one way, or the
///     board already published a side for it. `propBoard` adds the rest of the
///     posted props for browsing, with no side claimed.
///   - Every row belongs to a loaded game, because a tap opens that matchup. A
///     prop whose game cannot be found is counted in `unmatchedProps`, not shown.
///   - A started, finished or postponed game is dropped; its number is stale.
///   - The user's own agents attach only to the exact pick: same game, market,
///     side and number. An agent pick with no matching row gets its own row.
@MainActor
public struct HomeFeedBuilder {
    public struct Input {
        public var games = GamesStore.SportFeed()
        public var nbaSignals: (NBAGame) -> [NBASlateSignal] = { _ in [] }
        public var consensus: (GamesStore.Sport, String) -> GameAgentConsensus? = { _, _ in nil }
        public var mlbProps: [MLBPropMatchup] = []
        public var nflPropPlayers: [NFLPropPlayer] = []
        public var nflBoard: [NflPropListRow] = []
        public var nflSpotlight: [NflPropSpotlightRow] = []
        public var nbaProps: [NbaSlateProp] = []
        public var nbaPropDefs: [String: NbaPropDef] = [:]
        public var includesAgentPicks = true
        public var agentPicks: [AgentPick] = []
        public var agents: [AgentWithPerformance] = []
        /// False when the plan does not include the game-insight sections. The
        /// feed then keeps to the numbers the matchup cards already show.
        public var includesInsights = true
        public var includesProps = true
        public var now = Date()

        public init() {}
    }

    /// The gap that counts as a full-strength pick, in the market's own units.
    enum Scale {
        static func spread(_ sport: GamesStore.Sport) -> Double { sport == .nfl ? 4 : 6 }
        static func total(_ sport: GamesStore.Sport) -> Double {
            switch sport {
            case .nfl: return 7
            case .cfb: return 8
            case .nba, .ncaab: return 10
            case .mlb: return 1.5
            }
        }
        /// Percentage points of win probability over the price.
        static let moneyline = 12.0
        /// A game pick needs at least a quarter of full strength to be listed.
        static let minimum = 0.25
    }

    static let minimumPropGames = 5
    static let propLean = 0.7

    let input: Input
    private var games: [String: Game] = [:]
    private var gameOrder: [String] = []
    private var gamesByTeams: [GamesStore.Sport: [Set<String>: [Game]]] = [:]

    public init(_ input: Input) {
        self.input = input
        for game in Self.allGames(input) {
            let key = Self.key(game.sport, game.id)
            if games[key] == nil { gameOrder.append(key) }
            games[key] = game
        }
        // Build only after deduplication. Each player then checks the games
        // for their two teams, including both games of a doubleheader.
        guard input.includesProps else { return }
        for key in gameOrder {
            guard let game = games[key], [.mlb, .nfl, .nba].contains(game.sport) else { continue }
            let teams: Set<String> = [Self.code(game.away.abbr, game.sport), Self.code(game.home.abbr, game.sport)]
            gamesByTeams[game.sport, default: [:]][teams, default: []].append(game)
        }
    }

    public static func build(_ input: Input) -> [HomePick] { HomeFeedBuilder(input).build() }

    /// One row for every player with a posted prop: their headline market, or
    /// `market` when one is chosen.
    public func propBoard(market: String?, signalsOnly: Bool) -> [HomePick] {
        input.includesProps ? propPicks(Scope(market: market, signalsOnly: signalsOnly, needsLean: false)) : []
    }

    /// Posted markets with a label and how many players have them.
    public struct PropMarket: Equatable, Sendable {
        public let key: String
        public let label: String
        public let players: Int
    }

    /// Facts about the whole prop slate that the pills and empty states need.
    public struct PropSlate: Equatable, Sendable {
        public var markets: [PropMarket] = []
        public var sports: Set<GamesStore.Sport> = []
        public var hasSignals = false
        /// Upcoming players whose game is not on the loaded slate, by league.
        public var unmatched: [GamesStore.Sport: Int] = [:]
    }

    // MARK: - Game facts, one shape for all five leagues

    struct Game {
        let sport: GamesStore.Sport
        let id: String
        let away: HomePick.Team
        let home: HomePick.Team
        let start: Date?
        let dateKey: String
        var awayML: Int?
        var homeML: Int?
        var homeSpread: Double?
        var total: Double?
        var fairHomeSpread: Double?
        var fairTotal: Double?
        var homeWinProbability: Double?
        /// Points over the price the pipeline published itself (baseball).
        var publishedHomeEdge: Double?
        var publishedAwayEdge: Double?
        var publishedSpreadSide: HomePick.Side?
        var publishedTotalSide: HomePick.Side?
        var spreadProbability: Double?
        var totalProbability: Double?
        var hidesTotal = false
        var isOver = false
        var recordNotes: [HomePick.Market: [HomePick.Side: HomePick.Reason]] = [:]
        var signals: [(market: String, side: String?, title: String)] = []
        var conviction: [(group: String, tier: String)] = []
    }

    private static func key(_ sport: GamesStore.Sport, _ id: String) -> String { "\(sport.rawValue)|\(id.lowercased())" }

    private static func allGames(_ input: Input) -> [Game] {
        input.games.nfl.map(nfl) + input.games.cfb.map(cfb)
            + input.games.nba.map { nba($0, signals: input.nbaSignals($0)) }
            + input.games.ncaab.map(ncaab) + input.games.mlb.map(mlb)
    }

    private static func day(_ raw: String) -> String {
        HomeFeedFormat.instant(raw).map(HomeFeedFormat.dateKey) ?? String(raw.prefix(10))
    }

    private static func side(_ raw: String?) -> HomePick.Side? {
        let text = (raw ?? "").uppercased()
        if text.contains("UNDER") { return .under }
        if text.contains("OVER") { return .over }
        if text.contains("HOME") { return .home }
        return text.contains("AWAY") ? .away : nil
    }

    private static func nfl(_ game: NFLPrediction) -> Game {
        let start = HomeFeedFormat.instant(game.kickoff) ?? HomeFeedFormat.instant(game.gameTime)
        var out = Game(
            sport: .nfl,
            id: [game.trainingKey, game.gameId, game.id].first { !$0.isEmpty } ?? game.id,
            away: .init(name: game.awayTeam, abbr: game.awayAb ?? NFLTeamAssets.abbr(for: game.awayTeam), logoURL: NFLTeamAssets.logo(for: game.awayTeam)),
            home: .init(name: game.homeTeam, abbr: game.homeAb ?? NFLTeamAssets.abbr(for: game.homeTeam), logoURL: NFLTeamAssets.logo(for: game.homeTeam)),
            start: start,
            dateKey: start.map(HomeFeedFormat.dateKey) ?? day(game.gameDate)
        )
        out.awayML = game.awayMl
        out.homeML = game.homeMl
        out.homeSpread = game.homeSpread ?? game.fgSpreadClose
        out.total = game.overLine ?? game.fgTotalClose
        out.fairHomeSpread = game.fgPredSpread
        out.fairTotal = game.predTotal
        out.homeWinProbability = game.homeAwayMlProb
        out.publishedSpreadSide = side(game.fgSpreadPick)
        out.publishedTotalSide = side(game.fgTotalPick)
        out.spreadProbability = game.homeAwaySpreadCoverProb
        out.totalProbability = game.ouResultProb
        out.conviction = (game.convictionSummary?.plays ?? []).compactMap { play in
            guard let tier = play.conviction, !tier.isEmpty, tier.lowercased() != "none" else { return nil }
            return (play.cardGroup, tier)
        }
        return out
    }

    private static func cfb(_ game: CFBPrediction) -> Game {
        let start = HomeFeedFormat.instant(game.kickoff) ?? HomeFeedFormat.instant(game.gameTime)
        var out = Game(
            sport: .cfb,
            id: [game.trainingKey, game.uniqueId, game.gameId, game.id].first { !$0.isEmpty } ?? game.id,
            away: .init(name: game.awayTeam, abbr: CFBTeamAssets.abbr(for: game.awayTeam), logoURL: CFBTeamAssets.logo(for: game.awayTeam)),
            home: .init(name: game.homeTeam, abbr: CFBTeamAssets.abbr(for: game.homeTeam), logoURL: CFBTeamAssets.logo(for: game.homeTeam)),
            start: start,
            dateKey: start.map(HomeFeedFormat.dateKey) ?? day(game.gameDate)
        )
        out.awayML = game.awayMl
        out.homeML = game.homeMl
        out.homeSpread = game.homeSpread ?? game.fgSpreadClose
        out.total = game.overLine ?? game.fgTotalClose
        out.fairHomeSpread = game.fgPredSpread
        out.fairTotal = game.fgPredTotal ?? game.predTotal
        out.homeWinProbability = game.homeAwayMlProb ?? game.fgHomeWinProb
        out.publishedSpreadSide = side(game.fgSpreadPick)
        out.publishedTotalSide = side(game.fgTotalPick)
        out.spreadProbability = game.homeAwaySpreadCoverProb ?? game.fgHomeCoverProb
        out.totalProbability = game.ouResultProb
        return out
    }

    private static func nba(_ game: NBAGame, signals: [NBASlateSignal]) -> Game {
        let start = HomeFeedFormat.instant(game.gameTime)
        var out = Game(
            sport: .nba, id: String(game.gameId),
            away: .init(name: game.awayTeam, abbr: game.awayAbbr), home: .init(name: game.homeTeam, abbr: game.homeAbbr),
            start: start, dateKey: day(game.gameDate)
        )
        out.awayML = game.awayMl
        out.homeML = game.homeMl
        out.homeSpread = game.homeSpread
        out.total = game.overLine
        out.fairHomeSpread = game.modelFairHomeSpread
        out.fairTotal = game.modelFairTotal
        out.homeWinProbability = game.homeAwayMlProb
        out.spreadProbability = game.homeAwaySpreadCoverProb
        out.totalProbability = game.ouResultProb
        // The pipeline shows a warm-up total as tracking, not as a bet.
        out.hidesTotal = game.totalTier?.lowercased() == "warmup"
        out.recordNotes = records(
            away: out.away, home: out.home,
            awayATS: game.awayAtsPct, homeATS: game.homeAtsPct, awayOver: game.awayOverPct, homeOver: game.homeOverPct
        )
        out.signals = signals.map { ($0.market, $0.side, $0.title) }
        return out
    }

    private static func ncaab(_ game: NCAABGame) -> Game {
        let start = HomeFeedFormat.instant(game.gameTime)
        var out = Game(
            sport: .ncaab, id: String(game.gameId),
            away: .init(name: game.awayTeam, abbr: game.awayTeamAbbrev ?? game.awayTeam, logoURL: game.awayTeamLogo),
            home: .init(name: game.homeTeam, abbr: game.homeTeamAbbrev ?? game.homeTeam, logoURL: game.homeTeamLogo),
            start: start, dateKey: day(game.gameDate)
        )
        out.awayML = game.awayMl
        out.homeML = game.homeMl
        out.homeSpread = game.homeSpread
        out.total = game.overLine
        out.fairHomeSpread = game.modelFairHomeSpread ?? game.predHomeMargin.map { -$0 }
        out.fairTotal = game.predTotalPoints
        out.homeWinProbability = game.homeAwayMlProb
        out.spreadProbability = game.homeAwaySpreadCoverProb
        out.totalProbability = game.ouResultProb
        return out
    }

    private static func mlb(_ game: MLBGame) -> Game {
        let start = HomeFeedFormat.instant(game.gameTimeEt)
        var out = Game(
            sport: .mlb, id: String(game.gamePk),
            away: .init(name: game.awayTeamName ?? game.awayTeam ?? game.awayAbbr, abbr: game.awayAbbr, logoURL: game.awayLogoUrl),
            home: .init(name: game.homeTeamName ?? game.homeTeam ?? game.homeAbbr, abbr: game.homeAbbr, logoURL: game.homeLogoUrl),
            start: start, dateKey: day(game.officialDate)
        )
        out.awayML = game.awayMl
        out.homeML = game.homeMl
        out.homeSpread = game.homeSpread
        out.total = game.totalLine
        out.fairTotal = game.ouFairTotal
        out.homeWinProbability = game.mlHomeWinProb
        out.publishedHomeEdge = game.homeMlEdgePct
        out.publishedAwayEdge = game.awayMlEdgePct
        out.publishedTotalSide = side(game.ouDirection)
        out.isOver = game.isPostponed == true || game.isCompleted == true
        return out
    }

    private static func records(
        away: HomePick.Team, home: HomePick.Team, awayATS: Double?, homeATS: Double?, awayOver: Double?, homeOver: Double?
    ) -> [HomePick.Market: [HomePick.Side: HomePick.Reason]] {
        func pct(_ value: Double?) -> Double? {
            guard let value, value.isFinite, value > 0 else { return nil }
            return value > 1 ? value / 100 : value
        }
        var out: [HomePick.Market: [HomePick.Side: HomePick.Reason]] = [:]
        if let value = pct(awayATS) { out[.spread, default: [:]][.away] = .init(away.abbr, "\(HomeFeedFormat.percent(value)) covers") }
        if let value = pct(homeATS) { out[.spread, default: [:]][.home] = .init(home.abbr, "\(HomeFeedFormat.percent(value)) covers") }
        // The team that leans further the pick's way speaks for the total.
        let overs = [(away, pct(awayOver)), (home, pct(homeOver))].compactMap { team, value in value.map { (team, $0) } }
        if let high = overs.max(by: { $0.1 < $1.1 }), high.1 > 0.5 {
            out[.total, default: [:]][.over] = .init(high.0.abbr, "\(HomeFeedFormat.percent(high.1)) overs")
        }
        if let low = overs.min(by: { $0.1 < $1.1 }), low.1 < 0.5 {
            out[.total, default: [:]][.under] = .init(low.0.abbr, "\(HomeFeedFormat.percent(1 - low.1)) unders")
        }
        return out
    }

    // MARK: - Build

    func build() -> [HomePick] {
        var picks = gameOrder.compactMap { games[$0] }.filter(isUpcoming).flatMap(gamePicks)
        if input.includesProps { picks += propPicks(Scope()) }

        var byId: [String: HomePick] = [:]
        var order: [String] = []
        for pick in picks {
            if let existing = byId[pick.id] {
                // Same pick from two sources: keep the better documented one.
                if pick.reasons.count > existing.reasons.count { byId[pick.id] = pick }
            } else {
                byId[pick.id] = pick
                order.append(pick.id)
            }
        }
        attachAgents(&byId, &order)
        return order.compactMap { byId[$0] }
    }

    private func isUpcoming(_ game: Game) -> Bool {
        !game.isOver && isUpcoming(start: game.start, dateKey: game.dateKey)
    }

    private func isUpcoming(start: Date?, dateKey: String) -> Bool {
        if let start { return start > input.now }
        return dateKey >= HomeFeedFormat.dateKey(input.now)
    }

    private func time(_ start: Date?, _ dateKey: String) -> String {
        start.map { HomeFeedFormat.timeLabel($0, now: input.now) } ?? HomeFeedFormat.dayLabel(dateKey, now: input.now)
    }

    private func gamePick(
        _ game: Game, _ market: HomePick.Market, _ side: HomePick.Side, line: Double?,
        title: String, price: Int?, strength: Double, reasons: [HomePick.Reason?], idSuffix: String = ""
    ) -> HomePick {
        HomePick(
            id: "\(Self.key(game.sport, game.id))|\(market.rawValue)|\(side.rawValue)\(idSuffix)",
            sport: game.sport, gameId: game.id, away: game.away, home: game.home,
            market: market, side: side, line: line, title: title, price: price,
            startsAt: game.start, dateKey: game.dateKey, timeLabel: time(game.start, game.dateKey),
            strength: strength, reasons: reasons.compactMap { $0 }
        )
    }

    private func gamePicks(_ game: Game) -> [HomePick] {
        [spreadPick(game), totalPick(game), moneylinePick(game)].compactMap { $0 }
    }

    private func spreadPick(_ game: Game) -> HomePick? {
        guard let homeSpread = game.homeSpread else { return nil }
        // Fair −6 against a posted −3.5 means the model likes the home side.
        let gap = game.fairHomeSpread.map { homeSpread - $0 }
        guard let side = game.publishedSpreadSide
            ?? gap.flatMap({ $0 == 0 ? nil : ($0 > 0 ? .home : .away) })
            ?? game.spreadProbability.map({ $0 >= 0.5 ? .home : .away }) else { return nil }
        // A published side that disagrees with its own number is not a pick we
        // can explain, so it stays off the list.
        if let gap, gap != 0, (gap > 0) != (side == .home) { return nil }
        guard let strength = strength(gap: gap, scale: Scale.spread(game.sport), probability: game.spreadProbability) else { return nil }
        let line = side == .home ? homeSpread : -homeSpread
        let team = side == .home ? game.home : game.away
        return gamePick(
            game, .spread, side, line: line,
            title: "\(Self.shortName(team, game.sport)) \(HomeFeedFormat.spread(line))",
            price: nil, strength: strength,
            reasons: [
                input.includesInsights ? game.fairHomeSpread.map { fair in
                    .init("Model \(HomeFeedFormat.spread(side == .home ? fair : -fair))", "\(HomeFeedFormat.number(abs(gap ?? 0))) pt gap")
                } : nil,
                consensusReason(game, .spread, side, line),
                insight(game, .spread, side),
                game.recordNotes[.spread]?[side],
            ]
        )
    }

    private func totalPick(_ game: Game) -> HomePick? {
        guard let total = game.total, !game.hidesTotal else { return nil }
        let gap = game.fairTotal.map { $0 - total }
        guard let side = game.publishedTotalSide
            ?? gap.flatMap({ $0 == 0 ? nil : ($0 > 0 ? .over : .under) })
            ?? game.totalProbability.map({ $0 >= 0.5 ? .over : .under }) else { return nil }
        if let gap, gap != 0, (gap > 0) != (side == .over) { return nil }
        guard let strength = strength(gap: gap, scale: Scale.total(game.sport), probability: game.totalProbability) else { return nil }
        let unit = game.sport == .mlb ? "runs" : "pts"
        return gamePick(
            game, .total, side, line: total,
            title: "\(side == .over ? "Over" : "Under") \(HomeFeedFormat.number(total))",
            price: nil, strength: strength,
            reasons: [
                game.fairTotal.map { fair in
                    .init("Model \(HomeFeedFormat.number(fair))", "\(HomeFeedFormat.number(abs(gap ?? 0))) \(unit) \((gap ?? 0) >= 0 ? "above" : "below")")
                },
                consensusReason(game, .total, side, total),
                insight(game, .total, side),
                game.recordNotes[.total]?[side],
            ]
        )
    }

    private func moneylinePick(_ game: Game) -> HomePick? {
        guard let probability = game.homeWinProbability, probability > 0, probability < 1 else {
            return publishedMoneylinePick(game)
        }
        let candidates: [(HomePick.Side, Int?, Double, Double?)] = [
            (.home, game.homeML, probability, game.publishedHomeEdge),
            (.away, game.awayML, 1 - probability, game.publishedAwayEdge),
        ]
        let best = candidates.compactMap { side, price, model, published -> (HomePick.Side, Int, Double, Double, Double)? in
            guard let price, price != 0 else { return nil }
            let implied = Self.implied(price)
            return (side, price, model, implied, published ?? (model - implied) * 100)
        }.max { $0.4 < $1.4 }
        guard let (side, price, model, implied, edge) = best, edge / Scale.moneyline >= Scale.minimum else { return nil }
        let team = side == .home ? game.home : game.away
        return gamePick(
            game, .moneyline, side, line: nil,
            title: "\(Self.shortName(team, game.sport)) ML", price: price, strength: edge / Scale.moneyline,
            reasons: [
                .init("Model \(HomeFeedFormat.percent(model))", "Price implies \(HomeFeedFormat.percent(implied))"),
                consensusReason(game, .moneyline, side, nil),
                insight(game, .moneyline, side),
            ]
        )
    }

    /// Baseball can publish an edge without a win probability.
    private func publishedMoneylinePick(_ game: Game) -> HomePick? {
        let sides: [(HomePick.Side, Int?, Double?)] = [(.home, game.homeML, game.publishedHomeEdge), (.away, game.awayML, game.publishedAwayEdge)]
        let best = sides.compactMap { side, price, edge in price.flatMap { p in edge.map { (side, p, $0) } } }.max { $0.2 < $1.2 }
        guard let (side, price, edge) = best, edge / Scale.moneyline >= Scale.minimum else { return nil }
        let team = side == .home ? game.home : game.away
        return gamePick(
            game, .moneyline, side, line: nil, title: "\(Self.shortName(team, game.sport)) ML",
            price: price, strength: edge / Scale.moneyline,
            reasons: [.init("Model edge", "+\(HomeFeedFormat.number(edge)) pts over price"), consensusReason(game, .moneyline, side, nil)]
        )
    }

    private func strength(gap: Double?, scale: Double, probability: Double?) -> Double? {
        let value = gap.map { abs($0) / scale } ?? probability.map { abs($0 - 0.5) * 2 }
        guard let value, value.isFinite, value >= Scale.minimum else { return nil }
        return value
    }

    static func implied(_ price: Int) -> Double {
        price < 0 ? Double(-price) / Double(-price + 100) : 100 / Double(price + 100)
    }

    // MARK: - Shared reasons

    /// Public agents on this exact side, from the slate the matchup cards read.
    private func consensusReason(_ game: Game, _ market: HomePick.Market, _ side: HomePick.Side, _ line: Double?) -> HomePick.Reason? {
        guard let consensus = input.consensus(game.sport, game.id), consensus.sideAgents > 1, consensus.marketAgents > 0,
              let parsed = Self.parse(selection: consensus.side, betType: nil, away: game.away, home: game.home, sport: game.sport),
              parsed.market == market, parsed.side == side, parsed.line == line else { return nil }
        return .init("\(consensus.sideAgents) of \(consensus.marketAgents)", "public agents agree")
    }

    /// A named signal or conviction tier behind this side. Paid insight.
    private func insight(_ game: Game, _ market: HomePick.Market, _ side: HomePick.Side) -> HomePick.Reason? {
        guard input.includesInsights else { return nil }
        if let play = game.conviction.first(where: { $0.group.lowercased() == market.rawValue }) {
            return .init(play.tier.capitalized, "conviction")
        }
        for signal in game.signals where BasketballSignalMarket.canonical(signal.market) == market.rawValue {
            let agrees = !BasketballSignalMarket.contradicts(
                side: signal.side, market: market.rawValue,
                modelLikesHome: market == .total ? nil : side == .home,
                modelLikesOver: market == .total ? side == .over : nil,
                homeName: game.home.name, awayName: game.away.name, homeAbbr: game.home.abbr, awayAbbr: game.away.abbr
            )
            if agrees, signal.side?.isEmpty == false { return .init("Signal", signal.title) }
        }
        return nil
    }

    // MARK: - Props

    private struct Scope {
        var market: String?
        var signalsOnly = false
        /// Picks need a clear side. Browsing does not.
        var needsLean = true
    }

    private func propPicks(_ scope: Scope) -> [HomePick] { mlbPropPicks(scope) + nflPropPicks(scope) + nbaPropPicks(scope) }

    private func propPick(
        game: Game?, prop: HomePick.Prop, side: HomePick.Side, line: Double?, isYesNo: Bool = false,
        price: Int?, strength: Double, reasons: [HomePick.Reason?]
    ) -> HomePick? {
        guard let game, isUpcoming(game) else { return nil }
        let number = line.map(HomeFeedFormat.number) ?? ""
        return HomePick(
            id: "\(game.sport.rawValue)|\(game.dateKey)|prop|\(HomeFeedFormat.fold(prop.playerName))|\(prop.marketKey)|\(side.rawValue)|\(number)",
            sport: game.sport, gameId: game.id, away: game.away, home: game.home,
            market: .prop, side: side, line: line,
            title: Self.propTitle(prop.playerName, side, isYesNo ? nil : line, prop.marketLabel), price: price,
            startsAt: game.start, dateKey: game.dateKey, timeLabel: time(game.start, game.dateKey),
            strength: strength, reasons: reasons.compactMap { $0 }, prop: prop
        )
    }

    /// `Brunson Over 26.5 points`. The last name is enough beside the teams.
    private static func propTitle(_ player: String, _ side: HomePick.Side, _ line: Double?, _ market: String) -> String {
        let suffixes: Set<String> = ["jr.", "jr", "sr.", "sr", "ii", "iii", "iv", "v"]
        var words = player.split(separator: " ").map(String.init)
        while words.count > 1, let last = words.last, suffixes.contains(last.lowercased()) { words.removeLast() }
        let name = words.count > 1 ? words.dropFirst().joined(separator: " ") : player
        let pick = side == .over ? "Over" : (side == .under ? "Under" : nil)
        return [name, pick, line.map(HomeFeedFormat.number), market.lowercased()].compactMap { $0 }.joined(separator: " ")
    }

    private static func lean(hits: Int, games: Int) -> (side: HomePick.Side, strength: Double)? {
        guard games >= minimumPropGames else { return nil }
        let rate = Double(hits) / Double(games)
        if rate >= propLean { return (.over, (rate - 0.5) * 2) }
        if rate <= 1 - propLean { return (.under, (0.5 - rate) * 2) }
        return nil
    }

    /// `8/10 over`. A row with no side states the over record, as the board does.
    private nonisolated static func split(_ hits: Int, _ games: Int, _ side: HomePick.Side) -> String {
        side == .under ? "\(games - hits)/\(games) under" : "\(hits)/\(games) over"
    }

    // MARK: - Which game a prop belongs to

    /// Props and games come from different feeds, which can disagree on team
    /// codes, on home and away, or on the date of a late start. The teams must
    /// match; among those, the same day wins, then a start within a day and a
    /// half. Two equally good games (a doubleheader) are left unmatched.
    private func resolveGame(
        _ sport: GamesStore.Sport, _ teamA: String, _ teamB: String, dateKey: String, start: Date?
    ) -> Game? {
        let wanted: Set<String> = [Self.code(teamA, sport), Self.code(teamB, sport)]
        guard wanted.count == 2, let candidates = gamesByTeams[sport]?[wanted] else { return nil }
        let sameDay = candidates.filter { $0.dateKey == dateKey }
        if sameDay.count == 1 { return sameDay[0] }
        let pool = sameDay.isEmpty ? candidates : sameDay
        if let anchor = start ?? HomeFeedFormat.day(dateKey)?.addingTimeInterval(12 * 3600) {
            let near = pool.compactMap { game -> (Game, TimeInterval)? in
                guard let time = game.start ?? HomeFeedFormat.day(game.dateKey)?.addingTimeInterval(12 * 3600) else { return nil }
                let gap = abs(time.timeIntervalSince(anchor))
                return gap <= 36 * 3600 ? (game, gap) : nil
            }.sorted { $0.1 < $1.1 }
            guard let best = near.first, near.count == 1 || near[1].1 > best.1 else { return nil }
            return best.0
        }
        return pool.count == 1 ? pool[0] : nil
    }

    /// The canonical fixture is available even when no side qualified for Picks.
    public struct PropGame {
        public let gameKey: String
        public let dateKey: String
        public let startsAt: Date?
        public let away: HomePick.Team
        public let home: HomePick.Team
        public var matchup: String { "\(away.abbr) @ \(home.abbr)" }
    }

    func propGame(_ sport: GamesStore.Sport, id: String, team: String, opponent: String,
                  date: String, time: String?) -> PropGame? {
        let start = HomeFeedFormat.instant(time)
        let day = date.isEmpty ? start.map(HomeFeedFormat.dateKey) ?? "" : String(date.prefix(10))
        // MLB must preserve the game_pk for doubleheaders.
        guard let game = games[Self.key(sport, id)] ?? (sport == .mlb ? nil :
            resolveGame(sport, team, opponent, dateKey: day, start: start)) else { return nil }
        return PropGame(gameKey: Self.key(sport, game.id), dateKey: game.dateKey, startsAt: game.start,
                        away: game.away, home: game.home)
    }

    /// One code per franchise, whichever feed spelled it.
    static func code(_ team: String, _ sport: GamesStore.Sport) -> String {
        let raw = team.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch sport {
        case .nfl: return NFLTeams.abbr(for: team).uppercased()
        case .nba: return nbaCodes[raw] ?? raw
        default: return raw
        }
    }

    private static let nbaCodes = [
        "GS": "GSW", "NY": "NYK", "SA": "SAS", "NO": "NOP", "NOR": "NOP", "UTAH": "UTA", "UTH": "UTA",
        "WSH": "WAS", "PHO": "PHX", "BRK": "BKN", "BK": "BKN", "CHO": "CHA", "PHL": "PHI",
    ]

    private func mlbGame(_ matchup: MLBPropMatchup) -> Game? {
        games[Self.key(.mlb, String(matchup.gamePk))]
            ?? resolveGame(.mlb, matchup.awayAbbr, matchup.homeAbbr, dateKey: String(matchup.officialDate.prefix(10)), start: HomeFeedFormat.instant(matchup.gameTimeEt))
    }

    private func nflGame(_ player: NFLPropPlayer) -> Game? {
        guard let team = player.team, let opponent = player.opponent else { return nil }
        return resolveGame(.nfl, team, opponent, dateKey: String(player.gameDate.prefix(10)), start: HomeFeedFormat.instant(player.kickoff))
    }

    private func nbaGame(_ row: NbaSlateProp) -> Game? {
        let away = row.awayAbbr?.isEmpty == false ? row.awayAbbr : row.team
        let home = row.homeAbbr?.isEmpty == false ? row.homeAbbr : row.opponent
        guard let away, let home else { return nil }
        return resolveGame(.nba, away, home, dateKey: String((row.gameDate ?? "").prefix(10)), start: HomeFeedFormat.instant(row.commenceTime))
    }

    /// Reuse the game badge even when the prop provider uses a different abbreviation.
    private static func playerTeam(_ team: String?, in game: Game?) -> HomePick.Team? {
        guard let game, let team, !team.isEmpty else { return nil }
        let key = code(team, game.sport)
        return [game.away, game.home].first {
            $0.name.caseInsensitiveCompare(team) == .orderedSame || code($0.abbr, game.sport) == key
        }
    }

    // MARK: - Baseball

    /// Rows by player and role. Home run lines are in the feed but not posted.
    private static func mlbPlayers(_ matchup: MLBPropMatchup) -> [[MLBPlayerPropRow]] {
        let groups = Dictionary(grouping: matchup.props.filter { $0.market != "batter_home_runs" }) { "\($0.playerId)-\($0.isPitcher)" }
        return groups.keys.sorted().compactMap { groups[$0] }
    }

    private func mlbPropPicks(_ scope: Scope) -> [HomePick] {
        // Baseball props carry no published signal.
        if scope.signalsOnly { return [] }
        return input.mlbProps.flatMap { matchup -> [HomePick] in
            guard let game = mlbGame(matchup) else { return [] }
            // The MLB ladder has no team field. Use the starters and lineup for this
            // specific game, leaving the badge off when the player isn't listed.
            let away = Set(matchup.awayLineup.map(\.playerId) + [matchup.awayStarter.pitcherId])
            let home = Set(matchup.homeLineup.map(\.playerId) + [matchup.homeStarter.pitcherId])
            func team(_ id: Int) -> HomePick.Team? {
                guard id > 0, away.contains(id) != home.contains(id) else { return nil }
                return away.contains(id) ? game.away : game.home
            }
            // One headline per player and role.
            return Self.mlbPlayers(matchup).compactMap { rows -> HomePick? in
                let strikeouts = rows.filter { $0.market == "pitcher_strikeouts" }
                guard let headline = scope.market.map({ MLBPlayerProps.pickHeadlineProp(rows, market: $0) })
                    ?? MLBPlayerProps.pickHeadlineProp(strikeouts.isEmpty ? rows : strikeouts) else { return nil }
                let row = headline.row, at = headline.computed
                let lean = Self.lean(hits: at.l10.over, games: at.l10.games)
                let side = lean?.side ?? .undecided
                let price = side == .over ? at.overOdds : (side == .under ? at.underOdds : nil)
                if scope.needsLean, lean == nil || price == nil { return nil }
                let recent = row.games.prefix(10).map(\.v)
                func reason(_ split: MLBPropHitSplit?, _ label: String) -> HomePick.Reason? {
                    guard let split, split.games >= 3 else { return nil }
                    return .init(Self.split(split.over, split.games, side), label)
                }
                return propPick(
                    game: game,
                    prop: .init(
                        playerId: String(row.playerId), playerName: row.playerName, marketKey: row.market,
                        marketLabel: MLBPlayerProps.marketLabel(row.market), team: team(row.playerId),
                        headshotURL: row.playerId > 0 ? MLBPlayerProps.headshotURL(row.playerId) : nil
                    ),
                    side: side, line: at.line, price: price, strength: lean?.strength ?? 0,
                    reasons: [
                        at.l10.games > 0 ? .init(
                            Self.split(at.l10.over, at.l10.games, side),
                            recent.isEmpty ? "last \(at.l10.games)" : "\(HomeFeedFormat.number(recent.reduce(0, +) / Double(recent.count))) avg"
                        ) : nil,
                        reason(at.season, "this season"),
                        reason(at.contextualDayNight, row.gameIsDay ? "in day games" : "in night games"),
                        reason(at.contextualArchetype, "vs this pitcher type"),
                    ]
                )
            }
        }
    }

    // MARK: - Football

    private func nflPropPicks(_ scope: Scope) -> [HomePick] {
        let spotlight = Dictionary(input.nflSpotlight.map { ("\($0.playerId):\($0.market)", $0) }, uniquingKeysWith: { first, _ in first })
        let players = Dictionary(input.nflPropPlayers.compactMap { player in player.playerId.map { ($0, player) } }, uniquingKeysWith: { first, _ in first })

        // Published sides first: the board's Spotlight picks and unanimous leans.
        let published = input.nflBoard.compactMap { row -> HomePick? in
            if let market = scope.market, row.marketKey != market { return nil }
            guard let badge = row.badge, let side = Self.side(row.side), side == .over || side == .under,
                  let team = row.team, let opponent = row.opponent else { return nil }
            let start = HomeFeedFormat.instant(row.kickoff)
            let dateKey = start.map(HomeFeedFormat.dateKey) ?? String(players[row.playerId]?.gameDate.prefix(10) ?? "")
            let market = players[row.playerId]?.markets.first { $0.market == row.marketKey }
            let pick = spotlight["\(row.playerId):\(row.marketKey)"]
            let game = resolveGame(.nfl, team, opponent, dateKey: dateKey, start: start)
            let portrait = row.headshotUrl ?? players[row.playerId]?.headshotUrl ?? NFLTeams.headshotUrl(playerId: row.playerId)
            return propPick(
                game: game,
                prop: .init(playerId: row.playerId, playerName: row.name, marketKey: row.marketKey, marketLabel: row.marketLabel,
                            hasSignal: true, team: Self.playerTeam(team, in: game), headshotURL: portrait),
                side: side, line: row.bookLine ?? row.line, price: row.bookPrice.map { Int($0.rounded()) },
                strength: badge == "Spotlight" ? 0.9 : 0.6,
                reasons: [pick?.nFor.map { .init("\(badge) pick", "\($0) factors for it") } ?? .init(badge, badge == "Lean" ? "every factor agrees" : "WagerProof pick")]
                    + nflReasons(market, side)
            )
        }

        let trends = input.nflPropPlayers.compactMap { player -> HomePick? in
            var markets = player.markets
            if let key = scope.market { markets = markets.filter { $0.market == key } }
            if scope.signalsOnly { markets = markets.filter { !$0.flags.isEmpty } }
            // The strongest market on its posted-price record.
            let leaning = markets.compactMap { market -> (market: NFLPropMarket, side: HomePick.Side, strength: Double)? in
                guard market.closeLine != nil, !market.isYesNo else { return nil }
                let record = market.l10Hits
                return Self.lean(hits: record.hits, games: record.n).map { (market, $0.side, $0.strength) }
            }.max { $0.strength < $1.strength }
            let best = leaning ?? (scope.needsLean ? nil : (markets.first { $0.closeLine != nil } ?? markets.first).map { ($0, .undecided, 0) })
            guard let best else { return nil }
            let market = best.market
            let quote = best.side == .under ? market.bestUnder : market.bestOver
            let posted = best.side == .under ? market.underPrice : market.overPrice
            let game = nflGame(player)
            return propPick(
                game: game,
                prop: .init(
                    playerId: player.playerId ?? player.playerName, playerName: player.playerName, marketKey: market.market,
                    marketLabel: market.label, hasSignal: !market.flags.isEmpty,
                    team: Self.playerTeam(player.team, in: game),
                    headshotURL: player.headshotUrl ?? NFLTeams.headshotUrl(playerId: player.playerId)
                ),
                side: best.side,
                line: best.side == .undecided || quote.price == nil ? market.closeLine : (quote.line ?? market.closeLine),
                isYesNo: market.isYesNo,
                // An anytime touchdown has one price. A line with no side has two.
                price: best.side == .undecided && !market.isYesNo ? nil : (quote.price ?? posted),
                strength: best.strength, reasons: nflReasons(market, best.side)
            )
        }
        // One row per player and market. The published pick wins.
        var seen = Set<String>()
        return (published + trends).filter { seen.insert("\($0.prop?.playerId ?? "")|\($0.prop?.marketKey ?? "")").inserted }
    }

    private func nflReasons(_ market: NFLPropMarket?, _ side: HomePick.Side) -> [HomePick.Reason?] {
        guard let market else { return [] }
        let record = market.l10Hits
        if market.isYesNo {
            return [record.n > 0 ? .init("\(record.hits)/\(record.n)", "scored a touchdown") : nil]
        }
        return [
            record.n > 0 ? .init(Self.split(record.hits, record.n, side), market.l10Avg.map { "\(HomeFeedFormat.number($0)) avg" } ?? "last \(record.n)") : nil,
            NFLPropSignalDefinitions.resolve(market.flags).first.map { .init("Signal", $0.displayName) },
            market.l5Avg.map { .init("Last 5", "\(HomeFeedFormat.number($0)) avg") },
            market.sznAvg.map { .init("Season", "\(HomeFeedFormat.number($0)) avg") },
        ]
    }

    // MARK: - Basketball

    private func nbaPropPicks(_ scope: Scope) -> [HomePick] {
        let names = NbaPropCopy.athleteNames(input.nbaProps)
        let rows = input.nbaProps.filter { row in
            !row.isOut && row.line != nil && (scope.market == nil || row.market == scope.market) && (!scope.signalsOnly || !row.flags.isEmpty)
        }
        // One row per player: the strongest market, with a signalled one ahead.
        let groups = Dictionary(grouping: rows) { "\($0.gameKey)|\($0.athleteId)" }
        return groups.keys.sorted().compactMap { key -> HomePick? in
            let options = (groups[key] ?? []).compactMap { row -> (NbaSlateProp, HomePick.Side, Double, NbaRecentForm)? in
                let form = NbaPropCopy.recentForm(row)
                let trend = Self.lean(hits: form.hits, games: form.games)
                if let signalled = NbaPropCopy.pickSide(row, defs: input.nbaPropDefs) {
                    let side: HomePick.Side = signalled == .over ? .over : .under
                    return (row, side, trend?.side == side ? max(0.6, trend?.strength ?? 0) : 0.5, form)
                }
                if let trend { return (row, trend.side, trend.strength, form) }
                return scope.needsLean ? nil : (row, .undecided, 0, form)
            }
            guard let (row, side, strength, form) = options.max(by: { $0.2 < $1.2 }), let player = row.playerName, let market = row.market else { return nil }
            let signal = NbaPropCopy.signalLines(row, defs: input.nbaPropDefs, names: names).first
            let game = nbaGame(row)
            return propPick(
                game: game,
                prop: .init(
                    playerId: row.athleteId, playerName: player, marketKey: market, marketLabel: row.marketLabel ?? market,
                    sourceRowId: row.id, hasSignal: !row.flags.isEmpty,
                    team: Self.playerTeam(row.team, in: game), headshotURL: row.headshotURL
                ),
                side: side, line: row.line,
                price: side == .undecided ? nil : (side == .over ? row.overPrice : row.underPrice).map { Int($0.rounded()) }, strength: strength,
                reasons: [
                    form.games > 0 ? .init(Self.split(form.hits, form.games, side), row.l10Avg.map { "\(HomeFeedFormat.number($0)) avg" } ?? "last \(form.games)") : nil,
                    signal.map { .init("Signal", $0) },
                    row.l5Avg.map { .init("Last 5", "\(HomeFeedFormat.number($0)) avg") },
                    row.sznAvg.map { .init("Season", "\(HomeFeedFormat.number($0)) avg") },
                ]
            )
        }
    }

    // MARK: - The whole prop slate

    public func propSlate() -> PropSlate {
        var slate = PropSlate()
        guard input.includesProps else { return slate }
        var labels: [String: (label: String, players: Int)] = [:]

        /// Counts one player once per market, or as unmatched when no game fits.
        func add(_ sport: GamesStore.Sport, _ game: Game?, dateKey: String, start: Date?, markets: [(key: String, label: String)], hasSignal: Bool) {
            guard let game else {
                if !markets.isEmpty, isUpcoming(start: start, dateKey: dateKey) { slate.unmatched[sport, default: 0] += 1 }
                return
            }
            guard isUpcoming(game), !markets.isEmpty else { return }
            slate.sports.insert(sport)
            slate.hasSignals = slate.hasSignals || hasSignal
            for market in markets { labels[market.key] = (market.label, (labels[market.key]?.players ?? 0) + 1) }
        }

        for matchup in input.mlbProps {
            let game = mlbGame(matchup)
            for rows in Self.mlbPlayers(matchup) {
                add(.mlb, game, dateKey: String(matchup.officialDate.prefix(10)), start: HomeFeedFormat.instant(matchup.gameTimeEt),
                    markets: rows.map { ($0.market, MLBPlayerProps.marketLabel($0.market)) }, hasSignal: false)
            }
        }
        let publishedPlayers = Set(input.nflBoard.filter { $0.badge != nil }.map(\.playerId))
        for player in input.nflPropPlayers {
            add(.nfl, nflGame(player), dateKey: String(player.gameDate.prefix(10)), start: HomeFeedFormat.instant(player.kickoff),
                markets: player.markets.map { ($0.market, $0.label) },
                hasSignal: !player.allFlags.isEmpty || player.playerId.map(publishedPlayers.contains) == true)
        }
        let athletes = Dictionary(grouping: input.nbaProps.filter { !$0.isOut && $0.line != nil && $0.playerName != nil }) { "\($0.gameKey)|\($0.athleteId)" }
        for rows in athletes.values {
            guard let first = rows.first else { continue }
            add(.nba, nbaGame(first), dateKey: String((first.gameDate ?? "").prefix(10)), start: HomeFeedFormat.instant(first.commenceTime),
                markets: rows.compactMap { row in row.market.map { ($0, row.marketLabel ?? $0) } }, hasSignal: rows.contains { !$0.flags.isEmpty })
        }
        slate.markets = labels.map { PropMarket(key: $0.key, label: $0.value.label, players: $0.value.players) }
            .sorted { $0.players == $1.players ? $0.key < $1.key : $0.players > $1.players }
        return slate
    }

    /// The board player WagerBot's `prop_id` points at. Ids join a player id and
    /// a market (`2026-12-22|3917376|player_points`, `00-0034857:player_pass_yds`).
    /// Nil when nothing on the loaded slate fits.
    func player(propId: String) -> (name: String, sport: GamesStore.Sport, market: String?)? {
        let parts = Set(propId.split(whereSeparator: { "|:/, ".contains($0) }).map { $0.lowercased() })
        let whole = propId.lowercased(), folded = HomeFeedFormat.fold(propId)
        func market(_ keys: [String]) -> String? { keys.first { parts.contains($0.lowercased()) || whole.hasSuffix($0.lowercased()) } }
        func names(_ id: String?, _ name: String) -> Bool {
            if let id = id?.lowercased(), !id.isEmpty, parts.contains(id) || whole.hasPrefix("\(id)-") { return true }
            return !name.isEmpty && folded.contains(HomeFeedFormat.fold(name))
        }
        if let player = input.nflPropPlayers.first(where: { names($0.playerId, $0.playerName) }) {
            return (player.playerName, .nfl, market(player.markets.map(\.market)))
        }
        if let row = input.nbaProps.first(where: { names($0.athleteId, $0.playerName ?? "") }), let name = row.playerName {
            return (name, .nba, market(input.nbaProps.filter { $0.athleteId == row.athleteId }.compactMap(\.market)))
        }
        let batters = input.mlbProps.flatMap(\.props)
        if let row = batters.first(where: { names(String($0.playerId), $0.playerName) }) {
            return (row.playerName, .mlb, market(batters.filter { $0.playerId == row.playerId }.map(\.market)))
        }
        return nil
    }

    // MARK: - The user's own agents

    struct Selection: Equatable {
        let market: HomePick.Market
        let side: HomePick.Side
        let line: Double?
    }

    /// Reads "Bills -1.5", "Over 48.5" or "Yankees ML -120". Returns nil when
    /// the side is not clear, so an unclear pick never shows as agreement.
    static func parse(
        selection: String, betType: String?, away: HomePick.Team, home: HomePick.Team, sport: GamesStore.Sport
    ) -> Selection? {
        let text = HomeFeedFormat.fold(selection.replacingOccurrences(of: "−", with: "-"))
        if text.range(of: #"\b(f5|1h|h1|1st half|first half)\b"#, options: .regularExpression) != nil { return nil }
        if let match = text.range(of: #"^(over|under)\s*\d+(\.\d+)?"#, options: .regularExpression) {
            let part = text[match]
            guard betType == nil || betType == "total",
                  let line = Double(part.drop { !$0.isNumber }) else { return nil }
            return Selection(market: .total, side: part.hasPrefix("over") ? .over : .under, line: line)
        }
        let isHome = names(home, sport).contains { mentions($0, in: text) }
        let isAway = names(away, sport).contains { mentions($0, in: text) }
        guard isHome != isAway else { return nil }
        let side: HomePick.Side = isHome ? .home : .away
        let number = text.range(of: #"[+-]\d+(\.\d+)?(?!\d)"#, options: .regularExpression).flatMap { Double(text[$0]) }
        let isPickEm = text.range(of: #"\bpk\b|pick'?em"#, options: .regularExpression) != nil
        switch betType {
        case "moneyline": return Selection(market: .moneyline, side: side, line: nil)
        case "spread": return (number ?? (isPickEm ? 0 : nil)).map { Selection(market: .spread, side: side, line: $0) }
        case nil:
            // American odds start at 100, which no point spread reaches.
            if let number, abs(number) < 100 { return Selection(market: .spread, side: side, line: number) }
            return Selection(market: .moneyline, side: side, line: nil)
        default: return nil
        }
    }

    private static func names(_ team: HomePick.Team, _ sport: GamesStore.Sport) -> [String] {
        [team.name, team.abbr, nickname(team.name, sport)].compactMap { $0 }.map(HomeFeedFormat.fold).filter { !$0.isEmpty }
    }

    private static func mentions(_ name: String, in text: String) -> Bool {
        text.range(of: "(?<![a-z0-9])\(NSRegularExpression.escapedPattern(for: name))(?![a-z0-9])", options: .regularExpression) != nil
    }

    private func attachAgents(_ byId: inout [String: HomePick], _ order: inout [String]) {
        let agents = Dictionary(input.agents.map { row in
            (row.agent.id.lowercased(), HomePick.AgentRef(
                id: row.agent.id, name: row.agent.name, color: row.agent.avatarColor, spriteIndex: row.agent.spriteIndexOverride
            ))
        }, uniquingKeysWith: { first, _ in first })

        func attach(_ agent: HomePick.AgentRef, odds: Int?, to id: String) {
            guard var pick = byId[id], !pick.agents.contains(where: { $0.id == agent.id }) else { return }
            // Some model rows supply a line without a price. Only an exact
            // match may contribute its ticket odds, never override a live quote.
            if pick.price == nil { pick.price = odds }
            var agent = agent
            agent.insights = AgentInsight.options(title: pick.title, factors: agent.factors, reason: agent.explanation)
            pick.agents.append(agent)
            byId[id] = pick
        }

        let streaks = Dictionary(input.agents.map { ($0.agent.id.lowercased(), $0.performance?.currentStreak ?? 0) },
                                 uniquingKeysWith: { first, _ in first })
        for pick in input.agentPicks where pick.result == .pending {
            guard var agent = agents[pick.avatarId.lowercased()], let sport = GamesStore.Sport(rawValue: pick.sport.rawValue),
                  let game = games[Self.key(sport, pick.gameId)], isUpcoming(game) else { continue }
            // Keep the summary tied to this exact ticket, including its line and side.
            agent.confidence = pick.confidence
            agent.streak = streaks[agent.id.lowercased()] ?? 0
            agent.factors = (pick.keyFactors ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            agent.explanation = pick.reasoningText.trimmingCharacters(in: .whitespacesAndNewlines)
            agent.rationale = agent.factors.first ?? agent.explanation
            let isFullGame = ["", "full"].contains((pick.period ?? "").lowercased())
            let confidence = HomePick.Reason(agent.name, "\(pick.confidence)/5 confidence")
            let odds = pick.odds.flatMap { Int($0.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "+", with: "").trimmingCharacters(in: .whitespaces)) }

            if pick.betType == "prop" {
                guard input.includesProps, let player = pick.propPlayer, let market = pick.propMarket, let line = pick.propLine,
                      let side = Self.side(pick.propDirection) else { continue }
                let same = order.first { id in
                    guard let row = byId[id], let prop = row.prop else { return false }
                    return row.sport == sport && row.gameId == game.id && prop.marketKey == market && row.side == side && row.line == line
                        && HomeFeedFormat.fold(prop.playerName) == HomeFeedFormat.fold(player)
                }
                if let same { attach(agent, odds: odds, to: same); continue }
                let source = propSource(game, player: player, market: market)
                guard let prop = source, var row = propPick(
                    game: game, prop: prop, side: side, line: line, price: odds, strength: Scale.minimum, reasons: [confidence]
                ) else { continue }
                if byId[row.id] == nil {
                    agent.insights = AgentInsight.options(title: row.title, factors: agent.factors, reason: agent.explanation)
                    row.agents = [agent]
                    byId[row.id] = row
                    order.append(row.id)
                } else {
                    attach(agent, odds: odds, to: row.id)
                }
                continue
            }

            let parsed = isFullGame
                ? Self.parse(selection: pick.pickSelection, betType: pick.betType, away: game.away, home: game.home, sport: sport) : nil
            if let parsed {
                let current = "\(Self.key(sport, game.id))|\(parsed.market.rawValue)|\(parsed.side.rawValue)"
                if let row = byId[current] {
                    if row.line == parsed.line {
                        attach(agent, odds: odds, to: current)
                    } else if let old = parsed.line {
                        // Same side at an older number. Say so instead of
                        // showing the agent's face on a pick it did not make.
                        let text = parsed.market == .spread ? HomeFeedFormat.spread(old) : HomeFeedFormat.number(old)
                        byId[current]?.appendReason(.init(agent.name, "took it at \(text)"))
                    }
                    continue
                }
            }
            // First-half, first-five and team totals keep the agent's own words.
            guard let market = parsed?.market ?? (pick.betType == "team_total" ? .total : HomePick.Market(rawValue: pick.betType)),
                  let side = parsed?.side ?? Self.looseSide(pick.pickSelection, game), !pick.pickSelection.isEmpty else { continue }
            let title = parsed.map { Self.title($0, game) } ?? HomeFeedFormat.periodTitle(pick.pickSelection, period: pick.period)
            let suffix = parsed == nil ? "|\(HomeFeedFormat.fold(title))" : ""
            let row = gamePick(
                game, market, side, line: parsed?.line, title: title, price: odds, strength: Scale.minimum,
                reasons: [confidence], idSuffix: suffix
            )
            if byId[row.id] == nil {
                byId[row.id] = row
                order.append(row.id)
            }
            attach(agent, odds: odds, to: row.id)
        }
        // Only compare exact, full-game markets. Loose period/team-total titles
        // and alternate lines can both win, even with opposite directions.
        for id in order {
            guard var row = byId[id], !row.agents.isEmpty else { continue }
            let opposite: HomePick.Side
            switch row.side {
            case .away: opposite = .home
            case .home: opposite = .away
            case .over: opposite = .under
            case .under: opposite = .over
            case .undecided: continue
            }
            let peerID: String
            if row.market == .prop {
                guard let line = row.line, let prop = row.prop else { continue }
                peerID = "\(row.sport.rawValue)|\(row.dateKey)|prop|\(HomeFeedFormat.fold(prop.playerName))|\(prop.marketKey)|\(opposite.rawValue)|\(HomeFeedFormat.number(line))"
            } else {
                let prefix = "\(Self.key(row.sport, row.gameId))|\(row.market.rawValue)|"
                guard id == prefix + row.side.rawValue else { continue }
                peerID = prefix + opposite.rawValue
            }
            guard let peer = byId[peerID], peer.gameId == row.gameId,
                  peer.prop?.playerId == row.prop?.playerId, !peer.agents.isEmpty,
                  row.market == .moneyline || (row.line != nil && peer.line == (row.market == .spread ? row.line.map { -$0 } : row.line)) else { continue }
            for index in row.agents.indices {
                let me = row.agents[index].id
                row.agents[index].opponents = peer.agents.filter { $0.id != me }.map(HomePick.Peer.init)
            }
            byId[id] = row
        }
    }

    private static func title(_ selection: Selection, _ game: Game) -> String {
        let team = shortName(selection.side == .home ? game.home : game.away, game.sport)
        switch selection.market {
        case .spread: return "\(team) \(HomeFeedFormat.spread(selection.line ?? 0))"
        case .moneyline: return "\(team) ML"
        default: return "\(selection.side == .over ? "Over" : "Under") \(HomeFeedFormat.number(selection.line ?? 0))"
        }
    }

    private static func looseSide(_ text: String, _ game: Game) -> HomePick.Side? {
        let folded = HomeFeedFormat.fold(text)
        if let total = side(text), total == .over || total == .under { return total }
        let home = names(game.home, game.sport).contains { mentions($0, in: folded) }
        let away = names(game.away, game.sport).contains { mentions($0, in: folded) }
        return home == away ? nil : (home ? .home : .away)
    }

    /// The board entry an agent's prop refers to. Without one there is no prop
    /// page to open, so the row would be a dead end.
    private func propSource(_ game: Game, player: String, market: String) -> HomePick.Prop? {
        let name = HomeFeedFormat.fold(player)
        switch game.sport {
        case .nfl:
            guard let match = input.nflPropPlayers.first(where: { HomeFeedFormat.fold($0.playerName) == name }),
                  let row = match.markets.first(where: { $0.market == market }) else { return nil }
            return .init(playerId: match.playerId ?? match.playerName, playerName: match.playerName, marketKey: market, marketLabel: row.label,
                         team: Self.playerTeam(match.team, in: game),
                         headshotURL: match.headshotUrl ?? NFLTeams.headshotUrl(playerId: match.playerId))
        case .nba:
            guard let row = input.nbaProps.first(where: {
                $0.market == market && HomeFeedFormat.fold($0.playerName ?? "") == name && nbaGame($0)?.dateKey == game.dateKey
            }) else { return nil }
            return .init(playerId: row.athleteId, playerName: row.playerName ?? player, marketKey: market, marketLabel: row.marketLabel ?? market,
                         sourceRowId: row.id, team: Self.playerTeam(row.team, in: game), headshotURL: row.headshotURL)
        default:
            return nil
        }
    }

    // MARK: - Team names

    /// "Celtics", "Trail Blazers". Schools and unknown names stay as they are.
    static func shortName(_ team: HomePick.Team, _ sport: GamesStore.Sport) -> String { nickname(team.name, sport) ?? team.name }

    static func nickname(_ name: String, _ sport: GamesStore.Sport) -> String? {
        switch sport {
        case .nfl: return NFLTeams.nickname(for: name)
        case .nba: return nbaNicknames.first { name == $0 || name.hasSuffix(" \($0)") }
        case .mlb: return mlbNicknames.first { name == $0 || name.hasSuffix(" \($0)") }
        case .cfb, .ncaab: return nil
        }
    }

    private static let nbaNicknames = [
        "Trail Blazers", "76ers", "Bucks", "Bulls", "Cavaliers", "Celtics", "Clippers", "Grizzlies", "Hawks", "Heat", "Hornets",
        "Jazz", "Kings", "Knicks", "Lakers", "Magic", "Mavericks", "Nets", "Nuggets", "Pacers", "Pelicans", "Pistons", "Raptors",
        "Rockets", "Spurs", "Suns", "Thunder", "Timberwolves", "Warriors", "Wizards",
    ]
    private static let mlbNicknames = [
        "Blue Jays", "Red Sox", "White Sox", "Angels", "Astros", "Athletics", "Braves", "Brewers", "Cardinals", "Cubs", "Diamondbacks",
        "Dodgers", "Giants", "Guardians", "Mariners", "Marlins", "Mets", "Nationals", "Orioles", "Padres", "Phillies", "Pirates",
        "Rangers", "Rays", "Reds", "Rockies", "Royals", "Tigers", "Twins", "Yankees",
    ]
}
