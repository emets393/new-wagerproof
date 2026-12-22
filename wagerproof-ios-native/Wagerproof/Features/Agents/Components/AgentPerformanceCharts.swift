import SwiftUI
import Charts
import WagerproofDesign
import WagerproofModels

/// One point per settled ticket. Multi-sport parlays only appear in Overall.
struct AgentPerformanceCharts: View {
    let items: [AgentBetItem]
    let preferredSports: [AgentSport]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: AgentSport?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct ChartPoint: Identifiable {
        // The x-index doubles as the identity — it's unique within a series and
        // stable across renders, so `Chart` diffs cheaply. (The old `UUID()`
        // per point allocated hundreds of UUIDs on every body pass — a real
        // main-thread cost for agents with long histories, and part of the
        // hitch when the chart first mounts.)
        let index: Int
        let cumulative: Double
        var id: Int { index }
    }

    private struct SportStats {
        let sport: AgentSport?
        var tint: Color { netUnits == 0 ? .appTextSecondary : netUnits > 0 ? .appWin : .appLoss }
        let label: String
        let wins: Int
        let losses: Int
        let pushes: Int
        let netUnits: Double
        let points: [ChartPoint]
        let values: [Double]
        /// Original x-index of the FINAL point (survives downsampling). The x-axis
        /// "Now" label keys on this, not `points.count`, so it stays correct after
        /// the render series is thinned.
        var lastIndex: Int { points.last?.index ?? 0 }
    }

    /// Everything the body needs, computed in ONE pass. Building this once (a
    /// local `let` in `body`) — instead of leaning on computed properties that
    /// re-ran the filter/sort/cumulative loop on every access — is the main fix
    /// for the "page freezes until the chart loads" hitch: the settled-items sort
    /// and per-sport curves used to be recomputed ~10× per render.
    private struct ChartModel {
        let overall: SportStats
        let bySport: [SportStats]
    }

    private func buildModel() -> ChartModel {
        let settled = items
            .filter { $0.result == .won || $0.result == .lost || $0.result == .push }
            .sorted { $0.createdAt < $1.createdAt }
        let overall = compute(label: "Overall", items: settled, sport: nil)
        // Multi-sport parlays (sportForFilter == nil) count in Overall only —
        // they don't belong to any single sport's curve.
        var sports = preferredSports
        for sport in settled.compactMap(\.sportForFilter) where !sports.contains(sport) { sports.append(sport) }
        let bySport = sports.compactMap { sport -> SportStats? in
            let scoped = settled.filter { $0.sportForFilter == sport }
            guard !scoped.isEmpty else { return nil }
            return compute(label: sport.label, items: scoped, sport: sport)
        }
        return ChartModel(overall: overall, bySport: bySport)
    }

