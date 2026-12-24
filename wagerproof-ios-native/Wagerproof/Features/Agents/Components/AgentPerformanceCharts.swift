import SwiftUI
import Charts
import WagerproofDesign
import WagerproofModels

/// Net units over time, then record and units by sport and market. One point per
/// settled ticket. Picking a sport narrows the curve, markets and returns.
struct AgentPerformanceCharts: View {
    let agentID: String
    let items: [AgentBetItem]
    let preferredSports: [AgentSport]
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chosen: Span?
    @State private var sport: AgentSport?

    private enum Span: String, CaseIterable {
        case week = "7 days", month = "30 days", all = "All time"

        /// First game day included. Seven days means today and the previous six,
        /// the same window as the Picks tab.
        var start: String? {
            switch self {
            case .week: AgentDay.slate.key(daysAgo: 6)
            case .month: AgentDay.slate.key(daysAgo: 29)
            case .all: nil
            }
        }
    }

    private func scoped(_ settled: [AgentBetItem], to span: Span) -> [AgentBetItem] {
        guard let start = span.start else { return settled }
        return settled.filter { $0.gameDate >= start }
    }

    /// Multi-sport parlays belong to no single league, so they get their own row.
    private func sports(in items: [AgentBetItem]) -> [(sport: AgentSport?, items: [AgentBetItem])] {
        let groups = Dictionary(grouping: items, by: \.sportForFilter)
        let order = preferredSports + AgentSport.allCases.filter { !preferredSports.contains($0) }
        return (order.map(Optional.some) + [nil]).compactMap { sport in
            groups[sport].map { (sport, $0) }
        }
    }

    var body: some View {
        let settled = items.filter { $0.result != .pending }.sorted(by: AgentTally.chronological)
        if settled.isEmpty {
            ContentUnavailableView("No results yet", systemImage: "chart.xyaxis.line",
                                   description: Text("This chart starts with the first graded pick."))
            AgentMedalShelf(agentID: agentID, items: items)
        } else {
            // Open on the shortest range that has something to show.
            let span = chosen ?? Span.allCases.first { !scoped(settled, to: $0).isEmpty } ?? .all
            let ranged = scoped(settled, to: span)
            VStack(alignment: .leading, spacing: 0) {
                Picker("Range", selection: Binding(get: { span }, set: { chosen = $0 })) {
                    ForEach(Span.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: chosen)
                .padding(.top, 12).padding(.bottom, 18)
                if ranged.isEmpty {
                    Text("No results in the last \(span.rawValue)")
                        .font(.subheadline).foregroundStyle(Color.appTextSecondary)
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    results(ranged, span: span, history: settled)
                }
            }
        }
    }

    @ViewBuilder private func results(_ ranged: [AgentBetItem], span: Span, history: [AgentBetItem]) -> some View {
        let bySport = sports(in: ranged)
        // A sport picked in one range may have nothing in another.
        let selected = sport.flatMap { wanted in bySport.first { $0.sport == wanted } }
        let shown = selected?.items ?? ranged
        let scope = selected?.sport.map { " · \($0.label)" } ?? ""
        let tally = AgentTally(shown)

        AgentUnitsCurve(items: shown, tally: tally, title: "Net units\(scope)")
            .id("\(span.rawValue)\(scope)")
            .transition(.opacity)
        Divider().padding(.top, 18)

        AgentMedalShelf(agentID: agentID, items: items)
        AgentPerformanceHighlights(history: history, sport: selected?.sport)
            .id(selected?.sport)

        heading("By sport", note: "Record · Net")
        ForEach(bySport, id: \.sport) { entry in
            if let league = entry.sport {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        sport = selected?.sport == league ? nil : league
                    }
                } label: {
                    measure(league.label, entry.items, selected: selected?.sport == league)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected?.sport == league ? .isSelected : [])
                .accessibilityHint("Filters performance by \(league.label)")
            } else {
                measure("Multi-sport", entry.items)
            }
        }

        let byMarket = Dictionary(grouping: shown, by: { AgentMarket($0) })
        heading("By market\(scope)")
        ForEach(AgentMarket.allCases.filter { byMarket[$0] != nil }) { market in
            measure(market.rawValue, byMarket[market] ?? [])
        }

