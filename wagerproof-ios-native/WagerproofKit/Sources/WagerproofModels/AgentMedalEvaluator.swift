import Foundation

/// Works out which agent medals a record has earned (catalogue version 1).
///
/// Pure replay: the same rows give the same answer in any order. Pass ONE
/// agent's whole history, pending rows included. A partial history gives wrong
/// ROI and units, and leaving out pending rows makes an unfinished day look final.
///
/// Never returned, because bet history cannot prove them: Patience (needs run
/// logs) and the five Standing medals (need followers and ranking snapshots).
/// The server awards those, and its ledger wins whenever it can be reached.
public enum AgentMedalEvaluator {
    /// Catalogue medal id -> game day (`yyyy-MM-dd`) it was first earned.
    /// For a graded medal this is the first grade reached, usually bronze.
    public static func earned(items: [AgentBetItem]) -> [String: String] {
        earned(items: items, today: easternToday())
    }

    /// Specialist and Market Craft only: medal id -> grade (1 bronze, 2 silver,
    /// 3 gold) -> game day. Use the highest grade to choose the artwork.
    public static func earnedGrades(items: [AgentBetItem]) -> [String: [Int: String]] {
        earnedGrades(items: items, today: easternToday())
    }

    // `today` is a parameter so tests do not depend on the clock.
    static func earned(items: [AgentBetItem], today: String) -> [String: String] {
        guard let record = Record(items: items, today: today) else { return [:] }
        var medals: [String: String] = [:]
        foundation(record, &medals)
        edge(record, &medals)
        treasury(record, &medals)
        composure(record, &medals)
        orbit(record, &medals)
        range(record, &medals)
        for (id, grades) in graded(record) { medals[id] = grades.values.min() }
        return medals
    }

    static func earnedGrades(items: [AgentBetItem], today: String) -> [String: [Int: String]] {
        Record(items: items, today: today).map(graded) ?? [:]
    }

    // MARK: - Families

    /// Distinct game days with a settled pick or parlay. Pushes and rows with
    /// unusable odds count: the agent did the work.
    private static func foundation(_ record: Record, _ medals: inout [String: String]) {
        let days = Set(record.rows.filter { $0.item.result != .pending }.map(\.day)).sorted()
        for (slug, target) in [("cornerstone", 10), ("pillar", 40), ("archway", 100), ("institution", 200), ("monument", 400)]
        where days.count >= target {
            medals["agent.foundation.\(slug)"] = days[target - 1].text
        }
    }

    private static func edge(_ record: Record, _ medals: inout [String: String]) {
        for (slug, bar) in [
            ("flint", Bar(decided: 100, roi: 0.05, z: nil)),
            ("chisel", Bar(decided: 250, roi: 0.05, z: z80)),
            ("razor", Bar(decided: 500, roi: 0.05, z: z90)),
            ("scalpel", Bar(decided: 1_000, roi: 0.04, z: 1.6449)),
            ("lightcutter", Bar(decided: 2_500, roi: 0.03, z: 1.96)),
        ] {
            medals["agent.edge.\(slug)"] = secondPass(record.finalDays, step: 50, bar: bar)
        }
    }

    /// Grades are independent, and each is dated on its own.
    private static func graded(_ record: Record) -> [String: [Int: String]] {
        let filters: [(String, (Position) -> Bool)] = [
            ("specialist.gridiron", { $0.sport == .nfl }),
            ("specialist.saturday", { $0.sport == .cfb }),
            ("specialist.hardwood", { $0.sport == .nba }),
            ("specialist.bracket", { $0.sport == .ncaab }),
            ("specialist.nine-innings", { $0.sport == .mlb }),
            ("craft.caliper", { $0.betType == "spread" && $0.period == "full" }),
            ("craft.slingshot", { $0.betType == "moneyline" && $0.odds >= 120 }),
            ("craft.barometer", { ["total", "team_total"].contains($0.betType) && $0.period == "full" }),
            ("craft.spotlight", { $0.betType == "prop" }),
        ]
        let bars = [Bar(decided: 75, roi: 0.03, z: nil), Bar(decided: 200, roi: 0.04, z: z80), Bar(decided: 500, roi: 0.04, z: z90)]
        var result: [String: [Int: String]] = [:]
        for (slug, matches) in filters {
            let days = record.finalDays(record.positions.filter(matches))
            for (index, bar) in bars.enumerated() {
                guard let day = secondPass(days, step: 25, bar: bar) else { continue }
                result["agent.\(slug)", default: [:]][index + 1] = day
            }
        }
        return result
    }