    var body: some View {
        let model = buildModel()
        let series = model.bySport.first { $0.sport == selected } ?? model.overall
        if model.overall.lastIndex == 0 {
            ContentUnavailableView("No results yet", systemImage: "chart.xyaxis.line",
                                   description: Text("This chart starts with the first graded pick."))
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Curve(stats: series, accent: series.tint)
                    .id(series.label)
                    .transition(.opacity)
                ForEach([model.overall] + model.bySport, id: \.label) { stats in
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { selected = stats.sport }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: stats.sport == series.sport ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(stats.sport == series.sport ? Color.primary : .secondary)
                            Text(stats.label).fontWeight(.medium)
                            Spacer()
                            Text("\(stats.wins)-\(stats.losses)" + (stats.pushes == 0 ? "" : "-\(stats.pushes)"))
                                .foregroundStyle(.secondary)
                            if !typeSize.isAccessibilitySize {
                                Chart(stats.points) { point in
                                    LineMark(x: .value("Play", point.index), y: .value("Net", point.cumulative))
                                        .interpolationMethod(.monotone)
                                        .foregroundStyle(stats.tint)
                                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
                                }
                                .chartXAxis(.hidden).chartYAxis(.hidden)
                                .frame(width: 58, height: 19).accessibilityHidden(true)
                            }
                            Text(unitsLabel(stats.netUnits))
                                .foregroundStyle(stats.netUnits == 0 ? Color.primary : stats.netUnits > 0 ? .appWin : .appLoss)
                                .frame(minWidth: 76, alignment: .trailing)
                        }
                        .font(.subheadline.monospacedDigit())
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(stats.sport == series.sport ? .isSelected : [])
                }
            }
            .padding(.top, 10)
        }
    }

    /// Isolate selection here so scrubbing never re-sorts a long history.
    private struct Curve: View {
        let stats: SportStats
        let accent: Color
        @State private var cursor: Int?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            let x = min(max(cursor ?? stats.lastIndex, 0), stats.lastIndex)
            let value = stats.values[x]
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(cursor == nil ? "Cumulative units" : "Play \(x) of \(stats.lastIndex)").font(.headline)
                    Spacer()
                    Text(String(format: "%+.2fu", value)).font(.headline.monospacedDigit()).foregroundStyle(value == 0 ? Color.primary : value > 0 ? .appWin : .appLoss)

                }
                Chart {
                    RuleMark(y: .value("Break even", 0)).foregroundStyle(.secondary.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3,4]))
                    ForEach(stats.points) { point in
                        LineMark(x: .value("Play", point.index), y: .value("Net units", point.cumulative))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(accent)
                    }
                    if cursor != nil {
                        RuleMark(x: .value("Selected play", x)).foregroundStyle(.secondary.opacity(0.42))
                    }
                    PointMark(x: .value("Play", x), y: .value("Net units", value)).foregroundStyle(accent)
                }
                .chartXAxis(.hidden)
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel() } }
                .chartXSelection(value: $cursor)
                .frame(height: 158)
                .padding(.horizontal, 4)
                .accessibilityLabel("\(stats.label) cumulative net units")
                .sensoryFeedback(.selection, trigger: cursor) { old, new in
                    !reduceMotion && old != nil && new != nil
                }
                HStack {
                    Text("Start")
                    Spacer()
                    Text("\(stats.lastIndex) graded")
                    Spacer()
                    Text("Now")
                }.font(.caption).foregroundStyle(Color.appTextSecondary)
                Divider().padding(.top, 6)
            }
        }
    }

    private static let maxRenderedPoints = 160

    /// Cumulative-units series via Formula B (matches `recalculate_avatar_performance`).
    /// The per-item payout math lives on `AgentBetItem.netUnitsContribution` so
    /// straight picks (odds) and parlays (settled/combined odds) share one curve.
    private func compute(label: String, items: [AgentBetItem], sport: AgentSport?) -> SportStats {
        var cumulative: Double = 0
        var points: [ChartPoint] = []
        var wins = 0, losses = 0, pushes = 0

        // Seed at 0
        points.append(ChartPoint(index: 0, cumulative: 0))

        for (idx, item) in items.enumerated() {
            switch item.result {
            case .won: wins += 1
            case .lost: losses += 1
            case .push: pushes += 1
            case .pending: continue
            }
            cumulative += item.netUnitsContribution
            points.append(ChartPoint(index: idx + 1, cumulative: cumulative))
        }

        return SportStats(
            sport: sport,
            label: label,
            wins: wins,
            losses: losses,
            pushes: pushes,
            netUnits: cumulative,
            points: Self.downsample(points, to: Self.maxRenderedPoints),
            values: points.map(\.cumulative)
        )
    }

    /// Evenly thin a point series to at most `maxCount`, always keeping the first
    /// (seed) and last (original x-index preserved, so the "Now" axis label still
    /// lands). A no-op below the threshold.
    private static func downsample(_ pts: [ChartPoint], to maxCount: Int) -> [ChartPoint] {
        guard pts.count > maxCount, maxCount >= 2 else { return pts }
        let stride = Double(pts.count - 1) / Double(maxCount - 1)
        var out: [ChartPoint] = []
        out.reserveCapacity(maxCount + 1)
        var lastPicked = -1
        for i in 0..<maxCount {
            let idx = min(pts.count - 1, Int((Double(i) * stride).rounded()))
            if idx != lastPicked {
                out.append(pts[idx])
                lastPicked = idx
            }
        }
        // Guarantee the true final point is present (its original index backs the
        // "Now" label + the endpoint value).
        if let last = pts.last, out.last?.index != last.index {
            out.append(last)
        }
        return out
    }

    private func unitsLabel(_ n: Double) -> String {
        let sign = n >= 0 ? "+" : ""
        return String(format: "%@%.2fu", sign, n)
    }
}
