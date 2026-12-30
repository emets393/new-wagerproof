import Foundation

/// One ticket reduced to what grading needs. A parlay is one ticket with one
/// stake, never one per leg.
public struct AgentGradeTicket: Hashable, Sendable {
    public let result: AgentPick.PickResultStatus
    /// Units risked.
    public let stake: Double
    /// `yyyy-MM-dd` game or target date.
    public let day: String
    /// Profit per unit on a win. Uses the same fallbacks as
    /// `AgentBetItem.netUnitsContribution`, so net units agree across the app.
    public let payout: Double
    /// False when the payout is a fallback or the odds aren't valid American odds.
    public let isPriced: Bool

    public init(result: AgentPick.PickResultStatus, stake: Double, odds: String?, day: String) {
        self.init(result: result, stake: stake, odds: odds, day: day, fallback: 100.0 / 110.0)
    }

    /// `settledDecimal` is the grader's price after pushed legs drop out. It is
    /// only above 1 on a won ticket.
    public init(parlay result: AgentPick.PickResultStatus, stake: Double, combinedOdds: String?,
                settledDecimal: Double?, day: String) {
        if result == .won, let settledDecimal, settledDecimal.isFinite, settledDecimal > 1 {
            self.init(result: result, stake: stake, odds: nil, day: day,
                      fallback: settledDecimal - 1, settled: true)
        } else {
            self.init(result: result, stake: stake, odds: combinedOdds, day: day, fallback: 1)
        }
    }

    public init(_ item: AgentBetItem) {
        switch item {
        case .pick(let pick):
            self.init(result: pick.result, stake: pick.units, odds: pick.odds, day: item.gameDate)
        case .parlay(let ticket):
            self.init(parlay: ticket.result, stake: ticket.units, combinedOdds: ticket.combinedOdds,
                      settledDecimal: ticket.settledDecimalOdds, day: item.gameDate)
        }
    }

    private init(result: AgentPick.PickResultStatus, stake: Double, odds: String?, day: String, fallback: Double, settled: Bool = false) {
        let multiplier = AgentBetItem.americanWinMultiplier(odds)
        self.result = result
        self.stake = stake
        self.day = day
        payout = multiplier ?? fallback
        // American odds are never between -100 and +100.
        isPriced = settled || multiplier != nil && (UnitsCalculation.parseOdds(odds).map { !(-99...99).contains($0) } ?? false)
    }
}

/// Running totals over an agent's tickets. The performance cache has net units
/// but no units risked and no odds, so ROI has to come from the tickets.
public struct AgentGradeLedger: Hashable, Sendable {
    public private(set) var wins = 0
    public private(set) var losses = 0
    public private(set) var pushes = 0
    public private(set) var pending = 0
    public private(set) var net = 0.0
    /// Stakes on won and lost tickets. A push returns its stake.
    public private(set) var risked = 0.0
    public private(set) var bestWin = 0.0
    public private(set) var lastResultDay: String?

    /// Decided tickets with a stake and a real price.
    private var priced = 0
    private var pricedWins = 0
    private var breakEvenSum = 0.0
    private var stakeSum = 0.0
    private var varianceSum = 0.0

    public init() {}

    public init<S: Sequence>(_ tickets: S) where S.Element == AgentGradeTicket {
        for ticket in tickets { add(ticket) }
    }

    public mutating func add(_ ticket: AgentGradeTicket) {
        switch ticket.result {
        case .pending: pending += 1; return
        case .push: pushes += 1
        case .won: wins += 1
        case .lost: losses += 1
        }
        let day = String(ticket.day.prefix(10))
        if day.count == 10 { lastResultDay = max(lastResultDay ?? day, day) }
        guard ticket.result != .push, ticket.stake.isFinite, ticket.stake > 0 else { return }

        let profit = ticket.result == .won ? ticket.stake * ticket.payout : -ticket.stake
        net += profit
        risked += ticket.stake
        bestWin = max(bestWin, profit)

        guard ticket.isPriced else { return }
        priced += 1
        if ticket.result == .won { pricedWins += 1 }
        breakEvenSum += 1 / (1 + ticket.payout)
        stakeSum += ticket.stake
        // A fair bet paying b per unit has variance b. Longshots are noisier than
        // a -110 bet, so they count for less. Favorites never count for more.
        varianceSum += ticket.stake * ticket.stake * max(1, ticket.payout / AgentGrade.standardPayout)
    }

    public var decided: Int { wins + losses }
    public var settled: Int { decided + pushes }
    public var winRate: Double? { decided > 0 ? Double(wins) / Double(decided) : nil }
    /// Stake-weighted return on investment, as a fraction.
    public var roi: Double? { risked > 0 ? net / risked : nil }
    /// Average win rate this agent's prices require.
    public var breakEven: Double? { priced > 0 ? breakEvenSum / Double(priced) : nil }
    public var pricedShare: Double { decided > 0 ? Double(priced) / Double(decided) : 0 }

