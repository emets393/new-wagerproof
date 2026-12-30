import Foundation
import Supabase

/// Client for the `agent-home-open` edge function.
///
/// A normal call tells the server the app was opened. The server starts at most
/// one daily check per active agent per Eastern date, skips agents already checked today and
/// leaves the selected schedule as a fallback. It never spends a manual check. A
/// `status_only` call reads the same live jobs without starting anything.
public enum AgentHomeOpenService {
    public enum HomeOpenError: Error { case noSession }

    private struct OpenBody: Encodable {}
    private struct StatusBody: Encodable { let status_only = true }
    struct Response: Decodable, Sendable {
        let activeAvatarIds: [String]
        enum CodingKeys: String, CodingKey { case activeAvatarIds = "active_avatar_ids" }
    }

    /// Returns the ids of the user's agents with a live daily job.
    public static func call(statusOnly: Bool) async throws -> [String] {
        let client = MainSupabase.shared.client
        let session = try await client.auth.session
        guard !session.user.isAnonymous else { throw HomeOpenError.noSession }
        let headers = ["Authorization": "Bearer \(session.accessToken)"]
        let options = statusOnly
            ? FunctionInvokeOptions(method: .post, headers: headers, body: StatusBody())
            : FunctionInvokeOptions(method: .post, headers: headers, body: OpenBody())
        let response: Response = try await client.functions.invoke("agent-home-open", options: options)
        return response.activeAvatarIds
    }
}
