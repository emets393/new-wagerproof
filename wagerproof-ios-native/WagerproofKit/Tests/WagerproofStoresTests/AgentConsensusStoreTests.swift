import XCTest
import WagerproofModels
@testable import WagerproofStores

private actor ConsensusRequests {
    var calls: [[String]] = []
    private var pending: CheckedContinuation<Void, Never>?

    func record(_ dates: [String]) async {
        calls.append(dates)
        if calls.count == 1 { await withCheckedContinuation { pending = $0 } }
    }

    func resume() { pending?.resume() }
}

final class AgentConsensusStoreTests: XCTestCase {
    @MainActor
    func testExpandedDatesDuringFetchAndDuplicateJoin() async throws {
        let requests = ConsensusRequests()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AgentConsensusStore(cache: .init(directory: dir)) { _, dates in
            await requests.record(dates)
            return [:]
        }
        let first = Task { await store.load(sport: .mlb, dates: ["2026-12-25"]) }
        while await requests.calls.isEmpty { await Task.yield() }
        XCTAssertEqual(store.phase(for: .mlb, date: "2026-12-25"), .loading)
        let wider = Task { await store.load(sport: .mlb, dates: ["2026-12-26", "2026-12-25", "TBD", "2026-12-25"]) }
        let duplicate = Task { await store.ensureLoaded(sport: .mlb, date: "2026-12-25") }
        await Task.yield()
        await requests.resume()
        await first.value
        await wider.value
        await duplicate.value
        await store.load(sport: .mlb, dates: ["2026-12-25", "2026-12-26"])
        let calls = await requests.calls
        XCTAssertEqual(calls, [["2026-12-25"], ["2026-12-26"]])
        XCTAssertEqual(store.phase(for: .mlb, date: "2026-12-25"), .loaded)
        XCTAssertEqual(store.bySport[.mlb], [:])
    }

    @MainActor
    func testDiskRestoreRevalidatesAndKeepsRowsOnError() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ConsensusSnapshotCache(directory: dir)
        let row = GameAgentConsensus(gameId: "1", gameDate: "2026-12-25", agents: 18, side: "Under",
            sideAgents: 15, marketAgents: 16, agreement: 0.9375, threshold: 8, flagged: true,
            avatars: [.init(avatarId: "agent", name: "Sam", spriteIndexOverride: 4, color: nil)])
        let other = GameAgentConsensus(gameId: "2", gameDate: "2026-12-26", agents: 2, side: "Over",
            sideAgents: 2, agreement: 1, threshold: 8, flagged: false, avatars: [])
        let seed = AgentConsensusStore(cache: cache) { _, _ in ["1": row, "2": other] }
        await seed.load(sport: .nfl, dates: ["2026-12-25", "2026-12-26"])
        let wrongDate = await cache.read(.nfl)?.saved["2026-12-27"]
        let expired = await cache.read(.nfl, now: Date().addingTimeInterval(901))
        XCTAssertNil(wrongDate)
        XCTAssertNil(expired)
        let requests = ConsensusRequests()
        let store = AgentConsensusStore(cache: cache) { _, dates in
            await requests.record(dates)
            return await requests.calls.count == 1 ? nil : [:]
        }
        let refresh = Task { await store.load(sport: .nfl, dates: ["2026-12-25", "2026-12-26"]) }
        while await requests.calls.isEmpty { await Task.yield() }
        XCTAssertEqual(store.phase(for: .nfl, date: "2026-12-25"), .refreshing)
        XCTAssertEqual(store.consensus(for: .nfl, gameId: "1"), row)
        await requests.resume()
        await refresh.value
        XCTAssertEqual(store.phase(for: .nfl, date: "2026-12-25"), .failed)
        XCTAssertEqual(store.consensus(for: .nfl, gameId: "1"), row)
        await store.ensureLoaded(sport: .nfl, date: "2026-12-25")
        XCTAssertEqual(store.consensus(for: .nfl, gameId: "2"), other)
        XCTAssertEqual(store.phase(for: .nfl, date: "2026-12-26"), .failed)
        XCTAssertEqual(store.phase(for: .nfl, date: "2026-12-25"), .loaded)
        XCTAssertNil(store.consensus(for: .nfl, gameId: "1"))
    }
}
