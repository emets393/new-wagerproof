import Foundation
import WagerproofModels
import WagerproofStores

// Turns a feed row or an agent's ticket into the same saved bet.

extension WatchlistPick {
    private static let touchdown = "player_anytime_td"

    private static func gameID(_ gameKey: String, _ market: Market, _ side: Side, _ line: Double?) -> String {
        "\(gameKey)|\(market.rawValue)|\(side.rawValue)|\(number(line))"
    }
    private static func propID(_ gameKey: String, _ propKey: String, _ side: Side, _ line: Double?) -> String {
        "\(gameKey)|prop|\(propKey)|\(side.rawValue)|\(number(line))"
    }
    private static func customID(_ gameKey: String, _ words: String) -> String {
        "\(gameKey)|custom|\(HomeFeedFormat.fold(words))"
    }
    /// −0 and 0 are the same line.
    private static func number(_ line: Double?) -> String { line.map { $0 == 0 ? "0.0" : "\($0)" } ?? "" }

    // MARK: - Home feed

    /// The feed adds the agent's own words to the id of a row it could not read
    /// as a full-game line.
    private static func words(_ pick: HomePick) -> String? {
        guard pick.prop == nil else { return nil }
        let base = "\(pick.gameKey)|\(pick.market.rawValue)|\(pick.side.rawValue)|"
        return pick.id.hasPrefix(base) ? String(pick.id.dropFirst(base.count)) : nil
    }

    private static func bet(_ pick: HomePick) -> (id: String, market: Market, side: Side, line: Double?, propKey: String?) {
        let side = Side(rawValue: pick.side.rawValue) ?? .undecided
        if let prop = pick.prop {
            let key = "\(HomeFeedFormat.fold(prop.playerName))|\(prop.marketKey)"
            // An anytime touchdown is a yes, whichever way the row words it.
            let isTouchdown = prop.marketKey == touchdown
            let propSide: Side = isTouchdown && side != .under ? .over : side
            let line = isTouchdown ? nil : pick.line
            return (propID(pick.gameKey, key, propSide, line), .prop, propSide, line, key)
        }
        if let words = words(pick) { return (customID(pick.gameKey, words), .custom, side, nil, nil) }
        let market = Market(rawValue: pick.market.rawValue) ?? .custom
        let line = market == .moneyline ? nil : pick.line
        return (gameID(pick.gameKey, market, side, line), market, side, line, nil)
    }

    static func id(_ pick: HomePick) -> String { bet(pick).id }

    init(_ pick: HomePick, priceAt: Date?) {
        let bet = Self.bet(pick), price = Self.valid(pick.price)
        self.init(
            id: bet.id, sport: pick.sport.rawValue, sportLabel: pick.sport.label, gameKey: pick.gameKey,
            market: bet.market, side: bet.side, line: bet.line, propKey: bet.propKey, title: pick.title, matchup: pick.matchup,
            away: Team(pick.away), home: Team(pick.home), price: price, savedPrice: price,
            priceAt: price == nil ? nil : priceAt ?? Date(), startsAt: pick.startsAt, dateKey: pick.dateKey, savedAt: Date()
        )
    }

    // MARK: - Agent tickets