    /// Units banked, parlays included, from every row rather than positions so
    /// the total matches the profile.
    private static func treasury(_ record: Record, _ medals: inout [String: String]) {
        let ladder: [(slug: String, units: Double, settled: Int, limitsBiggestWin: Bool)] = [
            ("seedling", 5, 25, false), ("stack", 20, 75, true), ("bullion", 60, 200, true),
            ("strongbox", 125, 400, true), ("vault", 250, 1_000, true),
        ]
        let tickets = record.rows.compactMap(Ticket.init)
        var total = 0.0, settled = 0, biggestWin = 0.0
        for (day, group) in record.finalGroups(tickets, day: \.day, isPending: { $0.result == .pending }) {
            for ticket in group where ticket.result != .pending {
                total += ticket.net
                settled += 1
                biggestWin = max(biggestWin, ticket.net)
            }
            for medal in ladder where medals["agent.treasury.\(medal.slug)"] == nil
                && total >= medal.units - epsilon && settled >= medal.settled
                && (!medal.limitsBiggestWin || biggestWin <= 0.35 * total + epsilon) {
                medals["agent.treasury.\(medal.slug)"] = day.text
            }
        }
    }

    private static func composure(_ record: Record, _ medals: inout [String: String]) {
        var all = Ledger(), sure = Ledger(), unsure = Ledger()
        var peak = 0.0, worstDrawdown = 0.0, fellFar = false
        var previousDayNet = 0.0
        // Active days, picks and units staked on the day after a result.
        var afterLoss = (days: 0, picks: 0, units: 0.0), afterWin = (days: 0, picks: 0, units: 0.0)

        for day in record.finalDays where !day.decided.isEmpty {
            for position in day.decided {
                all.add(position)
                // An out-of-range confidence is no evidence either way.
                if (4...5).contains(position.confidence) { sure.add(position) }
                if (1...3).contains(position.confidence) { unsure.add(position) }
            }
            let date = day.day.text
            let averageStake = all.staked / Double(all.decided)

            // Plumb Line and Rebound. The record starts at a high point of zero.
            if all.net > peak + epsilon {
                if fellFar, all.decided >= 50 { medals.first("agent.composure.rebound", date) }
                peak = all.net
                fellFar = false
            }
            let drawdown = peak - all.net
            worstDrawdown = max(worstDrawdown, drawdown)
            if drawdown >= 10 * averageStake - epsilon { fellFar = true }
            if all.decided >= 200, all.net > epsilon, worstDrawdown <= 10 * averageStake + epsilon {
                medals.first("agent.composure.plumb-line", date)
            }

            // Even Keel
            let units = day.decided.reduce(0) { $0 + $1.units }
            if previousDayNet < -epsilon {
                afterLoss = (afterLoss.days + 1, afterLoss.picks + day.decided.count, afterLoss.units + units)
            } else if previousDayNet > epsilon {
                afterWin = (afterWin.days + 1, afterWin.picks + day.decided.count, afterWin.units + units)
            }
            previousDayNet = day.net
            if all.decided >= 100, afterLoss.days >= 20, afterWin.days >= 20,
               afterLoss.units / Double(afterLoss.picks) <= 1.05 * afterWin.units / Double(afterWin.picks) + epsilon {
                medals.first("agent.composure.even-keel", date)
            }

            // True Pitch
            if sure.decided >= 75, unsure.decided >= 75, sure.roi > epsilon, sure.roi >= unsure.roi + 0.05 - epsilon {
                medals.first("agent.composure.true-pitch", date)
            }
        }
    }

