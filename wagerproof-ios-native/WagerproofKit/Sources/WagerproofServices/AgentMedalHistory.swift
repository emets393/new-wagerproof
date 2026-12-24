import Foundation
import Supabase
import WagerproofModels

/// Fallback for a server without the medal ledger, which otherwise needs no
/// history on the device.
/// The return recap only needs history for agents whose tickets just settled.
/// Batch by roster rather than opening a new detail store per agent. Avoid the
/// reasoning and decision payloads, which dwarf the grading data.
public enum AgentMedalHistory {
    /// Medals this recap's own tickets completed. Empty if the read fails.
    public static func newMedals(in recap: AgentResultsRecap) async -> [AgentMedalUnlock] {
        let ids = recap.groups.map(\.agentID)
        guard let history = try? await load(agentIDs: ids), !Task.isCancelled else { return [] }
        return await Task.detached(priority: .userInitiated) {
            AgentMedalUnlocks.newAwards(in: recap, histories: history)
        }.value
    }

    public static func load(agentIDs: [String]) async throws -> [String: [AgentBetItem]] {
        let ids = agentIDs.filter { UUID(uuidString: $0) != nil }
        guard !ids.isEmpty else { return [:] }
        async let picks: [AgentPick] = read("avatar_picks", ids,
            "id,avatar_id,game_id,sport,game_date,bet_type,pick_selection,odds,units,confidence,result,created_at,period,prop_player,prop_market,prop_direction")
        async let parlays: [AgentParlay] = read("avatar_parlays", ids,
            "id,avatar_id,sport,legs_count,combined_odds,units,result,target_date,scope,created_at,ai_audit_payload,legs:avatar_parlay_legs(id,sport,game_id,game_date,leg_result)")
        var groups = [String: [AgentBetItem]]()
        for pick in try await picks { groups[pick.avatarId.lowercased(), default: []].append(.pick(pick)) }
        for parlay in try await parlays { groups[parlay.avatarId.lowercased(), default: []].append(.parlay(parlay)) }
        return groups
    }

    private static func read<T: Decodable & Identifiable & Sendable>(
        _ table: String, _ ids: [String], _ fields: String
    ) async throws -> [T] where T.ID == String {
        let client = MainSupabase.shared.client
        var history: [T] = []
        while true {
            try Task.checkCancellation()
            let query = client.from(table).select(fields).in("avatar_id", values: ids)
            if let cursor = history.last?.id { _ = query.gt("id", value: cursor) }
            let page: [T] = try await query.order("id", ascending: true).limit(500).execute().value
            history += page
            if page.count < 500 { return history }
        }
    }
}
