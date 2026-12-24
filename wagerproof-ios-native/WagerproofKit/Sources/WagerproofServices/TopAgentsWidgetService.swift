import Foundation
import OSLog
import Supabase
import WagerproofModels
import WagerproofSharedKit

/// Port of `wagerproof-mobile/services/topAgentsWidgetService.ts` +
/// the JS side of `modules/widget-data-bridge`. Fetches the user's top agents
/// (favorites first, then sorted by net units / win rate / streak) plus a
/// small slate of recent picks per agent, then writes the result to the
/// shared App Group UserDefaults that the iOS widget extension reads.
///
/// Wire format mirrors the RN bridge's `WidgetDataPayload` so any widget
/// extension shipped via Expo continues to read the same `widgetPayload` key
/// during the migration window.
///
public enum TopAgentsWidgetService {
    /// Shared App Group identifier. Matches `app.json:25` on the RN side and
    /// the `com.apple.security.application-groups` entry in
    /// `Wagerproof.entitlements`.
    public static let appGroupId = AppGroup.identifier

    /// Key used inside the App Group defaults for the JSON payload. Mirrors
    /// the RN native module's `widgetPayload` key — changing it would break
    /// every widget that's already on a user's home screen.
    public static let payloadKey = AppGroupKey.widgetPayload

    private static let logger = Logger(
        subsystem: "com.wagerproof.mobile",
        category: "WidgetPayload"
    )

    /// Per-RN constants. Keep in sync with `topAgentsWidgetService.ts:5-6`.
    private static let maxWidgetAgents = 3
    /// Open picks kept per agent. The latest graded pick is stored after them,
    /// so the widget has a result to show once those games are over.
    private static let picksPerAgent = 2
    /// Rows read for all selected agents together. One busy agent must not use
    /// up the page and leave the others looking idle.
    private static let pickPageLimit = 120

    // MARK: - Public entry points

    /// Fetch top agents + their recent picks and write the resulting payload
    /// to the App Group. Returns the bundle of `TopAgentWidgetData` so the
    /// caller can hash it for change detection (matches the RN
    /// `useTopAgentsWidgetSync` hashing path).
    @discardableResult
    public static func sync(userId: String) async throws -> [TopAgentWidgetData] {
        let agents = try await fetchTopAgents(userId: userId)
        // Preserve any non-agent data already in the payload (editor picks,
        // fade alerts, polymarket values). The RN bridge writes the whole
        // payload as one JSON blob so we have to round-trip it.
        var existing = readPayload() ?? WidgetDataPayload.empty()
        existing.topAgentPicks = agents
        existing.lastUpdated = Self.nowISO()
        try writePayload(existing)
        return agents
    }

