import XCTest
@testable import WagerproofModels
@testable import WagerproofServices
@testable import WagerproofStores

final class PicksWidgetTests: XCTestCase {
    /// Noon Eastern.
    private let now = ISO8601DateFormatter().date(from: "2026-12-22T17:00:00Z")!

    private func home(
        _ id: String, side: HomePick.Side = .away, market: HomePick.Market = .spread, startsIn hours: Double? = 6,
        dateKey: String = "2026-12-22", strength: Double = 0.5, agents: [HomePick.AgentRef] = [], prop: HomePick.Prop? = nil
    ) -> HomePick {
        HomePick(
            id: id, sport: .nba, gameId: id, away: .init(name: "Boston Celtics", abbr: "BOS"),
            home: .init(name: "Miami Heat", abbr: "MIA"), market: market, side: side, line: -3.5, title: id, price: -110,
            startsAt: hours.map { now.addingTimeInterval($0 * 3600) }, dateKey: dateKey, timeLabel: "", strength: strength,
            reasons: [.init("4.5 pts", "model edge")], agents: agents, prop: prop
        )
    }

    // MARK: Picks

    func testProjectionKeepsFeedOrderAndDropsStartedAndSidelessPicks() {
        let items = PicksWidgetProjection.items(from: [
            home("weak", strength: 0.1), home("strong", strength: 0.9),
            home("started", startsIn: -1), home("browse", side: .undecided, market: .prop)
        ], now: now)
        XCTAssertEqual(items.map(\.id), ["strong", "weak"])
        XCTAssertEqual(items.first?.price, "−110")
        XCTAssertEqual(items.first?.matchup, "BOS @ MIA")
        XCTAssertEqual(items.first?.reasonHighlight, "4.5 pts")
    }

    func testMarksFollowTheHomeRow() {
        func mark(_ side: HomePick.Side, _ market: HomePick.Market) -> PicksWidgetItem.Mark? {
            PicksWidgetProjection.items(from: [home("a", side: side, market: market)], now: now).first?.mark
        }
        XCTAssertEqual(mark(.home, .spread), .spread)
        XCTAssertEqual(mark(.home, .moneyline), .moneyline)
        XCTAssertEqual(mark(.over, .total), .over)
        XCTAssertEqual(mark(.under, .prop), .under)
    }

    func testStoredPickCarriesAgentFacesButNoNamesOrIds() throws {
        let agent = HomePick.AgentRef(id: "secret-id", name: "Private Name", color: "#4388ff", spriteIndex: 3)
        let items = PicksWidgetProjection.items(from: [home("a", agents: [agent])], now: now)
        XCTAssertEqual(items.first?.agents, [PicksWidgetAgent(color: "#4388ff", spriteIndex: 3)])
        let json = String(decoding: try JSONEncoder().encode(items), as: UTF8.self)
        XCTAssertFalse(json.contains("Private Name"))
        XCTAssertFalse(json.contains("secret-id"))
    }

    func testLinksUseRoutesTheAppHandles() throws {
        let prop = HomePick.Prop(playerId: "9", playerName: "D'Andre Swift", marketKey: "player_rush_yds", marketLabel: "Rushing yards")
        let items = PicksWidgetProjection.items(from: [home("prop", side: .over, market: .prop, prop: prop)], now: now)
        let url = try XCTUnwrap(items.first.flatMap { URL(string: $0.url) })
        XCTAssertEqual(DeepLinkRoute(url: url), .props(HomePropsLink(sport: "nba", player: "D'Andre Swift", market: "player_rush_yds")))
        let game = try XCTUnwrap(PicksWidgetProjection.items(from: [home("game")], now: now).first)
        XCTAssertEqual(DeepLinkRoute(url: try XCTUnwrap(URL(string: game.url))), .feed)
    }

    // MARK: Agents

    private func pick(_ id: String, _ date: String, _ result: AgentPick.PickResultStatus, created: String = "2026-12-20T00:00:00Z") -> AgentPick {
        AgentPick(
            id: id, avatarId: "a", gameId: "1", sport: .nba, matchup: "", gameDate: date, betType: "spread", pickSelection: id,
            odds: nil, units: 1, confidence: 3, reasoningText: "", keyFactors: nil, result: result, actualResult: nil,
            gradedAt: nil, createdAt: created, period: "full"
        )
    }

