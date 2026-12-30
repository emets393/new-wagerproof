import XCTest
@testable import WagerproofModels

final class AgentSwarmTests: XCTestCase {
    private let now = AgentSwarmFormat.instant("2026-12-23T22:30:00+00:00")!

    private func rows(_ json: String) throws -> [AgentSwarmRow] {
        try JSONDecoder().decode([AgentSwarmRow].self, from: Data(json.utf8))
    }

    private func report(_ sport: AgentSport, games: String, picks: String = "[]", props: String? = nil,
                        sides: [String: String] = [:], at time: Date? = nil) throws -> AgentSwarmSportReport {
        let now = time ?? now
        let games = try rows(games)
        let slate: AgentSwarmSlate = sport == .nfl || sport == .cfb ? .football(games, now: now) : .today(games, now: now)
        return .build(sport: sport, slate: slate, picks: .rows(try rows(picks)),
                      props: try props.map { .rows(try rows($0)) } ?? .notCovered, flagSides: sides, now: now)
    }

    private let nflGames = """
    [{"game":"A","season":2026,"week":16,"start":"2026-12-25T01:15:00+00:00"},
     {"game":"B","season":2026,"week":16,"start":"2026-12-27T18:00:00+00:00"},
     {"game":"C","season":2026,"week":16,"start":"2026-12-29T01:15:00+00:00"},
     {"game":"D","season":2026,"week":17,"start":"2027-01-01T01:15:00+00:00"}]
    """

    // MARK: NFL

    func testNFLCountsDistinctQualifyingPicksAndProps() throws {
        let report = try report(.nfl, games: nflGames, picks: """
        [{"game":"A","market":"spread","recommendation":"Solid Play","has_play":true,"display_only":false,"updated":"2026-12-23T22:12:08.698387+00:00"},
         {"game":"A","market":"spread","recommendation":"Solid Play","has_play":true,"display_only":false,"updated":"2026-12-23T22:12:08.6+00:00"},
         {"game":"A","market":"total","recommendation":"High Conviction","has_play":true,"display_only":false},
         {"game":"B","market":"spread","recommendation":"High Conviction","has_play":true,"display_only":true},
         {"game":"B","market":"total","recommendation":"No Bet","has_play":true,"display_only":false},
         {"game":"B","market":"moneyline","recommendation":"Predicted Winner","has_play":false,"display_only":true},
         {"game":"D","market":"spread","recommendation":"Solid Play","has_play":true,"display_only":false}]
        """, props: """
        [{"game":"A","player":"1","market":"player_rush_yds","tier":"A-validated","rank":1,"updated":"2026-12-23T22:13:12+00:00"},
         {"game":"A","player":"1","market":"player_rush_yds","tier":null,"rank":null},
         {"game":"A","player":"1","market":"player_anytime_td","tier":null,"rank":null},
         {"game":"B","player":"2","market":"player_pass_tds","tier":"A-validated","rank":2},
         {"game":"B","player":"3","market":"player_rush_yds","tier":"A-validated","rank":null},
         {"game":"B","player":"4","market":"player_rush_yds","tier":"B","rank":3}]
        """)
        XCTAssertEqual(report.scope, "NFL · Week 16")
        XCTAssertEqual(report.gameCount, 3)
        XCTAssertEqual(report.games?.map(\.label), ["Thu, Dec 24", "Sun, Dec 27", "Mon, Dec 28"])
        XCTAssertEqual(report.gameBoard.shortlisted.map(\.phrase), ["1 spread", "1 total"])
        XCTAssertEqual(report.propBoard.screenedCount, 5)
        XCTAssertEqual(report.propBoard.shortlisted.map(\.phrase), ["1 passing touchdown", "1 rushing yards"])

        let total = AgentSwarmReport(sports: [report])
        XCTAssertEqual([total.gamesCovered, total.propsScreened, total.shortlisted], [3, 5, 4])
        XCTAssertEqual(total.headline, "Agent Swarm shortlisted 4 picks")
        XCTAssertEqual(total.summary(agentName: "Line Hawk"),
                       "WagerProof’s models flagged 2 game picks and 2 player props for Line Hawk to review.")
    }

