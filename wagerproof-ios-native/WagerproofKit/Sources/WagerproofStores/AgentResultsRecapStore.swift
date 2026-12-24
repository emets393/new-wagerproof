import Foundation
import Observation
import WagerproofModels
import WagerproofServices

/// Decides when the return recap has something to say. State is per account and
/// per device. A recap counts as seen once it's on screen, so skipping it never
/// brings it back.
///
/// New medals ride along. The server decides what's new and remembers what was
/// shown, so a medal is acknowledged only once its own row has been on screen.
@Observable @MainActor
public final class AgentResultsRecapStore {
    public typealias Fetch = @Sendable (_ agentIDs: [String], _ since: Date) async throws -> [AgentSettledTicket]

    /// How to read, work out and acknowledge medals.
    public struct Medals: Sendable {
        let unseen: @Sendable () async throws -> [AgentMedalUnlock]
        /// Used only while the server has no medal ledger.
        let local: @Sendable (AgentResultsRecap) async -> [AgentMedalUnlock]
        let acknowledge: @Sendable ([AgentMedalUnlock]) async throws -> Void
        /// Medals the app can't draw yet are neither shown nor acknowledged.
        let isKnown: @Sendable (String) -> Bool

        public init(
            unseen: @escaping @Sendable () async throws -> [AgentMedalUnlock] = { try await AgentMedalService.unseen() },
            local: @escaping @Sendable (AgentResultsRecap) async -> [AgentMedalUnlock] = { await AgentMedalHistory.newMedals(in: $0) },
            acknowledge: @escaping @Sendable ([AgentMedalUnlock]) async throws -> Void = { try await AgentMedalService.acknowledge($0) },
            isKnown: @escaping @Sendable (String) -> Bool = { _ in true }
        ) {
            self.unseen = unseen
            self.local = local
            self.acknowledge = acknowledge
            self.isKnown = isKnown
        }
    }

    private enum MedalRead: Sendable { case server([AgentMedalUnlock]), notDeployed, unavailable }

    /// Ready to present, and not shown yet.
    public private(set) var pending: AgentResultsRecap?

    /// Grading runs a few times a day, so quick app switches needn't ask again.
    static let minimumInterval: TimeInterval = 10 * 60

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let markSeen: @Sendable (Date) async -> Void
    @ObservationIgnored private let medals: Medals
    /// Medals in the latest recap, which are the only ones that can be acknowledged.
    @ObservationIgnored private var offeredMedals = Set<AgentMedalUnlock>()
    @ObservationIgnored private var userId: String?
    @ObservationIgnored private var pendingLedger: AgentResultsLedger?
    @ObservationIgnored private var lastCheckedAt: Date?
    /// True on launch and after each trip to the background. Results that
    /// arrive mid-session wait for the next return.
    @ObservationIgnored private var isReturning = true
    @ObservationIgnored private var isChecking = false

    public init(
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        fetch: @escaping Fetch = { try await AgentResultsService.fetchSettled(agentIDs: $0, since: $1) },
        markSeen: @escaping @Sendable (Date) async -> Void = { try? await AgentWinAlertService().markSeen(through: $0) },
        medals: Medals = Medals()
    ) {
        self.defaults = defaults
        self.now = now
        self.fetch = fetch
        self.markSeen = markSeen
        self.medals = medals
    }

    /// Clears the previous account at once, including an unshown recap.
    public func bind(userId: String?) {
        let normalized = userId?.lowercased()
        guard normalized != self.userId else { return }
        self.userId = normalized
        pending = nil
        pendingLedger = nil
        offeredMedals = []
        lastCheckedAt = nil
        isReturning = true
        isChecking = false
    }

    public func enteredBackground() { isReturning = true }

