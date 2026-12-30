import Foundation
import Observation
import WagerproofServices

/// Which of the user's agents are working right now. Two real sources feed it:
/// the daily jobs `agent-home-open` reports, and any run an agent page is
/// already following (`AgentDetailStore`). The thinking bubble on the Agents tab
/// and the Home status line both read `activeIds`.
@Observable
@MainActor
public final class AgentActivityStore {
    public static let shared = AgentActivityStore()

    public private(set) var serverActiveIds: Set<String> = []
    public private(set) var followedRunIds: Set<String> = []
    /// Bumps whenever a run ends. Home reloads the agent picks on each change.
    public private(set) var finishedRuns = 0

    public var activeIds: Set<String> { serverActiveIds.union(followedRunIds) }
    public var isActive: Bool { !serverActiveIds.isEmpty || !followedRunIds.isEmpty }

    /// A roster can have dozens of faces. Avoid building the combined set for each one.
    public func isChecking(agentId: String) -> Bool {
        let key = agentId.lowercased()
        return serverActiveIds.contains(key) || followedRunIds.contains(key)
    }

    public nonisolated static let pollSeconds: UInt64 = 20
    /// Ten minutes. Longer than a run takes; a job that outlives it stops the
    /// bubble instead of leaving it on forever.
    static let maxPolls = 30

    @ObservationIgnored private var openedKey: String?
    @ObservationIgnored private var userId: String?
    @ObservationIgnored private let call: @Sendable (_ statusOnly: Bool) async throws -> [String]
    @ObservationIgnored private let pause: @Sendable () async throws -> Void

    public init(
        call: @escaping @Sendable (_ statusOnly: Bool) async throws -> [String] = { try await AgentHomeOpenService.call(statusOnly: $0) },
        pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(nanoseconds: AgentActivityStore.pollSeconds * 1_000_000_000) }
    ) {
        self.call = call
        self.pause = pause
    }

    /// Reports an app open, then follows the live jobs until they finish.
    ///
    /// The open is sent once per account per Eastern date in this process, so
    /// coming back from the background only reads status. Pass nil when the
    /// account is signed out, gated or on fixtures: nothing is sent. Every
    /// failure, including an endpoint that is not deployed, ends quietly.
    public func appOpened(userId: String?, now: Date = Date()) async {
        if self.userId != userId {
            self.userId = userId
            serverActiveIds = []
        }
        guard let userId else { return }
        let key = "\(userId)|\(HomeFeedFormat.dateKey(now))"
        do {
            let isRepeat = openedKey == key
            let ids = try await call(isRepeat)
            try Task.checkCancellation()
            guard self.userId == userId else { return }
            openedKey = key
            update(ids)
            var polls = 0
            while !serverActiveIds.isEmpty, polls < Self.maxPolls {
                try await pause()
                try Task.checkCancellation()
                let ids = try await call(true)
                try Task.checkCancellation()
                guard self.userId == userId else { return }
                update(ids)
                polls += 1
            }
            update([])
        } catch is CancellationError {
            // Backgrounded. The next foreground reads status again.
        } catch {
            if !Task.isCancelled, self.userId == userId { update([]) }
        }
    }

    private func update(_ ids: [String]) {
        let next = Set(ids.map { $0.lowercased() })
        let didFinish = !serverActiveIds.subtracting(next).isEmpty
        if next != serverActiveIds { serverActiveIds = next }
        if didFinish { finishedRuns += 1 }
    }

    /// An agent page started or stopped following one of its own runs.
    public func setFollowing(_ isRunning: Bool, agentId: String) {
        let id = agentId.lowercased()
        if isRunning {
            followedRunIds.insert(id)
        } else if followedRunIds.remove(id) != nil {
            finishedRuns += 1
        }
    }
}
