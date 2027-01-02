import Foundation
import Supabase
import WagerproofModels

/// Owner-side reads and writes for Edge Stories. See `.claude/docs/36_edge_stories.md`.
///
/// **MAIN Supabase, plain table access.** `story_candidates` and
/// `story_candidate_subjects` are RLS-gated to the `admin` role, so there is no
/// RPC in front of them: an admin's own session reads and updates the rows, and
/// everyone else gets zero rows back rather than an error. Callers must still
/// hide the screen for non-admins — an empty inbox would look like a quiet day.
public enum StoryAdminService {
    /// Everything except `facts`, which carries per-game logs and is only
    /// needed on the detail screen.
    private static let subjectListColumns =
        "id,candidate_id,sport,subject_label,game_label,starts_at,priority,confluence,removed,still_firing"

    /// Candidates for `slateDate` (`yyyy-MM-dd`, Eastern) and later, best first.
    public static func fetchCandidates(from slateDate: String) async throws -> [StoryCandidate] {
        let main = await MainSupabase.shared.client
        return try await main
            .from("story_candidates")
            .select("id,situation,group_key,slate_date,status,subject_count,priority,tier,sports,first_starts_at,story_id")
            .gte("slate_date", value: slateDate)
            .neq("status", value: "expired")
            .order("priority", ascending: false)
            .execute()
            .value
    }

    /// Subjects for many candidates in one round trip, without fact sheets.
    public static func fetchSubjects(candidateIds: [UUID]) async throws -> [StoryCandidateSubject] {
        guard !candidateIds.isEmpty else { return [] }
        let main = await MainSupabase.shared.client
        return try await main
            .from("story_candidate_subjects")
            .select(subjectListColumns)
            .in("candidate_id", values: candidateIds.map { $0.uuidString.lowercased() })
            .order("priority", ascending: false)
            .execute()
            .value
    }

    /// One candidate's subjects with their fact sheets.
    public static func fetchSubjectsWithFacts(candidateId: UUID) async throws -> [StoryCandidateSubject] {
        let main = await MainSupabase.shared.client
        return try await main
            .from("story_candidate_subjects")
            .select(subjectListColumns + ",facts")
            .eq("candidate_id", value: candidateId.uuidString.lowercased())
            .order("priority", ascending: false)
            .execute()
            .value
    }

    private static let storyColumns =
        "id,candidate_id,situation,status,title,push_title,push_body,teaser,picks,include_picks,pick_access,target_subscription,target_platforms,dramatic_intro,intro_title,blocks,error"

    private struct AudienceUpdate: Encodable {
        let include_picks: Bool
        let pick_access: String
        let target_subscription: String
        let target_platforms: [String]
        let dramatic_intro: Bool
        let intro_title: String
    }

    /// Who gets the story and who gets its pick. Saved on the story itself, so
    /// the choice travels with it to the send step and to the public page.
    public static func saveAudience(_ story: EdgeStory) async throws {
        let main = await MainSupabase.shared.client
        try await main
            .from("stories")
            .update(AudienceUpdate(
                include_picks: story.includePicks,
                pick_access: story.pickAccess,
                target_subscription: story.targetSubscription,
                target_platforms: story.targetPlatforms,
                dramatic_intro: story.dramaticIntro,
                // The column refuses a blank or a phrase over 24 characters.
                intro_title: String(story.introTitle.trimmingCharacters(in: .whitespaces).prefix(24)).isEmpty
                    ? "Big Play" : String(story.introTitle.trimmingCharacters(in: .whitespaces).prefix(24))
            ))
            .eq("id", value: story.id.uuidString.lowercased())
            .execute()
    }

    private struct RemovedUpdate: Encodable { let removed: Bool }
    private struct StatusUpdate: Encodable { let status: String }

    /// Leave a subject out of the story (or put it back). The detectors honor
    /// `removed` and never re-add it on a later run.
    public static func setRemoved(_ removed: Bool, subjectId: UUID) async throws {
        let main = await MainSupabase.shared.client
        try await main
            .from("story_candidate_subjects")
            .update(RemovedUpdate(removed: removed))
            .eq("id", value: subjectId.uuidString.lowercased())
            .execute()
    }

    public static func setStatus(_ status: String, candidateId: UUID) async throws {
        let main = await MainSupabase.shared.client
        try await main
            .from("story_candidates")
            .update(StatusUpdate(status: status))
            .eq("id", value: candidateId.uuidString.lowercased())
            .execute()
    }

    // MARK: - Writer

    // The writer runs in the `story-writer` edge function, which re-checks the
    // admin role itself. A story is written only when the owner asks here.
    private struct WriterRequest: Encodable {
        let action: String
        var candidate_id: String?
        var story_id: String?
        var message_id: String?
        var notes: String?
        var message: String?
        var pick_title: String?
    }

    /// First draft for a trigger, with the owner's notes.
    public static func writeStory(candidateId: UUID, notes: String) async throws -> StoryThread {
        try await writer(WriterRequest(action: "start", candidate_id: candidateId.uuidString.lowercased(), notes: notes))
    }

    private struct ManualParams: Encodable { let p_title: String; let p_body: String; let p_pick_title: String? }

