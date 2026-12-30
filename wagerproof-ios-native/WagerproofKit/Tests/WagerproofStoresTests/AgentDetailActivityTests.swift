import XCTest
@testable import WagerproofModels
@testable import WagerproofServices
@testable import WagerproofStores

@MainActor
final class AgentDetailActivityTests: XCTestCase {
    private struct Offline: LocalizedError { var errorDescription: String? { "Offline" } }

    /// Stands in for the ledger and the agent row.
    private actor Server {
        var rows: [AgentActivityLedgerRow] = []
        var viewer: String? = "owner"
        var isActive = false
        var canView = true
        var otherActive = 0
        var error: Error?
        var savesActive = true
        private(set) var requests: [(owner: String, through: String?)] = []
        private(set) var activeWrites: [Bool] = []
        private var holdNext = false
        private var held: CheckedContinuation<Void, Never>?

        func set(rows: [AgentActivityLedgerRow]) { self.rows = rows }
        func set(viewer: String?) { self.viewer = viewer }
        func set(error: Error?) { self.error = error }
        func set(otherActive: Int) { self.otherActive = otherActive }
        func set(isActive: Bool) { self.isActive = isActive }
        func set(canView: Bool) { self.canView = canView }
        func set(savesActive: Bool) { self.savesActive = savesActive }

        func holdNextRequest() { holdNext = true }
        func release() { held?.resume(); held = nil }
        var isHolding: Bool { held != nil }

        func runs(owner: String, through: String?, limit: Int) async throws -> [AgentActivityLedgerRow] {
            requests.append((owner, through))
            let result = Array(rows.filter { through == nil || $0.createdAt <= through! }.prefix(limit))
            if holdNext {
                holdNext = false
                await withCheckedContinuation { held = $0 }
            }
            if let error { throw error }
            return result
        }

        func write(_ value: Bool) throws {
            if let error { throw error }
            activeWrites.append(value)
            if savesActive { isActive = value }
        }

        func snapshot(_ id: String) -> AgentDetailSnapshot {
            AgentDetailSnapshot(agent: Agent(
                id: id, userId: "OWNER", name: "Agent", avatarEmoji: "", avatarColor: "#4388ff", preferredSports: [.nba],
                archetype: nil, isPublic: false, isActive: isActive, createdAt: "", updatedAt: ""
            ), canViewAgentPicks: canView)
        }
    }

    private func makeStore(_ server: Server) -> AgentDetailStore {
        AgentDetailStore(agentId: "a", backend: .init(
            viewerId: { await server.viewer },
            snapshot: { await server.snapshot($0) },
            runs: { _, owner, through, limit in try await server.runs(owner: owner, through: through, limit: limit) },
            dailyRuns: { _, owner, _ in try await server.runs(owner: owner, through: nil, limit: Int.max) },
            otherActiveAgents: { _, _ in await server.otherActive },
            setActive: { _, value in try await server.write(value) }
        ))
    }

    /// Newest first, one run per hour across several days. Higher number = newer.
    private func rows(_ numbers: ClosedRange<Int>) -> [AgentActivityLedgerRow] {
        numbers.reversed().map { row("r\($0)", at: Self.time($0)) }
    }

    private static func time(_ number: Int) -> String {
        String(format: "2026-12-%02dT%02d:00:00+00:00", 1 + number / 24, number % 24)
    }

    private func row(
        _ id: String, at created: String, started: String? = nil, status: String = "succeeded", scope: String? = "daily",
        picks: Int? = 2, weak: Bool? = false, noGames: Bool? = false
    ) -> AgentActivityLedgerRow {
        AgentActivityLedgerRow(
            id: id, createdAt: created, startedAt: started, completedAt: nil, status: status, generationType: "auto",
            runScope: scope, picksGenerated: picks, weakSlate: weak, noGames: noGames
        )
    }

