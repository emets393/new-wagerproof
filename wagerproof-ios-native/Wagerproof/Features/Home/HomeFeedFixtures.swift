import Foundation
import WagerproofModels
import WagerproofStores

/// True only for the screenshot harness. Home then shows its fixture slate and
/// starts no request of its own.
enum HomeFeedEnvironment {
    static var isFixture: Bool {
        #if DEBUG
        return ScreenshotHarness.isActive
        #else
        return false
        #endif
    }
}

#if DEBUG
/// A small slate for `-uiScreenshotMode homeFeed`. Debug builds only; shipped
/// builds have no fixture rows at all. Games start a few hours from now so the
/// started-game rule does not empty the feed.
@MainActor
enum HomeFeedFixtures {
    static var isRequested: Bool {
        ScreenshotHarness.isActive && [.homeFeed, .propsLoaded, .nflPropsLoaded].contains(ScreenshotHarness.target)
    }

    /// `-homeProps wagerproof://props?…` opens a real props link. The older
    /// `propsLoaded` targets, `-tab props` and `-propsSport nfl` land on the same
    /// Props filter, now that there is no props page.
    static var propsLink: HomePropsLink? {
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        }
        if let raw = value("-homeProps"), let url = URL(string: raw), case .props(let link)? = DeepLinkRoute(url: url) { return link }
        let isPropsTarget = ScreenshotHarness.isActive && [.propsLoaded, .nflPropsLoaded].contains(ScreenshotHarness.target)
        guard isPropsTarget || value("-tab") == "props" || value("-propsSport") != nil else { return nil }
        return HomePropsLink(sport: value("-propsSport"))
    }

    private static func iso(_ hours: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(hours * 3600))
    }

    static func seed(games: GamesStore, props: PropsStore, agents: AgentsStore, feed: HomeFeedStore) {
        let args = ProcessInfo.processInfo.arguments
        let isEmpty = args.contains("-homeEmpty"), isFailed = args.contains("-homeFailed"), isLoading = args.contains("-homeLoading")
        if isLoading || isFailed {
            games.debugSet(sport: .nfl, state: isLoading ? .loading : .failed("Failed to fetch games"))
            return
        }
        guard !isEmpty else { return games.debugSet(sport: .nfl) }

        games.debugSet(
            nfl: [
                nfl("sf-lar", away: "San Francisco 49ers", home: "Los Angeles Rams", hours: 30, spread: -2.5, fair: -5, total: 46.5, fairTotal: 45.8, awayML: 125, homeML: -145),
                nfl("kc-buf", away: "Kansas City Chiefs", home: "Buffalo Bills", hours: 5, spread: -1.5, fair: -1, total: 47.5, fairTotal: 51.2, awayML: 105, homeML: -125),
            ],
            nba: [
                nba(1, "Boston Celtics", "BOS", "Miami Heat", "MIA", hours: 4, spread: 3.5, fair: args.contains("-homeFire") ? 10.5 : 7, total: 218.5, fairTotal: 219, awayML: -165, homeML: 140, homeProb: 0.38),
                nba(2, "New York Knicks", "NYK", "Cleveland Cavaliers", "CLE", hours: 5, spread: -2.5, fair: -1.5, total: 221, fairTotal: 222, awayML: 125, homeML: -145, homeProb: args.contains("-homeFire") ? 0.41 : 0.47),
                nba(4, "Phoenix Suns", "PHX", "Dallas Mavericks", "DAL", hours: 10, spread: 2.5, fair: 7, total: 225, fairTotal: 231, awayML: -140, homeML: 125, homeProb: 0.41),
                nba(5, "Chicago Bulls", "CHI", "Indiana Pacers", "IND", hours: 11, spread: -3, fair: -6, total: 221, fairTotal: 215, awayML: 140, homeML: -165, homeProb: 0.62),
                nba(3, "Denver Nuggets", "DEN", "Los Angeles Lakers", "LAL", hours: 8, spread: 1.5, fair: 2, total: 229.5, fairTotal: 224, awayML: -120, homeML: 100, homeProb: 0.48),
            ],
            sport: .nfl
        )
        props.debugSet(nflPlayers: [
            player("Josh Allen", id: "3918298", team: "BUF", opponent: "KC", isHome: true, market: "player_pass_yds", line: 262.5, log: [280, 274, 301, 256, 290, 342, 280, 248, 268, 285], average: 282.4),
            player("Travis Kelce", id: "15847", team: "KC", opponent: "BUF", isHome: false, market: "player_reception_yds", line: 58.5, log: [41, 38, 62, 29, 50, 44, 71, 33, 48, 39], average: 45.5),
            // No lean either way: listed only while browsing props.
            player("Patrick Mahomes", id: "3139477", team: "KC", opponent: "BUF", isHome: false, market: "player_pass_yds", line: 271.5, log: [291, 246, 331, 262, 210, 305, 286, 254, 269, 269], average: 272.3, flags: ["P1"]),
            player("James Cook", id: "4379399", team: "BUF", opponent: "KC", isHome: true, market: "player_rush_yds", line: 71.5, log: [88, 62, 74, 51, 90, 66, 103, 58, 79, 70], average: 74.1),
            // His game is not on this slate, so he must be counted and not listed.
            player("Jordan Love", id: "4036378", team: "GB", opponent: "DET", isHome: false, market: "player_pass_yds", line: 239.5, log: [260, 281, 244, 250, 301, 255, 230, 262, 247, 270], average: 260),
        ])
        let roster = Array(AgentsFixtures.sample.prefix(4))
        agents.debugSet(agents: roster)
        let ids = roster.map(\.id)
        func pick(_ agent: Int, _ sport: AgentSport, _ game: String, _ type: String, _ selection: String, _ odds: String) -> AgentPick? {
            guard ids.indices.contains(agent) else { return nil }
            return AgentPick(
                id: "fixture-\(agent)-\(selection)", avatarId: ids[agent], gameId: game, sport: sport, matchup: "", gameDate: "",
                betType: type, pickSelection: selection, odds: odds, units: 1, confidence: 4, reasoningText: "",
                keyFactors: nil, result: .pending, actualResult: nil, gradedAt: nil, createdAt: ""
            )
        }
        feed.debugSet(agentPicks: [
            pick(0, .nba, "1", "spread", "Boston Celtics -3.5", "-110"), pick(1, .nba, "1", "spread", "Celtics -3.5", "-110"),
            // Four agreements exercise the three visible faces and overflow count.
            pick(2, .nba, "1", "spread", "Celtics -3.5", "-110"), pick(3, .nba, "1", "spread", "Boston Celtics -3.5", "-110"),
            pick(2, .nba, "2", "moneyline", "New York Knicks ML", "+125"), pick(3, .nfl, "kc-buf", "spread", "Buffalo Bills -1.5", "-112"),
        ].compactMap { $0 })
        if args.contains("-agentsThinking"), let first = ids.first {
            AgentActivityStore.shared.setFollowing(true, agentId: first)
        }
    }

    private static func nfl(
        _ id: String, away: String, home: String, hours: Double, spread: Double, fair: Double, total: Double, fairTotal: Double, awayML: Int, homeML: Int
    ) -> NFLPrediction {
        NFLPrediction(
            id: id, awayTeam: away, homeTeam: home, homeMl: homeML, awayMl: awayML, homeSpread: spread, awaySpread: -spread,
            overLine: total, gameDate: iso(hours), gameTime: iso(hours), trainingKey: id, uniqueId: id,
            homeAwayMlProb: nil, homeAwaySpreadCoverProb: nil, ouResultProb: nil, predTotal: fairTotal, runId: "fixture",
            temperature: nil, precipitation: nil, windSpeed: nil, icon: nil, spreadSplitsLabel: nil, totalSplitsLabel: nil, mlSplitsLabel: nil,
            homeMlHandle: nil, awayMlHandle: nil, homeMlBets: nil, awayMlBets: nil, homeSpreadHandle: nil, awaySpreadHandle: nil,
            homeSpreadBets: nil, awaySpreadBets: nil, overHandle: nil, underHandle: nil, overBets: nil, underBets: nil,
            fgPredSpread: fair
        )
    }

    private static func nba(
        _ id: Int, _ away: String, _ awayAbbr: String, _ home: String, _ homeAbbr: String, hours: Double,
        spread: Double, fair: Double, total: Double, fairTotal: Double, awayML: Int, homeML: Int, homeProb: Double
    ) -> NBAGame {
        NBAGame(
            id: String(id), gameId: id, awayTeam: away, homeTeam: home, awayAbbr: awayAbbr, homeAbbr: homeAbbr,
            homeMl: homeML, awayMl: awayML, homeSpread: spread, awaySpread: -spread, overLine: total,
            gameDate: iso(hours), gameTime: iso(hours), trainingKey: String(id), uniqueId: String(id),
            homeAdjOffense: nil, awayAdjOffense: nil, homeAdjDefense: nil, awayAdjDefense: nil, homeAdjPace: nil, awayAdjPace: nil,
            homeAtsPct: 0.42, awayAtsPct: 0.61, homeOverPct: 0.44, awayOverPct: 0.39, homeAwayMlProb: homeProb,
            homeAwaySpreadCoverProb: nil, ouResultProb: nil, runId: "fixture", homeScorePred: nil, awayScorePred: nil,
            modelFairHomeSpread: fair, modelFairTotal: fairTotal
        )
    }

    static func matchupProps() -> PropsStore {
        let props = PropsStore()
        props.debugSet(nflPlayers: [
            player("Jalen Hurts", id: "qa-1", team: "PHI", opponent: "DAL", isHome: true, market: "player_pass_yds", line: 220.5, log: [231,264,225,310,252,245,228,256,231,254], average: 249.6, gameID: "nfl-fixture-1"),
            player("CeeDee Lamb", id: "qa-2", team: "DAL", opponent: "PHI", isHome: false, market: "player_reception_yds", line: 68.5, log: [80,95,73,85,92,110,72,88,76,91], average: 86.2, gameID: "nfl-fixture-1"),
            player("Saquon Barkley", id: "qa-3", team: "PHI", opponent: "DAL", isHome: true, market: "player_rush_yds", line: 72.5, log: [83,82,91,75,74,99,90,92,89,101], average: 87.6, gameID: "nfl-fixture-1")
        ])
        return props
    }

    private static func player(
        _ name: String, id: String, team: String, opponent: String, isHome: Bool, market: String, line: Double, log: [Double], average: Double, flags: [String] = [], gameID: String = "kc-buf"
    ) -> NFLPropPlayer {
        let start = Date().addingTimeInterval(5 * 3600)
        return NFLPropPlayer(
            playerName: name, playerId: id, headshotUrl: nil, team: team, opponent: opponent, isHome: isHome, position: nil,
            gameId: gameID, eventId: nil, gameDate: HomeFeedFormat.dateKey(start), slot: nil, week: 16, season: 2026,
            reportStatus: nil, practiceStatus: nil,
            markets: [NFLPropMarket(
                market: market, closeLine: line, openLine: nil, lineDelta: nil, lineRange: nil, overPrice: -110, underPrice: -115,
                nBooks: 4, closeYesProb: nil, openYesProb: nil, lastGame: log.last, l3Avg: nil,
                l5Avg: log.suffix(5).reduce(0, +) / 5, l10Avg: average, sznAvg: average, sznMax: log.max(), sznMin: log.min(),
                overRateL5: nil, overRateL10: nil, defMatchupIdx: nil, flags: flags,
                recentGames: log.enumerated().map { NFLPropRecentGame(opp: "NYJ", week: $0.offset + 1, actual: $0.element, cleared: nil, line: line, season: 2026) }
            )],
            kickoff: ISO8601DateFormatter().string(from: start)
        )
    }
}
#endif