    /// The bets on a ticket that can still be saved. A parlay gives its legs.
    @MainActor
    static func from(_ item: AgentBetItem, feed: HomeFeedStore?, games: GamesStore?) -> [WatchlistPick] {
        let now = Date(), today = HomeFeedFormat.dateKey(now)
        let legs: [Leg]
        switch item {
        case .pick(let p):
            legs = [Leg(gameId: p.gameId, sport: p.sport, matchup: p.matchup, gameDate: p.gameDate, betType: p.betType,
                        period: p.period, selection: HomeFeedFormat.periodTitle(p.pickSelection, period: p.period), odds: p.odds, player: p.propPlayer, propMarket: p.propMarket,
                        propLine: p.propLine, direction: p.propDirection, result: p.result, createdAt: p.createdAt)]
        case .parlay(let ticket):
            legs = ticket.legs.map { p in
                Leg(gameId: p.gameId, sport: p.sport, matchup: p.matchup, gameDate: p.gameDate, betType: p.betType,
                    period: p.period, selection: HomeFeedFormat.periodTitle(p.pickSelection, period: p.period), odds: p.odds, player: p.propPlayer, propMarket: p.propMarket,
                    propLine: p.propLine, direction: p.propDirection, result: p.legResult, createdAt: ticket.createdAt)
            }
        }
        guard item.result == .pending else { return [] }
        return legs.filter { $0.result == .pending && !$0.selection.isEmpty }
            .map { $0.saved(feed: feed, games: games, now: now) }
            .filter { !$0.hasStarted(now: now, today: today) }
    }

    private struct Leg {
        let gameId: String, sport: AgentSport, matchup: String, gameDate: String, betType: String
        let period: String?, selection: String, odds: String?, player: String?, propMarket: String?
        let propLine: Double?, direction: String?, result: AgentPick.PickResultStatus, createdAt: String

        @MainActor
        func saved(feed: HomeFeedStore?, games: GamesStore?, now: Date) -> WatchlistPick {
            let league = GamesStore.Sport(rawValue: sport.rawValue) ?? .nfl
            let gameKey = HomeFeedStore.gameKey(league, gameId)
            // The feed knows the kickoff and full team names; a ticket does not.
            let rows = feed?.picks.filter { $0.gameKey == gameKey } ?? []
            let names = PickTicketFormat.splitMatchup(matchup)
            func team(_ index: Int) -> Team? {
                guard names.count == 2 else { return nil }
                return Team(name: names[index], abbr: PickTicketFormat.teamCode(names[index], sport: sport), logoURL: nil)
            }
            let away = rows.first.map { Team($0.away) } ?? team(0)
            let home = rows.first.map { Team($0.home) } ?? team(1)
            let bet = read(gameKey: gameKey, away: away, home: home)
            let row = rows.first { WatchlistPick.id($0) == bet.id }
            let live = WatchlistPick.valid(row?.price)
            let price = live ?? WatchlistPick.price(odds)
            // A ticket's price is as old as the ticket.
            let priceAt = live != nil ? games?.lastFetched[league] ?? now : HomeFeedFormat.instant(createdAt)
            return WatchlistPick(
                id: bet.id, sport: sport.rawValue, sportLabel: sport.label, gameKey: gameKey,
                market: bet.market, side: bet.side, line: bet.line, propKey: bet.propKey, title: row?.title ?? selection,
                matchup: away.flatMap { a in home.map { "\(a.abbr) @ \($0.abbr)" } } ?? matchup,
                away: away, home: home, price: price, savedPrice: price, priceAt: price == nil ? nil : priceAt,
                startsAt: rows.first?.startsAt,
                dateKey: rows.first?.dateKey ?? HomeFeedFormat.instant(gameDate).map(HomeFeedFormat.dateKey) ?? String(gameDate.prefix(10)),
                savedAt: now
            )
        }

