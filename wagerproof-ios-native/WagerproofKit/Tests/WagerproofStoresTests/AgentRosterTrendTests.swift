import XCTest
@testable import WagerproofServices
import WagerproofStores

final class AgentRosterTrendTests: XCTestCase {
    func testWeekUsesLocalDaysAcrossSpringForward() throws {
        // March 9 at 00:30 in Los Angeles, after a 23-hour Sunday.
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-09T07:30:00Z"))
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let window = RosterTrendWindow(now: now, timeZone: zone)
        XCTAssertEqual(window.dates, [
            "2026-03-03", "2026-03-04", "2026-03-05", "2026-03-06",
            "2026-03-07", "2026-03-08", "2026-03-09"
        ])
        let prior = RosterTrendWindow(now: now.addingTimeInterval(-3600), timeZone: zone)
        XCTAssertEqual(prior.dates.last, "2026-03-08")
    }

    func testCountsWonAndLostSinglesAndOneResultPerTicket() throws {
        let window = RosterTrendWindow()
        let start = window.dates[0]
        let today = window.dates[6]
        let ticket = try JSONDecoder().decode(RosterTrendWindow.Grade.self, from: Data("""
            {"id":"p", "avatar_id":"a", "day":"\(today)", "result":"lost",
             "legs":[{"result":"won"}, {"result":"lost"}, {"result":"lost"}]}
            """.utf8))
        let results = window.summarize(
            ids: ["A", "b"],
            singles: [
                .init(id: "1", avatarID: "a", day: start, result: "lost"),
                .init(id: "2", avatarID: "a", day: today, result: "won"),
                .init(id: "3", avatarID: "a", day: today, result: "push"),
                .init(id: "4", avatarID: "a", day: today, result: "pending"),
                .init(id: "5", avatarID: "a", day: "2000-01-01", result: "won")
            ],
            tickets: [ticket, .init(id: "q", avatarID: "b", day: start, result: "won")],
            profiles: []
        )
        let first = try XCTUnwrap(results["A"])
        XCTAssertEqual(first.days.count, 7)
        XCTAssertEqual(first.days.first, .init(wins: 0, losses: 1))
        XCTAssertEqual(first.days.last, .init(wins: 1, losses: 1))
        XCTAssertTrue(first.days.dropFirst().dropLast().allSatisfy { $0.wins == 0 && $0.losses == 0 })
        XCTAssertNil(first.spriteIndex)
        XCTAssertEqual(results["b"]?.days.first, .init(wins: 1, losses: 0))
    }

    func testSavedCharacterSurvivesAWeekWithoutSettledBets() throws {
        let profile = try JSONDecoder().decode(AgentAppearance.self, from: Data("""
            {"id":"a", "sprite_index":0}
            """.utf8))
        let results = RosterTrendWindow().summarize(
            ids: ["a", "b"], singles: [], tickets: [], profiles: [profile]
        )
        XCTAssertEqual(results["a"]?.spriteIndex, 0)
        XCTAssertNil(results["b"]?.spriteIndex)
        XCTAssertEqual(results["a"]?.days, Array(repeating: .init(wins: 0, losses: 0), count: 7))
    }

    func testWeeklyFormHidesMissingHistoryAndShowsGradedTies() {
        let empty = AgentRosterTrend.Day(wins: 0, losses: 0)
        var days = Array(repeating: empty, count: 7)
        XCTAssertTrue(AgentRosterTrend(days: days).cumulativeForm.isEmpty)
        days[2] = .init(wins: 1, losses: 1)
        XCTAssertEqual(AgentRosterTrend(days: days).cumulativeForm, Array(repeating: 0, count: 8))
        days[0] = .init(wins: 1, losses: 0)
        days[6] = .init(wins: 0, losses: 1)
        XCTAssertEqual(AgentRosterTrend(days: days).cumulativeForm, [0, 1, 1, 1, 1, 1, 1, 0])
        XCTAssertTrue(AgentRosterTrend(days: Array(days.dropLast())).cumulativeForm.isEmpty)
    }

    func testFollowedCharacterIsPassedToAgent() {
        let follow = FollowedAgentsStore.FollowedAgent(
            avatarId: "a", name: "Agent", avatarEmoji: "", avatarColor: "#ffffff",
            isFavorite: false, spriteIndex: 5
        )
        XCTAssertEqual(follow.agentWithPerformance.agent.spriteIndexOverride, 5)
    }

    func testEmptyRosterDoesNotQuerySupabase() async throws {
        let result = try await AgentService.fetchRosterTrends(agentIDs: [])
        XCTAssertTrue(result.isEmpty)
    }
}
