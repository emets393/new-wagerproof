import SwiftUI
import WagerproofModels
import WidgetKit

/// The strongest trends in one market, or Parlay God tickets. Each row says
/// what its fraction counts, because half of these trends are losing ones.
/// Also compiled into the app for the widget gallery.
struct OutliersWidgetCard: View {
    let marketTitle: String
    /// Rows whose games have not started at `date`, strongest first.
    let items: [OutliersWidgetItem]
    let updatedAt: Date?
    let date: Date
    let size: WidgetCardSize

    var body: some View {
        switch size {
        case .small:
            if let item = items.first { small(item) }
        case .medium:
            WidgetCardFrame(title: marketTitle, updatedAt: updatedAt, date: date) {
                WidgetRows(items: items, limit: 2) { OutliersWidgetRow(item: $0, isTall: false) }
            }
        case .large:
            WidgetCardFrame(title: marketTitle, updatedAt: updatedAt, date: date) {
                WidgetRows(items: items, limit: 5) { OutliersWidgetRow(item: $0, isTall: true) }
            }
        }
    }

    private func small(_ item: OutliersWidgetItem) -> some View {
        WidgetCardFrame(title: marketTitle) {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 4)
                Text(item.figure)
                    .font(.system(size: 28, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.textPrimary)
                    .widgetAccentable()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(item.subject)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(WidgetPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(item.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(WidgetPalette.textSecondary)
                    .lineLimit(2)
                    .padding(.top, 2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct OutliersWidgetRow: View {
    let item: OutliersWidgetItem
    let isTall: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.subject)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(WidgetPalette.textPrimary)
                Text(item.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(WidgetPalette.textSecondary)
                if isTall, !item.context.isEmpty {
                    Text(item.context)
                        .font(.system(size: 11))
                        .foregroundStyle(WidgetPalette.textSecondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.figure)
                    .font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.textPrimary)
                    .widgetAccentable()
                Text(item.legCount.map { "\($0) legs" } ?? item.sport.uppercased())
                    .font(.system(size: 11))
                    .foregroundStyle(WidgetPalette.textSecondary)
            }
            .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

private extension OutliersWidgetItem {
    /// A ticket's price, or a trend's fraction.
    var figure: String { legCount == nil ? fractionText : (oddsText ?? fractionText) }

    /// A ticket's legs, or what the trend's fraction counts. Rows cached by an
    /// older version have no trend text, so they fall back to the market line.
    var summary: String {
        legCount == nil ? (trendText ?? "\(matchup) · \(selection)") : selection
    }

    var context: String {
        if legCount != nil { return trendText.map { "Top leg: \($0)" } ?? "" }
        // Price only makes sense next to the line it belongs to.
        return trendText == nil ? "" : [matchup, [selection, oddsText].compactMap { $0 }.joined(separator: " ")].joined(separator: " · ")
    }
}
