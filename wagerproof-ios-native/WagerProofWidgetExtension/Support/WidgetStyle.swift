import SwiftUI
import WagerproofModels
import WidgetKit

// The pieces every WagerProof widget is built from. Compiled into the extension
// and the app, so the gallery in Settings previews the real widget views.
// `containerBackground` and `widgetURL` stay in the extension.

/// Which widget layout to draw. A value instead of `\.widgetFamily`, because
/// the app has no widget family to read.
enum WidgetCardSize: CaseIterable {
    case small, medium, large

    /// Home Screen size on a 6.1-inch iPhone. Only the gallery uses it.
    var designSize: CGSize {
        switch self {
        case .small: CGSize(width: 158, height: 158)
        case .medium: CGSize(width: 338, height: 158)
        case .large: CGSize(width: 338, height: 354)
        }
    }

    static let cornerRadius: CGFloat = 24
}

/// Why a widget has nothing to list, in words the user can act on.
struct WidgetMessage: Equatable {
    let title: String
    let detail: String

    static func signIn(_ what: String) -> WidgetMessage {
        WidgetMessage(title: "Sign in", detail: "Open WagerProof and sign in to see \(what).")
    }

    static func notLoaded(_ what: String) -> WidgetMessage {
        WidgetMessage(title: "Open WagerProof", detail: "Open the app once to load \(what).")
    }

    static func locked(_ what: String, plan: String) -> WidgetMessage {
        WidgetMessage(title: "Not in your plan", detail: "\(what) come with WagerProof \(plan).")
    }
}

/// Header, then content. No boxes inside the card: rows are split by hairlines,
/// the way the Home feed splits them.
struct WidgetCardFrame<Content: View>: View {
    let title: String
    var updatedAt: Date?
    var date = Date()
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WidgetPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let updatedAt {
                    Text("Updated \(WidgetClock.updated(updatedAt, now: date))")
                        .font(.system(size: 11))
                        .foregroundStyle(WidgetPalette.textSecondary)
                }
            }
            .lineLimit(1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct WidgetMessageCard: View {
    let title: String
    let message: WidgetMessage

    var body: some View {
        WidgetCardFrame(title: title) {
            VStack(alignment: .leading, spacing: 4) {
                Text(message.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(WidgetPalette.textPrimary)
                Text(message.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(WidgetPalette.textSecondary)
            }
            .minimumScaleFactor(0.8)
            .frame(maxHeight: .infinity, alignment: .bottomLeading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Hairline-separated rows. Widget heights differ by device, so it draws one or
/// two fewer rows where the full count would not fit, never a clipped one.
struct WidgetRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let limit: Int
    var rowPadding: CGFloat = 8
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ViewThatFits(in: .vertical) {
            stack(limit)
            stack(max(1, limit - 1))
            stack(max(1, limit - 2))
        }
    }

    private func stack(_ count: Int) -> some View {
        let shown = Array(items.prefix(count))
        return VStack(spacing: 0) {
            ForEach(shown) { item in
                row(item).padding(.vertical, rowPadding)
                if item.id != shown.last?.id {
                    Rectangle().fill(WidgetPalette.hairline).frame(height: 0.5)
                }
            }
        }
    }
}

/// An agent's face. Tinted and clear Home Screens flatten every colour to one,
/// which would hide the white eyes, so there the body is drawn fainter instead.
struct WidgetAgentFace: View {
    let index: Int
    let color: String
    let size: CGFloat
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if renderingMode == .fullColor {
            AgentPortrait(index: index, color: AgentColorPalette.primary(for: color), size: size)
        } else {
            let shape = AgentSilhouette(index: index)
            ZStack {
                shape.fill(.white.opacity(0.35))
                shape.eyes(in: CGRect(x: 0, y: 0, width: size, height: size)).fill(.white)
            }
            .frame(width: size, height: size)
            .rotationEffect(.degrees(-18))
            .accessibilityHidden(true)
        }
    }
}
