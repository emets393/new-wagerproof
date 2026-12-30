import XCTest
@testable import WagerproofModels

final class WidgetDataPayloadTests: XCTestCase {
    func testLegacyPayloadWithoutLastUpdatedStillDecodes() throws {
        let json = #"{"topAgentPicks":[],"topOutliers":[]}"#

        let payload = try JSONDecoder().decode(
            WidgetDataPayload.self,
            from: Data(json.utf8)
        )

        XCTAssertEqual(payload.lastUpdated, "")
        XCTAssertTrue(payload.editorPicks.isEmpty)
        XCTAssertTrue(payload.fadeAlerts.isEmpty)
        XCTAssertTrue(payload.polymarketValues.isEmpty)
        XCTAssertTrue(payload.topAgentPicks.isEmpty)
        XCTAssertTrue(payload.topOutliers.isEmpty)
        XCTAssertTrue(payload.outlierMarkets.isEmpty)
    }

    func testCombinedWidgetDomainsSurviveRoundTrip() throws {
        let agent = TopAgentWidgetData(
            agentId: "agent-1",
            agentName: "Sharp Edge",
            agentEmoji: "\u{1F916}",
            agentColor: "#6366f1",
            isFavorite: true,
            netUnits: 4.5,
            winRate: 62,
            currentStreak: 3,
            record: "8-5",
            picks: []
        )
        let outlier = OutlierAlertForWidget(
            id: "value-game-1",
            kind: .value,
            sport: "nfl",
            awayTeam: "Away",
            homeTeam: "Home",
            marketType: "Spread",
            side: "Away",
            confidence: 64
        )
        let original = WidgetDataPayload(
            topAgentPicks: [agent],
            topOutliers: [outlier],
            outlierMarkets: [
                OutliersWidgetMarketData(
                    id: "moneyline",
                    title: "Moneyline",
                    symbolName: "dollarsign.circle.fill",
                    items: [
                        OutliersWidgetItem(
                            id: "moneyline-game-1",
                            sport: "MLB",
                            matchup: "Away @ Home",
                            subject: "Home",
                            selection: "Moneyline",
                            oddsText: "-110",
                            hitCount: 9,
                            sampleSize: 10,
                            additionalTrendCount: 2
                        )
                    ],
                    totalCount: 3
                )
            ],
            lastUpdated: "2026-07-19T12:00:00Z"
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(WidgetDataPayload.self, from: data)

        XCTAssertEqual(decoded.topAgentPicks, [agent])
        XCTAssertEqual(decoded.topOutliers, [outlier])
        XCTAssertEqual(decoded.outlierMarkets, original.outlierMarkets)
        XCTAssertEqual(decoded.outlierMarkets.first?.items.first?.fractionText, "9/10")
        XCTAssertEqual(decoded.lastUpdated, original.lastUpdated)
    }

    func testLegacyAgentGetsStableAvatarAndEmptyForm() throws {
        let json = #"{"agentId":"agent-legacy","agentName":"Legacy","currentStreak":2,"record":"5-3","picks":[]}"#

        let agent = try JSONDecoder().decode(
            TopAgentWidgetData.self,
            from: Data(json.utf8)
        )

        XCTAssertEqual(agent.bestStreak, 0)
        XCTAssertEqual(agent.spriteIndex, AgentSpriteIndex.forSeed("agent-legacy"))
        XCTAssertTrue(agent.form.isEmpty)
    }

    func testWidgetPreservesSavedShapeGradientAndTiedWeek() throws {
        let json = #"""
        {"agentId":"a","agentName":"Test","spriteIndex":0,"agentColor":"gradient:#345678,#ABCDEF",
         "weeklyForm":[0,1,1,0,0,-1,-1,0]}
        """#
        let agent = try JSONDecoder().decode(TopAgentWidgetData.self, from: Data(json.utf8))
        XCTAssertEqual(agent.spriteIndex, 0)
        XCTAssertEqual(agent.agentColor, "gradient:#345678,#ABCDEF")
        XCTAssertEqual(agent.form, [0, 1, 1, 0, 0, -1, -1, 0])
        let encoded = try JSONEncoder().encode(agent)
        XCTAssertEqual(try JSONDecoder().decode(TopAgentWidgetData.self, from: encoded), agent)
    }

    func testInvalidShapeAndLegacyPerPickFormAreIgnored() throws {
        let json = #"""
        {"agentId":"a","agentName":"Test","spriteIndex":8,"form":[0,1,1,0,0,-1,-1,0]}
        """#
        let agent = try JSONDecoder().decode(TopAgentWidgetData.self, from: Data(json.utf8))
        XCTAssertEqual(agent.spriteIndex, AgentSpriteIndex.forSeed("a"))
        XCTAssertTrue(agent.form.isEmpty)
    }

    func testTrendOutlierKindRoundTrips() throws {
        let original = OutlierAlertForWidget(
            id: "trend-1",
            kind: .trend,
            sport: "mlb",
            awayTeam: "Away",
            homeTeam: "Home",
            marketType: "Moneyline",
            side: "Home",
            confidence: 72
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(OutlierAlertForWidget.self, from: data)

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.kind, .trend)
    }

    // MARK: - Widget dates, access and storage

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testGameTimesAreEasternAndMoveWithTheEntryDate() {
        let start = date("2026-12-23T00:30:00Z")
        XCTAssertEqual(WidgetClock.gameTime(start, dateKey: "2026-12-22", now: date("2026-12-22T17:00:00Z")), "7:30 PM ET")
        XCTAssertEqual(WidgetClock.gameTime(start, dateKey: "2026-12-22", now: date("2026-12-21T17:00:00Z")), "Tue 7:30 PM ET")
        XCTAssertEqual(WidgetClock.gameTime(nil, dateKey: "2026-12-22", now: date("2026-12-22T17:00:00Z")), "Today")
        XCTAssertEqual(WidgetClock.gameTime(nil, dateKey: "2027-01-10", now: date("2026-12-22T17:00:00Z")), "Jan 10")
    }

    func testKickoffWithoutAZoneLastsThroughItsEasternDay() {
        XCTAssertEqual(WidgetClock.expiry(ofKickoff: "2026-12-22T18:00:00-05:00"), date("2026-12-22T23:00:00Z"))
        XCTAssertEqual(WidgetClock.expiry(ofKickoff: "2026-12-22"), date("2026-12-23T05:00:00Z"))
        XCTAssertEqual(WidgetClock.expiry(ofKickoff: "2026-12-22 19:00"), date("2026-12-23T05:00:00Z"))
        XCTAssertNil(WidgetClock.expiry(ofKickoff: "TBD"))
    }

    func testOldOutlierRowsStillDecodeAndNewFieldsExpireThem() throws {
        let old = #"{"id":"a","sport":"mlb","matchup":"A @ B","subject":"A","selection":"ML","hitCount":9,"sampleSize":10,"additionalTrendCount":0}"#
        let item = try JSONDecoder().decode(OutliersWidgetItem.self, from: Data(old.utf8))
        XCTAssertNil(item.trendText)
        XCTAssertNil(item.expiresAt)
        let start = date("2026-12-22T23:00:00Z")
        let dated = OutliersWidgetItem(id: "b", sport: "mlb", matchup: "", subject: "", selection: "", hitCount: 1, sampleSize: 1, expiresAt: start)
        let market = OutliersWidgetMarketData(id: "moneyline", title: "Moneyline", symbolName: "", items: [item, dated], totalCount: 2)
        XCTAssertEqual(market.upcoming(at: start.addingTimeInterval(-1)).map(\.id), ["a", "b"])
        XCTAssertEqual(market.upcoming(at: start).map(\.id), ["a"])
        XCTAssertEqual(OutliersWidgetMarketData.title(forId: "anytime-td"), "Anytime TD")
        XCTAssertEqual(OutliersWidgetMarketData.title(forId: "passing-tds"), "Passing TDs")
    }

    func testAgentShowsOpenPickThenResult() {
        let agent = TopAgentWidgetData(
            agentId: "a", agentName: "A", agentEmoji: "", agentColor: "", isFavorite: false, netUnits: 0, currentStreak: 0, record: "0-0",
            picks: [
                AgentPickForWidget(id: "open", sport: "nba", matchup: "", pickSelection: "", gameDate: "2026-12-22"),
                AgentPickForWidget(id: "won", sport: "nba", matchup: "", pickSelection: "", result: "won", gameDate: "2026-12-21")
            ]
        )
        XCTAssertFalse(agent.hasResults)
        XCTAssertEqual(agent.currentPick(at: date("2026-12-22T17:00:00Z"))?.id, "open")
        // 11:30 PM Eastern is still the 22nd, although it is the 23rd in UTC.
        XCTAssertEqual(agent.currentPick(at: date("2026-12-23T04:30:00Z"))?.id, "open")
        XCTAssertEqual(agent.currentPick(at: date("2026-12-23T17:00:00Z"))?.id, "won")
    }

    func testResetRemovesTheLastAccountsPicksAndPlan() throws {
        let suite = "WidgetDataPayloadTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        PicksWidgetCache.write(PicksWidgetSnapshot(items: [], updatedAt: date("2026-12-22T17:00:00Z")), to: defaults)
        PicksWidgetCache.write(WidgetAccess(isSignedIn: true, picks: true, agents: true, outliers: true), to: defaults)
        XCTAssertNotNil(PicksWidgetCache.picks(in: defaults))

        PicksWidgetCache.reset(isSignedIn: false, in: defaults)
        XCTAssertNil(PicksWidgetCache.picks(in: defaults))
        XCTAssertEqual(PicksWidgetCache.access(in: defaults), .signedOut)
        PicksWidgetCache.reset(isSignedIn: true, in: defaults)
        XCTAssertNil(PicksWidgetCache.access(in: defaults))
    }
}