        heading("Returns\(scope)")
        value("Return on investment", tally.risked > 0 ? String(format: "%+.1f%%", tally.net / tally.risked * 100)
            .replacingOccurrences(of: "-", with: "−") : "—", tint: AgentTally.tint(tally.net))
        value("Units risked", String(format: "%.2fu", tally.risked), tint: .primary)
    }

    private func heading(_ title: String, note: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            if let note { Text(note).font(.caption).foregroundStyle(Color.appTextSecondary).accessibilityHidden(true) }
        }
        .padding(.top, 22).padding(.bottom, 6)
    }

    private func measure(_ title: String, _ items: [AgentBetItem], selected: Bool = false) -> some View {
        let tally = AgentTally(items)
        return HStack(spacing: 8) {
            Text(title).fontWeight(selected ? .semibold : .regular)
                .lineLimit(2).minimumScaleFactor(0.85)
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 96, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                // Share of decided tickets that won. All pushes leaves it empty.
                GeometryReader { proxy in
                    Capsule().fill(tally.winShare == nil ? Color.appSurfaceMuted : .appLoss.opacity(0.18))
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.appWin).frame(width: proxy.size.width * (tally.winShare ?? 0))
                        }
                }
                .frame(height: 6).accessibilityHidden(true)
            }
            Text(tally.record).foregroundStyle(Color.appTextSecondary).fixedSize()
                .frame(minWidth: 54, alignment: .trailing)
            Text(AgentTally.units(tally.net)).foregroundStyle(AgentTally.tint(tally.net)).fixedSize()
                .frame(minWidth: 66, alignment: .trailing)
        }
        .font(.footnote.monospacedDigit())
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .combine)
    }

    private func value(_ title: String, _ value: String, tint: Color) -> some View {
        HStack {
            Text(title).foregroundStyle(Color.appTextSecondary)
            Spacer()
            Text(value).fontWeight(.semibold).monospacedDigit().foregroundStyle(tint)
        }
        .font(.subheadline)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

/// Isolates scrubbing, so moving a finger never regroups a long history.
private struct AgentUnitsCurve: View {
    let tally: AgentTally
    let title: String
    /// Running total after each ticket. Index 0 is the starting zero.
    private let values: [Double]
    private let days: [String]
    private let points: [ChartPoint]
    @State private var cursor: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct ChartPoint: Identifiable {
        // Unique within a series and stable across renders, so `Chart` diffs cheaply.
        let index: Int
        let cumulative: Double
        var id: Int { index }
    }

    /// `items` are settled and oldest first.
    init(items: [AgentBetItem], tally: AgentTally, title: String) {
        self.tally = tally
        self.title = title
        var values = [0.0]
        for item in items { values.append(values[values.count - 1] + item.netUnitsContribution) }
        self.values = values
        days = items.map(\.gameDate)
        points = Self.downsample(values.enumerated().map { ChartPoint(index: $0.offset, cumulative: $0.element) },
                                 to: 160)
    }

    var body: some View {
        let last = values.count - 1
        let x = min(max(cursor ?? last, 0), last)
        let value = values[x]
        let tint: Color = tally.net == 0 ? .appTextSecondary : tally.net > 0 ? .appWin : .appLoss
        VStack(alignment: .leading, spacing: 4) {
            Text(cursor == nil ? title : x == 0 ? "Start" : "\(AgentDay.slate.label(days[x - 1])) · \(x) of \(last)")
                .font(.footnote).foregroundStyle(Color.appTextSecondary)
            HStack(alignment: .firstTextBaseline) {
                Text(AgentTally.units(value)).font(.title.weight(.semibold).monospacedDigit())
                    .foregroundStyle(AgentTally.tint(value))
                Spacer()
                Text([tally.record, tally.winShare.map { String(format: "%.1f%% wins", $0 * 100) }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote.weight(.medium).monospacedDigit())
            }
            Chart {
                RuleMark(y: .value("Break even", 0)).foregroundStyle(.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                ForEach(points) { point in
                    AreaMark(x: .value("Pick", point.index), yStart: .value("Break even", 0),
                             yEnd: .value("Net units", point.cumulative))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(tint.opacity(0.14))
                    LineMark(x: .value("Pick", point.index), y: .value("Net units", point.cumulative))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(tint)
                }
                if cursor != nil {
                    RuleMark(x: .value("Selected pick", x)).foregroundStyle(.secondary.opacity(0.42))
                }
                PointMark(x: .value("Pick", x), y: .value("Net units", value)).foregroundStyle(tint)
            }
            .chartXAxis(.hidden)
            .chartXScale(domain: 0...max(1, last))
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel() } }
            .chartXSelection(value: $cursor)
            .frame(height: 158)
            .padding(.top, 8)
            .accessibilityLabel("Cumulative \(title.lowercased())")
            .sensoryFeedback(.selection, trigger: cursor) { old, new in
                !reduceMotion && old != nil && new != nil
            }
            HStack {
                Text(days.first.map(AgentDay.slate.short) ?? "")
                Spacer()
                Text("\(last) graded")
                Spacer()
                Text(days.last.map(AgentDay.slate.label) ?? "")
            }
            .font(.caption).foregroundStyle(Color.appTextSecondary)
        }
    }

    /// Evenly thin a series to at most `maxCount`, keeping the first and last
    /// points and every original index. A no-op below the threshold.
    private static func downsample(_ points: [ChartPoint], to maxCount: Int) -> [ChartPoint] {
        guard points.count > maxCount, maxCount >= 2 else { return points }
        let stride = Double(points.count - 1) / Double(maxCount - 1)
        var kept: [ChartPoint] = []
        for step in 0..<maxCount {
            let index = min(points.count - 1, Int((Double(step) * stride).rounded()))
            if kept.last?.index != index { kept.append(points[index]) }
        }
        return kept
    }
}

private extension AgentPerformanceHighlight {
    var title: String {
        if let days = kind.days { return "Best \(days) days" }
        return "\(AgentTally(items).wins) wins in a row"
    }

    var period: String {
        // Include the year on historical runs and keep game dates in Eastern
        // time even when the viewer is west of the slate's midnight.
        func label(_ day: String) -> String {
            if day.prefix(4) == AgentDay.slate.today.prefix(4) { return AgentDay.slate.short(day) }
            var style = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
            style.timeZone = TimeZone(identifier: "America/New_York") ?? .current
            return AgentDay.slate.date(day)?.formatted(style) ?? day
        }
        return start == end ? label(start) : "\(label(start)) – \(label(end))"
    }
}

/// Highlights cover the selected sport across history, even while the chart
/// shows a short range. Changing the chart range alone needn't rescan history.
private struct AgentPerformanceHighlights: View {
    let history: [AgentBetItem]
    let sport: AgentSport?
    @State private var highlights: [AgentPerformanceHighlight] = []
    @State private var inspected: AgentPerformanceHighlight?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !highlights.isEmpty {
                Text("Best runs").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    .padding(.top, 22)
                Text("Graded history · \(sport?.label ?? "All sports")")
                    .font(.caption).foregroundStyle(Color.appTextSecondary)
                    .padding(.top, 2).padding(.bottom, 6)
                ForEach(highlights) { run in
                    Button { inspected = run } label: { row(run) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows the curve and graded tickets for this run")
                        .accessibilityIdentifier("agent.bestRun.\(run.kind.rawValue)")
                }
            }
        }
        .task(id: history) {
            highlights = []
            let tickets = history, league = sport
            let runs = await Task.detached(priority: .userInitiated) {
                AgentPerformanceHighlight.history(tickets, sport: league)
            }.value
            guard !Task.isCancelled else { return }
            highlights = runs
        }
        .sheet(item: $inspected) { AgentRunDetail(run: $0, sport: sport) }
    }

    private func row(_ run: AgentPerformanceHighlight) -> some View {
        let tally = AgentTally(run.items)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        return HStack(spacing: 10) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: run.kind == .streak ? "flame.fill" : "calendar")
                    .foregroundStyle(Color.appWin).frame(width: 34, height: 34)
                    .background(Color.appWin.opacity(0.10), in: Circle())
                    .accessibilityHidden(true)
            }
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Text(run.title).font(.subheadline.weight(.semibold))
                    Text(run.period).font(.caption).foregroundStyle(Color.appTextSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                    Text(AgentTally.units(tally.net)).font(.subheadline.weight(.semibold)).foregroundStyle(AgentTally.tint(tally.net))
                    Text(tally.record).font(.caption).foregroundStyle(Color.appTextSecondary)
                }
                .monospacedDigit()
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .combine)
    }
}

