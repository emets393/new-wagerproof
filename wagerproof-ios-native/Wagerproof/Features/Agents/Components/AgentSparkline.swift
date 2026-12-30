import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

extension EnvironmentValues {
    @Entry var rosterTrends: [String: AgentRosterTrend] = [:]
    @Entry var rosterMotionEnabled = true
    @Entry var agentAppearances: [String: AgentAppearance] = [:]
}

/// Chat and stats return lists without saved shapes. Hydrate a whole group
/// with a single profile read and leave the ID fallback in place if denied.
struct AgentAppearances: ViewModifier {
    let ids: [String]
    @State private var appearances: [String: AgentAppearance] = [:]

    func body(content: Content) -> some View {
        content
            .environment(\.agentAppearances, appearances)
            .task(id: ids) {
                appearances = [:]
                guard !ids.isEmpty else { return }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-uiScreenshotMode") { return }
                #endif
                guard let rows = try? await AgentService.fetchAppearances(agentIDs: ids),
                      !Task.isCancelled else { return }
                appearances = Dictionary(uniqueKeysWithValues: rows.map { ($0.id.lowercased(), $0) })
            }
    }
}

struct InlineAgentMascot: View {
    let id: String
    let size: CGFloat
    let color: Color
    var spriteIndex: Int? = nil
    var crownRank: Int? = nil
    var pickID: String?
    var hasFire = false
    @Environment(\.agentAppearances) private var appearances

    var body: some View {
        let profile = appearances[id.lowercased()]
        let saved = profile?.spriteIndex ?? spriteIndex
        let index = saved.flatMap { (0...7).contains($0) ? $0 : nil } ?? AgentSpriteIndex.forSeed(id)
        let tint = profile?.avatarColor.map { AgentColorPalette.primary(for: $0) } ?? color
        AgentMascot(index: index, color: tint, size: size, identity: id, activity: pickID != nil ? .lookLeft : .idle,
                    crownRank: crownRank, pickID: pickID, hasFire: hasFire)
    }
}

/// Keep the initial paint independent of chart reads. Each page adds only its
/// missing IDs. A new account, refresh or calendar day invalidates the series.
struct RosterTrends: ViewModifier {
    let ids: [String]
    let viewer: String?
    let refreshed: Date?
    let active: Bool

    @Environment(\.scenePhase) private var scene
    @State private var trends: [String: AgentRosterTrend] = [:]
    @State private var lastScope: Scope?
    @State private var day = Calendar.current.startOfDay(for: .now)

    private struct Scope: Equatable {
        let viewer: String?
        let refreshed: Date?
        let day: Date
    }

    private struct Request: Equatable {
        let scope: Scope
        let ids: [String]
    }

    func body(content: Content) -> some View {
        let scope = Scope(viewer: viewer, refreshed: refreshed, day: day)
        let request = Request(scope: scope, ids: active && scene == .active ? ids : [])
        content
            .environment(\.rosterTrends, lastScope == scope ? trends : [:])
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                day = Calendar.current.startOfDay(for: .now)
            }
            .onChange(of: scene) { _, phase in
                if phase == .active { day = Calendar.current.startOfDay(for: .now) }
            }
            .task(id: request) {
                if lastScope != scope {
                    trends = [:]
                    lastScope = scope
                }
                guard viewer != nil, !request.ids.isEmpty else { return }
                #if DEBUG
                if ScreenshotHarness.isActive && !ScreenshotHarness.liveAgentRoster {
                    trends = AgentsFixtures.trends
                    return
                }
                #endif
                let missing = request.ids.filter { trends[$0] == nil }
                guard !missing.isEmpty else { return }
                do {
                    // Coalesce the initial owned and followed roster updates.
                    try await Task.sleep(for: .milliseconds(100))
                    let fresh = try await AgentService.fetchRosterTrends(agentIDs: missing)
                    try Task.checkCancellation()
                    guard lastScope == scope else { return }
                    trends.merge(fresh) { _, new in new }
                } catch {
                    // A denied or failed history read shouldn't blank the agent list.
                }
            }
    }
}

/// Cumulative wins minus losses, starting at zero. A horizontal segment
/// represents an unchanged record. Never infer daily form from lifetime totals.
struct RosterSparkline: View {
    let trend: AgentRosterTrend?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let values = trend?.cumulativeForm ?? []
        if let days = trend?.days, !values.isEmpty {
            let wins = days.reduce(0) { $0 + $1.wins }
            let losses = days.reduce(0) { $0 + $1.losses }
            let stroke: Color = wins == losses ? .appTextSecondary : (wins > losses ? .appWin : .appLoss)
            Canvas { context, size in
                let step = (size.width - 2) / CGFloat(values.count - 1)
                let low = values.min() ?? 0
                let high = values.max() ?? 0
                func point(_ i: Int) -> CGPoint {
                    let y = high == low ? 0.5 : CGFloat(high - values[i]) / CGFloat(high - low)
                    return CGPoint(x: 1 + CGFloat(i) * step, y: 1 + (size.height - 2) * y)
                }
                var path = Path()
                path.move(to: point(0))
                for i in 1..<values.count {
                    let a = point(i - 1)
                    let b = point(i)
                    path.addCurve(to: b, control1: CGPoint(x: a.x + 0.4 * step, y: a.y),
                                  control2: CGPoint(x: b.x - 0.4 * step, y: b.y))
                }
                context.stroke(path, with: .color(stroke), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
            .frame(width: typeSize.isAccessibilitySize ? 84 : 62, height: 21)
            .accessibilityElement()
            .accessibilityLabel("Last 7 days, \(wins) wins, \(losses) losses")
        }
    }
}
