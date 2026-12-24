import Foundation

/// One row of the server's medal ledger. Medals with a fixed finish are grade 1.
/// Specialist and Market Craft have a row for each grade reached.
public struct AgentMedalUnlock: Hashable, Sendable {
    public let agentID: String
    public let achievementID: String
    public let grade: Int
    /// `yyyy-MM-dd`.
    public let earnedOn: String

    public init(agentID: String, achievementID: String, grade: Int, earnedOn: String) {
        self.agentID = agentID.lowercased()
        self.achievementID = achievementID
        self.grade = grade
        self.earnedOn = String(earnedOn.prefix(10))
    }
}

public struct AgentMedalAward: Sendable, Equatable {
    public let date: String
    /// Multi-grade medals show the highest grade reached. Other medals have a fixed finish.
    public let grade: Int?

    public init(date: String, grade: Int?) {
        self.date = date
        self.grade = grade
    }

    /// The best grade of each medal. Pass one agent's rows.
    public static func best(_ unlocks: [AgentMedalUnlock]) -> [String: Self] {
        var best: [String: AgentMedalUnlock] = [:]
        for unlock in unlocks {
            if let kept = best[unlock.achievementID],
               (kept.grade, unlock.earnedOn) >= (unlock.grade, kept.earnedOn) { continue }
            best[unlock.achievementID] = unlock
        }
        return best.mapValues {
            Self(date: $0.earnedOn, grade: isGraded($0.achievementID) ? min(max($0.grade, 1), 3) : nil)
        }
    }

    private static func isGraded(_ id: String) -> Bool {
        id.hasPrefix("agent.specialist.") || id.hasPrefix("agent.craft.")
    }

    public static func earned(items: [AgentBetItem]) -> [String: Self] {
        var awards = AgentMedalEvaluator.earned(items: items).mapValues { Self(date: $0, grade: nil) }
        if awards.keys.contains(where: isGraded) {
            for (id, grades) in AgentMedalEvaluator.earnedGrades(items: items) {
                if let grade = grades.keys.max(), let day = grades[grade] {
                    awards[id] = Self(date: day, grade: grade)
                }
            }
        }
        return awards
    }
}

/// Fallback for a server without the medal ledger. Compare the same history
/// either side of the recap. A new installation must never celebrate old
/// achievements just because the app first saw them today.
public enum AgentMedalUnlocks {
    public static func newAwards(
        in recap: AgentResultsRecap,
        histories: [String: [AgentBetItem]]
    ) -> [AgentMedalUnlock] {
        var awards: [AgentMedalUnlock] = []
        for group in recap.groups {
            guard let history = histories[group.agentID] else { continue }
            let fresh = Set(group.tickets.map(\.id))
            // A pending fourth ticket keeps a three-win day open. Dropping the
            // ticket would incorrectly put Shooting Star in the prior awards.
            guard history.contains(where: { fresh.contains($0.id.lowercased()) }) else { continue }
            let existing = history.map { fresh.contains($0.id.lowercased()) ? pending($0) : $0 }
            let current = AgentMedalAward.earned(items: history)
            guard !current.isEmpty else { continue }
            let previous = AgentMedalAward.earned(items: existing)
            let new = current.filter { id, award in
                guard let prior = previous[id] else { return true }
                return (award.grade ?? 0) > (prior.grade ?? 0)
            }
            awards += new.map { id, award in
                AgentMedalUnlock(agentID: group.agentID, achievementID: id, grade: award.grade ?? 1, earnedOn: award.date)
            }
        }
        return awards
    }

    private static func pending(_ item: AgentBetItem) -> AgentBetItem {
        switch item {
        case .pick(let p):
            return .pick(AgentPick(id: p.id, avatarId: p.avatarId, gameId: p.gameId, sport: p.sport,
                matchup: p.matchup, gameDate: p.gameDate, betType: p.betType, pickSelection: p.pickSelection,
                odds: p.odds, units: p.units, confidence: p.confidence, reasoningText: "", keyFactors: nil,
                result: .pending, actualResult: nil, gradedAt: nil, createdAt: p.createdAt, period: p.period,
                propPlayer: p.propPlayer, propMarket: p.propMarket, propLine: p.propLine, propDirection: p.propDirection))
        case .parlay(let p):
            return .parlay(AgentParlay(id: p.id, avatarId: p.avatarId, sport: p.sport, legsCount: p.legsCount,
                combinedOdds: p.combinedOdds, units: p.units, confidence: p.confidence, reasoningText: "",
                result: .pending, targetDate: p.targetDate, scope: p.scope, createdAt: p.createdAt, legs: p.legs))
        }
    }
}
