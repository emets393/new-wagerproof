import XCTest
@testable import WagerproofModels

final class AgentSwarmDemoTests: XCTestCase {
    /// The start of a step, reached by playing from the top.
    private func demo(at step: AgentSwarmDemo.Step, plus seconds: Double = 0) -> AgentSwarmDemo {
        let before = AgentSwarmDemo.Step.allCases.prefix { $0 != step }.reduce(0) { $0 + $1.duration }
        // A hair past the boundary, so rounding cannot land on the step before.
        return AgentSwarmDemo().advanced(by: before + seconds + 0.0001)
    }

    // MARK: Playback

    func testTheReviewIsShortAndStartsWithNoPicks() {
        XCTAssertEqual(AgentSwarmDemo().step, .scanning)
        XCTAssertEqual(AgentSwarmDemo().delivered, 0)
        XCTAssertEqual(AgentSwarmDemo.loop - AgentSwarmDemo.Step.picks.duration, 6.77, accuracy: 0.0001)
        for step in AgentSwarmDemo.Step.allCases {
            XCTAssertEqual(demo(at: step).step, step)
            XCTAssertEqual(demo(at: step).delivered, 0)
        }
    }

    func testItLoopsWhileTheSwarmClockKeepsRunning() {
        let start = demo(at: .history, plus: 0.2)
        let later = start.advanced(by: AgentSwarmDemo.loop * 400 + 0.1)
        XCTAssertEqual(later.step, .history)
        XCTAssertEqual(later.elapsed, start.elapsed + 0.1, accuracy: 0.0001)
        XCTAssertEqual(later.clock, start.clock + AgentSwarmDemo.loop * 400 + 0.1, accuracy: 0.0001)
    }

    func testChoosingAStepDoesNotRestartTheSwarm() {
        var demo = demo(at: .odds)
        let clock = demo.clock
        demo.select(.strategy, playing: true)
        XCTAssertEqual(demo.step, .strategy)
        XCTAssertEqual(demo.elapsed, 0)
        XCTAssertEqual(demo.clock, clock)
    }

    func testAFrameFromBeforeThePauseChangesNothing() {
        XCTAssertEqual(demo(at: .news).advanced(by: -0.02), demo(at: .news))
    }

    func testOnlyTwoWaySourcesAnswer() {
        for step in AgentSwarmDemo.Step.allCases {
            XCTAssertFalse(demo(at: step).isAnswering)
            XCTAssertEqual(demo(at: step, plus: step.duration * 0.6).isAnswering, step.isTwoWay)
        }
    }

    // MARK: Tickets

    func testTicketsLeaveAndLandOneAtATime() {
        XCTAssertEqual(demo(at: .news).ticket(0), .waiting)
        let first = demo(at: .picks, plus: 0.22)
        XCTAssertEqual(first.delivered, 0)
        guard case .flying(let part) = first.ticket(0) else { return XCTFail("The first ticket should be in the air") }
        XCTAssertEqual(part, 0.5, accuracy: 0.001)
        XCTAssertEqual(first.ticket(1), .waiting)

        // Each one lands before the next leaves.
        XCTAssertEqual([0.45, 0.67, 1.11, 1.13, 1.79, 1.81, 5.0].map { demo(at: .picks, plus: $0).delivered }, [1, 1, 1, 2, 2, 3, 3])
        XCTAssertEqual(demo(at: .picks, plus: 0.6).ticket(1), .waiting)
        XCTAssertEqual(demo(at: .picks, plus: 1.13).sinceLanding ?? -1, 0.01, accuracy: 0.001)
    }

    func testThePicksHoldThenTheNextLoopStartsEmpty() {
        let done = demo(at: .picks, plus: 1.9)
        XCTAssertEqual(done.advanced(by: 3).delivered, 3)
        XCTAssertEqual(done.advanced(by: 3.3).step, .scanning)
        XCTAssertEqual(done.advanced(by: 3.3).delivered, 0)
    }

    // MARK: Step by step

    func testSteppingVisitsEveryStepAndEveryPick() {
        var demo = AgentSwarmDemo()
        var seen: [AgentSwarmDemo.Step] = []
        for _ in 0..<8 {
            demo.stepForward()
            seen.append(demo.step)
        }
        XCTAssertEqual(seen, Array(AgentSwarmDemo.Step.allCases.dropFirst()))
        var counts = [demo.delivered]
        for _ in 0..<2 {
            demo.stepForward()
            counts.append(demo.delivered)
        }
        XCTAssertEqual(counts, [1, 2, 3])
        demo.stepForward()
        XCTAssertEqual(demo.step, .scanning)
        XCTAssertEqual(demo.delivered, 0)
    }

    func testSteppingNeverLeavesTheFollowingTicketInFlight() {
        var demo = AgentSwarmDemo()
        demo.select(.picks, playing: false)
        for count in 1...AgentSwarmDemo.ticketCount {
            XCTAssertEqual(demo.delivered, count)
            for index in 0..<AgentSwarmDemo.ticketCount {
                XCTAssertEqual(demo.ticket(index), index < count ? .landed : .waiting)
            }
            demo.stepForward()
        }
    }

    // MARK: Live counts

    func testCoverageLeavesOutWhatDidNotLoad() throws {
        let now = AgentSwarmFormat.instant("2026-12-23T22:30:00+00:00")!
        func coverage(_ report: AgentSwarmSportReport) -> String? {
            AgentSwarmReport(sports: [report])
                .coverage(timeZone: TimeZone(identifier: "America/Chicago")!, locale: Locale(identifier: "en_US"))?
                .replacingOccurrences(of: "\u{202f}", with: " ")
        }
        let game = try JSONDecoder().decode([AgentSwarmRow].self, from: Data(#"[{"game":"A"}]"#.utf8))
        let slate = AgentSwarmSlate.today(game, now: now)
        let picks = AgentSwarmSource.rows([AgentSwarmRow(game: "A", market: "spread", tier: "active", updated: "2026-12-23T22:12:08+00:00")])
        let props = try AgentSwarmSource.rows(JSONDecoder().decode([AgentSwarmRow].self, from: Data("""
        [{"game":"A","player":"1","market":"points","updated":"2026-12-23T22:20:00+00:00"},{"game":"A","player":"2","market":"points"}]
        """.utf8)))

        XCTAssertEqual(coverage(.build(sport: .nba, slate: slate, picks: picks, props: props, now: now)),
                       "1 matchup · 2 player props · Dec 23, 4:12 PM CT")
        XCTAssertEqual(coverage(.build(sport: .nba, slate: slate, picks: picks, props: .failed, now: now)),
                       "1 matchup · Dec 23, 4:12 PM CT")
        XCTAssertEqual(coverage(.build(sport: .nba, slate: .today([], now: now), picks: picks, props: props, now: now)),
                       "No upcoming matchups")
        XCTAssertNil(coverage(.unavailable(.nfl)))
    }
}