    func testAStartedGameLeavesWithItsPicksAndProps() throws {
        let picks = """
        [{"game":"A","market":"spread","recommendation":"Solid Play","has_play":true,"display_only":false},
         {"game":"B","market":"spread","recommendation":"Solid Play","has_play":true,"display_only":false}]
        """
        let props = """
        [{"game":"A","player":"1","market":"player_rush_yds","tier":"A-validated","rank":1},
         {"game":"B","player":"2","market":"player_rush_yds","tier":"A-validated","rank":2}]
        """
        let saturday = AgentSwarmFormat.instant("2026-12-26T12:00:00+00:00")!
        let report = try report(.nfl, games: nflGames, picks: picks, props: props, at: saturday)
        XCTAssertEqual(report.gameCount, 2)
        XCTAssertEqual(report.gameBoard.shortlistedCount, 1)
        XCTAssertEqual(report.propBoard.screenedCount, 1)
        XCTAssertEqual(report.propBoard.shortlistedCount, 1)
    }

    // MARK: Dates

    func testFootballWeekRunsTuesdayToMondayEastern() throws {
        // Monday night is Tuesday in UTC and still belongs to the week.
        let slate = AgentSwarmSlate.football(try rows(nflGames), now: now)
        XCTAssertEqual(slate.games.map(\.id), ["A", "B", "C"])
        XCTAssertEqual(slate.weeks, [.init(season: 2026, week: 16)])
        // After the last kickoff the next week opens.
        let next = AgentSwarmSlate.football(try rows(nflGames), now: AgentSwarmFormat.instant("2026-12-29T02:00:00+00:00")!)
        XCTAssertEqual(next.period, "Week 17")
        XCTAssertTrue(AgentSwarmSlate.football([], now: now).games.isEmpty)
    }

    func testBowlSeasonShowsDatesInsteadOfOneLongWeek() throws {
        let slate = AgentSwarmSlate.football(try rows("""
        [{"game":401,"season":2026,"week":16,"start":"2026-12-24T19:30:00+00:00"},
         {"game":402,"season":2026,"week":16,"start":"2026-12-28T19:30:00+00:00"},
         {"game":403,"season":2026,"week":16,"start":"2027-01-01T00:30:00+00:00"}]
        """), now: now)
        XCTAssertEqual(slate.games.map(\.id), ["401", "402"])
        XCTAssertEqual(slate.period, "Dec 24–28")
    }

    func testStampUsesBackendTimeInTheViewersZone() {
        let date = AgentSwarmFormat.instant("2026-12-23T22:12:08.698387+00:00")!
        let text = AgentSwarmFormat.stamp(date, timeZone: TimeZone(identifier: "America/Chicago")!, locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "\u{202f}", with: " ")
        XCTAssertEqual(text, "Dec 23, 4:12 PM CT")
    }

    // MARK: Other sports

    func testNBAUsesActiveSignalsAndAgreeingPropFlags() throws {
        let games = #"[{"game":1,"start":"2026-12-24T00:10:00+00:00"},{"game":2,"start":"2026-12-23T20:00:00+00:00"},{"game":3,"start":"2026-12-24T03:00:00+00:00"}]"#
        let report = try report(.nba, games: games, picks: """
        [{"game":1,"market":"spread","side":"ATL -2.5","tier":"active"},
         {"game":1,"market":"spread","side":"ATL -2.5","tier":"active"},
         {"game":1,"market":"total","side":"UNDER 220","tier":"tracking"},
         {"game":2,"market":"spread","side":"BKN +3","tier":"active"}]
        """, props: """
        [{"game":1,"player":"9","market":"player_points","market_label":"Points","flags":["cold"],"status":null},
         {"game":1,"player":"9","market":"player_assists","market_label":"Assists","flags":[],"status":null},
         {"game":1,"player":"8","market":"player_points","market_label":"Points","flags":["cold"],"status":"Out"},
         {"game":3,"player":"7","market":"player_points","market_label":"Points","flags":["cold","x_over"],"status":null}]
        """, sides: ["cold": "under"])
        XCTAssertEqual(report.period, "Dec 23")
        XCTAssertEqual(report.gameCount, 2)
        XCTAssertEqual(report.gameBoard.shortlistedCount, 1)
        XCTAssertEqual(report.propBoard.screenedCount, 4)
        XCTAssertEqual(report.propBoard.shortlistedCount, 1)
    }

