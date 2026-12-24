import XCTest
@testable import WagerproofModels
@testable import WagerproofServices
@testable import WagerproofStores

final class AgentReviewProgressTests: XCTestCase {
    private func run(_ phase: String?, id: String = "r1", checks: Int? = nil) throws -> TriggerV3RunStatus {
        var metadata: [String: Any] = [:]
        metadata["phase"] = phase
        metadata["toolCalls"] = checks
        let json = try JSONSerialization.data(withJSONObject: ["id": id, "status": "EXECUTING", "metadata": metadata])
        return try JSONDecoder().decode(TriggerV3RunStatus.self, from: json)
    }

    func testStepsFollowTheWorkersPhases() throws {
        var progress = AgentReviewProgress()
        var seen: [AgentReviewProgress.Step] = []
        for (phase, checks) in [("queued", nil), ("starting", nil), ("loading_slate", nil), ("analyzing", 0),
                                ("analyzing", 3), ("finalizing", 9), ("submitting", 9), ("done", 9)] as [(String, Int?)] {
            progress.update(try run(phase, checks: checks))
            seen.append(progress.step)
        }
        XCTAssertEqual(seen, [.odds, .odds, .odds, .odds, .strategy, .finalizing, .finalizing, .finalizing])
        XCTAssertEqual(progress.checks, 9)
    }

    func testAQueuedRunReportsNoWork() throws {
        var progress = AgentReviewProgress()
        progress.update(try run(nil))
        progress.update(try run("queued"))
        XCTAssertFalse(progress.hasStarted)
        progress.update(try run("loading_slate"))
        XCTAssertTrue(progress.hasStarted)
    }

    func testARejectedSubmissionDoesNotUndoSteps() throws {
        var progress = AgentReviewProgress()
        progress.update(try run("submitting", checks: 8))
        progress.update(try run("analyzing", checks: 2))
        XCTAssertEqual(progress.step, .finalizing)
        XCTAssertEqual(progress.checks, 8)
        progress.update(try run("a_future_phase"))
        XCTAssertEqual(progress.step, .finalizing)
    }

    func testANewRunStartsOverAndKeepsItsOrigin() throws {
        var progress = AgentReviewProgress(isWeekly: true, isAutomatic: true)
        progress.update(try run("submitting", checks: 8))
        progress.update(try run("starting", id: "r2"))
        XCTAssertEqual(progress.step, .odds)
        XCTAssertEqual(progress.checks, 0)
        XCTAssertFalse(progress.hasStarted)
        XCTAssertTrue(progress.isWeekly && progress.isAutomatic)
    }
}

@MainActor
final class AgentSwarmStoreTests: XCTestCase {
    private actor Boards {
        var down = false
        private(set) var asked: [AgentSport] = []
        func set(down: Bool) { self.down = down }
        func report(_ sport: AgentSport) -> AgentSwarmSportReport {
            asked.append(sport)
            return down ? .unavailable(sport) : .build(sport: sport, slate: .today([], now: Date()), picks: .rows([]), props: .notCovered, now: Date())
        }
    }

    func testLoadsOnlyTheAgentsSportsInAStableOrder() async {
        let boards = Boards()
        let store = AgentSwarmStore { sport, _ in await boards.report(sport) }
        await store.load(sports: [.mlb, .nfl])
        XCTAssertEqual(store.report?.sports.map(\.sport), [.nfl, .mlb])
        let asked = await boards.asked
        XCTAssertEqual(Set(asked), [.nfl, .mlb])
    }

    func testAFailedRefreshKeepsWhatIsOnScreen() async {
        let boards = Boards()
        let store = AgentSwarmStore { sport, _ in await boards.report(sport) }
        await store.load(sports: [.nba])
        await boards.set(down: true)
        await store.load(sports: [.nba], refresh: true)
        XCTAssertEqual(store.report?.isUnavailable, false)
        // Another set of sports never inherits it.
        await store.load(sports: [.nfl])
        XCTAssertEqual(store.report?.isUnavailable, true)
        XCTAssertFalse(store.isLoading)
    }

    func testPagingReadsPastTheResponseLimit() async throws {
        let rows = (0..<1_996).map { AgentSwarmRow(game: "\($0)", market: nil, tier: nil, updated: nil) }
        let all = try await AgentSwarmService.pages { from, to in
            from < rows.count ? Array(rows[from...min(to, rows.count - 1)]) : []
        }
        XCTAssertEqual(all.map(\.game), rows.map(\.game))
    }
}
