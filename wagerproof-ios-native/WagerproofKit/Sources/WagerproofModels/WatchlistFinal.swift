import Foundation

/// A completed game, with optional half / first-five scoring and graded player stats.
public struct WatchlistFinal: Sendable {
    public struct Stat: Sendable {
        public let playerID: String
        public let name: String
        public let market: String
        public let value: Double?
        public let voided: Bool

        public init(playerID: String, name: String, market: String, value: Double?, voided: Bool = false) {
            self.playerID = playerID
            self.name = name
            self.market = market
            self.value = value
            self.voided = voided
        }
    }

    public let home: Int
    public let away: Int
    public let partialHome: Int?
    public let partialAway: Int?
    public let stats: [Stat]

    public init(home: Int, away: Int, partialHome: Int? = nil, partialAway: Int? = nil, stats: [Stat] = []) {
        self.home = home
        self.away = away
        self.partialHome = partialHome
        self.partialAway = partialAway
        self.stats = stats
    }
}
