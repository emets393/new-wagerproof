import SwiftUI
import WagerproofModels
import WidgetKit

/// The user's agents: record, units and the pick that matters now. Names and
/// results are private, so iOS hides them while the device is locked.
/// Also compiled into the app for the widget gallery.
struct AgentsWidgetCard: View {
    let agents: [TopAgentWidgetData]
    let date: Date
    let size: WidgetCardSize

    var body: some View {
        switch size {
        case .small:
            if let agent = agents.first { small(agent) }
        case .medium:
            WidgetCardFrame(title: "Agents", updatedAt: agents.first?.updatedAt, date: date) {
                WidgetRows(items: agents, limit: 2) { AgentsWidgetRow(agent: $0, date: date, isTall: false) }
            }
        case .large:
            WidgetCardFrame(title: "Agents", updatedAt: agents.first?.updatedAt, date: date) {
                WidgetRows(items: agents, limit: 3, rowPadding: 15) { AgentsWidgetRow(agent: $0, date: date, isTall: true) }
            }
        }
    }

    private func small(_ agent: TopAgentWidgetData) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                WidgetAgentFace(index: agent.spriteIndex, color: agent.agentColor, size: 38)
                Spacer(minLength: 8)
                AgentFormLine(values: agent.form)
                    .frame(width: 56, height: 24)
                    .padding(.top, 6)
            }
            Spacer(minLength: 4)
            Text(agent.agentName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(WidgetPalette.textPrimary)
                .lineLimit(1)
            if agent.hasResults {
                Text(agent.unitsText)
                    .font(.system(size: 24, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(agent.unitsTint)
                    .widgetAccentable()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(agent.recordText)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(WidgetPalette.textSecondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .privacySensitive()
        .accessibilityElement(children: .combine)
    }
}

private struct AgentsWidgetRow: View {
    let agent: TopAgentWidgetData
    let date: Date
    let isTall: Bool

    var body: some View {
        let pick = agent.currentPick(at: date)
        HStack(alignment: .center, spacing: 10) {
            WidgetAgentFace(index: agent.spriteIndex, color: agent.agentColor, size: isTall ? 36 : 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.agentName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(WidgetPalette.textPrimary)
                pickLine(pick)
                    .font(.system(size: 12))
                if isTall, let pick {
                    Text([pick.matchup, pick.sport.uppercased(), pick.dayText(at: date)].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(WidgetPalette.textSecondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                if agent.hasResults {
                    Text(agent.unitsText)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(agent.unitsTint)
                        .widgetAccentable()
                }
                Text(agent.recordText)
                    .font(.system(size: 12))
                    .foregroundStyle(WidgetPalette.textSecondary)
                if isTall {
                    AgentFormLine(values: agent.form).frame(width: 52, height: 16)
                }
            }
            .monospacedDigit()
            .fixedSize()
        }
        .privacySensitive()
        .accessibilityElement(children: .combine)
    }

    /// An open pick with its odds, or a finished one that starts with its
    /// result so a past pick is never mistaken for a current one.
    private func pickLine(_ pick: AgentPickForWidget?) -> Text {
        guard let pick else { return Text("No picks right now").foregroundStyle(WidgetPalette.textSecondary) }
        let selection = Text(pick.pickSelection).foregroundStyle(WidgetPalette.textPrimary)
        switch pick.result {
        case nil: return selection + Text(pick.odds.map { "  \($0)" } ?? "").foregroundStyle(WidgetPalette.textSecondary)
        case "won": return Text("Won ").fontWeight(.semibold).foregroundStyle(WidgetPalette.positive) + selection
        case "lost": return Text("Lost ").fontWeight(.semibold).foregroundStyle(WidgetPalette.negative) + selection
        default: return Text("Push ").fontWeight(.semibold).foregroundStyle(WidgetPalette.textSecondary) + selection
        }
    }
}

/// Wins minus losses over the last seven days, the same line as the roster.
/// Draws nothing without history.
private struct AgentFormLine: View {
    let values: [Double]

    var body: some View {
        if let last = values.last, values.count > 1 {
            let tint = last == 0 ? WidgetPalette.textSecondary : (last > 0 ? WidgetPalette.positive : WidgetPalette.negative)
            GeometryReader { proxy in
                let points = coordinates(in: proxy.size)
                Path { path in path.addLines(points) }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                if let end = points.last {
                    Circle().fill(tint).frame(width: 4, height: 4).position(end)
                }
            }
            .widgetAccentable()
            .accessibilityHidden(true)
        }
    }

    private func coordinates(in size: CGSize) -> [CGPoint] {
        let low = values.min() ?? 0, high = values.max() ?? 0
        // Inset so the end dot and round caps are not cut off.
        let width = max(1, size.width - 4), height = max(1, size.height - 4)
        return values.enumerated().map { index, value in
            let rise = high == low ? 0.5 : (value - low) / (high - low)
            return CGPoint(
                x: 2 + width * CGFloat(index) / CGFloat(values.count - 1),
                y: 2 + height * (1 - CGFloat(rise))
            )
        }
    }
}

private extension TopAgentWidgetData {
    var unitsText: String {
        let amount = String(format: "%.1f", abs(netUnits))
        if amount == "0.0" { return "0.0u" }
        return (netUnits > 0 ? "+" : "−") + amount + "u"
    }

    var unitsTint: Color {
        if String(format: "%.1f", abs(netUnits)) == "0.0" { return WidgetPalette.textPrimary }
        return netUnits > 0 ? WidgetPalette.positive : WidgetPalette.negative
    }

    var recordText: String {
        guard hasResults else { return "No results yet" }
        // One win or loss is not a streak.
        guard abs(currentStreak) > 1 else { return record }
        return "\(record) · \(currentStreak > 0 ? "W" : "L")\(abs(currentStreak))"
    }
}

private extension AgentPickForWidget {
    func dayText(at date: Date) -> String {
        guard let gameDate else { return "" }
        return WidgetClock.day(String(gameDate.prefix(10)), now: date)
    }
}
