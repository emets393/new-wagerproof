import Foundation
import Observation
import WagerproofModels
import WagerproofServices

/// Medals on an agent's Performance tab. The server's ledger decides. Until it
/// can be read, the medals that bet history can prove stand in for it.
@Observable @MainActor
public final class AgentMedalStore {
    public static let shared = AgentMedalStore()

    public struct Shelf: Equatable, Sendable {
        public let awards: [String: AgentMedalAward]
        /// False when worked out on the device, which can't prove Patience or
        /// the Standing medals.
        public let isComplete: Bool
        public init(awards: [String: AgentMedalAward], isComplete: Bool) {
            self.awards = awards
            self.isComplete = isComplete
        }
    }

    private var shelves: [String: Shelf] = [:]
    @ObservationIgnored private var viewer: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let fetch: @Sendable (String) async throws -> [AgentMedalUnlock]

    public init(fetch: @escaping @Sendable (String) async throws -> [AgentMedalUnlock] = {
        try await AgentMedalService.medals(agentID: $0)
    }) {
        self.fetch = fetch
    }

    /// What a viewer may see depends on the account, so nothing carries over.
    public func bind(userID: String?) {
        let normalized = userID?.lowercased()
        guard normalized != viewer else { return }
        viewer = normalized
        generation += 1
        shelves = [:]
    }

    public func shelf(for agentID: String) -> Shelf? { shelves[agentID.lowercased()] }

    /// `items` is the history this viewer has already loaded.
    public func load(agentID: String, items: [AgentBetItem]) async {
        let key = agentID.lowercased(), started = generation
        let shelf: Shelf
        do {
            let unlocks = try await fetch(key)
            shelf = Shelf(awards: AgentMedalAward.best(unlocks), isComplete: true)
        } catch AgentMedalError.denied {
            shelf = Shelf(awards: [:], isComplete: true)
        } catch {
            // A dropped connection doesn't undo what the server already said.
            guard !Task.isCancelled, shelves[key]?.isComplete != true else { return }
            let awards = await Task.detached(priority: .userInitiated) { AgentMedalAward.earned(items: items) }.value
            shelf = Shelf(awards: awards, isComplete: false)
        }
        guard !Task.isCancelled, generation == started else { return }
        shelves[key] = shelf
    }

    #if DEBUG
    public func debugSetPreview(agentID: String, awards: [String: AgentMedalAward]) {
        shelves[agentID.lowercased()] = Shelf(awards: awards, isComplete: true)
    }
    #endif
}
