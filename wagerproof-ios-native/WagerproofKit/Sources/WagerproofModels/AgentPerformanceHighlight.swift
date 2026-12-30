import Foundation

/// Historical results from the same graded tickets as the performance curve.
/// Each highlight owns its exact tickets so a drill-down cannot pull in other
/// bets placed on the same day as the beginning or end of a streak.
public struct AgentPerformanceHighlight: Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case week, month, streak

        public var days: Int? {
            switch self { case .week: 7; case .month: 30; case .streak: nil }
        }

        public var minimumDecisions: Int {
            switch self { case .week: 5; case .month: 12; case .streak: 3 }
        }

        public var minimumActiveDays: Int {
            switch self { case .week: 3; case .month: 6; case .streak: 1 }
        }
    }

    public let kind: Kind
    public let start: String
    public let end: String
    public let items: [AgentBetItem]
    public var id: Kind { kind }

    /// Game dates are Eastern slate labels, including a parlay's target date.
    /// Pending tickets do not count. A push neither extends nor breaks a streak.
    public static func history(_ items: [AgentBetItem], sport: AgentSport? = nil, now: Date = Date()) -> [Self] {
        var seen = Set<String>()
        let graded = items.filter {
            $0.result != .pending && (sport == nil || $0.sportForFilter == sport) && seen.insert($0.id).inserted
        }.sorted { ($0.gameDate, $0.createdAt, $0.id) < ($1.gameDate, $1.createdAt, $1.id) }
        guard graded.count >= Kind.streak.minimumDecisions else { return [] }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = "yyyy-MM-dd"
        format.isLenient = false

        // Skipping a malformed result could join wins across an unknown loss.
        // Parse once per day and count calendar boundaries, including DST.
        var dates: [String: Date] = [:]
        var tickets: [Ticket] = []
        var firstDate: Date?
        var offset = 0
        for item in graded {
            if dates[item.gameDate] == nil {
                guard let date = format.date(from: item.gameDate), format.string(from: date) == item.gameDate,
                      date <= now else { return [] }
                dates[item.gameDate] = date
                firstDate = firstDate ?? date
                offset = calendar.dateComponents([.day], from: firstDate ?? date, to: date).day ?? 0
            }
            let net = item.netUnitsContribution
            // Don't promote a return calculated from the chart's fallback odds.
            let known = item.result == .push || (item.units.isFinite && item.units > 0 && net.isFinite
                && (item.result != .won || AgentGradeTicket(item).isPriced))
            tickets.append(Ticket(item: item, day: offset, net: known ? net : 0, known: known))
        }
        guard let firstDate else { return [] }
        func day(_ number: Int) -> String {
            format.string(from: calendar.date(byAdding: .day, value: number, to: firstDate) ?? firstDate)
        }
        return [window(.week, tickets, day), window(.month, tickets, day), streak(tickets)].compactMap { $0 }
    }

    private struct Ticket {
        let item: AgentBetItem
        let day: Int
        let net: Double
        let known: Bool
    }

    /// Consider every complete window within the history, including quiet days.
    /// Both edges advance only forwards. Ties at display precision favor a
    /// larger sample, then the most recent dates.
    private static func window(_ kind: Kind, _ tickets: [Ticket], _ day: (Int) -> String) -> Self? {
        guard let length = kind.days, let last = tickets.last?.day, last >= length - 1 else { return nil }
        var lower = 0, upper = 0, decisions = 0, missing = 0
        var active: [Int: Int] = [:]
        var net = 0.0
        var best: (score: Double, decisions: Int, start: Int, indices: Range<Int>)?
        func include(_ ticket: Ticket, _ delta: Int) {
            guard ticket.item.result != .push else { return }
            net += ticket.net * Double(delta)
            if !ticket.known { missing += delta }
            decisions += delta
            active[ticket.day, default: 0] += delta
            if active[ticket.day] == 0 { active[ticket.day] = nil }
        }

        for start in 0...(last - length + 1) {
            while lower < upper && tickets[lower].day < start {
                include(tickets[lower], -1)
                lower += 1
            }
            while upper < tickets.count && tickets[upper].day < start + length {
                include(tickets[upper], 1)
                upper += 1
            }
            let score = (net * 100).rounded()
            guard missing == 0, decisions >= kind.minimumDecisions, active.count >= kind.minimumActiveDays,
                  score.isFinite, score > 0 else { continue }
            if let best, (score, decisions) < (best.score, best.decisions) { continue }
            best = (score, decisions, start, lower..<upper)
        }
        guard let best else { return nil }
        return Self(kind: kind, start: day(best.start), end: day(best.start + length - 1),
                    items: tickets[best.indices].map(\.item))
    }

    private static func streak(_ tickets: [Ticket]) -> Self? {
        var start = 0, wins = 0, net = 0.0
        var best: (wins: Int, net: Double, indices: ClosedRange<Int>)?
        for (index, ticket) in tickets.enumerated() {
            if ticket.item.result == .push { continue }
            guard ticket.item.result == .won, ticket.known else {
                wins = 0
                net = 0
                continue
            }
            if wins == 0 { start = index }
            wins += 1
            net += ticket.net
            guard wins >= Kind.streak.minimumDecisions, net.isFinite else { continue }
            if let best, (wins, net) < (best.wins, best.net) { continue }
            best = (wins, net, start...index)
        }
        guard let best else { return nil }
        return Self(kind: .streak, start: tickets[best.indices.lowerBound].item.gameDate,
                    end: tickets[best.indices.upperBound].item.gameDate, items: tickets[best.indices].map(\.item))
    }
}
