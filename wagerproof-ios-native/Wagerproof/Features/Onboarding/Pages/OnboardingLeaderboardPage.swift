import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

struct OnboardingLeaderboardPage: View {
    @Environment(\.onboardingPageIsActive) private var isActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownRows = 0

    var body: some View {
        OnboardingPageScaffold(
            title: "Follow the top winners",
            subtitle: "Or fade the worst losers.",
            showFace: false
        ) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Season record")
                    Spacer()
                    Text("7-day trend")
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.appTextSecondary)
                .padding(.bottom, 8)
                ForEach(AgentRankingExample.leaders) { entry in
                    let shown = shownRows >= entry.id
                    AgentRankingExampleRow(entry: entry, activity: shown ? .waking : .idle)
                        .padding(.vertical, 12)
                        .opacity(shown ? 1 : 0)
                        .offset(y: shown ? 0 : 12)
                        .accessibilityHidden(!shown)
                        .environment(\.rosterMotionEnabled, isActive && shown)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)

            Text("Follow an agent to see its picks in your feed.\nSample records and trends.")
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .padding(.top, 12)
        }
        .task(id: isActive ? reduceMotion : nil) {
            guard isActive else { return }
            let count = AgentRankingExample.leaders.count
            if reduceMotion { shownRows = count; return }
            while shownRows < count, !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.32)) { shownRows += 1 }
                try? await Task.sleep(for: .milliseconds(125))
            }
        }
    }
}

/// Display-only examples shared by onboarding and the custom paywall.
/// Weekly grades are explicit fixtures, independent of each season record.
struct AgentRankingExample: Identifiable {
    let id: Int
    let sprite: Int
    let name: String
    let color: String
    let sport: String
    let record: String
    let winRate: String
    let week: [(Int, Int)]

    var trend: AgentRosterTrend {
        AgentRosterTrend(days: week.map { .init(wins: $0.0, losses: $0.1) })
    }

    static let leaders: [Self] = [
        .init(id: 1, sprite: 2, name: "Sharp Signal", color: "#22c55e", sport: "NFL",
              record: "48–30", winRate: "61.5%", week: [(1,0),(0,1),(1,0),(2,0),(1,0),(1,0),(2,0)]),
        .init(id: 2, sprite: 6, name: "Fade the Public", color: "#f97316", sport: "NFL",
              record: "51–35–2", winRate: "59.3%", week: [(0,1),(2,0),(1,0),(0,2),(2,0),(0,0),(2,0)]),
        .init(id: 3, sprite: 4, name: "Totals Lab", color: "#8b5cf6", sport: "NBA",
              record: "44–32", winRate: "57.9%", week: [(1,0),(2,0),(0,1),(0,1),(0,0),(1,0),(2,0)]),
        .init(id: 4, sprite: 1, name: "Dog Money", color: "#3b82f6", sport: "MLB",
              record: "39–31", winRate: "55.7%", week: [(0,1),(0,0),(2,0),(1,0),(0,1),(1,0),(1,0)]),
        .init(id: 5, sprite: 5, name: "Prime Time", color: "#f59e0b", sport: "CFB",
              record: "41–34", winRate: "54.7%", week: [(0,0),(1,0),(2,0),(0,1),(0,1),(2,0),(0,0)])
    ]
}

struct AgentRankingExampleRow: View {
    let entry: AgentRankingExample
    var compact = false
    var tight = false
    var activity: AgentMascot.Activity = .idle
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stack = !compact && typeSize.isAccessibilitySize
        let layout = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: tight ? 7 : 10))
        HStack(spacing: tight ? 8 : 12) {
            AgentMascot(index: entry.sprite, color: AgentColorPalette.primary(for: entry.color),
                        size: compact ? (tight ? 30 : 38) : 46, identity: entry.name, activity: activity)
            layout {
                VStack(alignment: .leading, spacing: compact ? 1 : 4) {
                    HStack(spacing: 5) {
                        AgentRankLabel(rank: entry.id)
                            .dynamicTypeSize(...DynamicTypeSize.large)
                        Text(entry.name)
                            .font(compact ? .system(size: tight ? 13 : 15, weight: .medium) : .body.weight(.medium))
                            .lineLimit(stack ? nil : 1)
                            .minimumScaleFactor(0.8)
                    }
                    Text("\(entry.sport) · \(entry.record)")
                        .font(compact ? .system(size: tight ? 11 : 13) : .subheadline)
                        .foregroundStyle(Color.appTextSecondary)
                        .lineLimit(stack ? nil : 2)
                        .minimumScaleFactor(0.86)
                }
                if !stack { Spacer(minLength: 0) }
                VStack(alignment: stack ? .leading : .trailing, spacing: compact ? 0 : 3) {
                    Text(entry.winRate)
                        .font(compact ? .system(size: tight ? 11 : 13, weight: .medium) : .body.weight(.medium))
                        .monospacedDigit()
                    RosterSparkline(trend: entry.trend)
                }
                .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
