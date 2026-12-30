import Foundation
import Supabase
import WagerproofModels

/// Settled tickets for the return recap. Direct reads under the caller's RLS:
/// owners can read their own picks and parlays. The caller passes the IDs of
/// agents it owns, because public agents' rows can be readable too.
public enum AgentResultsService {
    /// Ordinary agent payloads carry large audit JSON. Read only what's shown.
    private static let pickColumns =
        "id, avatar_id, sport, matchup, day:game_date, selection:pick_selection, odds, units, result, actual_result, graded_at"
    private static let parlayColumns =
        "id, avatar_id, sport, legs_count, day:target_date, odds:combined_odds, units, result, actual_result, graded_at, settled:ai_audit_payload->settled_decimal, legs:avatar_parlay_legs(pick_selection, matchup, leg_result)"

    public static func fetchSettled(agentIDs: [String], since: Date) async throws -> [AgentSettledTicket] {
        let ids = Array(Set(agentIDs.filter { UUID(uuidString: $0) != nil }.map { $0.lowercased() })).sorted()
        guard !ids.isEmpty else { return [] }
        let client = MainSupabase.shared.client
        // Both reads must succeed. Half a night's results would be a wrong total.
        async let picks = rows(client, table: "avatar_picks", columns: pickColumns, ids: ids, since: since)
        async let parlays = rows(client, table: "avatar_parlays", columns: parlayColumns, ids: ids, since: since)
        return try await picks.compactMap { $0.ticket(.pick) } + parlays.compactMap { $0.ticket(.parlay) }
    }

    private static func rows(_ client: SupabaseClient, table: String, columns: String,
                             ids: [String], since: Date) async throws -> [AgentSettledRow] {
        let pageSize = 500
        var all: [AgentSettledRow] = []
        while true {
            try Task.checkCancellation()
            let query = client.from(table)
                .select(columns)
                .in("avatar_id", values: ids)
                .in("result", values: ["won", "lost", "push"])
                .gte("graded_at", value: AgentSettledRow.timestamp(since))
            // A unique cursor keeps page boundaries stable while rows settle.
            if let last = all.last { _ = query.gt("id", value: last.id) }
            let page: [AgentSettledRow] = try await query
                .order("id", ascending: true)
                .limit(pageSize)
                .execute()
                .value
            all += page
            if page.count < pageSize { return all }
        }
    }
}

struct AgentSettledRow: Decodable, Sendable {
    struct Leg: Decodable, Sendable {
        let pick_selection: String?
        let matchup: String?
        let leg_result: AgentPick.PickResultStatus?
    }

    let id: String
    let agentID: String
    let sport: String
    let matchup: String
    let day: String
    let selection: String
    let odds: String?
    let units: Double
    let result: AgentPick.PickResultStatus
    let actualResult: String?
    let gradedAt: Date?
    let legsCount: Int
    let settled: Double?
    let legs: [Leg]

    enum CodingKeys: String, CodingKey {
        case id, sport, matchup, day, selection, odds, units, result, settled, legs
        case agentID = "avatar_id"
        case actualResult = "actual_result"
        case gradedAt = "graded_at"
        case legsCount = "legs_count"
    }

    /// IDs, stakes and results are strict: a row without them fails the read
    /// instead of quietly changing the totals.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        agentID = try c.decode(String.self, forKey: .agentID)
        result = try c.decode(AgentPick.PickResultStatus.self, forKey: .result)
        guard let stake = Self.number(c, .units) else {
            throw DecodingError.dataCorruptedError(forKey: .units, in: c, debugDescription: "Missing stake")
        }
        units = stake
        sport = (try? c.decode(String.self, forKey: .sport)) ?? ""
        matchup = (try? c.decode(String.self, forKey: .matchup)) ?? ""
        day = (try? c.decode(String.self, forKey: .day)) ?? ""
        selection = (try? c.decode(String.self, forKey: .selection)) ?? ""
        odds = try? c.decode(String.self, forKey: .odds)
        actualResult = try? c.decode(String.self, forKey: .actualResult)
        gradedAt = (try? c.decode(String.self, forKey: .gradedAt)).flatMap(Self.date)
        legs = (try? c.decode([Leg].self, forKey: .legs)) ?? []
        legsCount = (try? c.decode(Int.self, forKey: .legsCount)) ?? legs.count
        settled = Self.number(c, .settled)
    }

    func ticket(_ kind: AgentSettledTicket.Kind) -> AgentSettledTicket? {
        guard let gradedAt, result != .pending else { return nil }
        return AgentSettledTicket(
            kind: kind, ticketID: id, agentID: agentID,
            selection: kind == .parlay ? "\(legsCount)-leg parlay" : selection,
            matchup: matchup, sport: sport, day: day, odds: odds, settledDecimal: settled, stake: units,
            result: result, actualResult: actualResult, gradedAt: gradedAt,
            legs: legs.map { .init(selection: $0.pick_selection ?? "Leg", matchup: $0.matchup ?? "", result: $0.leg_result ?? .pending) }
        )
    }

    /// Postgres NUMERIC and JSONB values can arrive as a number or a string.
    private static func number(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let value = try? c.decode(Double.self, forKey: key) { return value }
        return (try? c.decode(String.self, forKey: key)).flatMap(Double.init)
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// Postgres sends zero to six fraction digits. Read the fraction by hand,
    /// since the formatter's support for other lengths varies.
    static func date(_ value: String) -> Date? {
        let fraction = value.range(of: #"\.\d+"#, options: .regularExpression)
        let whole = fraction.map { value.replacingCharacters(in: $0, with: "") } ?? value
        guard let base = ISO8601DateFormatter().date(from: whole.replacingOccurrences(of: " ", with: "T")) else { return nil }
        return base.addingTimeInterval(fraction.flatMap { Double("0" + value[$0]) } ?? 0)
    }
}