    private static func orbit(_ record: Record, _ medals: inout [String: String]) {
        // One closed day is enough here; earlier open days do not matter.
        medals["agent.orbit.shooting-star"] = record.days.first {
            $0.isClosed && $0.decided.count >= 3 && $0.decided.allSatisfy { $0.net > 0 }
        }?.day.text

        let active = record.finalDays.filter { !$0.decided.isEmpty }
        for end in active.indices.dropFirst(4) {
            let run = active[(end - 4)...end]
            guard run.allSatisfy({ $0.net > epsilon }), run.reduce(0, { $0 + $1.decided.count }) >= 10 else { continue }
            medals["agent.orbit.crescent"] = active[end].day.text
            break
        }

        // A month counts once it is over and nothing in it is still open. It is
        // dated on its last game day.
        var winningRun = 0, previousMonth: Int?
        let months = Dictionary(grouping: record.days, by: \.day.month).sorted { $0.key < $1.key }
        for (month, days) in months where month < record.today.month {
            var ledger = Ledger()
            days.flatMap(\.decided).forEach { ledger.add($0) }
            let isFinal = days.allSatisfy(\.isClosed)
            if previousMonth != month - 1 { winningRun = 0 }
            previousMonth = month
            guard isFinal, ledger.decided >= 20, ledger.net > epsilon,
                  let last = days.last(where: { !$0.decided.isEmpty })?.day.text else { winningRun = 0; continue }
            winningRun += 1
            if ledger.roi >= 0.05 - epsilon { medals.first("agent.orbit.full-moon", last) }
            if winningRun >= 3 { medals.first("agent.orbit.constellation", last) }
        }

        // Solar Year: a sliding window of 365 days, both ends included.
        var year = Ledger(), start = 0
        for end in active.indices {
            active[end].decided.forEach { year.add($0) }
            while active[end].day.number - active[start].day.number >= 365 {
                active[start].decided.forEach { year.remove($0) }
                start += 1
            }
            guard year.decided >= 300, year.net > epsilon, year.lowerBound(z: z80).map({ $0 > epsilon }) == true,
                  Set(active[start...end].map(\.day.month)).count >= 9 else { continue }
            medals["agent.orbit.solar-year"] = active[end].day.text
            break
        }
    }

    private static func range(_ record: Record, _ medals: inout [String: String]) {
        for row in record.rows {
            // Every leg must be present: a leg lost in decoding may have pushed.
            guard case .parlay(let ticket) = row.item, ticket.result == .won, ticket.legs.count >= 3,
                  ticket.legs.count >= ticket.legsCount, ticket.legs.allSatisfy({ $0.legResult == .won }) else { continue }
            let date = row.day.text
            medals.first("agent.range.interlock", date)
            if ticket.legs.count >= 4 { medals.first("agent.range.domino-run", date) }
            if ticket.isWeekly { medals.first("agent.range.long-haul", date) }
            if Set(ticket.legs.map(\.sport)).count >= 2 { medals.first("agent.range.passport", date) }
        }

        var sports: [AgentSport: Ledger] = [:]
        for day in record.finalDays {
            for position in day.decided { sports[position.sport, default: Ledger()].add(position) }
            if sports.values.filter({ $0.decided >= 75 && $0.net > epsilon }).count >= 3 {
                medals["agent.range.all-rounder"] = day.day.text
                break
            }
        }
    }

    // MARK: - Checkpoints

    private static let z80 = 0.8416, z90 = 1.2816
    /// Absorbs rounding in long sums, so exactly 5% passes and exactly zero does not.
    private static let epsilon = 1e-9

    private struct Bar { let decided: Int; let roi: Double; let z: Double? }

