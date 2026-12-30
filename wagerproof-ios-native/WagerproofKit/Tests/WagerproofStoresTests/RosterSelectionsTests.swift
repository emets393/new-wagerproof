import XCTest
import WagerproofModels
import WagerproofStores

final class RosterSelectionsTests: XCTestCase {
    func testOnlyCurrentPendingTicketsAreGroupedByOwner() throws {
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-25T02:00:00Z"))
        func pick(_ id: String, owner: String = "ABC", date: String = "2026-12-24", result: String = "pending") throws -> AgentPick {
            let fields = ["id": id, "game_id": "test", "avatar_id": owner, "game_date": date,
                          "result": result, "created_at": "2026-12-24T10:0\(id):00Z"]
            return try JSONDecoder().decode(AgentPick.self, from: JSONEncoder().encode(fields))
        }
        let result = try RosterSelections(picks: [
            pick("1"), pick("2", owner: "abc"), pick("2"), pick("3", date: "2026-12-23"),
            pick("4", result: "lost"), pick("5", owner: "DEF"), pick("6", date: "2026-12-27")
        ], parlays: [], now: instant)
        XCTAssertEqual(result.byAgent["abc"]?.map(\.id), ["pick_2", "pick_1", "pick_6"])
        XCTAssertEqual(result.byAgent["def"]?.count, 1)
        XCTAssertEqual(result.latest["abc"], "2026-12-24T10:06:00Z")
    }
}