    func testReviewWaitsForEvidenceAndDoesNotTreatFailureAsEmpty() async {
        let server = Server()
        let store = makeStore(server)
        XCTAssertEqual(store.dailyReviewState, .loading)
        await store.refreshSnapshot()
        XCTAssertEqual(store.dailyReviewState, .ready)
        await server.set(canView: false)
        await store.refreshSnapshot()
        XCTAssertEqual(store.dailyReviewState, .loading)
        let failed = AgentDetailStore(agentId: "a", backend: .init(snapshot: { _ in throw Offline() }))
        await failed.refreshSnapshot()
        XCTAssertEqual(failed.dailyReviewState, .unavailable)
    }

    func testReviewDistinguishesAQueuedClaimPassAndMissingTicket() async {
        let pending = AgentGenerationRunSummary(id: "q", avatarId: "a", status: "queued")
        let queued = AgentDetailStore(agentId: "a", backend: .init(snapshot: { _ in
            AgentDetailSnapshot(activeGenerationRun: pending)
        }))
        await queued.refreshSnapshot()
        XCTAssertEqual(queued.dailyReviewState, .running)
        let started = await queued.generatePicks()
        XCTAssertFalse(started, "Never dispatch another run while waiting for a handle")
        for n in [0, 2] {
            let store = AgentDetailStore(agentId: "a", backend: .init(snapshot: { _ in
                AgentDetailSnapshot(todaysGenerationRun: .init(id: "done", avatarId: "a", picksGenerated: n))
            }))
            await store.refreshSnapshot()
            XCTAssertEqual(store.dailyReviewState, n == 0 ? .passed : .reviewed)
        }
    }

    private func daily(_ id: String, type: String = "manual", status: String = "succeeded",
                       scope: String = "daily", date: String = "2026-12-23") throws -> AgentActivityLedgerRow {
        try JSONDecoder().decode(AgentActivityLedgerRow.self, from: Data("""
        {"id":"\(id)","created_at":"2026-12-24T04:00:00Z","target_date":"\(date)","status":"\(status)",
         "generation_type":"\(type)","run_scope":"\(scope)","picks_generated":0}
        """.utf8))
    }

    func testBudgetUsesManualDailyLedgerEvenWithEmptyLegacyCounters() async throws {
        let server = Server()
        let store = makeStore(server)
        let now = try XCTUnwrap(HomeFeedFormat.instant("2026-12-24T04:59:59Z"))
        // Neither a full page of unrelated activity nor a repeat read of the
        // same job can hide or double-charge a manual pass with zero tickets.
        let records = try rows(1...31) + [daily("a"), daily("a"), daily("b"), daily("c", type: "auto"),
                                         daily("d", status: "failed_terminal"), daily("e", scope: "weekly"),
                                         daily("f", date: "2000-01-01"), daily("g", status: "canceled")]
        await server.set(rows: records)
        await store.loadActivity()
        XCTAssertEqual(store.activityRuns.count, 30)
        await store.refreshManualBalance(now: now)
        XCTAssertEqual(store.regenerationsRemaining(now: now), 3)

        let midnight = now.addingTimeInterval(1)
        XCTAssertNil(store.regenerationsRemaining(now: midnight), "Yesterday's balance expires immediately")
        await store.refreshManualBalance(now: midnight)
        XCTAssertEqual(store.regenerationsRemaining(now: midnight), 5)
    }

    func testManualReservationsReleaseOnTerminalFailureAndHideOnReadFailure() async throws {
        let server = Server()
        let store = makeStore(server)
        let now = try XCTUnwrap(HomeFeedFormat.instant("2026-12-23T15:00:00Z"))
        await store.refreshSnapshot()
        await server.set(rows: try [daily("a", status: "processing"), daily("b", status: "queued"),
                                    daily("c", status: "failed_retryable"), daily("d"), daily("e")])
        await store.refreshManualBalance(now: now)
        XCTAssertEqual(store.regenerationsRemaining(now: now), 0)
        await server.set(rows: try [daily("a", status: "failed_terminal"), daily("b"), daily("c"), daily("d"), daily("e")])
        await store.refreshManualBalance(now: now)
        XCTAssertEqual(store.regenerationsRemaining(now: now), 1)

        await server.set(error: Offline())
        await store.refreshManualBalance(now: now)
        XCTAssertNil(store.regenerationsRemaining(now: now))
    }

