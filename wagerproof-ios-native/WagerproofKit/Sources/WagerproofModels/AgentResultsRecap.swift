import Foundation

/// One settled bet from one of the user's own agents. A parlay is one ticket
/// with one stake, never one per leg.
public struct AgentSettledTicket: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case pick, parlay }

    public struct Leg: Hashable, Sendable {
        public let selection: String
        public let matchup: String
        public let result: AgentPick.PickResultStatus
        public init(selection: String, matchup: String, result: AgentPick.PickResultStatus) {
            self.selection = selection; self.matchup = matchup; self.result = result
        }
    }

    public let kind: Kind
    public let ticketID: String
    public let agentID: String
    public let selection: String
    public let matchup: String
    public let sport: String
    /// `yyyy-MM-dd` game or target date.
    public let day: String
    public let odds: String?
    public let stake: Double
    public let result: AgentPick.PickResultStatus
    /// The grader's own words, such as "Bills 27, Chiefs 24".
    public let actualResult: String?
    public let gradedAt: Date
    public let legs: [Leg]
    /// Same formula and fallbacks as `AgentBetItem.netUnitsContribution`, so the
    /// recap agrees with the agent's own page.
    public let netUnits: Double
    /// A win with no usable recorded price. Its payout is the app's fallback.
    public let isPriceEstimated: Bool

    /// Prefixed, because pick and parlay IDs come from different tables.
    public var id: String { "\(kind.rawValue)_\(ticketID)" }

    public init(kind: Kind, ticketID: String, agentID: String, selection: String, matchup: String,
                sport: String, day: String, odds: String?, settledDecimal: Double? = nil, stake: Double,
                result: AgentPick.PickResultStatus, actualResult: String?, gradedAt: Date, legs: [Leg] = []) {
        self.kind = kind
        self.ticketID = ticketID.lowercased()
        self.agentID = agentID.lowercased()
        self.selection = selection
        self.matchup = matchup
        self.sport = sport
        self.day = String(day.prefix(10))
        self.odds = odds
        self.stake = stake
        self.result = result
        self.actualResult = actualResult
        self.gradedAt = gradedAt
        self.legs = legs

        // The grader reprices a parlay when a leg pushes.
        let settled = kind == .parlay ? settledDecimal.flatMap { $0.isFinite && $0 > 1 ? $0 - 1 : nil } : nil
        let payout = settled ?? AgentBetItem.americanWinMultiplier(odds)
        switch result {
        case .won:
            netUnits = stake * (payout ?? (kind == .parlay ? 1 : 100.0 / 110.0))
            isPriceEstimated = payout == nil
        case .lost:
            netUnits = -stake
            isPriceEstimated = false
        case .push, .pending:
            netUnits = 0
            isPriceEstimated = false
        }
    }
}

/// What settled since the user last looked.
public struct AgentResultsRecap: Identifiable, Hashable, Sendable {
    /// A result the user already saw that the grader has since changed.
    public struct Correction: Identifiable, Hashable, Sendable {
        public let ticket: AgentSettledTicket
        public let previousResult: AgentPick.PickResultStatus
        public let previousNetUnits: Double
        public var id: String { ticket.id }
        public var netUnitsChange: Double { ticket.netUnits - previousNetUnits }
    }

    public struct AgentGroup: Identifiable, Hashable, Sendable {
        public let agentID: String
        public let tickets: [AgentSettledTicket]
        public let tally: Tally
        public var id: String { agentID }
    }

    public struct Tally: Hashable, Sendable {
        public private(set) var wins = 0
        public private(set) var losses = 0
        public private(set) var pushes = 0
        public private(set) var netUnits = 0.0
        public init(_ tickets: [AgentSettledTicket]) {
            for ticket in tickets {
                switch ticket.result {
                case .won: wins += 1
                case .lost: losses += 1
                case .push: pushes += 1
                case .pending: continue
                }
                netUnits += ticket.netUnits
            }
        }
        public var settled: Int { wins + losses + pushes }
        public var record: String { "\(wins)–\(losses)" + (pushes > 0 ? "–\(pushes)" : "") }
    }

    public let id: UUID
    /// Newly settled, newest first. Corrections are kept apart so a changed
    /// result is never counted twice.
    public let settled: [AgentSettledTicket]
    public let corrections: [Correction]
    public let since: Date
    public let tally: Tally
    /// Agents with the most settled tickets first, then agents that only have
    /// a new medal. Their groups have no tickets.
    public private(set) var groups: [AgentGroup]
    /// Medals to celebrate. Some, such as followers and rankings, arrive
    /// without a settled ticket.
    public private(set) var medals: [AgentMedalUnlock] = []

    init(settled: [AgentSettledTicket], corrections: [Correction], since: Date) {
        id = UUID()
        let newestFirst: (AgentSettledTicket, AgentSettledTicket) -> Bool = {
            ($0.day, $0.gradedAt, $0.id) > ($1.day, $1.gradedAt, $1.id)
        }
        self.settled = settled.sorted(by: newestFirst)
        self.corrections = corrections.sorted { newestFirst($0.ticket, $1.ticket) }
        self.since = since
        tally = Tally(settled)
        groups = Dictionary(grouping: self.settled, by: \.agentID)
            .map { AgentGroup(agentID: $0.key, tickets: $0.value, tally: Tally($0.value)) }
            .sorted { ($1.tickets.count, $0.agentID) < ($0.tickets.count, $1.agentID) }
    }

