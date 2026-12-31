import Foundation

// Edge Stories — owner review models. See `.claude/docs/36_edge_stories.md`.
//
// A candidate is ONE possible story: every game/player/team that matched the
// same situation on the same day is a subject of it, so users are never
// alerted twice about one idea. Rows are admin-only (RLS), so these decode
// only for an account with the `admin` role.

/// One reason a subject scored the way it did. Written by the worker in plain
/// words and shown to the owner as-is — never re-phrase it client-side.
public struct StoryConfluenceItem: Codable, Hashable, Sendable {
    public let kind: String
    /// `nil` = related context, neither for nor against the pick.
    public let agrees: Bool?
    public let points: Double
    public let text: String
}

public struct StoryCandidate: Codable, Identifiable, Hashable, Sendable {
    public enum Tier: String, Codable, Sendable { case major, strong, standard }

    public let id: UUID
    public let situation: String
    public let groupKey: String
    /// `yyyy-MM-dd` in Eastern time. Kept a string: it is a calendar day, not an instant.
    public let slateDate: String
    public var status: String
    public let subjectCount: Int
    public let priority: Double
    public let tier: Tier
    public let sports: [String]
    public let firstStartsAt: Date?
    public let storyId: UUID?

    enum CodingKeys: String, CodingKey {
        case id, situation, status, priority, tier, sports
        case groupKey = "group_key"
        case slateDate = "slate_date"
        case subjectCount = "subject_count"
        case firstStartsAt = "first_starts_at"
        case storyId = "story_id"
    }
}

public struct StoryCandidateSubject: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let candidateId: UUID
    public let sport: String
    public let subjectLabel: String?
    public let gameLabel: String?
    public let startsAt: Date?
    public let priority: Double
    public let confluence: [StoryConfluenceItem]
    /// The locked fact sheet. Absent from list queries, which skip the column.
    public let facts: JSONValue?
    /// Owner left this one out of the story.
    public var removed: Bool
    /// False once a later run no longer finds it (line moved, player ruled out).
    public let stillFiring: Bool

    enum CodingKeys: String, CodingKey {
        case id, sport, priority, confluence, facts, removed
        case candidateId = "candidate_id"
        case subjectLabel = "subject_label"
        case gameLabel = "game_label"
        case startsAt = "starts_at"
        case stillFiring = "still_firing"
    }
}

/// How a trigger type reads to the owner. Unknown situations fall back to a
/// title-cased key so a new server-side trigger shows up without an app update.
public enum StorySituation {
    public enum Family: Sendable { case player, game, money, agents }

    public static func label(_ situation: String) -> String {
        switch situation {
        case "custom": return "Your story"
        case "sharp_split": return "Sharp money"
        case "hot_signal": return "Hot signal"
        case "prop_signal": return "Prop signal"
        case "prop_context", "ncaab_matchup": return "Matchup edge"
        case "recap": return "Results recap"
        case "prop_streak": return "Player streak"
        case "owns_opponent": return "Owns this opponent"
        case "birthday": return "Birthday"
        case "star_out": return "Star out"
        case "book_gap": return "Book gap"
        case "team_streak": return "Streak"
        case "team_spot": return "Team spot"
        case "ref_lean": return "Referee"
        case "weather": return "Weather"
        case "agent_consensus": return "Agents"
        case "hot_agent": return "Hot agent"
        case "hot_agent_combo": return "Hot agents"
        case "agents_model": return "Agents + model"
        case "agents_model_signal": return "Agents + model + signal"
        case "agent_fade": return "Fade"
        case "stacked": return "Stacked game"
        default: return situation.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    public static func family(_ situation: String) -> Family {
        switch situation {
        case "prop_signal", "prop_context", "prop_streak", "owns_opponent", "birthday", "star_out": return .player
        case "sharp_split", "book_gap": return .money
        case "agent_consensus", "hot_agent", "hot_agent_combo", "agents_model", "agents_model_signal", "agent_fade":
            return .agents
        default: return .game
        }
    }
}

// MARK: - Editor thread

/// What the writer returned: the words only. Every stat and chart on the story
/// page is drawn by the app from the fact sheet, never from this.
public struct StoryDraft: Codable, Hashable, Sendable {
    public let headline: String
    public let pushTitle: String
    public let pushBody: String
    public let read: [String]
    public struct Section: Codable, Hashable, Sendable {
        public let heading: String
        public let paragraphs: [String]
    }
    public let article: [Section]?
    public var readerSections: [Section] {
        if let article, !article.isEmpty { return article }
        return [Section(heading: "", paragraphs: read)]
    }
    /// What a non-subscriber sees when the pick is locked. Absent on drafts
    /// written before teasers existed.
    public let teaser: String?
    public let note: String

    enum CodingKeys: String, CodingKey {
        case headline, read, article, teaser, note
        case pushTitle = "push_title"
        case pushBody = "push_body"
    }
}

public struct StoryMessage: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    /// `owner` or `writer`.
    public let role: String
    public let body: String?
    public let draft: StoryDraft?

    public var isOwner: Bool { role == "owner" }
}

/// The one bet a story is about, as the worker standardised it (`facts.pick`).
/// Only the title is needed on the owner side.
public struct StoryPickSummary: Codable, Hashable, Sendable {
    public let title: String?
}

public struct EdgeStory: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public struct Block: Codable, Hashable, Sendable {
        public let type: String
        public let sections: [StoryDraft.Section]?
        public let paragraphs: [String]?
    }
    public let blocks: [Block]?
    public let candidateId: UUID?
    public let situation: String
    public let status: String
    public let title: String?
    public let pushTitle: String?
    public let pushBody: String?
    public let teaser: String?
    public let error: String?
    /// Empty for an information-only story.
    public var picks: [StoryPickSummary]
    /// Owner switch: off publishes the story with no pick, whatever the trigger carried.
    public var includePicks: Bool
    /// `everyone` or `pro`.
    public var pickAccess: String
    /// Who gets the notification: `all`, `pro` or `free`.
    public var targetSubscription: String
    public var targetPlatforms: [String]
    /// Plays the hold-to-open intro before the story. For big plays only.
    public var dramaticIntro: Bool
    /// The owner's words for the intro: "Big Play", "Huge Edge", "Major Insight".
    public var introTitle: String

    enum CodingKeys: String, CodingKey {
        case id, situation, status, title, teaser, error, picks, blocks
        case candidateId = "candidate_id"
        case pushTitle = "push_title"
        case pushBody = "push_body"
        case includePicks = "include_picks"
        case pickAccess = "pick_access"
        case targetSubscription = "target_subscription"
        case targetPlatforms = "target_platforms"
        case dramaticIntro = "dramatic_intro"
        case introTitle = "intro_title"
    }
}

/// One round trip with the writer: the story as it now stands, the whole
/// thread, and anything the number check still objects to in the latest draft.
public struct StoryThread: Codable, Hashable, Sendable {
    public let story: EdgeStory
    public let messages: [StoryMessage]
    public let warnings: [String]

    public init(story: EdgeStory, messages: [StoryMessage], warnings: [String]) {
        self.story = story
        self.messages = messages
        self.warnings = warnings
    }
}
