import Foundation
import Observation
import WagerproofModels
import WagerproofServices

/// Ticket totals behind the grade stamps. The roster, search and detail screens
/// share one copy, so an agent has the same grade everywhere.
@MainActor
@Observable
public final class AgentGradeStore {
    public static let shared = AgentGradeStore()

    private struct Attempt {
        let performance: AgentPerformance
        let date: Date
    }

    private var ledgers: [String: AgentGradeLedger] = [:]
    private var failed: Set<String> = []
    private var loading: Set<String> = []
    @ObservationIgnored private var viewer: String?
    @ObservationIgnored private var attempts: [String: Attempt] = [:]
    @ObservationIgnored private var queue: [String] = []
    @ObservationIgnored private(set) var worker: Task<Void, Never>?
    @ObservationIgnored private let fetch: @Sendable ([String]) async throws -> [String: AgentGradeLedger]
    @ObservationIgnored private let delay: Duration
    @ObservationIgnored private let now: () -> Date

    static let batchSize = 30
    /// How long to wait before reading an unchanged record again after a failed
    /// or partial read.
    static let retryAfter: TimeInterval = 60

    public init(
        delay: Duration = .milliseconds(100),
        now: @escaping () -> Date = { Date() },
        fetch: @escaping @Sendable ([String]) async throws -> [String: AgentGradeLedger] = {
            try await AgentService.fetchGradeLedgers(agentIDs: $0)
        }
    ) {
        self.delay = delay
        self.now = now
        self.fetch = fetch
    }

    /// History is permissioned. Never let the next account inherit either
    /// the cached totals or an in-flight read from the previous session.
    public func bind(userID: String?) {
        guard userID != viewer else { return }
        viewer = userID
        worker?.cancel()
        worker = nil
        queue.removeAll()
        attempts.removeAll()
        loading.removeAll()
        failed.removeAll()
        ledgers.removeAll()
    }

    public func status(for performance: AgentPerformance?) -> AgentGradeStatus {
        guard let performance else { return .init(performance: nil, ledger: nil) }
        let key = performance.avatarId.lowercased()
        let status = AgentGradeStatus(performance: performance, ledger: ledgers[key], now: now())
        switch status {
        // Don't call the history incomplete while a newer copy is on its way.
        case .unrated(.incompleteHistory) where loading.contains(key): return .loading
        case .loading where failed.contains(key) && !loading.contains(key): return .unrated(.unavailable)
        default: return status
        }
    }

    /// Reads an agent's tickets unless the loaded ones already match its record.
    /// Rows on screen together are sent as one request.
    public func request(_ performance: AgentPerformance?) {
        guard let performance, performance.wins + performance.losses >= AgentGrade.minimumDecided else { return }
        let key = performance.avatarId.lowercased()
        guard !loading.contains(key), !matches(ledgers[key], performance) else { return }
        if let last = attempts[key], last.performance == performance,
           now().timeIntervalSince(last.date) < Self.retryAfter { return }
        attempts[key] = Attempt(performance: performance, date: now())
        loading.insert(key)
        queue.append(key)
        guard worker == nil else { return }
        worker = Task { await drain() }
    }

    private func matches(_ ledger: AgentGradeLedger?, _ performance: AgentPerformance) -> Bool {
        guard let ledger else { return false }
        // Some screens carry an older or shorter record. Newer tickets satisfy those.
        if ledger.settled > performance.wins + performance.losses + performance.pushes { return true }
        return ledger.wins == performance.wins && ledger.losses == performance.losses
            && ledger.pushes == performance.pushes
    }

    private func drain() async {
        // Let the rest of the visible rows join the first batch.
        try? await Task.sleep(for: delay)
        while !Task.isCancelled && !queue.isEmpty {
            let batch = Array(queue.prefix(Self.batchSize))
            queue.removeFirst(batch.count)
            do {
                let fresh = try await fetch(batch)
                guard !Task.isCancelled else { return }
                ledgers.merge(fresh) { _, new in new }
                failed.subtract(batch)
                failed.formUnion(batch.filter { fresh[$0] == nil })
            } catch {
                guard !Task.isCancelled else { return }
                failed.formUnion(batch)
            }
            loading.subtract(batch)
        }
        if !Task.isCancelled { worker = nil }
    }
}
