#if DEBUG
import XCTest
import WagerproofModels
import WagerproofServices
@testable import WagerproofStores

final class GamesSnapshotTests: XCTestCase {
    @MainActor
    func testRestoreWithoutSuppressingRefresh() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = GamesSnapshotCache(directory: dir)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var value = GamesSnapshot(saved: now)
        value.feed.nfl = DummyData.nfl
        value.feed.cfb = DummyData.cfb
        value.feed.nba = DummyData.nba
        value.feed.ncaab = DummyData.ncaab
        value.feed.mlb = [MLBGame(id: "1", gamePk: 1, officialDate: "2026-07-01")]
        value.ranks = ["1": SignalBoardRank(bestRoi: 5, count: 2)]
        await cache.write(value, for: .nfl)
        let result = await cache.read(.nfl, now: now)
        let saved = try XCTUnwrap(result)
        XCTAssertEqual(saved.feed.nfl, value.feed.nfl)
        XCTAssertEqual(saved.feed.cfb, value.feed.cfb)
        XCTAssertEqual(saved.feed.nba, value.feed.nba)
        XCTAssertEqual(saved.feed.ncaab, value.feed.ncaab)
        XCTAssertEqual(saved.feed.mlb, value.feed.mlb)
        let store = GamesStore()
        XCTAssertTrue(store.sortedNFL().isEmpty)
        store.restore(saved, for: .nfl)
        XCTAssertFalse(store.sortedNFL().isEmpty)
        XCTAssertTrue(store.games.mlb.isEmpty)
        XCTAssertNil(store.lastFetched[.nfl])
        XCTAssertEqual(store.signalRanks[.nfl], value.ranks)
        for offset in [-1.0, 900.0] {
            let stale = await cache.read(.nfl, now: now.addingTimeInterval(offset))
            XCTAssertNil(stale)
        }
        try Data("bad".utf8).write(to: dir.appendingPathComponent("games-v1-nfl.json"))
        let corrupt = await cache.read(.nfl, now: now)
        XCTAssertNil(corrupt)
    }
}
#endif