    /// Read-only fetch of top agents. Used by tests and the optional
    /// "preview before sync" path. Mirrors `fetchTopAgentsForWidget` in
    /// `services/topAgentsWidgetService.ts`.
    public static func fetchTopAgents(userId: String) async throws -> [TopAgentWidgetData] {
        guard !userId.isEmpty else { return [] }
        let main = await MainSupabase.shared.client

        // 1) Slim agent rows — we only need the widget projection.
        let agentRows: [WidgetAgentRow] = try await main
            .from("avatar_profiles")
            .select("id, name, avatar_emoji, avatar_color, sprite_index, is_widget_favorite, is_active")
            .eq("user_id", value: userId)
            .eq("is_active", value: true)
            .execute()
            .value
        if agentRows.isEmpty { return [] }

        // 2) Performance cache for every agent. A failed read throws, so the
        //    caller keeps the last good widget. RN carried on with zeroes here,
        //    which showed a real agent as 0-0 and +0.0u after a dropped request.
        var perfByAgent: [String: AgentPerformance] = [:]
        let perfs: [AgentPerformance] = try await main
            .from("avatar_performance_cache")
            .select("avatar_id, wins, losses, pushes, total_picks, win_rate, net_units, current_streak, best_streak")
            .in("avatar_id", values: agentRows.map(\.id))
            .execute()
            .value
        for p in perfs { perfByAgent[p.avatarId] = p }

        // 3) Sort favorites first, then by perf. Mirrors the RN
        //    `favorites/nonFavorites` split + `sortByPerformance`.
        let withPerf: [(row: WidgetAgentRow, perf: AgentPerformance?)] = agentRows.map { ag in
            (ag, perfByAgent[ag.id])
        }
        let favorites = withPerf
            .filter { $0.row.isWidgetFavorite == true }
            .sorted(by: Self.byPerformanceDesc)
        let nonFavorites = withPerf
            .filter { $0.row.isWidgetFavorite != true }
            .sorted(by: Self.byPerformanceDesc)
        var selected = Array(favorites.prefix(maxWidgetAgents))
        if selected.count < maxWidgetAgents {
            let remaining = maxWidgetAgents - selected.count
            selected.append(contentsOf: nonFavorites.prefix(remaining))
        }
        if selected.isEmpty { return [] }

        // 4) Recent picks for the selected agents, back three Eastern days.
        //    Failure throws for the same reason: "no picks" has to be true.
        let now = Date()
        let selectedIds = selected.map { $0.row.id }
        let recentPicks: [AgentPick] = try await main
            .from("avatar_picks")
            .select()
            .in("avatar_id", values: selectedIds)
            .gte("game_date", value: WidgetClock.easternDay(now.addingTimeInterval(-3 * 86_400)))
            .order("created_at", ascending: false)
            .limit(pickPageLimit)
            .execute()
            .value
        let picksByAgent = Dictionary(grouping: recentPicks, by: \.avatarId)

        // Each whole ticket counts once, just as on the roster. Missing or
        // restricted history hides only the line, not the rest of the widget.
        let trends = try? await AgentService.fetchRosterTrends(agentIDs: selectedIds, includeProfiles: false)
        try Task.checkCancellation()

        return selected.map { entry -> TopAgentWidgetData in
            let row = entry.row
            let perf = entry.perf
            return TopAgentWidgetData(
                agentId: row.id,
                agentName: row.name,
                agentEmoji: row.avatarEmoji ?? "\u{1F916}",
                agentColor: row.avatarColor ?? "#6366f1",
                isFavorite: row.isWidgetFavorite ?? false,
                netUnits: perf?.netUnits ?? 0,
                winRate: perf?.winRate,
                currentStreak: perf?.currentStreak ?? 0,
                bestStreak: perf?.bestStreak ?? 0,
                record: Self.formatRecord(perf),
                picks: Self.selectPicks(from: picksByAgent[row.id] ?? [], now: now),
                spriteIndex: row.spriteIndex,
                form: trends?[row.id]?.cumulativeForm.map(Double.init) ?? [],
                updatedAt: now
            )
        }
    }

    // MARK: - Payload IO

