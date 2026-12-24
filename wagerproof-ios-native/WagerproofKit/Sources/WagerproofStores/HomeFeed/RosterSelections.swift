import Foundation
import WagerproofModels

/// The roster shares pending singles with the main feed. Group once per list
/// instead of scanning the feed again inside every row and pinned avatar.
public struct RosterSelections {
    public private(set) var byAgent: [String: [AgentBetItem]] = [:]
    public private(set) var latest: [String: String] = [:]

    public init(picks: [AgentPick], parlays: [AgentParlay], now: Date = Date()) {
        let today = AgentSwarmFormat.today(now)
        var seen: Set<String> = []
        func add(_ ticket: AgentBetItem, owner: String) {
            guard ticket.result == .pending, ticket.gameDate >= today,
                  !owner.isEmpty, seen.insert(ticket.id).inserted else { return }
            let id = owner.lowercased()
            byAgent[id, default: []].append(ticket)
            if !ticket.createdAt.isEmpty {
                latest[id] = max(latest[id] ?? "", ticket.createdAt)
            }
        }
        for pick in picks { add(.pick(pick), owner: pick.avatarId) }
        for ticket in parlays { add(.parlay(ticket), owner: ticket.avatarId) }
        for id in byAgent.keys {
            byAgent[id]?.sort {
                if $0.gameDate != $1.gameDate { return $0.gameDate < $1.gameDate }
                if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                return $0.id < $1.id
            }
        }
    }
}