    /// The win rate this edge would be at -110. 60% on -200 favorites is worth
    /// about 46%. 38% on +200 underdogs is worth about 57%.
    public var adjustedWinRate: Double? {
        guard let breakEven else { return nil }
        return Double(pricedWins) / Double(priced) - breakEven + AgentGrade.standardBreakEven
    }

    /// How many equal -110 bets carry the same evidence. Uneven stakes and long
    /// odds both bring it below the number of decided tickets.
    public var effectiveSample: Double { varianceSum > 0 ? stakeSum * stakeSum / varianceSum : 0 }
}

/// A letter for an agent's settled record. See `docs/agent-grades.md` for the
/// reasoning behind each constant. It describes past results, not future ones.
public struct AgentGrade: Hashable, Sendable {
    public enum Letter: String, CaseIterable, Sendable {
        case aPlus = "A+", a = "A", aMinus = "A-"
        case bPlus = "B+", b = "B", bMinus = "B-"
        case cPlus = "C+", c = "C", cMinus = "C-"
        case dPlus = "D+", d = "D", dMinus = "D-"
        case f = "F"

        public var minimumScore: Int {
            switch self {
            case .aPlus: 97
            case .a: 93
            case .aMinus: 90
            case .bPlus: 87
            case .b: 83
            case .bMinus: 80
            case .cPlus: 77
            case .c: 73
            case .cMinus: 70
            case .dPlus: 67
            case .d: 63
            case .dMinus: 60
            case .f: 0
            }
        }

        public init(score: Int) {
            self = Self.allCases.first { score >= $0.minimumScore } ?? .f
        }

        /// VoiceOver skips a trailing "-", so say it.
        public var spoken: String {
            rawValue.replacingOccurrences(of: "+", with: " plus").replacingOccurrences(of: "-", with: " minus")
        }
    }

    public enum Cap: Hashable, Sendable {
        /// Net units are below zero.
        case losing
        /// Without its best win, the agent has no profit.
        case oneTicket
    }

    public static let standardPayout = 100.0 / 110.0
    public static let standardBreakEven = 110.0 / 210.0
    /// The app's platform statistics use the same floor.
    public static let minimumDecided = 20
    /// Equal -110 bets needed before the score counts in full.
    public static let fullSample = 100.0
    public static let minimumPricedShare = 0.9
    public static let staleAfterDays = 60
    static let neutral = 70.0
    static let losingCap = 72.0
    static let oneTicketCap = 79.0

    /// Points for a return in percent. At -110, winning 55% returns +5% and
    /// winning half returns -4.5%.
    static let curve: [(value: Double, points: Double)] = [
        (-25, 0), (-10, 50), (-4.5, 65), (0, 75), (5, 90), (12, 100),
    ]

    public let score: Int
    public let letter: Letter
    public let ledger: AgentGradeLedger
    public let returnPoints: Double
    public let unitPoints: Double
    public let winPoints: Double
    /// 0–1. How much of the raw score counts.
    public let confidence: Double
    public let cap: Cap?
    /// The newest result is more than `staleAfterDays` old.
    public let isStale: Bool

    init?(ledger: AgentGradeLedger, now: Date) {
        guard let roi = ledger.roi, let adjusted = ledger.adjustedWinRate else { return nil }
        returnPoints = Self.points(roi * 100)
        // Net units use the same scale: +5u earns what a +5% return earns.
        unitPoints = Self.points(ledger.net)
        winPoints = Self.points((adjusted * (1 + Self.standardPayout) - 1) * 100)
        confidence = min(1, (ledger.effectiveSample / Self.fullSample).squareRoot())

        let raw = 0.45 * returnPoints + 0.25 * unitPoints + 0.30 * winPoints
        let weighted = Self.neutral + (raw - Self.neutral) * confidence
        // Ignore floating-point dust around break-even.
        let limit: (Cap, Double)? = if ledger.net < -0.005 {
            (.losing, Self.losingCap)
        } else if ledger.net > 0.005, ledger.net - ledger.bestWin <= 0.005 {
            (.oneTicket, Self.oneTicketCap)
        } else {
            nil
        }
        cap = limit.flatMap { weighted > $0.1 ? $0.0 : nil }
        score = Int(min(weighted, limit?.1 ?? 100).rounded())
        letter = Letter(score: score)
        self.ledger = ledger
        isStale = Self.age(of: ledger.lastResultDay, now: now).map { $0 > Self.staleAfterDays } ?? false
    }

