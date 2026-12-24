import XCTest
import WagerproofModels
@testable import WagerproofServices
@testable import WagerproofStores

@MainActor
final class AgentGradeStoreTests: XCTestCase {
    private actor Server {
        var ledgers: [String: AgentGradeLedger] = [:]
        var fails = false
        private(set) var calls: [[String]] = []

        func set(_ id: String, wins: Int, losses: Int) {
            ledgers[id] = AgentGradeLedger(
                Array(repeating: .init(result: .won, stake: 1, odds: "-110", day: "2026-12-20"), count: wins)
                    + Array(repeating: .init(result: .lost, stake: 1, odds: "-110", day: "2026-12-20"), count: losses)
            )
        }
        func set(fails: Bool) { self.fails = fails }
        func fetch(_ ids: [String]) throws -> [String: AgentGradeLedger] {
            calls.append(ids)
            if fails { throw URLError(.timedOut) }
            return Dictionary(uniqueKeysWithValues: ids.map { ($0, ledgers[$0] ?? .init()) })
        }
    }

    private var clock = ISO8601DateFormatter().date(from: "2026-12-24T18:00:00Z")!

    private func store(_ server: Server) -> AgentGradeStore {
        AgentGradeStore(delay: .zero, now: { self.clock }, fetch: { try await server.fetch($0) })
    }

    private func record(_ id: String, _ wins: Int, _ losses: Int) -> AgentPerformance {
        AgentPerformance(avatarId: id, totalPicks: wins + losses, wins: wins, losses: losses)
    }

    func testRowsShareOneReadAndMatchIDsInAnyCase() async {
        let server = Server()
        await server.set("a", wins: 55, losses: 45)
        await server.set("b", wins: 50, losses: 50)
        let store = store(server)
        store.request(record("A", 55, 45))
        store.request(record("a", 55, 45))
        store.request(record("b", 50, 50))
        XCTAssertEqual(store.status(for: record("a", 55, 45)), .loading)
        await store.worker?.value
        let calls = await server.calls
        XCTAssertEqual(calls, [["a", "b"]])
        guard case .graded(let grade) = store.status(for: record("A", 55, 45)) else { return XCTFail() }
        XCTAssertEqual(grade.letter, .aMinus)
        store.request(record("a", 55, 45))
        XCTAssertNil(store.worker)
    }

    func testSwitchingAccountsClearsGradesAndCancelsQueuedHistory() async {
        let server = Server()
        let store = store(server)
        let row = record("a", 55, 45)
        await server.set("a", wins: 55, losses: 45)
        store.bind(userID: "owner")
        store.request(row)
        await store.worker?.value
        guard case .graded = store.status(for: row) else { return XCTFail() }
        store.bind(userID: "viewer")
        XCTAssertEqual(store.status(for: row), .loading)
        store.request(row)
        let old = store.worker
        store.bind(userID: nil)
        await old?.value
        XCTAssertEqual(store.status(for: row), .loading)
        XCTAssertNil(store.worker)
    }

    func testShortRecordsNeverReachTheNetwork() async {
        let server = Server()
        let store = store(server)
        store.request(record("a", 10, 9))
        store.request(nil)
        XCTAssertNil(store.worker)
        XCTAssertEqual(store.status(for: record("a", 10, 9)), .unrated(.smallSample(decided: 19)))
    }

    func testANewResultReloadsWithoutFlashingUnrated() async {
        let server = Server()
        await server.set("a", wins: 20, losses: 20)
        let store = store(server)
        store.request(record("a", 20, 20))
        await store.worker?.value
        await server.set("a", wins: 21, losses: 20)
        store.request(record("a", 21, 20))
        XCTAssertEqual(store.status(for: record("a", 21, 20)), .loading)
        await store.worker?.value
        guard case .graded(let grade) = store.status(for: record("a", 21, 20)) else { return XCTFail() }
        XCTAssertEqual(grade.ledger.wins, 21)
    }

    func testDeniedHistoryIsUnratedAndRetriesAfterAMinute() async {
        let server = Server()
        let store = store(server)
        let performance = record("a", 30, 20)
        store.request(performance)
        await store.worker?.value
        XCTAssertEqual(store.status(for: performance), .unrated(.incompleteHistory))
        store.request(performance)
        XCTAssertNil(store.worker)
        clock += 61
        await server.set("a", wins: 30, losses: 20)
        store.request(performance)
        await store.worker?.value
        guard case .graded = store.status(for: performance) else { return XCTFail() }
    }

    func testAFailedReadIsNotAGrade() async {
        let server = Server()
        await server.set(fails: true)
        let store = store(server)
        let performance = record("a", 30, 20)
        store.request(performance)
        await store.worker?.value
        XCTAssertEqual(store.status(for: performance), .unrated(.unavailable))
    }

    func testRowsDecodeNumbersStringsAndRepricedParlays() throws {
        let rows = try JSONDecoder().decode([AgentGradeRow].self, from: Data("""
            [{"id":"1","avatar_id":"a","day":"2026-12-20","result":"won","units":1.5,"odds":"-110"},
             {"id":"2","avatar_id":"a","day":"2026-12-20","result":"lost","units":"2.0","odds":null},
             {"id":"3","avatar_id":"a","day":"2026-12-20","result":"won","units":1,"odds":"+600","settled":3.64}]
            """.utf8))
        XCTAssertEqual(rows[0].single.stake, 1.5)
        XCTAssertTrue(rows[0].single.isPriced)
        XCTAssertEqual(rows[1].single.stake, 2)
        XCTAssertFalse(rows[1].single.isPriced)
        XCTAssertEqual(rows[2].parlay.payout, 2.64, accuracy: 1e-9)
    }
}
