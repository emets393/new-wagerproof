import Foundation
import Supabase

/// One row of `agent_generation_runs`, limited to the columns that are safe to
/// show an owner. Traces, model details and raw error text are never selected.
public struct AgentActivityLedgerRow: Decodable, Sendable, Hashable {
    public let id: String
    public let createdAt: String
    public let startedAt: String?
    public let completedAt: String?
    public let status: String
    public let generationType: String
    public let runScope: String?
    public let picksGenerated: Int?
    public let weakSlate: Bool?
    public let noGames: Bool?
    // The server prefixes only app-open claims. Do not display the raw key.
    private(set) var requestKey: String? = nil
    public private(set) var targetDate: String? = nil
    public var startedOnAppOpen: Bool { generationType == "auto" && requestKey?.hasPrefix("home-open:") == true }

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case startedAt = "started_at"
        case completedAt = "completed_at"
        case status
        case generationType = "generation_type"
        case runScope = "run_scope"
        case picksGenerated = "picks_generated"
        case weakSlate = "weak_slate"
        case noGames = "no_games"
        case requestKey = "request_idempotency_key"
        case targetDate = "target_date"
    }
}

/// Reads an agent's run history straight from the ledger. RLS allows a user's
/// own rows ("Users can view own generation runs"). Admins can read every row,
/// so the owner filter is explicit rather than left to RLS.
public enum AgentActivityService {
    private static let columns = "id, created_at, started_at, completed_at, status, generation_type, run_scope, picks_generated, weak_slate, no_games, request_idempotency_key, target_date"

    /// The signed-in user's id, lowercased. Nil when signed out.
    public static func currentUserId() async -> String? {
        let client = MainSupabase.shared.client
        return client.auth.currentUser?.id.uuidString.lowercased()
    }

    /// The manual budget uses the entire Eastern target day, independently of
    /// Activity pagination. The enqueue RPC counts all engines, including test
    /// runs, so do not apply Activity's dry_run filter here.
    public static func fetchDailyRuns(agentId: String, ownerId: String, day: String) async throws -> [AgentActivityLedgerRow] {
        let client = MainSupabase.shared.client
        return try await client
            .from("agent_generation_runs")
            .select("id, created_at, status, generation_type, run_scope, target_date")
            .eq("avatar_id", value: agentId)
            .eq("user_id", value: ownerId)
            .eq("target_date", value: day)
            .eq("generation_type", value: "manual")
            .eq("run_scope", value: "daily")
            .execute()
            .value
    }

    /// Real (non-dry) runs, newest first.
    ///
    /// `through` is the oldest `created_at` already loaded. It is inclusive so
    /// that rows sharing one timestamp are never skipped at a page boundary;
    /// the caller drops the repeated rows by id.
    public static func fetchRuns(
        agentId: String,
        ownerId: String,
        through: String?,
        limit: Int
    ) async throws -> [AgentActivityLedgerRow] {
        let client = MainSupabase.shared.client
        var query = client
            .from("agent_generation_runs")
            .select(columns)
            .eq("avatar_id", value: agentId)
            .eq("user_id", value: ownerId)
            .eq("dry_run", value: false)
        if let through {
            query = query.lte("created_at", value: through)
        }
        return try await query
            .order("created_at", ascending: false)
            .order("id", ascending: false)
            .limit(limit)
            .execute()
            .value
    }
}