    /// A story in the owner's own words, exactly as typed. No model call.
    /// Comes back ready to send; `pickTitle` nil makes it information only.
    public static func createManualStory(title: String, body: String, pickTitle: String?) async throws -> UUID {
        let main = await MainSupabase.shared.client
        return try await main.rpc("create_manual_story", params: ManualParams(p_title: title, p_body: body, p_pick_title: pickTitle))
            .execute().value
    }

    /// The writer drafts a story from the owner's notes, with no trigger behind it.
    public static func writeManualStory(notes: String, pickTitle: String?) async throws -> StoryThread {
        try await writer(WriterRequest(action: "start_manual", notes: notes, pick_title: pickTitle))
    }

    /// Another draft after a note from the owner.
    public static func reply(storyId: UUID, message: String) async throws -> StoryThread {
        try await writer(WriterRequest(action: "reply", story_id: storyId.uuidString.lowercased(), message: message))
    }

    /// Make an earlier draft the current one.
    public static func useDraft(storyId: UUID, messageId: UUID) async throws -> StoryThread {
        try await writer(WriterRequest(
            action: "use_draft",
            story_id: storyId.uuidString.lowercased(),
            message_id: messageId.uuidString.lowercased()
        ))
    }

    /// The thread as it stands, read straight from the tables. Opening a story
    /// that already has drafts must not cost a model call.
    public static func fetchThread(storyId: UUID) async throws -> StoryThread {
        let main = await MainSupabase.shared.client
        let id = storyId.uuidString.lowercased()
        let story: EdgeStory = try await main
            .from("stories")
            .select(storyColumns)
            .eq("id", value: id)
            .single()
            .execute()
            .value
        let messages: [StoryMessage] = try await main
            .from("story_messages")
            .select("id,role,body,draft")
            .eq("story_id", value: id)
            .order("created_at")
            .execute()
            .value
        return StoryThread(story: story, messages: messages, warnings: [])
    }

    // MARK: - Send

    // One line on a lock screen. Keep in step with PUSH_TITLE_MAX in supabase/functions/story-writer/guard.ts.
    public static let pushTitleMax = 32
    public static let pushBodyMax = 240
    private struct PushTextUpdate: Encodable { let push_title: String; let push_body: String }

    /// The owner's own wording for the notification. The writer's draft is a
    /// starting point; what is saved here is what gets sent.
    public static func savePushText(storyId: UUID, title: String, body: String) async throws {
        let main = await MainSupabase.shared.client
        try await main
            .from("stories")
            .update(PushTextUpdate(push_title: String(title.prefix(pushTitleMax)), push_body: String(body.prefix(pushBodyMax))))
            .eq("id", value: storyId.uuidString.lowercased())
            .execute()
    }

    public struct Audience: Decodable, Sendable {
        public let users: Int
        public let iosUsers: Int
        public let androidUsers: Int
        enum CodingKeys: String, CodingKey { case users; case iosUsers = "ios_users"; case androidUsers = "android_users" }
    }

    public struct SendResult: Decodable, Sendable {
        public let notified: Bool
        public let recipients: Int?
    }

    private struct StoryParam: Encodable { let p_story_id: String }
    private struct PublishParams: Encodable { let p_story_id: String; let p_notify: Bool }
    private struct AudienceParams: Encodable { let p_platforms: [String]; let p_subscription: String }
    private struct BroadcastRef: Decodable { let id: UUID }
    private struct TestRequest: Encodable { let action = "test_send"; let broadcast_id: String }
    public struct TestResult: Decodable, Sendable {
        public let success: Bool?
        public let error: String?
    }

    /// How many people the story's notification would reach right now.
    public static func audience(for story: EdgeStory) async throws -> Audience {
        let main = await MainSupabase.shared.client
        return try await main.rpc("count_push_broadcast_audience",
                                  params: AudienceParams(p_platforms: story.targetPlatforms, p_subscription: story.targetSubscription))
            .execute().value
    }

    /// Sends the story's notification to the owner's own phones only. The
    /// story stays unpublished; tapping the test opens it because `get_story`
    /// lets an admin read a story that is ready.
    public static func sendTest(storyId: UUID) async throws -> TestResult {
        let main = await MainSupabase.shared.client
        let draft: BroadcastRef = try await main.rpc("prepare_story_broadcast", params: StoryParam(p_story_id: storyId.uuidString.lowercased()))
            .execute().value
        return try await main.functions.invoke("admin-push-broadcast",
                                               options: FunctionInvokeOptions(body: TestRequest(broadcast_id: draft.id.uuidString.lowercased())))
    }

    /// Publishes the story and, unless `notify` is false, sends its
    /// notification to the audience saved on it. Cannot be undone, and the
    /// database refuses a second call for the same story.
    public static func publish(storyId: UUID, notify: Bool) async throws -> SendResult {
        let main = await MainSupabase.shared.client
        return try await main.rpc("publish_story", params: PublishParams(p_story_id: storyId.uuidString.lowercased(), p_notify: notify))
            .execute().value
    }

    private static func writer(_ request: WriterRequest) async throws -> StoryThread {
        let main = await MainSupabase.shared.client
        return try await main.functions.invoke("story-writer", options: FunctionInvokeOptions(body: request))
    }
}