    /// Judges the full record at the end of each day that crosses a multiple of
    /// `step`, and returns the day of the second pass in a row. A day that
    /// crosses several multiples is one checkpoint.
    private static func secondPass(_ days: [Day], step: Int, bar: Bar) -> String? {
        var ledger = Ledger(), passes = 0
        for day in days {
            let before = ledger.decided / step
            day.decided.forEach { ledger.add($0) }
            guard ledger.decided / step > before, ledger.decided >= bar.decided else { continue }
            var passed = ledger.roi >= bar.roi - epsilon
            if let z = bar.z { passed = passed && ledger.lowerBound(z: z).map { $0 > epsilon } == true }
            passes = passed ? passes + 1 : 0
            if passes == 2 { return day.day.text }
        }
        return nil
    }

    /// Running totals. Results are grouped by game for the confidence
    /// calculation, because picks on one game tend to win and lose together.
    /// Keeping the sums of squares makes each check constant time.
    private struct Ledger {
        private(set) var decided = 0, net = 0.0, staked = 0.0
        private var games: [String: (count: Int, net: Double, staked: Double)] = [:]
        private var netSquares = 0.0, products = 0.0, stakedSquares = 0.0

        var roi: Double { staked > 0 ? net / staked : 0 }

        mutating func add(_ position: Position) { apply(position, 1) }
        mutating func remove(_ position: Position) { apply(position, -1) }

        private mutating func apply(_ position: Position, _ sign: Int) {
            let old = games[position.game] ?? (0, 0, 0)
            let change = (net: Double(sign) * position.net, staked: Double(sign) * position.units)
            let new = (count: old.count + sign, net: old.net + change.net, staked: old.staked + change.staked)
            games[position.game] = new.count == 0 ? nil : new
            netSquares += new.net * new.net - old.net * old.net
            products += new.net * new.staked - old.net * old.staked
            stakedSquares += new.staked * new.staked - old.staked * old.staked
            decided += sign
            net += change.net
            staked += change.staked
        }

        /// One-sided lower bound on ROI. Nil under 30 games, where no
        /// confidence rule may pass.
        func lowerBound(z: Double) -> Double? {
            guard games.count >= 30, staked > 0 else { return nil }
            let count = Double(games.count)
            let squares = max(0, netSquares - 2 * roi * products + roi * roi * stakedSquares)
            return roi - z * (count / (count - 1) * squares).squareRoot() / staked
        }
    }

    // MARK: - Record

    /// A calendar day. `number` counts days, so windows need no `Calendar`.
    private struct GameDay: Hashable, Comparable {
        let text: String, number: Int, month: Int

        init?(_ raw: String) {
            let text = String(raw.prefix(10))
            let parts = text.split(separator: "-", omittingEmptySubsequences: false)
            guard text.utf8.count == 10, parts.map(\.utf8.count) == [4, 2, 2],
                  let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
                  year > 0, (1...12).contains(month), day >= 1 else { return nil }
            let isLeap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
            let lengths = [31, isLeap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
            guard day <= lengths[month - 1] else { return nil }
            let past = year - 1
            self.text = text
            self.month = year * 12 + month - 1
            number = past * 365 + past / 4 - past / 100 + past / 400 + lengths[..<(month - 1)].reduce(0, +) + day
        }

        static func < (lhs: GameDay, rhs: GameDay) -> Bool { lhs.number < rhs.number }
    }

    private struct Row { let item: AgentBetItem; let day: GameDay }

    /// One opinion. Near-duplicate picks collapse into a single position.
    private struct Position {
        let day: GameDay, game: String, sport: AgentSport, betType: String, period: String
        let odds: Int, units: Double, confidence: Int, net: Double, isDecided: Bool, isPending: Bool

        init(pick: AgentPick, day: GameDay, odds: Int) {
            self.day = day
            game = AgentMedalEvaluator.gameKey(pick, day)
            sport = pick.sport
            betType = pick.betType.lowercased()
            period = AgentMedalEvaluator.period(pick)
            self.odds = odds
            units = pick.units
            confidence = pick.confidence
            isDecided = pick.result == .won || pick.result == .lost
            isPending = pick.result == .pending
            net = AgentMedalEvaluator.net(pick.result, units: pick.units, multiplier: AgentMedalEvaluator.multiplier(odds))
        }
    }