    func testCollegeTeamTotalsCountPerTeam() throws {
        let report = try report(.ncaab, games: #"[{"game":5,"start":"2026-12-24T01:00:00+00:00"}]"#, picks: """
        [{"game":5,"market":"team_total","side":"Butler OVER 70","tier":"active"},
         {"game":5,"market":"team_total","side":"Marquette UNDER 72","tier":"active"}]
        """)
        XCTAssertEqual(report.gameBoard.shortlisted.map(\.phrase), ["2 team totals"])
        XCTAssertEqual(report.propBoard.status, .notCovered)
        XCTAssertNil(AgentSwarmReport(sports: [report]).propsScreened)
    }

    func testMLBSkipsFinishedGamesAndCountsOddsRowsOnce() throws {
        let report = try report(.mlb, games: #"[{"game":7,"start":null,"completed":false,"postponed":false},{"game":8,"start":null,"completed":true,"postponed":false}]"#,
                                picks: #"[{"game":7,"market":"full_ml","tier":"lean"},{"game":7,"market":"f5_ou","tier":"watch"},{"game":8,"market":"full_ml","tier":"lean"}]"#,
                                props: """
        [{"game":7,"player":1,"market":"batter_hits"},{"game":7,"player":1,"market":"batter_hits"},
         {"game":7,"player":1,"market":"batter_hits","market_label":"Hits","tier":"lean"},{"game":7,"player":2,"market":"batter_hits"}]
        """)
        XCTAssertEqual([report.gameCount, report.gameBoard.shortlistedCount, report.propBoard.screenedCount, report.propBoard.shortlistedCount], [1, 1, 2, 1])
    }

    // MARK: Missing data

    func testAFailedBoardIsNeverZero() throws {
        let slate = AgentSwarmSlate.football(try rows(nflGames), now: now)
        let nfl = AgentSwarmSportReport.build(sport: .nfl, slate: slate, picks: .rows(try rows("""
        [{"game":"A","market":"spread","recommendation":"Solid Play","has_play":true,"display_only":false}]
        """)), props: .failed, now: now)
        let report = AgentSwarmReport(sports: [nfl])
        XCTAssertNil(report.propsScreened)
        XCTAssertEqual(report.shortlisted, 1)
        XCTAssertTrue(report.isPartial)
        XCTAssertEqual(report.summary(agentName: "Line Hawk"), "WagerProof’s models flagged 1 game pick for Line Hawk to review.")

        let down = AgentSwarmReport(sports: [.unavailable(.nfl)])
        XCTAssertTrue(down.isUnavailable)
        XCTAssertNil(down.gamesCovered)
        XCTAssertNil(down.shortlisted)
        XCTAssertNil(down.asOf)
        XCTAssertNil(down.scope)
    }

    func testAnUnpostedBoardDiffersFromAnEmptyShortlist() throws {
        let game = #"[{"game":1,"start":"2026-12-24T00:10:00+00:00"}]"#
        let unposted = AgentSwarmReport(sports: [try report(.nba, games: game, props: "[]")])
        XCTAssertNil(unposted.shortlisted)
        XCTAssertEqual(unposted.headline, "Agent Swarm research isn’t posted yet")
        let quiet = AgentSwarmReport(sports: [try report(.nba, games: game, picks: #"[{"game":1,"market":"spread","tier":"tracking"}]"#)])
        XCTAssertEqual(quiet.shortlisted, 0)
        XCTAssertEqual(quiet.headline, "Agent Swarm has nothing shortlisted")
    }

    func testTimeIsTheOldestBoardAcrossSports() throws {
        let nfl = try report(.nfl, games: nflGames,
                             picks: #"[{"game":"A","market":"spread","has_play":false,"updated":"2026-12-23T22:12:08.69+00:00"},{"game":"B","market":"spread","has_play":false,"updated":"2026-12-23T20:00:00+00:00"}]"#,
                             props: #"[{"game":"A","player":"1","market":"player_rush_yds","updated":"2026-12-23T22:13:12+00:00"}]"#)
        XCTAssertEqual(nfl.gameBoard.updatedAt, AgentSwarmFormat.instant("2026-12-23T22:12:08+00:00"))
        let cbb = try report(.ncaab, games: #"[{"game":5,"start":"2026-12-24T01:00:00+00:00"}]"#,
                             picks: #"[{"game":5,"market":"spread","tier":"active","updated":"2026-12-23T21:34:39.05+00:00"}]"#)
        let both = AgentSwarmReport(sports: [nfl, cbb])
        XCTAssertEqual(both.asOf, AgentSwarmFormat.instant("2026-12-23T21:34:39+00:00"))
        XCTAssertEqual(both.gamesCovered, 4)
        XCTAssertNil(both.scope)
    }
}