    static func points(_ value: Double) -> Double {
        guard let first = curve.first, let last = curve.last, value > first.value else { return 0 }
        guard value < last.value else { return last.points }
        for (low, high) in zip(curve, curve.dropFirst()) where value <= high.value {
            return low.points + (value - low.value) / (high.value - low.value) * (high.points - low.points)
        }
        return last.points
    }

    private static func age(of day: String?, now: Date) -> Int? {
        let parts = (day ?? "").split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        return calendar.dateComponents([.day], from: date, to: now).day
    }
}

public enum AgentGradeStatus: Hashable, Sendable {
    case loading
    case graded(AgentGrade)
    case unrated(Reason)

    public enum Reason: Hashable, Sendable {
        case noRecord
        case smallSample(decided: Int)
        /// Fewer settled tickets were readable than the record counts, because of
        /// access, a deletion or a result that hasn't synced.
        case incompleteHistory
        case missingPrices
        case unavailable
    }

    /// Grades only when the tickets cover the whole cached record. The tickets
    /// can be ahead of the cache right after a result, and then they win.
    public init(performance: AgentPerformance?, ledger: AgentGradeLedger?, now: Date = Date()) {
        guard let performance else { self = .unrated(.noRecord); return }
        let recorded = performance.wins + performance.losses
        guard let ledger else {
            // A short record is settled without reading any tickets.
            if recorded >= AgentGrade.minimumDecided { self = .loading } else {
                self = .unrated(recorded == 0 ? .noRecord : .smallSample(decided: recorded))
            }
            return
        }
        if ledger.settled < recorded + performance.pushes {
            self = .unrated(.incompleteHistory)
        } else if ledger.decided == 0 {
            self = .unrated(.noRecord)
        } else if ledger.decided < AgentGrade.minimumDecided {
            self = .unrated(.smallSample(decided: ledger.decided))
        } else if ledger.pricedShare < AgentGrade.minimumPricedShare {
            self = .unrated(.missingPrices)
        } else if let grade = AgentGrade(ledger: ledger, now: now) {
            self = .graded(grade)
        } else {
            self = .unrated(.missingPrices)
        }
    }
}

// MARK: - Explanation

public extension AgentGradeStatus {
    /// Short VoiceOver label for the stamp.
    var spoken: String {
        switch self {
        case .loading: "Grade loading"
        case .graded(let grade): "Grade \(grade.letter.spoken), \(grade.score) out of 100"
        case .unrated: "Not rated"
        }
    }

    /// One or two sentences. The same text is read by VoiceOver and shown in the
    /// score details.
    var explanation: String {
        switch self {
        case .loading:
            return "Reading settled picks."
        case .graded(let grade):
            return grade.explanation
        case .unrated(.noRecord):
            return "Grades start after \(AgentGrade.minimumDecided) wins and losses."
        case .unrated(.smallSample(let decided)):
            return "\(decided) of \(AgentGrade.minimumDecided) wins and losses needed for a grade."
        case .unrated(.incompleteHistory):
            return "The full pick history isn’t available, so this record can’t be graded."
        case .unrated(.missingPrices):
            return "Too many picks have no odds or stake to grade this record."
        case .unrated(.unavailable):
            return "Couldn’t load the pick history. The grade will try again later."
        }
    }
}

public extension AgentGrade {
    var explanation: String {
        let rate = Self.percent(ledger.winRate ?? 0)
        let needed = Self.percent(ledger.breakEven ?? Self.standardBreakEven)
        var text = "\(Self.units(ledger.net)) on \(String(format: "%.1f", ledger.risked))u risked, "
            + "a \(Self.signed(ledger.roi ?? 0)) return. Wins \(rate) and needs \(needed) at its odds."
        if let note { text += " \(note)" }
        return text
    }

    /// The most important limit on this score, if there is one.
    var note: String? {
        switch cap {
        case .losing: return "Capped at C− because it has lost units."
        case .oneTicket: return "Capped at C+ because one win accounts for all the profit."
        case nil: break
        }
        if isStale { return "No results in the last \(Self.staleAfterDays) days." }
        if confidence < 0.995 { return "Held closer to C− until there are more results." }
        return nil
    }

    static func units(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return (rounded < 0 ? "−" : rounded > 0 ? "+" : "") + String(format: "%.1fu", abs(rounded))
    }

    static func signed(_ fraction: Double) -> String {
        let rounded = (fraction * 1000).rounded() / 10
        return (rounded < 0 ? "−" : rounded > 0 ? "+" : "") + String(format: "%.1f%%", abs(rounded))
    }

    static func percent(_ fraction: Double) -> String { String(format: "%.1f%%", fraction * 100) }
}
