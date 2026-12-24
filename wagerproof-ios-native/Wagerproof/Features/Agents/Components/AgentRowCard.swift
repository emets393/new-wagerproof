import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// Search uses the same row as the roster. Public search results come from
/// a slim leaderboard projection, so use the saved shape from the trend read
/// when the result doesn't already carry an explicit choice.
struct AgentRowCard: View {
    let agent: AgentWithPerformance
    var animationsActive = true
    let onTap: () -> Void

    @Environment(\.rosterTrends) private var trends

    private var entry: AgentWithPerformance {
        var entry = agent
        if entry.agent.spriteIndexOverride == nil {
            entry.agent.spriteIndexOverride = trends[entry.id]?.spriteIndex
        }
        return entry
    }

    var body: some View {
        AgentRosterItem(entry: entry, layout: .row, onTap: onTap)
            .environment(\.rosterMotionEnabled, animationsActive)
    }
}