    func testAutomaticChecksAndStaleProfileCountersDoNotSpendManualRuns() async throws {
        let now = try XCTUnwrap(HomeFeedFormat.instant("2026-12-23T15:00:00Z"))
        let automatic = try daily("automatic", type: "auto")
        let store = AgentDetailStore(agentId: "a", backend: .init(
            viewerId: { "owner" },
            snapshot: { id in
                AgentDetailSnapshot(agent: Agent(
                    id: id, userId: "owner", name: "Agent", avatarEmoji: "", avatarColor: "", preferredSports: [.nba],
                    archetype: nil, isPublic: false, isActive: true, createdAt: "", updatedAt: "",
                    dailyGenerationCount: 3, lastGenerationDate: "2026-12-23"
                ), canViewAgentPicks: true)
            },
            dailyRuns: { _, _, _ in [automatic] }
        ))
        await store.refreshSnapshot()
        await store.refreshManualBalance(now: now)
        XCTAssertEqual(store.regenerationsRemaining(now: now), 5)
    }

    func testManualResetIsNextEasternMidnightAcrossDST() throws {
        let spring = try XCTUnwrap(HomeFeedFormat.instant("2026-03-08T05:00:00Z"))
        let fall = try XCTUnwrap(HomeFeedFormat.instant("2026-11-01T04:00:00Z"))
        XCTAssertEqual(AgentDetailStore.nextManualReset(after: spring).timeIntervalSince(spring), 23 * 3600)
        XCTAssertEqual(AgentDetailStore.nextManualReset(after: fall).timeIntervalSince(fall), 25 * 3600)
    }

    func testAppOpenSourceSurvivesLedgerDecode() throws {
        let row = try JSONDecoder().decode(AgentActivityLedgerRow.self, from: Data("""
        {"id":"1","created_at":"2026-12-22T10:00:00Z","status":"succeeded",
         "generation_type":"auto","request_idempotency_key":"home-open:2026-12-22"}
        """.utf8))
        XCTAssertTrue(AgentActivityRun(row: row).startedOnAppOpen)
    }

    // MARK: - Rows

    func testLedgerRowDecodesAndMaps() throws {
        let row = try JSONDecoder().decode(AgentActivityLedgerRow.self, from: Data("""
            {"id":"1","created_at":"2026-12-22T10:00:00+00:00","started_at":"2026-12-22T10:00:05+00:00",
             "completed_at":"2026-12-22T10:02:00+00:00","status":"succeeded","generation_type":"manual",
             "run_scope":"weekly","picks_generated":0,"weak_slate":true,"no_games":false}
            """.utf8))
        XCTAssertEqual(AgentActivityRun(row: row), AgentActivityRun(
            id: "1", startedAt: "2026-12-22T10:00:05+00:00", finishedAt: "2026-12-22T10:02:00+00:00", status: "succeeded",
            generationType: "manual", isWeekly: true, picksGenerated: 0, note: "The slate was too weak to pick from."
        ))
    }

    func testQueuedRunUsesQueueTimeAndFailedRunHasNoNote() {
        let queued = AgentActivityRun(row: row("1", at: "2026-12-22T10:00:00+00:00", status: "queued", picks: nil))
        XCTAssertEqual(queued.startedAt, "2026-12-22T10:00:00+00:00")
        XCTAssertNil(queued.picksGenerated)
        XCTAssertNil(AgentActivityRun(row: row("2", at: "", status: "failed_terminal", noGames: true)).note)
    }

    // MARK: - Paging

