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
}
