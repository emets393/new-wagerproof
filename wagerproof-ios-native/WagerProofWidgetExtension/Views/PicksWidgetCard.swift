import SwiftUI
import WagerproofModels
import WidgetKit

/// The unified Picks feed. Rows follow `HomePickRow`: market mark, pick, price,
/// game and time, one real reason, and the user's own agents behind it.
/// Also compiled into the app for the widget gallery.
struct PicksWidgetCard: View {
    /// Upcoming at `date`, best first.
    let items: [PicksWidgetItem]
    let updatedAt: Date?
    let date: Date
    let size: WidgetCardSize

    var body: some View {
        switch size {
        case .small:
            if let item = items.first { small(item) }
        case .medium:
            WidgetCardFrame(title: "Picks", updatedAt: updatedAt, date: date) {
                rows(limit: 2, showsReason: false)
            }
        case .large:
            WidgetCardFrame(title: "Picks", updatedAt: updatedAt, date: date) {
                rows(limit: 5, showsReason: true)
            }
        }
    }

    private func rows(limit: Int, showsReason: Bool) -> some View {
        WidgetRows(items: items, limit: limit) { item in
            // Game picks open Home. Props open Home narrowed to that player.
            Link(destination: item.destination) {
                PicksWidgetRow(item: item, date: date, showsReason: showsReason)
            }
        }
    }

    private func small(_ item: PicksWidgetItem) -> some View {
        WidgetCardFrame(title: "Picks") {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    PicksWidgetMark(mark: item.mark)
                    if let price = item.price {
                        Text(price)
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(WidgetPalette.textPrimary)
                    }
                    Spacer(minLength: 0)
                    PicksWidgetFaces(agents: item.agents, size: 20)
                }
                Text(item.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(WidgetPalette.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 6)
                Text(item.matchup)
                    .padding(.top, 3)
                    .modifier(PicksWidgetMeta())
                Text(item.timeLabel(at: date))
                    .modifier(PicksWidgetMeta())
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PicksWidgetRow: View {
    let item: PicksWidgetItem
    let date: Date
    let showsReason: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            PicksWidgetMark(mark: item.mark)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                    Spacer(minLength: 0)
                    if let price = item.price {
                        Text(price)
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit()
                            .fixedSize()
                    }
                }
                .foregroundStyle(WidgetPalette.textPrimary)
                .lineLimit(1)
                Text([item.matchup, item.sport, item.timeLabel(at: date)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .modifier(PicksWidgetMeta())
                if showsReason, let highlight = item.reasonHighlight {
                    HStack(spacing: 4) {
                        Text(highlight)
                            .fontWeight(.semibold)
                            .foregroundStyle(WidgetPalette.positive)
                            .widgetAccentable()
                            .layoutPriority(1)
                        Text(item.reasonDetail ?? "")
                            .foregroundStyle(WidgetPalette.textSecondary)
                    }
                    .font(.system(size: 11))
                    .lineLimit(1)
                }
            }
            PicksWidgetFaces(agents: item.agents, size: 22)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct PicksWidgetMeta: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 11))
            .foregroundStyle(WidgetPalette.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }
}

/// The same chip as `HomeMarketMark` in the feed.
private struct PicksWidgetMark: View {
    let mark: PicksWidgetItem.Mark

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Text(text)
            .font(.system(size: mark == .moneyline ? 10 : 13, weight: .bold))
            .foregroundStyle(tint)
            .frame(width: 26, height: 18)
            .background(tint.opacity(0.14), in: shape)
            .overlay(shape.strokeBorder(tint.opacity(0.28), lineWidth: 0.5))
            .widgetAccentable()
            .accessibilityHidden(true)
    }

    private var text: String {
        switch mark {
        case .spread: return "±"
        case .moneyline: return "ML"
        case .over: return "↑"
        case .under: return "↓"
        }
    }

    private var tint: Color {
        switch mark {
        case .spread: return WidgetPalette.blue
        case .moneyline: return WidgetPalette.purple
        case .over: return WidgetPalette.positive
        case .under: return WidgetPalette.amber
        }
    }
}

/// The user's own agents behind a pick. Hidden while the device is locked.
private struct PicksWidgetFaces: View {
    let agents: [PicksWidgetAgent]
    let size: CGFloat

    var body: some View {
        if !agents.isEmpty {
            HStack(spacing: -size * 0.25) {
                ForEach(Array(agents.enumerated()), id: \.offset) { _, agent in
                    WidgetAgentFace(index: agent.spriteIndex, color: agent.color, size: size)
                }
            }
            .privacySensitive()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(agents.count == 1 ? "Picked by your agent" : "Picked by your agents")
        }
    }
}

extension PicksWidgetItem {
    /// The stored route, or Home if it cannot be read.
    var destination: URL {
        (URL(string: url) ?? URL(string: "wagerproof://feed")!)
            .appending(queryItems: [URLQueryItem(name: "wp_source", value: "widget")])
    }
}