private struct AgentRunDetail: View {
    let run: AgentPerformanceHighlight
    let sport: AgentSport?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text(run.period).font(.headline).padding(.bottom, 12)
                    AgentUnitsCurve(items: run.items, tally: AgentTally(run.items), title: "Net units · \(sport?.label ?? "All sports")")
                    Text(explanation).font(.footnote).foregroundStyle(Color.appTextSecondary)
                        .padding(.vertical, 16)
                    Text("Graded tickets").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(run.items) { item in
                        ticket(item)
                        Divider()
                    }
                }
                .padding(18)
            }
            .background(Color.appSurface)
            .navigationTitle(run.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }

    private var explanation: String {
        if let days = run.kind.days {
            return "Highest net units over \(days) consecutive days with at least \(run.kind.minimumDecisions) decided tickets across \(run.kind.minimumActiveDays) or more game days."
        }
        return "Longest winning streak in game-date order. Pushes keep the streak alive without adding a win."
    }

    private func ticket(_ item: AgentBetItem) -> some View {
        let title: String
        let detail: String
        switch item {
        case .pick(let pick):
            title = pick.pickSelection.isEmpty ? AgentMarket(pick).rawValue : pick.pickSelection
            detail = [pick.sport.label, pick.matchup].filter { !$0.isEmpty }.joined(separator: " · ")
        case .parlay(let parlay):
            title = "\(parlay.displayLegsCount)-leg parlay"
            detail = parlay.legs.map(\.pickSelection).joined(separator: ", ")
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(AgentDay.slate.label(item.gameDate)).foregroundStyle(Color.appTextSecondary)
                Spacer()
                Text("\(item.result.rawValue.capitalized) · \(AgentTally.units(item.netUnitsContribution))")
                    .monospacedDigit().foregroundStyle(AgentTally.tint(item.netUnitsContribution))
            }
            .font(.caption)
            Text(title).font(.subheadline.weight(.semibold))
            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(Color.appTextSecondary) }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}
