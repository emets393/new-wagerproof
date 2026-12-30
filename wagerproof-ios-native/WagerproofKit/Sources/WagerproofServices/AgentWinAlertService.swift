import Foundation
import Supabase

/// The account's preference for grouped win alerts. The server sends them; see
/// `.claude/docs/agents/26_RESULTS_RECAP_AND_WIN_ALERTS.md`.
public struct AgentWinAlertSettings: Decodable, Equatable, Sendable {
    /// False until the sender is switched on. The app hides the setting then,
    /// so nobody opts in to alerts that can't arrive.
    public let available: Bool
    public let enabled: Bool
    public init(available: Bool, enabled: Bool) { self.available = available; self.enabled = enabled }
}

public protocol AgentWinAlertServing: Sendable {
    func fetch() async throws -> AgentWinAlertSettings
    func setEnabled(_ enabled: Bool) async throws -> AgentWinAlertSettings
    /// Wins graded up to this time were shown in the app, so don't alert for them.
    /// Also keeps the account's quiet hours in the device's current time zone.
    func markSeen(through date: Date) async throws
}

public struct AgentWinAlertService: AgentWinAlertServing {
    public init() {}

    public func fetch() async throws -> AgentWinAlertSettings {
        let client = MainSupabase.shared.client
        return try await client.rpc("get_agent_win_alerts").execute().value
    }

    public func setEnabled(_ enabled: Bool) async throws -> AgentWinAlertSettings {
        struct Params: Encodable { let p_enabled: Bool; let p_timezone: String }
        let client = MainSupabase.shared.client
        return try await client.rpc("set_agent_win_alerts",
            params: Params(p_enabled: enabled, p_timezone: TimeZone.current.identifier)).execute().value
    }

    public func markSeen(through date: Date) async throws {
        struct Params: Encodable { let p_through: String; let p_timezone: String }
        let client = MainSupabase.shared.client
        // Round up: a stored microsecond must not land just past the marker.
        let through = AgentSettledRow.timestamp(date.addingTimeInterval(0.001))
        _ = try await client.rpc("mark_agent_results_seen", params: Params(p_through: through, p_timezone: TimeZone.current.identifier)).execute()
    }
}