    /// One staked row for Treasury.
    private struct Ticket {
        let day: GameDay, result: AgentPick.PickResultStatus, net: Double

        /// Nil when the row has no usable price.
        init?(_ row: Row) {
            guard row.item.units.isFinite, row.item.units > 0 else { return nil }
            let payout: Double
            switch row.item {
            case .pick(let pick):
                guard let odds = AgentMedalEvaluator.usableOdds(pick.odds) else { return nil }
                payout = AgentMedalEvaluator.multiplier(odds)
            case .parlay(let parlay):
                let settled = parlay.settledDecimalOdds.flatMap { $0.isFinite && $0 > 1 ? $0 - 1 : nil }
                // Long parlays pass +10000, so only the lower limit applies.
                let quoted = AgentMedalEvaluator.americanOdds(parlay.combinedOdds).map(AgentMedalEvaluator.multiplier)
                // DESIGN-NOTE: the grader writes `settled_decimal` 0 for a loss
                // and 1 for a push, so "must be above 1.0" can only be asked of a
                // win. Applying it to every ticket would drop all parlay losses.
                if parlay.result == .won {
                    guard let price = settled ?? quoted else { return nil }
                    payout = price
                } else {
                    payout = 0
                }
            }
            day = row.day
            result = row.item.result
            net = AgentMedalEvaluator.net(result, units: row.item.units, multiplier: payout)
        }
    }

    private struct Day {
        let day: GameDay, decided: [Position], isClosed: Bool
        var net: Double { decided.reduce(0) { $0 + $1.net } }
    }

    private struct Record {
        let today: GameDay
        /// Oldest first, one per ticket.
        let rows: [Row]
        let positions: [Position]
        /// Every day with a position on it, open days included.
        let days: [Day]
        /// `days` up to the first open one.
        let finalDays: [Day]

        init?(items: [AgentBetItem], today: String) {
            guard let today = GameDay(today) else { return nil }
            self.today = today
            // A feed can hold the same ticket twice; keep the graded, newest copy.
            var unique: [String: AgentBetItem] = [:]
            for item in items {
                if let kept = unique[item.id], AgentMedalEvaluator.version(kept) >= AgentMedalEvaluator.version(item) { continue }
                unique[item.id] = item
            }
            rows = unique.values
                .compactMap { item in GameDay(item.gameDate).map { Row(item: item, day: $0) } }
                .filter { $0.day <= today }
                .sorted { ($0.day.number, $0.item.createdAt, $0.item.id) < ($1.day.number, $1.item.createdAt, $1.item.id) }
            positions = AgentMedalEvaluator.positions(rows)
            days = Self.days(positions, today: today)
            finalDays = Array(days.prefix(while: \.isClosed))
        }

        func finalDays(_ positions: [Position]) -> [Day] {
            Array(Self.days(positions, today: today).prefix(while: \.isClosed))
        }

        /// Day groups up to the first open day. Running totals stop there: a late
        /// grade could still change everything after it, and a medal should not
        /// appear and then vanish. The wait is 7 days at most.
        func finalGroups<T>(_ values: [T], day: (T) -> GameDay, isPending: (T) -> Bool) -> [(GameDay, [T])] {
            Array(Dictionary(grouping: values, by: day).sorted { $0.key < $1.key }
                .prefix { Self.isClosed($0.key, today: today, hasPending: $0.value.contains(where: isPending)) }
                .map { ($0.key, $0.value) })
        }

        private static func days(_ positions: [Position], today: GameDay) -> [Day] {
            Dictionary(grouping: positions, by: \.day).sorted { $0.key < $1.key }.map { day, group in
                Day(day: day, decided: group.filter(\.isDecided),
                    isClosed: isClosed(day, today: today, hasPending: group.contains(where: \.isPending)))
            }
        }