    func testPagesAcrossDaysWithoutRepeats() async {
        let server = Server()
        await server.set(rows: rows(1...70))
        let store = makeStore(server)

        await store.loadActivity()
        XCTAssertEqual(store.activityRuns.count, 30)
        XCTAssertTrue(store.hasMoreActivity)
        while store.hasMoreActivity { await store.loadActivity(older: true) }

        XCTAssertEqual(store.activityRuns.map(\.id), (1...70).reversed().map { "r\($0)" })
        XCTAssertEqual(store.activityLoadState, .loaded)
        let requests = await server.requests
        XCTAssertTrue(requests.allSatisfy { $0.owner == "owner" })
        await store.loadActivity(older: true)
        let after = await server.requests.count
        XCTAssertEqual(after, requests.count, "Nothing is requested once every row is loaded")
    }

    func testRowsSharingATimestampAtThePageEdgeAreKept() async {
        let server = Server()
        var all = rows(1...40)
        // Index 29 ends page one. Index 30 has the same time.
        all[30] = row("twin", at: all[29].createdAt)
        await server.set(rows: all)
        let store = makeStore(server)
        await store.loadActivity()
        await store.loadActivity(older: true)
        XCTAssertEqual(store.activityRuns.map(\.id), all.map(\.id))
        XCTAssertFalse(store.hasMoreActivity)
    }

    func testEntirePageSharingOneTimestampStillAdvances() async {
        let server = Server()
        let batch = (1...65).map { row("batch-\($0)", at: Self.time(10)) }
        let all = batch + rows(1...9)
        await server.set(rows: all)
        let store = makeStore(server)
        await store.loadActivity()
        await store.loadActivity(older: true)
        await store.loadActivity(older: true)
        XCTAssertEqual(store.activityRuns.map(\.id), all.map(\.id))
        XCTAssertFalse(store.hasMoreActivity)
    }

    func testRefreshUpdatesTheTopAndKeepsOlderPages() async {
        let server = Server()
        await server.set(rows: rows(1...70))
        let store = makeStore(server)
        await store.loadActivity()
        await store.loadActivity(older: true)
        let loaded = store.activityRuns.count

        await server.set(rows: rows(1...71))
        await store.loadActivity()
        XCTAssertEqual(store.activityRuns.first?.id, "r71")
        XCTAssertEqual(store.activityRuns.count, loaded + 1)
        XCTAssertEqual(Set(store.activityRuns.map(\.id)).count, loaded + 1)
        XCTAssertTrue(store.hasMoreActivity)
    }

    func testRefreshThatLeavesAGapRestartsPaging() async {
        let server = Server()
        await server.set(rows: rows(1...40))
        let store = makeStore(server)
        await store.loadActivity()
        await store.loadActivity(older: true)
        XCTAssertFalse(store.hasMoreActivity)

        await server.set(rows: rows(1...100))
        await store.loadActivity()
        XCTAssertEqual(store.activityRuns.count, 30)
        XCTAssertTrue(store.hasMoreActivity)
    }

    // MARK: - Failure, overlap and reset

    func testFailedOlderPageKeepsRowsAndCanRetry() async {
        let server = Server()
        await server.set(rows: rows(1...40))
        let store = makeStore(server)
        await store.loadActivity()
        await server.set(error: Offline())
        await store.loadActivity(older: true)
        XCTAssertEqual(store.activityLoadState, .failed("Offline"))
        XCTAssertEqual(store.activityRuns.count, 30)
        XCTAssertTrue(store.hasMoreActivity)

        await server.set(error: nil)
        await store.loadActivity(older: true)
        XCTAssertEqual(store.activityRuns.count, 40)
        XCTAssertEqual(store.activityLoadState, .loaded)
    }

    func testNewestRequestWinsOverASlowerEarlierOne() async {
        let server = Server()
        await server.set(rows: rows(1...3))
        let store = makeStore(server)
        await server.holdNextRequest()
        let slow = Task { await store.loadActivity() }
        while await !server.isHolding { await Task.yield() }
        XCTAssertEqual(store.activityLoadState, .loading)

        await server.set(rows: rows(1...4))
        await store.loadActivity()
        await server.release()
        await slow.value
        XCTAssertEqual(store.activityRuns.first?.id, "r4")
        XCTAssertEqual(store.activityLoadState, .loaded)
    }

