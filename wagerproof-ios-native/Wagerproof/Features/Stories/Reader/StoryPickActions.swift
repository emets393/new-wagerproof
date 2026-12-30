import Foundation
import WagerproofModels
import WagerproofStores

/// Turns a story's pick into the things the app already knows how to handle:
/// a Watchlist entry, and the picture shown over it in the intro.
@MainActor
enum StoryPickActions {
    static func sport(_ pick: StoryPick) -> GamesStore.Sport? {
        pick.sport.flatMap { GamesStore.Sport(rawValue: $0.lowercased()) }
    }

    /// nil when the story's subject has no bet to save.
    static func watchlistPick(_ pick: StoryPick) -> WatchlistPick? {
        guard let sport = sport(pick), let id = pick.gameId, let market = pick.market else { return nil }
        let date = String((pick.startsAt ?? "").prefix(10))
        let odds = pick.price.map { Int($0.rounded()) }

        if market == "prop" {
            guard let player = pick.player, let key = pick.propMarket else { return nil }
            // An anytime touchdown has no over or under; the Watchlist files it as a Yes.
            let side: WatchlistPick.Side = pick.side == "under" ? .under : .over
            return .playerProp(sport: sport, gameID: id, matchup: pick.matchup ?? "", date: date, time: pick.startsAt,
                               player: player, market: key, label: propLabel(key), side: side, line: pick.line,
                               odds: odds, game: nil)
        }

        guard let kind = WatchlistPick.Market(rawValue: market), kind != .prop, kind != .custom,
              let side = pick.side.flatMap(WatchlistPick.Side.init(rawValue:)),
              let away = pick.away?.name, let home = pick.home?.name else { return nil }
        // Built the way the game cards build theirs, so a pick saved from a
        // story and the same pick saved from its game card are one entry.
        return .matchupPick(sport, id: id, date: date, time: pick.startsAt, away: away, home: home,
                            awayCode: pick.away?.abbr ?? away, homeCode: pick.home?.abbr ?? home,
                            market: kind, side: side, line: pick.line, title: rowTitle(pick, kind: kind, side: side),
                            odds: odds, qualifier: pick.period == "h1" ? "1st Half" : nil)
    }

    private static func rowTitle(_ pick: StoryPick, kind: WatchlistPick.Market, side: WatchlistPick.Side) -> String {
        let team = side == .home ? pick.home : pick.away
        let name = team?.abbr ?? team?.name ?? ""
        switch kind {
        case .total:
            return "\(side == .over ? "Over" : "Under") \(pick.line.map(HomeFeedFormat.number) ?? "")"
        case .moneyline:
            return "\(name) ML"
        default:
            let line = pick.line.map { ($0 > 0 ? "+" : "") + HomeFeedFormat.number($0) } ?? ""
            return "\(name) \(line)"
        }
    }

    /// "player_rush_attempts" → "Rush Attempts".
    private static func propLabel(_ key: String) -> String {
        key.replacingOccurrences(of: "player_", with: "").split(separator: "_").map(\.capitalized).joined(separator: " ")
    }

    // MARK: The intro's picture

    static func art(_ pick: StoryPick?, headshot: URL?) -> StoryRevealView.Art {
        guard let pick, let market = pick.market else { return .none }
        let league = sport(pick)
        switch market {
        case "prop":
            let over: Bool? = pick.side == "over" ? true : pick.side == "under" ? false : nil
            return .player(headshot: headshot, over: pick.line == nil ? nil : over, initials: initials(pick.player))
        case "total":
            return .total(over: pick.side != "under",
                          awayLogo: logo(pick.away, sport: league), homeLogo: logo(pick.home, sport: league),
                          awayLabel: short(pick.away), homeLabel: short(pick.home))
        case "spread", "moneyline":
            let team = pick.side == "home" ? pick.home : pick.away
            return .team(logo: logo(team, sport: league), label: short(team))
        default:
            return .none
        }
    }

    static func logo(_ team: StoryPick.Team?, sport: GamesStore.Sport?) -> URL? {
        guard let name = team?.name, let sport else { return nil }
        let raw: String? = switch sport {
        case .nfl: NFLTeamAssets.logo(for: name)
        case .nba: OutlierTeamPalette.logoURL(for: name, sport: .nba)
            ?? team?.abbr.map { "https://a.espncdn.com/i/teamlogos/nba/500/\($0.lowercased()).png" }
        case .ncaab: NCAABTeamAssets.logo(for: name)
        case .cfb: CFBTeamAssets.logo(for: name)
        case .mlb: MLBTeams.info(for: name)?.logoUrl
        }
        return raw.flatMap { URL(string: $0) }
    }

    /// What stands in when a school has no logo on file.
    private static func short(_ team: StoryPick.Team?) -> String? {
        if let abbr = team?.abbr, !abbr.isEmpty { return abbr.uppercased() }
        return team?.name.map { String(initials($0)?.prefix(3) ?? "") }
    }

    private static func initials(_ name: String?) -> String? {
        guard let name else { return nil }
        let letters = name.split(separator: " ").compactMap(\.first).map(String.init)
        return letters.isEmpty ? nil : letters.joined().uppercased()
    }

    /// Pro teams go by nickname ("Bucks"), so the line fits; a school keeps its name.
    private static func nickname(_ team: StoryPick.Team, sport: GamesStore.Sport?) -> String {
        let name = team.name ?? team.abbr ?? ""
        guard let sport, sport != .cfb, sport != .ncaab else { return name }
        let words = name.split(separator: " ")
        guard words.count > 1 else { return name }
        let lastTwo = words.suffix(2).joined(separator: " ")
        return ["Trail Blazers", "Red Sox", "White Sox", "Blue Jays"].contains(lastTwo) ? lastTwo : String(words.last!)
    }

    /// "Bucks at Thunder · Tonight"
    static func context(_ pick: StoryPick?, now: Date = Date()) -> String {
        guard let pick else { return "" }
        let teams: String? = {
            guard let away = pick.away, let home = pick.home else { return pick.matchup }
            let league = sport(pick)
            let a = nickname(away, sport: league), h = nickname(home, sport: league)
            return a.isEmpty || h.isEmpty ? pick.matchup : "\(a) at \(h)"
        }()
        let when: String? = HomeFeedFormat.instant(pick.startsAt).map { start in
            let calendar = Calendar.current
            if calendar.isDate(start, inSameDayAs: now) {
                return calendar.component(.hour, from: start) >= 17 ? "Tonight" : "Today"
            }
            if calendar.isDateInTomorrow(start) { return "Tomorrow" }
            return start.formatted(.dateTime.weekday(.wide))
        }
        return [teams, when].compactMap { $0 }.joined(separator: " · ")
    }
}