    /// A recap for medals alone, when nothing has settled.
    public init(medals: [AgentMedalUnlock], since: Date) {
        self.init(settled: [], corrections: [], since: since)
        add(medals)
    }

    public func adding(medals: [AgentMedalUnlock]) -> Self {
        var copy = self
        copy.add(medals)
        return copy
    }

    private mutating func add(_ new: [AgentMedalUnlock]) {
        medals += new
        let grouped = Set(groups.map(\.agentID))
        groups += Set(new.map(\.agentID)).subtracting(grouped).sorted()
            .map { AgentGroup(agentID: $0, tickets: [], tally: Tally([])) }
    }

    public func medals(for agentID: String) -> [AgentMedalUnlock] { medals.filter { $0.agentID == agentID } }
    public var hasResults: Bool { !settled.isEmpty || !corrections.isEmpty }

    public var hasEstimatedPrice: Bool {
        (settled + corrections.map(\.ticket)).contains(where: \.isPriceEstimated)
    }
    /// The newest grading time in this recap.
    public var latestGradedAt: Date {
        (settled + corrections.map(\.ticket)).map(\.gradedAt).max() ?? since
    }
}

/// What one account has already seen on this device. It stores ticket IDs,
/// results and net units only, with no teams, selections or agent names.
public struct AgentResultsLedger: Codable, Equatable, Sendable {
    struct Outcome: Codable, Equatable, Sendable {
        let result: AgentPick.PickResultStatus
        let net: Double
        let gradedAt: Date
    }

    /// The furthest back a recap ever looks. The first check records everything
    /// in this window as seen, so it covers anything a later check can read.
    public static let window: TimeInterval = 30 * 86_400
    /// The grader stamps rows before it writes them, so a row can appear behind
    /// one already read. Reread the overlap; `outcomes` removes the repeats.
    static let overlap: TimeInterval = 2 * 86_400
    /// A game this much older than the first check is history, not news.
    static let baselineGrace: TimeInterval = 14 * 86_400
    static let maximumOutcomes = 3_000

    let baselineAt: Date
    var watermark: Date
    var outcomes: [String: Outcome]

    /// The first check. Everything already settled counts as seen.
    public init(baseline tickets: [AgentSettledTicket], now: Date) {
        baselineAt = now
        watermark = now
        outcomes = [:]
        for ticket in tickets where ticket.result != .pending { record(ticket) }
        prune()
    }

    /// Lower bound on `graded_at` for the next read.
    public static func readStart(for ledger: AgentResultsLedger?, now: Date) -> Date {
        let floor = now.addingTimeInterval(-window)
        guard let ledger else { return floor }
        // `min` recovers from a device clock that was once set ahead.
        return max(floor, min(ledger.watermark, now).addingTimeInterval(-overlap))
    }

    /// Compares fresh rows with what was seen. The caller saves the returned
    /// ledger only once the recap is on screen, or at once if there is none.
    public func reconcile(_ tickets: [AgentSettledTicket], now: Date) -> (recap: AgentResultsRecap?, ledger: AgentResultsLedger) {
        var next = self
        var fresh: [AgentSettledTicket] = []
        var corrections: [AgentResultsRecap.Correction] = []
        var handled = Set<String>()
        // Newest grading first, so a row read twice keeps its latest result.
        for ticket in tickets.sorted(by: { $0.gradedAt > $1.gradedAt })
        where ticket.result != .pending && handled.insert(ticket.id).inserted {
            if let seen = outcomes[ticket.id] {
                if seen.result != ticket.result || abs(seen.net - ticket.netUnits) >= 0.005 {
                    corrections.append(.init(ticket: ticket, previousResult: seen.result, previousNetUnits: seen.net))
                }
            } else if !isHistorical(ticket) {
                fresh.append(ticket)
            }
            next.record(ticket)
            next.watermark = max(next.watermark, ticket.gradedAt)
        }
        next.prune()
        guard !fresh.isEmpty || !corrections.isEmpty else { return (nil, next) }
        return (AgentResultsRecap(settled: fresh, corrections: corrections, since: max(watermark, now.addingTimeInterval(-Self.window))), next)
    }

    /// A bulk regrade stamps old games with today's date. Those are recorded
    /// quietly unless the user had already seen a different result.
    private func isHistorical(_ ticket: AgentSettledTicket) -> Bool {
        guard let day = Self.date(day: ticket.day) else { return false }
        return day < baselineAt.addingTimeInterval(-Self.baselineGrace)
            || day < ticket.gradedAt.addingTimeInterval(-Self.window)
    }

    private mutating func record(_ ticket: AgentSettledTicket) {
        outcomes[ticket.id] = Outcome(result: ticket.result, net: ticket.netUnits, gradedAt: ticket.gradedAt)
    }

    private mutating func prune() {
        guard outcomes.count > Self.maximumOutcomes else { return }
        let kept = outcomes.sorted { ($0.value.gradedAt, $0.key) > ($1.value.gradedAt, $1.key) }.prefix(Self.maximumOutcomes)
        outcomes = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }

    static func date(day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