    func testCancelledLoadIsNotAFailure() async {
        let server = Server()
        await server.set(rows: rows(1...3))
        let store = makeStore(server)
        await server.holdNextRequest()
        let task = Task { await store.loadActivity() }
        while await !server.isHolding { await Task.yield() }
        task.cancel()
        await server.release()
        await task.value
        XCTAssertEqual(store.activityLoadState, .idle)
        XCTAssertTrue(store.activityRuns.isEmpty)
    }

    func testAnotherAccountOrSignOutClearsTheRuns() async {
        for viewer in ["someone-else", nil] {
            let server = Server()
            await server.set(rows: rows(1...40))
            let store = makeStore(server)
            await store.loadActivity()
            XCTAssertFalse(store.activityRuns.isEmpty)
            await server.set(viewer: viewer)
            await store.loadActivity(older: true)
            XCTAssertTrue(store.activityRuns.isEmpty)
            XCTAssertFalse(store.hasMoreActivity)
            guard case .failed = store.activityLoadState else { return XCTFail("Expected a failure") }
            let requests = await server.requests.count
            XCTAssertEqual(requests, 1, "The ledger is not read for a viewer who is not the owner")
        }
    }

    func testNoLedgerReadWhenTheServerDeniesAccess() async {
        let server = Server()
        await server.set(canView: false)
        let store = makeStore(server)
        await store.loadActivity()
        let requests = await server.requests.count
        XCTAssertEqual(requests, 0)
        guard case .failed = store.activityLoadState else { return XCTFail("Expected a failure") }
    }

    #if DEBUG
    func testPreviewNeverCallsTheBackend() async {
        let server = Server()
        let store = makeStore(server)
        let run = AgentActivityRun(id: "p", startedAt: "2026-12-22T10:00:00Z", status: "succeeded", generationType: "manual")
        let snapshot = await server.snapshot("a")
        store.debugSetPreview(snapshot: snapshot, history: [], working: false, activityRuns: [run])
        await store.loadActivity()
        await store.loadActivity(older: true)
        let saved = await store.setActive(true)
        XCTAssertTrue(saved)
        XCTAssertEqual(store.activityRuns, [run])
        XCTAssertEqual(store.activityLoadState, .loaded)
        let requests = await server.requests.count
        let writes = await server.activeWrites
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(writes, [])
    }
    #endif

    // MARK: - Activation

    func testActivationRefreshesTheSnapshot() async {
        let server = Server()
        await server.set(otherActive: 9)
        let store = makeStore(server)
        await store.refreshSnapshot()
        let saved = await store.setActive(true)
        XCTAssertTrue(saved)
        XCTAssertEqual(store.snapshot?.agent?.isActive, true)
        XCTAssertNil(store.lastActivationError)
    }

    func testCapBlocksActivationButNeverPausing() async {
        let server = Server()
        await server.set(otherActive: 10)
        let store = makeStore(server)
        await store.refreshSnapshot()
        let activated = await store.setActive(true)
        XCTAssertFalse(activated)
        XCTAssertNotNil(store.lastActivationError)

        await server.set(isActive: true)
        await store.refreshSnapshot()
        let paused = await store.setActive(false)
        XCTAssertTrue(paused)
        let writes = await server.activeWrites
        XCTAssertEqual(writes, [false])
    }

    func testFailedOrIgnoredWriteReturnsFalse() async {
        let server = Server()
        let store = makeStore(server)
        await store.refreshSnapshot()
        await server.set(error: Offline())
        let failed = await store.setActive(true)
        XCTAssertFalse(failed)
        XCTAssertEqual(store.lastActivationError, "Offline")

        await server.set(error: nil)
        await server.set(savesActive: false)
        let ignored = await store.setActive(true)
        XCTAssertFalse(ignored)
        XCTAssertEqual(store.snapshot?.agent?.isActive, false)
        XCTAssertNotNil(store.lastActivationError)
    }
}
