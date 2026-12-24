import Foundation
import Supabase
import WagerproofModels

public enum AgentMedalError: Error, Equatable {
    /// The database doesn't have the medal functions yet.
    case notDeployed
    /// The server refused this viewer. Never work around it with local data.
    case denied
}

/// The server's medal ledger. It returns unlocked medals only, so a viewer never
/// receives the picks, runs, followers or rankings behind them.
public enum AgentMedalService {
    public static func medals(agentID: String) async throws -> [AgentMedalUnlock] {
        struct Params: Encodable, Sendable { let p_avatar_id: String }
        // Preview agents don't exist on the server.
        guard UUID(uuidString: agentID) != nil else { throw AgentMedalError.notDeployed }
        return try await reading {
            let rows: [AgentMedalRow] = try await MainSupabase.shared.client
                .rpc("get_agent_medals", params: Params(p_avatar_id: agentID.lowercased())).execute().value
            return rows.compactMap { $0.unlock(agentID: agentID) }
        }
    }

    /// Medals on the signed-in user's own agents that no device has shown yet.
    public static func unseen() async throws -> [AgentMedalUnlock] {
        try await reading {
            let rows: [AgentMedalRow] = try await MainSupabase.shared.client
                .rpc("get_unseen_agent_medals").execute().value
            return rows.compactMap { $0.unlock() }
        }
    }

    public static func acknowledge(_ unlocks: [AgentMedalUnlock]) async throws {
        guard !unlocks.isEmpty else { return }
        try await reading {
            _ = try await MainSupabase.shared.client
                .rpc("ack_agent_medals", params: AgentMedalAcknowledgement(unlocks)).execute()
        }
    }

    private static func reading<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as PostgrestError {
            if let known = classify(error.code) { throw known }
            throw error
        }
    }

    static func classify(_ code: String?) -> AgentMedalError? {
        switch code {
        // Missing from PostgREST's schema cache, or from Postgres itself.
        case "PGRST202", "42883": .notDeployed
        case "42501": .denied
        default: nil
        }
    }
}

struct AgentMedalRow: Decodable, Sendable {
    let avatar_id: String?
    let achievement_id: String
    let grade: Int
    let earned_on: String

    /// `get_agent_medals` leaves out the agent, since the caller named it.
    func unlock(agentID: String? = nil) -> AgentMedalUnlock? {
        (avatar_id ?? agentID).map {
            AgentMedalUnlock(agentID: $0, achievementID: achievement_id, grade: grade, earnedOn: earned_on)
        }
    }
}

struct AgentMedalAcknowledgement: Encodable, Sendable {
    struct Award: Encodable, Sendable { let avatar_id: String; let achievement_id: String; let grade: Int }
    let p_awards: [Award]
    init(_ unlocks: [AgentMedalUnlock]) {
        p_awards = unlocks.map { .init(avatar_id: $0.agentID, achievement_id: $0.achievementID, grade: $0.grade) }
    }
}
