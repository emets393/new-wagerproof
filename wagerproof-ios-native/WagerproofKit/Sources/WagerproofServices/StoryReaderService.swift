import Foundation
import Supabase
import WagerproofModels

/// Reads one published story for the person holding the phone.
public enum StoryReaderService {
    private struct Params: Encodable { let p_id: UUID }

    /// nil when the story does not exist or is not published. The `stories`
    /// table is owner-only; `get_story` is the one door, and it decides
    /// server-side whether this reader may see the pick.
    public static func fetch(id: UUID) async throws -> StoryPage? {
        let client = await MainSupabase.shared.client
        return try await client.rpc("get_story", params: Params(p_id: id)).execute().value
    }

    private struct ListParams: Encodable { let p_limit: Int }

    /// Published stories, newest first.
    public static func list(limit: Int = 40) async throws -> [StoryListItem] {
        let client = await MainSupabase.shared.client
        return try await client.rpc("list_stories", params: ListParams(p_limit: limit)).execute().value
    }

    /// The signed-in user's token, or nil for a guest.
    public static func accessToken() async -> String? {
        let client = await MainSupabase.shared.client
        return try? await client.auth.session.accessToken
    }
}