        private static func isClosed(_ day: GameDay, today: GameDay, hasPending: Bool) -> Bool {
            !hasPending || today.number - day.number >= 7
        }
    }

    // MARK: - Positions

    /// One position per opinion. Selection never looks at the result.
    private static func positions(_ rows: [Row]) -> [Position] {
        var chosen: [[String]: (pick: AgentPick, position: Position)] = [:]
        for row in rows {
            guard case .pick(let pick) = row.item, let odds = usableOdds(pick.odds),
                  pick.units.isFinite, pick.units > 0 else { continue }
            let game = gameKey(pick, row.day), betType = pick.betType.lowercased()
            let isProp = betType == "prop"
            let key: [String]
            switch betType {
            case "spread", "moneyline": key = [game, period(pick), "sides"]
            case "total", "team_total": key = [game, period(pick), "scoring"]
            case "prop":
                if let player = pick.propPlayer, let market = pick.propMarket, let direction = pick.propDirection {
                    key = [game, "prop", player.lowercased(), market.lowercased(), direction.lowercased()]
                } else {
                    // Without the structured columns only the wording can match.
                    key = [game, "prop", pick.pickSelection.lowercased()]
                }
            default: key = [game, period(pick), betType]
            }
            if let kept = chosen[key]?.pick, !isPreferred(pick, over: kept, isProp: isProp) { continue }
            chosen[key] = (pick, Position(pick: pick, day: row.day, odds: odds))
        }
        return chosen.values.map(\.position)
    }

    /// Sides and totals keep the biggest stake, then confidence. Props keep the
    /// earliest, since the same prop at a moved line is one opinion.
    private static func isPreferred(_ pick: AgentPick, over kept: AgentPick, isProp: Bool) -> Bool {
        if !isProp {
            if pick.units != kept.units { return pick.units > kept.units }
            if pick.confidence != kept.confidence { return pick.confidence > kept.confidence }
        }
        return (pick.createdAt, pick.id) < (kept.createdAt, kept.id)
    }

    /// The day is part of the key because some stored game ids are only
    /// `away_home`, which repeats every time those teams meet.
    private static func gameKey(_ pick: AgentPick, _ day: GameDay) -> String {
        "\(pick.sport.rawValue)|\(day.text)|\(pick.gameId)"
    }

    /// Rows written before periods existed are full-game picks.
    private static func period(_ pick: AgentPick) -> String {
        pick.period?.lowercased() ?? "full"
    }

    private static func version(_ item: AgentBetItem) -> (Int, String, String) {
        let gradedAt: String?
        switch item {
        case .pick(let pick): gradedAt = pick.gradedAt
        case .parlay(let parlay): gradedAt = parlay.gradedAt
        }
        return (item.result == .pending ? 0 : 1, gradedAt ?? "", item.result.rawValue)
    }

    // MARK: - Odds

    /// A whole integer with an optional sign, 100 or longer either way.
    private static func americanOdds(_ text: String?) -> Int? {
        guard let value = text?.trimmingCharacters(in: .whitespaces), let odds = Int(value),
              odds >= 100 || odds <= -100 else { return nil }
        return odds
    }

    private static func usableOdds(_ text: String?) -> Int? {
        americanOdds(text).flatMap { (-10_000...10_000).contains($0) ? $0 : nil }
    }

    private static func multiplier(_ odds: Int) -> Double {
        odds > 0 ? Double(odds) / 100 : -100 / Double(odds)
    }

    private static func net(_ result: AgentPick.PickResultStatus, units: Double, multiplier: Double) -> Double {
        switch result {
        case .won: return units * multiplier
        case .lost: return -units
        case .push, .pending: return 0
        }
    }

    /// Game dates are Eastern, wherever the phone is.
    private static func easternToday() -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

private extension Dictionary where Key == String, Value == String {
    /// Days are replayed oldest first, so the first date written is the unlock.
    mutating func first(_ id: String, _ day: String) {
        if self[id] == nil { self[id] = day }
    }
}
