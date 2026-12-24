import Foundation
import Supabase
import WagerproofModels

/// Port of `wagerproof-mobile/services/agentPicksService.ts`. Reads from
/// `avatar_picks` on the main Supabase project. Generation (the RPC `request-
/// avatar-picks-generation-v2` + polling) lands in B14 — this file only
/// surfaces the read paths the B13 hub needs.
public enum AgentPicksService {
    /// Fetch recent picks for an agent, newest first. Mirrors `fetchAgentPicks`.
    /// Pass `limit` to cap rows (pick-history preview); omit for the full set.
    public static func fetchPicks(agentId: String, limit: Int? = nil) async throws -> [AgentPick] {
        let main = await MainSupabase.shared.client
        // An unbounded select stops at the server's row cap. Performance and
        // achievements need the oldest days too, even for established agents.
        var rows: [AgentPick] = []
        var offset = 0
        while true {
            try Task.checkCancellation()
            let count = min(500, (limit ?? Int.max) - offset)
            guard count > 0 else { return rows }
            let response = try await main.from("avatar_picks").select()
                .eq("avatar_id", value: agentId)
                .order("game_date", ascending: false)
                .order("created_at", ascending: false)
                .order("id", ascending: false)
                .range(from: offset, to: offset + count - 1)
                .execute()
            rows += AgentPick.decodeLossyArray(from: response.data)
            // Advance by raw count, including any malformed rows skipped above.
            guard let page = try JSONSerialization.jsonObject(with: response.data) as? [Any],
                  page.count == count else { return rows }
            offset += count
        }
    }

    /// Graded picks from prior game dates — used by the pick-history preview
    /// (excludes today's slate and any pending/ungraded rows).
    public static func fetchGradedPickHistory(agentId: String, limit: Int) async throws -> [AgentPick] {
        let main = await MainSupabase.shared.client
        let todayStr = slateDateString(Date())
        let response = try await main
            .from("avatar_picks")
            .select()
            .eq("avatar_id", value: agentId)
            .lt("game_date", value: todayStr)
            .in("result", values: ["won", "lost", "push"])
            .order("game_date", ascending: false)
            .order("created_at", ascending: false)
            .limit(limit)
            .execute()
        return AgentPick.decodeLossyArray(from: response.data)
    }

    /// Today's picks for an agent. Used by the AgentTimeline section (B14).
    public static func fetchTodaysPicks(agentId: String) async throws -> [AgentPick] {
        let main = await MainSupabase.shared.client
        let todayStr = Self.slateDateString(Date())
        let picks: [AgentPick] = try await main
            .from("avatar_picks")
            .select()
            .eq("avatar_id", value: agentId)
            .eq("game_date", value: todayStr)
            .order("created_at", ascending: false)
            .limit(25)
            .execute()
            .value
        return picks
    }

    /// Mirror the detail snapshot's Eastern lower bound. The home builder
    /// joins to upcoming games on the loaded board, including the full NFL week.
    public static func fetchUpcomingFeed(
        agentIds: [String],
        limit: Int = 50
    ) async throws -> [AgentPick] {
        guard !agentIds.isEmpty else { return [] }
        let main = await MainSupabase.shared.client
        let todayStr = Self.slateDateString(Date())
        let picks: [AgentPick] = try await main
            .from("avatar_picks")
            .select()
            .in("avatar_id", values: agentIds)
            .gte("game_date", value: todayStr)
            .order("created_at", ascending: false)
            .limit(limit)
            .execute()
            .value
        return picks
    }

    // MARK: - Parlays (direct RLS reads — mirror the pick methods above)

    /// Embed alias keeps the JSON key `legs`, matching AgentParlay.CodingKeys
    /// and the shape the v3 read RPCs emit.
    private static let parlaySelect = "*, legs:avatar_parlay_legs(*)"

    /// Fetch recent parlay tickets for an agent, newest first. Sibling of
    /// `fetchPicks` over `avatar_parlays` (+ legs embedded).
    public static func fetchParlays(agentId: String, limit: Int? = nil) async throws -> [AgentParlay] {
        let main = await MainSupabase.shared.client
        // An unbounded select stops at the server's row cap. Performance and
        // achievements need the oldest days too, even for established agents.
        var rows: [AgentParlay] = []
        var offset = 0
        while true {
            try Task.checkCancellation()
            let count = min(500, (limit ?? Int.max) - offset)
            guard count > 0 else { return rows }
            let response = try await main.from("avatar_parlays").select(parlaySelect)
                .eq("avatar_id", value: agentId)
                .order("target_date", ascending: false)
                .order("created_at", ascending: false)
                .order("id", ascending: false)
                .range(from: offset, to: offset + count - 1)
                .execute()
            rows += AgentParlay.decodeLossyArray(from: response.data)
            // Advance by raw count, including any malformed rows skipped above.
            guard let page = try JSONSerialization.jsonObject(with: response.data) as? [Any],
                  page.count == count else { return rows }
            offset += count
        }
    }

    /// Graded parlays from prior target dates — sibling of `fetchGradedPickHistory`.
    public static func fetchGradedParlayHistory(agentId: String, limit: Int) async throws -> [AgentParlay] {
        let main = await MainSupabase.shared.client
        let todayStr = slateDateString(Date())
        let response = try await main
            .from("avatar_parlays")
            .select(parlaySelect)
            .eq("avatar_id", value: agentId)
            .lt("target_date", value: todayStr)
            .in("result", values: ["won", "lost", "push"])
            .order("target_date", ascending: false)
            .order("created_at", ascending: false)
            .limit(limit)
            .execute()
        return AgentParlay.decodeLossyArray(from: response.data)
    }

