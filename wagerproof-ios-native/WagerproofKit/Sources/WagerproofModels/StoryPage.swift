import Foundation

/// The bet a story carries, in the one shape every trigger produces
/// (`facts.pick`, built by `agents-v3/src/stories/picks.ts`). A subject with a
/// game but no bet (a birthday, a star ruled out) has `market == nil`.
/// See `.claude/docs/36_edge_stories.md`.
public struct StoryPick: Codable, Hashable, Sendable {
    public struct Team: Codable, Hashable, Sendable {
        public let name: String?
        public let abbr: String?
        public init(name: String?, abbr: String?) { self.name = name; self.abbr = abbr }
    }

    public let sport: String?
    public let gameId: String?
    /// `<sport>|<id>`, the same key the app's feed uses for a game.
    public let gameKey: String?
    public let startsAt: String?
    public let matchup: String?
    public let away: Team?
    public let home: Team?
    /// `spread`, `moneyline`, `total`, `prop`, or nil when there is no bet.
    public let market: String?
    /// `away`, `home`, `over`, `under`.
    public let side: String?
    /// From the picked side's point of view: +12.5 for an away dog.
    public let line: Double?
    public let price: Double?
    /// `full` or `h1`.
    public let period: String?
    public let player: String?
    public let propMarket: String?
    public let title: String?

    enum CodingKeys: String, CodingKey {
        case sport, matchup, away, home, market, side, line, price, period, player, title
        case gameId = "game_id"
        case gameKey = "game_key"
        case startsAt = "starts_at"
        case propMarket = "prop_market"
    }
}

/// What `get_story` hands a reader. For a story whose pick is locked to
/// subscribers, a non-subscriber gets the title and teaser and an empty
/// `picks`: the server withholds it, the app does not hide it.
public struct StoryPage: Decodable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let situation: String?
    public let title: String?
    public let teaser: String?
    public let dramaticIntro: Bool
    public let introTitle: String?
    public let hasPicks: Bool
    public let picksLocked: Bool
    public let picks: [StoryPick]

    enum CodingKeys: String, CodingKey {
        case id, situation, title, teaser, picks
        case dramaticIntro = "dramatic_intro"
        case introTitle = "intro_title"
        case hasPicks = "has_picks"
        case picksLocked = "picks_locked"
    }
}

/// One row of the public stories list (`list_stories`). Title and teaser only:
/// nothing here says which side a locked pick is on.
public struct StoryListItem: Decodable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let situation: String?
    public let title: String?
    public let teaser: String?
    public let publishedAt: Date?
    public let dramaticIntro: Bool
    public let hasPicks: Bool

    enum CodingKeys: String, CodingKey {
        case id, situation, title, teaser
        case publishedAt = "published_at"
        case dramaticIntro = "dramatic_intro"
        case hasPicks = "has_picks"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        situation = try c.decodeIfPresent(String.self, forKey: .situation)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        teaser = try c.decodeIfPresent(String.self, forKey: .teaser)
        dramaticIntro = (try? c.decode(Bool.self, forKey: .dramaticIntro)) ?? false
        hasPicks = (try? c.decode(Bool.self, forKey: .hasPicks)) ?? false
        // Postgres timestamps carry microseconds, which the stock ISO decoder refuses.
        let raw = try c.decodeIfPresent(String.self, forKey: .publishedAt)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        publishedAt = raw.flatMap { f.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
    }
}