    /// Read the current payload, if any. Returns nil when there's no payload
    /// or when the App Group isn't available (e.g. running in tests without
    /// the entitlement).
    public static func readPayload() -> WidgetDataPayload? {
        guard let defaults = appGroupDefaults() else { return nil }
        guard let jsonString = defaults.string(forKey: payloadKey),
              let data = jsonString.data(using: .utf8) else { return nil }
        do {
            return try JSONDecoder().decode(WidgetDataPayload.self, from: data)
        } catch {
            logger.error("Failed to decode widget payload: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    public static func writePayload(_ payload: WidgetDataPayload) throws {
        let data = try JSONEncoder().encode(payload)
        guard let jsonString = String(data: data, encoding: .utf8) else { return }
        let defaults = appGroupDefaults() ?? .standard
        defaults.set(jsonString, forKey: payloadKey)
        // Publish the value before the app asks WidgetKit (a separate
        // process) to reload its timeline.
        defaults.synchronize()
    }

    /// Hash that mirrors RN's `lastHashRef`. View consumers use it to skip
    /// no-op syncs.
    public static func hash(of agents: [TopAgentWidgetData]) -> String {
        let summary: [[String: Any]] = agents.map { agent in
            [
                "agentId": agent.agentId,
                "isFavorite": agent.isFavorite,
                "picks": agent.picks.map { $0.id },
            ]
        }
        // Deterministic JSON via sorted keys.
        if let data = try? JSONSerialization.data(
            withJSONObject: summary,
            options: [.sortedKeys]
        ), let s = String(data: data, encoding: .utf8) {
            return s
        }
        return agents.map { $0.agentId }.joined(separator: ",")
    }

    // MARK: - Internals

    private static func appGroupDefaults() -> UserDefaults? {
        UserDefaults(suiteName: appGroupId)
    }

    private static func byPerformanceDesc(
        _ a: (row: WidgetAgentRow, perf: AgentPerformance?),
        _ b: (row: WidgetAgentRow, perf: AgentPerformance?)
    ) -> Bool {
        // Sort by net_units desc, then win_rate desc, then current_streak desc.
        let an = a.perf?.netUnits ?? 0
        let bn = b.perf?.netUnits ?? 0
        if an != bn { return an > bn }
        let aw = a.perf?.winRate ?? 0
        let bw = b.perf?.winRate ?? 0
        if aw != bw { return aw > bw }
        let asL = a.perf?.currentStreak ?? 0
        let bs = b.perf?.currentStreak ?? 0
        return asL > bs
    }

    private static func formatRecord(_ perf: AgentPerformance?) -> String {
        let wins = perf?.wins ?? 0
        let losses = perf?.losses ?? 0
        let pushes = perf?.pushes ?? 0
        return pushes > 0 ? "\(wins)-\(losses)-\(pushes)" : "\(wins)-\(losses)"
    }

    /// Open picks for today or later, soonest day first, then the latest graded
    /// pick. An ungraded pick from a past day is dropped: it is neither current
    /// nor a result.
    static func selectPicks(from picks: [AgentPick], now: Date) -> [AgentPickForWidget] {
        let today = WidgetClock.easternDay(now)
        let pending = picks
            .filter { $0.result == .pending && String($0.gameDate.prefix(10)) >= today }
            .sorted { a, b in
                a.gameDate == b.gameDate ? a.createdAt > b.createdAt : a.gameDate < b.gameDate
            }
        let graded = picks
            .filter { $0.result != .pending }
            .max { a, b in
                a.gameDate == b.gameDate ? a.createdAt < b.createdAt : a.gameDate < b.gameDate
            }
        return (Array(pending.prefix(picksPerAgent)) + [graded].compactMap { $0 }).map(toWidget)
    }

    private static func toWidget(_ pick: AgentPick) -> AgentPickForWidget {
        AgentPickForWidget(
            id: pick.id,
            sport: pick.sport.rawValue,
            matchup: pick.matchup,
            pickSelection: pick.pickSelection,
            odds: pick.odds,
            result: pick.result == .pending ? nil : pick.result.rawValue,
            gameDate: pick.gameDate.isEmpty ? nil : pick.gameDate
        )
    }

    private static func nowISO() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }

    /// Slim agent row used internally by `fetchTopAgents`. Kept fileprivate so
    /// it doesn't leak into the public surface; we re-emit as
    /// `TopAgentWidgetData` for callers.
    fileprivate struct WidgetAgentRow: Decodable {
        let id: String
        let name: String
        let avatarEmoji: String?
        let avatarColor: String?
        let spriteIndex: Int?
        let isWidgetFavorite: Bool?
        let isActive: Bool?
        enum CodingKeys: String, CodingKey {
            case id, name
            case avatarEmoji = "avatar_emoji"
            case avatarColor = "avatar_color"
            case spriteIndex = "sprite_index"
            case isWidgetFavorite = "is_widget_favorite"
            case isActive = "is_active"
        }
    }
}