    /// Today's parlay tickets for an agent — sibling of `fetchTodaysPicks`.
    public static func fetchTodaysParlays(agentId: String) async throws -> [AgentParlay] {
        let main = await MainSupabase.shared.client
        let todayStr = Self.slateDateString(Date())
        let response = try await main
            .from("avatar_parlays")
            .select(parlaySelect)
            .eq("avatar_id", value: agentId)
            .eq("target_date", value: todayStr)
            .order("created_at", ascending: false)
            .limit(25)
            .execute()
        return AgentParlay.decodeLossyArray(from: response.data)
    }

    /// Upcoming parlays (today + next 3 days) from a set of agents — sibling
    /// of `fetchUpcomingFeed`.
    public static func fetchUpcomingParlaysFeed(
        agentIds: [String],
        limit: Int = 50
    ) async throws -> [AgentParlay] {
        guard !agentIds.isEmpty else { return [] }
        let main = await MainSupabase.shared.client
        let today = Date()
        let todayStr = Self.slateDateString(today)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let endStr = Self.slateDateString(calendar.date(byAdding: .day, value: 3, to: today) ?? today)
        let response = try await main
            .from("avatar_parlays")
            .select(parlaySelect)
            .in("avatar_id", values: agentIds)
            .gte("target_date", value: todayStr)
            .lte("target_date", value: endStr)
            .order("created_at", ascending: false)
            .limit(limit)
            .execute()
        return AgentParlay.decodeLossyArray(from: response.data)
    }

    /// Top picks feed across all public agents (RPC `get_top_agent_picks_feed_v2`).
    /// Used by the Top Agent Picks inner tab on the agents hub. Mirrors
    /// `fetchTopAgentPicksFeedV2` in `services/agentPicksService.ts:315-343` —
    /// supports filter mode, optional search text, cursor pagination, and an
    /// optional viewer-user-id for the `following` / `favorites` modes.
    ///
    /// `searchText` and `cursor` are forwarded directly to the RPC; pass `nil`
    /// to fetch the first page without a server-side filter.
    public static func fetchTopAgentPicksFeed(
        filterMode: String = "top10",
        viewerUserId: String? = nil,
        searchText: String? = nil,
        limit: Int = 50,
        cursor: String? = nil
    ) async throws -> [TopAgentPickFeedRow] {
        let main = await MainSupabase.shared.client
        struct Params: Encodable {
            let p_filter_mode: String
            let p_viewer_user_id: String?
            let p_search_text: String?
            let p_limit: Int
            let p_cursor: String?
        }
        let params = Params(
            p_filter_mode: filterMode,
            p_viewer_user_id: viewerUserId,
            p_search_text: searchText,
            p_limit: limit,
            p_cursor: cursor
        )
        let rows: [TopAgentPickFeedRow] = try await main
            .rpc("get_top_agent_picks_feed_v2", params: params)
            .execute()
            .value
        return rows
    }

    /// Authenticated snapshot fetch for AgentDetailView. Routes through the
    /// `agent-authorized-action-v1` edge function with `detail_snapshot`.
    /// Mirrors `fetchAgentDetailSnapshotV2`.
    public static func fetchDetailSnapshot(agentId: String) async throws -> AgentDetailSnapshot {
        try await AgentAuthorizedActionsService.detailSnapshot(agentId: agentId)
    }

    /// Authenticated paginated pick history. Mirrors `fetchAgentPicksPageV2`.
    /// Returns `AgentPicksPage` so the caller can wire infinite scroll.
    public static func fetchPicksPage(
        agentId: String,
        filter: String = "all",
        pageSize: Int = 20,
        cursor: String? = nil,
        includeOverlap: Bool = false,
        gameDate: String? = nil
    ) async throws -> AgentPicksPage {
        try await AgentAuthorizedActionsService.picksPage(
            agentId: agentId,
            filter: filter,
            pageSize: pageSize,
            cursor: cursor,
            includeOverlap: includeOverlap,
            gameDate: gameDate
        )
    }

    /// Start the Trigger.dev-backed V3 generation run (this client is V3-only).
    /// Returns the result; the caller polls the run + refreshes the snapshot.
    public static func requestTriggerV3Generation(
        agentId: String,
        idempotencyKey: String? = nil,
        simulateOnly: Bool? = nil,
        modelName: String? = nil,
        window: String? = nil
    ) async throws -> GenerationRequestResult {
        let client = await MainSupabase.shared.client
        let session = try? await client.auth.session
        guard let token = session?.accessToken else {
            throw AgentAuthorizedActionsService.ActionError.noSession
        }
        struct Body: Encodable {
            let avatar_id: String
            let idempotency_key: String?
            let dry_run: Bool?
            let model_name: String?
            // "week" = build the ONE week-long NFL/CFB parlay (separate
            // 3/football-week budget server-side); nil/anything else = daily.
            let window: String?
        }
        let response: GenerationRequestResult = try await client.functions.invoke(
            "trigger-v3-run",
            options: FunctionInvokeOptions(
                headers: ["Authorization": "Bearer \(token)"],
                body: Body(
                    avatar_id: agentId,
                    idempotency_key: idempotencyKey,
                    dry_run: simulateOnly,
                    model_name: modelName,
                    window: window
                )
            )
        )
        return response
    }

    /// Eastern slate date, consistent with the agent detail RPC.
    private static func slateDateString(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }
}
