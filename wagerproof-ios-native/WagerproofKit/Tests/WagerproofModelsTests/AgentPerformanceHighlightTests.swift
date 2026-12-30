import XCTest
@testable import WagerproofModels

final class AgentPerformanceHighlightTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func pick(_ id: Int, _ date: String, _ result: AgentPick.PickResultStatus = .won,
                      odds: String? = "+100", sport: AgentSport = .nba) -> AgentBetItem {
        .pick(AgentPick(id: String(id), avatarId: "a", gameId: "g", sport: sport, matchup: "",
                        gameDate: date, betType: "spread", pickSelection: "BOS", odds: odds,
                        units: 1, confidence: 3, reasoningText: "", keyFactors: nil, result: result,
                        actualResult: nil, gradedAt: nil, createdAt: String(format: "%03d", id)))
    }

    func testRollingWeekCountsCalendarDaysAcrossDSTAndDropsOutsideLosses() throws {
        let items = [
            pick(1, "2026-03-04", .lost), pick(2, "2026-03-05"),
            pick(3, "2026-03-07"), pick(4, "2026-03-08", .lost),
            pick(5, "2026-03-09", odds: "+150"), pick(6, "2026-03-11"),
            pick(7, "2026-03-12", .lost),
        ]
        let runs = AgentPerformanceHighlight.history(items.reversed(), now: now)
        let week = try XCTUnwrap(runs.first { $0.kind == .week })
        XCTAssertEqual(week.start, "2026-03-05")
        XCTAssertEqual(week.end, "2026-03-11")
        XCTAssertEqual(week.items.map(\.id), items[1...5].map(\.id))
        XCTAssertEqual(week.items.map(\.netUnitsContribution).reduce(0, +), 3.5)
        XCTAssertFalse(runs.contains { $0.kind == .month })
    }

    func testMonthNeedsFullHistoryAndDecisionsOnMultipleDays() throws {
        let items = (1...12).map { pick($0, String(format: "2026-01-%02d", $0)) }
        XCTAssertFalse(AgentPerformanceHighlight.history(items, now: now).contains { $0.kind == .month })
        let all = items + [pick(13, "2026-01-31", .lost)]
        let month = try XCTUnwrap(AgentPerformanceHighlight.history(all, now: now).first { $0.kind == .month })
        XCTAssertEqual(month.start, "2026-01-01")
        XCTAssertEqual(month.end, "2026-01-30")
        XCTAssertEqual(month.items.count, 12)

        let sparse = (1...12).map { pick($0, "2026-01-01") } + [pick(13, "2026-01-31", .lost)]
        XCTAssertFalse(AgentPerformanceHighlight.history(sparse, now: now).contains { $0.kind != .streak })
    }

    func testStreakUsesOnlyMatchingTicketsAndIncludesInterveningPushes() throws {
        let items = [
            pick(1, "2026-04-01", .lost), pick(2, "2026-04-01"), pick(3, "2026-04-01", .push),
            pick(4, "2026-04-02", .pending), pick(5, "2026-04-02", .lost, sport: .nfl),
            pick(6, "2026-04-02"), pick(7, "2026-04-02"), pick(8, "2026-04-02", .lost),
        ]
        XCTAssertTrue(AgentPerformanceHighlight.history(items, now: now).isEmpty)
        let runs = AgentPerformanceHighlight.history(items + [items[1]], sport: .nba, now: now)
        let streak = try XCTUnwrap(runs.first)
        XCTAssertEqual(streak.kind, .streak)
        XCTAssertEqual(streak.items.map(\.id), ["pick_2", "pick_3", "pick_6", "pick_7"])
        XCTAssertEqual(streak.start, "2026-04-01")
        XCTAssertEqual(streak.end, "2026-04-02")
    }

    func testMultiSportParlayIsOneTicketAtSettledPrice() throws {
        let parlay = AgentParlay(id: "1", avatarId: "a", sport: .multi, legsCount: 3, combinedOdds: "+500",
                                 units: 1, confidence: 3, reasoningText: "",
                                 aiAuditPayload: .object(["settled_decimal": .double(2.5)]), result: .won,
                                 targetDate: "2026-01-03", createdAt: "", legs: [])
        let items = [pick(1, "2026-01-01"), pick(2, "2026-01-02"), .parlay(parlay)]
        XCTAssertTrue(AgentPerformanceHighlight.history(items, sport: .nba, now: now).isEmpty)
        let streak = try XCTUnwrap(AgentPerformanceHighlight.history(items, now: now).first)
        XCTAssertEqual(streak.items.count, 3)
        XCTAssertEqual(streak.items.map(\.netUnitsContribution).reduce(0, +), 3.5)
    }

    func testNoHighlightForFallbackPayoutsMalformedDatesOrLosingWindows() {
        let start = [pick(1, "2026-01-01"), pick(2, "2026-01-02")]
        for item in [pick(3, "2026-01-03", odds: nil), pick(3, "2026-02-30"), pick(3, "2099-12-31")] {
            XCTAssertTrue(AgentPerformanceHighlight.history(start + [item], now: now).isEmpty)
        }
        let losses = (3...7).map { pick($0, "2026-01-0\($0)", .lost) }
        XCTAssertTrue(AgentPerformanceHighlight.history(start + losses, now: now).isEmpty)
    }
}
