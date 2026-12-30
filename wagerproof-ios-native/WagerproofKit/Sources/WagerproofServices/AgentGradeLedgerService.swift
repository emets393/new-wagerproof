import Foundation
import Supabase
import WagerproofModels

/// Stakes, odds and results for grading. Reads with the current user's RLS
/// permissions, the same as `fetchRosterTrends`: owners can read their own
/// picks, and other public agents' picks need Pro. Denied rows are missing, not
/// an error, so the caller has to compare the totals with the cached record.
extension AgentService {
    public static func fetchGradeLedgers(agentIDs: [String]) async throws -> [String: AgentGradeLedger] {
        let ids = Array(Set(agentIDs.filter { UUID(uuidString: $0) != nil }.map { $0.lowercased() })).sorted()
        guard !ids.isEmpty else { return [:] }
        let main = await MainSupabase.shared.client
        async let singles = gradeRows(client: main, ids: ids, table: "avatar_picks",
                                      columns: "id, avatar_id, day:game_date, result, units, odds")
        // One row per ticket. Do not join its legs.
        async let parlays = gradeRows(client: main, ids: ids, table: "avatar_parlays",
                                      columns: "id, avatar_id, day:target_date, result, units, odds:combined_odds, settled:ai_audit_payload->settled_decimal")
        var ledgers = Dictionary(uniqueKeysWithValues: ids.map { ($0, AgentGradeLedger()) })
        // Both reads must succeed. Half a history would be a wrong grade.
        for row in try await singles { ledgers[row.avatarID.lowercased()]?.add(row.single) }
        for row in try await parlays { ledgers[row.avatarID.lowercased()]?.add(row.parlay) }
        return ledgers
    }

    private static func gradeRows(client: SupabaseClient, ids: [String], table: String, columns: String) async throws -> [AgentGradeRow] {
        let pageSize = 500
        var rows: [AgentGradeRow] = []
        while true {
            try Task.checkCancellation()
            let query = client.from(table)
                .select(columns)
                .in("avatar_id", values: ids)
                .in("result", values: ["won", "lost", "push", "pending"])
            // A unique cursor keeps page boundaries stable as rows settle.
            if let last = rows.last { _ = query.gt("id", value: last.id) }
            let page: [AgentGradeRow] = try await query
                .order("id", ascending: true)
                .limit(pageSize)
                .execute()
                .value
            rows.append(contentsOf: page)
            if page.count < pageSize { return rows }
        }
    }
}

struct AgentGradeRow: Decodable, Sendable {
    let id: String
    let avatarID: String
    let day: String
    let result: AgentPick.PickResultStatus
    let units: Double
    let odds: String?
    let settled: Double?

    enum CodingKeys: String, CodingKey {
        case id, day, result, units, odds, settled
        case avatarID = "avatar_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        avatarID = try c.decode(String.self, forKey: .avatarID)
        day = (try? c.decode(String.self, forKey: .day)) ?? ""
        result = try c.decode(AgentPick.PickResultStatus.self, forKey: .result)
        // A missing stake stays zero, so the ticket isn't graded as one unit.
        units = Self.number(c, .units) ?? 0
        odds = (try? c.decodeIfPresent(String.self, forKey: .odds)) ?? nil
        settled = Self.number(c, .settled)
    }

    /// Postgres NUMERIC and JSONB values can arrive as a number or a string.
    private static func number(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let value = try? c.decode(Double.self, forKey: key) { return value }
        return (try? c.decode(String.self, forKey: key)).flatMap(Double.init)
    }

    var single: AgentGradeTicket { .init(result: result, stake: units, odds: odds, day: day) }
    var parlay: AgentGradeTicket {
        .init(parlay: result, stake: units, combinedOdds: odds, settledDecimal: settled, day: day)
    }
}