    func testAgentPicksPreferOpenThenLatestResultAndSkipUngradedPast() {
        let picks = TopAgentsWidgetService.selectPicks(from: [
            pick("ungraded-past", "2026-12-20", .pending), pick("tomorrow", "2026-12-23", .pending), pick("today", "2026-12-22", .pending),
            pick("old-win", "2026-12-19", .won), pick("last-loss", "2026-12-21", .lost)
        ], now: now)
        XCTAssertEqual(picks.map(\.id), ["today", "tomorrow", "last-loss"])
        XCTAssertEqual(picks.last?.result, "lost")
    }

    // MARK: Outliers

    private func card(_ text: String, lines: [OutliersTrendsBettingLine], market: String = "total") -> OutliersTrendsCard {
        OutliersTrendsCard(
            id: "c", gameId: "g", matchupLabel: "BOS @ MIA", subjectKind: .team, subjectName: "Boston Celtics", subjectDetail: nil,
            teamAbbr: "BOS", playerId: nil, marketKey: market, betTypeLabel: "Total", trendValue: 0.9, trendSampleN: 10, lineContext: nil,
            bettingLines: lines, rows: [.init(id: "r", text: text, coverageNote: nil, dominantPct: 0.9, sampleN: 10)]
        )
    }

    func testTrendKeepsItsDirectionAndMatchingLine() throws {
        let lines = [
            OutliersTrendsBettingLine(id: "o", label: "Over", lineText: "Over 224.5", oddsText: "-105"),
            OutliersTrendsBettingLine(id: "u", label: "Under", lineText: "Under 224.5", oddsText: "-115")
        ]
        let item = try XCTUnwrap(OutliersWidgetService.trendWidgetItem(
            card("Under 9 of last 10 As Underdog (90%)", lines: lines), sport: .nba, kickoff: "2026-12-22T23:30:00Z"
        ))
        XCTAssertEqual(item.trendText, "Under 9 of last 10 As Underdog")
        XCTAssertEqual(item.selection, "Under 224.5")
        XCTAssertEqual(item.oddsText, "-115")
        XCTAssertEqual(item.fractionText, "9/10")
        XCTAssertEqual(item.expiresAt, ISO8601DateFormatter().date(from: "2026-12-22T23:30:00Z"))

        let overOnly = try XCTUnwrap(OutliersWidgetService.trendWidgetItem(
            card("Under 9 of last 10 games (90%)", lines: [lines[0]]), sport: .nba, kickoff: nil
        ))
        XCTAssertEqual(overOnly.selection, "Total", "An Over price must not sit beside an Under trend")
        XCTAssertNil(overOnly.oddsText)
    }

    func testParlayNamesEachLegOnceAndExpiresWithTheFirst() throws {
        func leg(_ subject: String, _ bet: String, backed: String?, time: String) -> ParlayLeg {
            ParlayLeg(
                kind: .team, sport: .mlb, category: .recentForm, gameKey: bet, matchupLabel: "CHC @ CWS", gameTimeEt: time,
                subject: subject, teamAbbr: "CWS", playerId: nil, betText: bet, odds: -110, evidence: "Won 5 straight games",
                streakN: 5, marketKey: "ml", backedTeamAbbr: backed, totalsFamily: nil, totalsSide: nil
            )
        }
        let item = try XCTUnwrap(OutliersWidgetService.parlayWidgetItem(ParlayTicket(
            id: "t", category: .recentForm,
            legs: [leg("White Sox", "CWS ML", backed: "CWS", time: "2026-12-23T01:00:00Z"),
                   leg("White Sox", "Over 8.5", backed: nil, time: "2026-12-22T23:00:00Z")],
            combinedOddsText: "+264"
        )))
        XCTAssertEqual(item.selection, "White Sox ML, CHC @ CWS Over 8.5")
        XCTAssertEqual(item.legCount, 2)
        XCTAssertEqual(item.expiresAt, ISO8601DateFormatter().date(from: "2026-12-22T23:00:00Z"))
    }
}