        /// The same reading the feed uses. An unclear bet keeps the agent's words
        /// rather than being guessed into a market it may not be.
        private func read(gameKey: String, away: Team?, home: Team?)
            -> (id: String, market: Market, side: Side, line: Double?, propKey: String?) {
            let text = HomeFeedFormat.fold(selection.replacingOccurrences(of: "−", with: "-"))
            var customSide = Side.home
            if text.range(of: #"\b(1h|h1|1st half|first half)\b"#, options: .regularExpression) != nil {
                if text.contains("over") { customSide = .over }
                else if text.contains("under") { customSide = .under }
                else if let away, let home, mentions(away, unlike: home, in: text) { customSide = .away }
            }
            let custom = (id: customID(gameKey, selection), market: Market.custom, side: customSide, line: Double?.none, propKey: String?.none)
            let kind = betType.lowercased().replacingOccurrences(of: "_", with: " ")
            if let player, let propMarket {
                let text = (direction ?? "").lowercased()
                let key = "\(HomeFeedFormat.fold(player))|\(propMarket)"
                if propMarket == touchdown, !text.contains("under"), text != "no" {
                    return (propID(gameKey, key, .over, nil), .prop, .over, nil, key)
                }
                guard text.contains("over") || text.contains("under"), let propLine else { return custom }
                let side: Side = text.contains("under") ? .under : .over
                return (propID(gameKey, key, side, propLine), .prop, side, propLine, key)
            }
            guard ["", "full"].contains((period ?? "").lowercased()),
                  text.range(of: #"\b(f5|1h|h1|1st half|first half)\b"#, options: .regularExpression) == nil else { return custom }
            if let match = text.range(of: #"^(over|under)\s*\d+(\.\d+)?"#, options: .regularExpression) {
                guard kind == "total", let line = Double(text[match].drop { !$0.isNumber }) else { return custom }
                let side: Side = text.hasPrefix("over") ? .over : .under
                return (gameID(gameKey, .total, side, line), .total, side, line, nil)
            }
            guard let away, let home else { return custom }
            let isAway = mentions(away, unlike: home, in: text), isHome = mentions(home, unlike: away, in: text)
            guard isAway != isHome else { return custom }
            let side: Side = isHome ? .home : .away
            switch kind {
            case "moneyline", "ml":
                return (gameID(gameKey, .moneyline, side, nil), .moneyline, side, nil, nil)
            case "spread", "run line", "runline":
                let line = text.range(of: #"[+-]\d+(\.\d+)?(?!\d)"#, options: .regularExpression).flatMap { Double(text[$0]) }
                    ?? (text.range(of: #"\bpk\b|pick'?em"#, options: .regularExpression) != nil ? 0 : nil)
                guard let line else { return custom }
                return (gameID(gameKey, .spread, side, line), .spread, side, line, nil)
            default:
                return custom
            }
        }

        private func mentions(_ team: Team, unlike other: Team, in text: String) -> Bool {
            /// The nickname, unless both teams end alike ("Red Sox", "White Sox").
            func endings(_ team: Team) -> [String] {
                let words = HomeFeedFormat.fold(team.name).split(separator: " ").map(String.init)
                return [words.suffix(2).joined(separator: " "), words.last ?? ""]
            }
            let names = [HomeFeedFormat.fold(team.name), HomeFeedFormat.fold(team.abbr)]
                + endings(team).filter { !endings(other).contains($0) }
            return names.contains { name in
                !name.isEmpty && text.range(of: "(?<![a-z0-9])\(NSRegularExpression.escapedPattern(for: name))(?![a-z0-9])",
                                            options: .regularExpression) != nil
            }
        }
    }
}

private extension WatchlistPick.Team {
    init(_ team: HomePick.Team) { self.init(name: team.name, abbr: team.abbr, logoURL: team.logoURL) }
}

extension WatchlistPick {
    /// Use the feed's exact identity for comparable bets. Period and team
    /// totals retain their full selection so they never merge with game totals.
    @MainActor
    static func matchupPick(_ sport: GamesStore.Sport, id: String, date: String, time: String?,
                            away: String, home: String, awayCode: String, homeCode: String,
                            market: Market, side: Side, line: Double?, title: String, odds: Int?,
                            qualifier: String? = nil) -> Self? {
        guard !id.isEmpty, side != .undecided, market == .moneyline || line?.isFinite == true else { return nil }
        let key = HomeFeedStore.gameKey(sport, id)
        let selection = qualifier.map { "\($0) \(title)" } ?? title
        let savedLine = market == .moneyline ? nil : line
        let identifier = qualifier == nil ? gameID(key, market, side, savedLine) : customID(key, selection)
        let start = HomeFeedFormat.instant(time)
        let price = valid(odds)
        let now = Date()
        return Self(id: identifier, sport: sport.rawValue, sportLabel: sport.label, gameKey: key,
                    market: qualifier == nil ? market : .custom, side: side, line: savedLine, propKey: nil,
                    title: selection, matchup: "\(awayCode) @ \(homeCode)",
                    away: Team(name: away, abbr: awayCode, logoURL: nil),
                    home: Team(name: home, abbr: homeCode, logoURL: nil),
                    price: price, savedPrice: price, priceAt: price == nil ? nil : now,
                    startsAt: start, dateKey: start.map(HomeFeedFormat.dateKey) ?? String(date.prefix(10)), savedAt: now,
                    periodMarket: qualifier == "1st Half" || qualifier == "1st 5" ? market : nil)
    }
}

extension WatchlistPick {
    @MainActor
    static func playerProp(sport: GamesStore.Sport, gameID: String, matchup: String, date: String,
                           time: String?, player: String, market: String, label: String,
                           side: Side, line: Double?, odds: Int?, game: HomeFeedBuilder.PropGame?) -> Self? {
        let start = game?.startsAt ?? HomeFeedFormat.instant(time)
        let day = game?.dateKey ?? start.map(HomeFeedFormat.dateKey) ?? String(date.prefix(10))
        guard !gameID.isEmpty, !player.isEmpty, !market.isEmpty, day.count == 10,
              side == .over || side == .under, market == touchdown || line?.isFinite == true else { return nil }
        let gameKey = game?.gameKey ?? HomeFeedStore.gameKey(sport, gameID)
        let prop = "\(HomeFeedFormat.fold(player))|\(market)"
        let number = market == touchdown ? nil : line
        let direction = number.map { "\(side == .over ? "Over" : "Under") \(HomeFeedFormat.number($0))" }
            ?? (side == .over ? "Yes" : "No")
        let price = valid(odds)
        let now = Date()
        return Self(id: propID(gameKey, prop, side, number), sport: sport.rawValue, sportLabel: sport.label,
                    gameKey: gameKey, market: .prop, side: side, line: number, propKey: prop,
                    title: "\(player) · \(label) \(direction)", matchup: game?.matchup ?? matchup,
                    away: game.map { Team($0.away) }, home: game.map { Team($0.home) },
                    price: price, savedPrice: price, priceAt: price == nil ? nil : now,
                    startsAt: start, dateKey: day, savedAt: now)
    }
}

extension WatchlistPick {
    /// Save the ticket intact. A .custom, .undecided item also stays out of
    /// estimates and book links in app versions predating grouped tickets.
    @MainActor
    static func sameGame(_ sport: GamesStore.Sport, id: String, date: String, time: String?,
                         away: String, home: String, awayCode: String, homeCode: String,
                         legs: [SameGameLeg], book: String? = nil) -> Self? {
        guard let ticket = SameGameTicket(gameID: id, legs: legs, book: book),
              [away, home, awayCode, homeCode].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              awayCode.caseInsensitiveCompare(homeCode) != .orderedSame else { return nil }
        let now = Date()
        let start = HomeFeedFormat.instant(time)
        let day = start.map(HomeFeedFormat.dateKey) ?? String(date.prefix(10))
        guard day.count == 10, let parsed = HomeFeedFormat.day(day), HomeFeedFormat.dateKey(parsed) == day,
              start != nil || day != HomeFeedFormat.dateKey(now) else { return nil }

        let key = HomeFeedStore.gameKey(sport, id)
        return Self(id: ticket.id(gameKey: key), sport: sport.rawValue, sportLabel: sport.label, gameKey: key,
                    market: .custom, side: .undecided, line: nil, propKey: nil,
                    title: "Same Game Parlay", matchup: "\(awayCode) @ \(homeCode)",
                    away: Team(name: away, abbr: awayCode), home: Team(name: home, abbr: homeCode),
                    price: nil, savedPrice: nil, priceAt: nil, startsAt: start, dateKey: day, savedAt: now,
                    sameGameTicket: ticket)
    }
}
