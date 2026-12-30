import Foundation
import WagerproofModels

/// Public slate aggregates only. An empty result is a valid snapshot.
actor ConsensusSnapshotCache {
    struct Snapshot: Codable, Sendable {
        let saved: [String: Date]
        let rows: [String: GameAgentConsensus]
    }

    private let directory: URL?
    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    }

    private func file(_ sport: GamesStore.Sport) -> URL? {
        directory?.appendingPathComponent("consensus-v1-\(sport.rawValue).json")
    }

    func read(_ sport: GamesStore.Sport, now: Date = Date()) -> Snapshot? {
        guard let url = file(sport), let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return nil }
        let saved = snapshot.saved.filter { (0..<900).contains(now.timeIntervalSince($0.value)) }
        guard !saved.isEmpty else { return nil }
        return Snapshot(saved: saved, rows: snapshot.rows.filter { saved[$0.value.gameDate] != nil })
    }

    func write(_ snapshot: Snapshot, for sport: GamesStore.Sport) {
        guard let url = file(sport) else { return }
        try? JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }
}