    /// `agentIDs` must be the loaded roster of agents this user owns. Leave
    /// medals out when the user's plan doesn't include agent results.
    public func check(agentIDs: [String], includesMedals: Bool = true) async {
        guard let uid = userId, isReturning, !isChecking else { return }
        let started = now()
        if let lastCheckedAt, (0..<Self.minimumInterval).contains(started.timeIntervalSince(lastCheckedAt)) { return }
        isChecking = true
        defer { if userId == uid { isChecking = false } }

        let ledger = load(uid)
        let unseen = includesMedals ? medals.unseen : nil
        async let medalRead = Self.readMedals(unseen)
        let tickets: [AgentSettledTicket]
        do {
            tickets = try await fetch(agentIDs, AgentResultsLedger.readStart(for: ledger, now: started))
        } catch {
            return // Nothing is recorded, so the next return tries again.
        }
        let read = await medalRead

        let owned = Set(agentIDs.map { $0.lowercased() })
        // First use records what's already settled and says nothing about it.
        let outcome = ledger?.reconcile(tickets.filter { owned.contains($0.agentID) }, now: started)
            ?? (recap: nil, ledger: AgentResultsLedger(baseline: tickets, now: started))
        var earned: [AgentMedalUnlock] = []
        switch read {
        case .server(let unlocks): earned = unlocks
        case .notDeployed: if let recap = outcome.recap { earned = await medals.local(recap) }
        case .unavailable: break // Still unseen on the server, so a later return has them.
        }
        guard userId == uid, !Task.isCancelled else { return }
        lastCheckedAt = started
        isReturning = false

        // This device may have shown a medal before the server had a ledger, or
        // before an acknowledgement got through. Settle those without a replay.
        let shown = shownMedals(uid)
        let mine = Set(earned.filter { owned.contains($0.agentID) && medals.isKnown($0.achievementID) })
        let repeats = mine.filter { (shown[Self.medalKey($0)] ?? 0) >= $0.grade }
        if case .server = read { acknowledge(Array(repeats)) }
        let new = mine.subtracting(repeats).sorted {
            ($0.agentID, $0.achievementID, $0.grade) < ($1.agentID, $1.achievementID, $1.grade)
        }
        offeredMedals = Set(new)

        if let recap = outcome.recap {
            pending = recap.adding(medals: new)
            pendingLedger = outcome.ledger
        } else {
            pending = new.isEmpty ? nil : AgentResultsRecap(medals: new, since: started)
            pendingLedger = nil
            if outcome.ledger != ledger { save(outcome.ledger, uid) }
        }
    }

    private nonisolated static func readMedals(_ unseen: (@Sendable () async throws -> [AgentMedalUnlock])?) async -> MedalRead {
        guard let unseen else { return .unavailable }
        do {
            return .server(try await unseen())
        } catch AgentMedalError.notDeployed {
            return .notDeployed
        } catch {
            return .unavailable
        }
    }

    /// Call when the recap is on screen.
    public func markPresented(_ recap: AgentResultsRecap) {
        guard let uid = userId, pending?.id == recap.id else { return }
        if let pendingLedger { save(pendingLedger, uid) }
        pending = nil
        pendingLedger = nil
        guard recap.hasResults else { return }
        let through = recap.latestGradedAt
        Task { [markSeen] in await markSeen(through) }
    }

    /// Call when these medals' rows are on screen. Medals the user never
    /// scrolled to stay unseen and come back on a later return.
    public func markMedalsSeen(_ unlocks: [AgentMedalUnlock]) {
        guard let uid = userId else { return }
        let seen = offeredMedals.intersection(unlocks)
        guard !seen.isEmpty else { return }
        offeredMedals.subtract(seen)
        var shown = shownMedals(uid)
        for unlock in seen {
            let key = Self.medalKey(unlock)
            shown[key] = max(shown[key] ?? 0, unlock.grade)
        }
        defaults.set(shown, forKey: Self.medalsKey(uid))
        acknowledge(Array(seen))
    }

    /// A failure needs no retry here: the server returns the medal again, and
    /// the next check acknowledges it without showing it.
    private func acknowledge(_ unlocks: [AgentMedalUnlock]) {
        guard !unlocks.isEmpty else { return }
        Task { [medals] in try? await medals.acknowledge(unlocks) }
    }

    // MARK: - Storage

    static func key(_ userId: String) -> String { "agentResultsRecap.v1.\(userId)" }

    static func medalsKey(_ userId: String) -> String { "agentMedals.shown.v1.\(userId)" }
    private static func medalKey(_ unlock: AgentMedalUnlock) -> String { "\(unlock.agentID)|\(unlock.achievementID)" }

    /// Agent and medal to the highest grade shown on this device.
    private func shownMedals(_ uid: String) -> [String: Int] {
        defaults.dictionary(forKey: Self.medalsKey(uid)) as? [String: Int] ?? [:]
    }

    /// Unreadable data counts as first use, which stays quiet.
    private func load(_ uid: String) -> AgentResultsLedger? {
        defaults.data(forKey: Self.key(uid)).flatMap { try? JSONDecoder().decode(AgentResultsLedger.self, from: $0) }
    }

    private func save(_ ledger: AgentResultsLedger, _ uid: String) {
        if let data = try? JSONEncoder().encode(ledger) { defaults.set(data, forKey: Self.key(uid)) }
    }
}
