import Foundation
import WagerproofModels

/// Only the requested sport is populated. No user preferences or entitlements.
struct GamesSnapshot: Codable, Sendable {
    let saved: Date
    var feed = GamesStore.SportFeed()
    var ranks: [String: SignalBoardRank] = [:]
    var counts: [Int: Int] = [:]
    var signals: [Int: [NBASlateSignal]] = [:]
    var signalsByTeam: [String: [NBASlateSignal]] = [:]
    var halves: [Int: [NBAFirstHalfMarket]] = [:]
    var halvesByTeam: [String: [NBAFirstHalfMarket]] = [:]
}

actor GamesSnapshotCache {
    private let directory: URL?

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    }

    private func file(_ sport: GamesStore.Sport) -> URL? {
        directory?.appendingPathComponent("games-v1-\(sport.rawValue).json")
    }

    func read(_ sport: GamesStore.Sport, now: Date = Date()) -> GamesSnapshot? {
        guard let url = file(sport),
              let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(GamesSnapshot.self, from: data),
              (0..<900).contains(now.timeIntervalSince(value.saved)) else { return nil }
        return value
    }

    func write(_ value: GamesSnapshot, for sport: GamesStore.Sport) {
        guard let url = file(sport) else { return }
        try? JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}
