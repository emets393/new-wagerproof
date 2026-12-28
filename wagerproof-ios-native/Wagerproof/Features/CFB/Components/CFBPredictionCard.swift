import SwiftUI
import UIKit
import WagerproofDesign
import WagerproofModels

// Building blocks for the CFB matchup page (`CFBGameBottomSheet`).

/// Copy behind a widget's info button.
struct CFBGuide: Identifiable {
    struct Note {
        let heading: String
        let body: String
    }

    let title: String
    let example: String
    let rule: String
    var notes: [Note] = []
    var id: String { title }

    init(_ title: String, _ example: String, _ rule: String, _ notes: (String, String)...) {
        self.title = title
        self.example = example
        self.rule = rule
        self.notes = notes.map { Note(heading: $0.0, body: $0.1) }
    }
}

struct CFBGuideSheet: View {
    let guide: CFBGuide
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text(guide.title).font(CFBMatchupStyle.title)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .background(.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close explanation")
                }
                note(guide.example, guide.rule)
                ForEach(guide.notes.indices, id: \.self) { index in
                    note(guide.notes[index].heading, guide.notes[index].body)
                }
            }
            .padding(24)
        }
        .foregroundStyle(Color.appTextPrimary)
        .background(Color.appSurface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func note(_ heading: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading).font(.system(size: 17, weight: .semibold))
            Text(body).font(.system(size: 16)).foregroundStyle(Color.appTextSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

enum CFBMatchupStyle {
    /// Widget titles and every pick share this one size.
    static let title = Font.system(size: 22, weight: .bold)
    static let mint = Color(hex: 0x74E7AD)
    static let coral = Color(hex: 0xFF928F)
}

struct CFBInfoButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "info.circle")
                .font(.system(size: 20))
                .foregroundStyle(Color.appTextSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Keep the 44pt target while the glyph lines up with the page edge.
        .padding(.trailing, -12)
        .accessibilityLabel("Explain \(title)")
    }
}

/// Team logo. Only the projected winner carries the check, never the pick.
struct CFBTeamMark: View {
    let team: String
    let size: CGFloat
    var isProjectedWinner = false

    var body: some View {
        GameCardTeamAvatar(teamName: team, sport: "cfb", size: size, colors: CFBTeamColors.colorPair(for: team))
            .overlay(alignment: .bottomTrailing) {
                if isProjectedWinner {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black, CFBMatchupStyle.mint)
                        .font(.system(size: max(11, size * 0.44)))
                        .background(Color.appSurface, in: Circle())
                        .offset(x: 3, y: 3)
                }
            }
            .accessibilityLabel(CFBTeamAssets.displayName(for: team) + (isProjectedWinner ? ", projected winner" : ""))
    }
}

/// 0 = Slim, 1 = Light, 2 = Medium, 3 = Strong.
struct CFBStrengthMeter: View {
    let tier: Int
    private var label: String { ["Slim", "Light", "Medium", "Strong"][min(3, max(0, tier))] }

    var body: some View {
        HStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    let height = CGFloat(6 + index * 4)
                    Capsule()
                        .fill(index < tier ? CFBMatchupStyle.mint : Color.secondary.opacity(0.32))
                        .overlay(alignment: .bottom) {
                            if tier == 0 && index == 0 {
                                Rectangle().fill(CFBMatchupStyle.mint).frame(height: height / 2)
                            }
                        }
                        .clipShape(Capsule())
                        .frame(width: 4, height: height)
                }
            }
            Text(label).font(.system(size: 13, weight: .medium))
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) lean")
    }
}

/// Vegas and WagerProof on one true scale.
struct CFBMatchupRail: View {
    enum Scale {
        /// Projected margin. Positive means the home team leads.
        case margin
        case points
        /// Win chance from 0 to 100 for `team`.
        case chance(team: String)
    }

    let market: Double
    let model: Double
    let scale: Scale
    let away: String
    let home: String
    let awayInk: Color
    let homeInk: Color

    private var isMargin: Bool { if case .margin = scale { true } else { false } }
    private var isChance: Bool { if case .chance = scale { true } else { false } }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    private func caption(_ value: Double) -> String {
        if isChance { return number(value) + "%" }
        if !isMargin { return number(value) }
        // Matches the one-decimal label, so "by 0" never prints.
        if abs(value) < 0.05 { return "Tie" }
        return CFBTeamAssets.abbr(for: value > 0 ? home : away) + " by " + number(abs(value))
    }

    private func logo(_ value: Double) -> String? {
        switch scale {
        case .margin: abs(value) < 0.05 ? nil : (value > 0 ? home : away)
        case .chance(let team): team
        case .points: nil
        }
    }

    private func ink(_ value: Double) -> Color {
        switch scale {
        case .margin: value >= 0 ? homeInk : awayInk
        case .chance(let team): team == home ? homeInk : awayInk
        case .points: CFBMatchupStyle.mint
        }
    }

    private func marker(_ value: Double, wagerProof: Bool) -> some View {
        VStack(spacing: 5) {
            MatchupMarkerLabel(model: wagerProof).font(.system(size: 13, weight: .medium))

            HStack(spacing: 5) {
                if let team = logo(value) { CFBTeamMark(team: team, size: 20) }
                Text(caption(value)).font(.system(size: 17, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(wagerProof ? CFBMatchupStyle.mint : Color.appTextPrimary)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let middle = isMargin ? 0 : isChance ? 50 : ((market + model) / 10).rounded() * 5
            let reach = max(abs(market - middle), abs(model - middle))
            let radius = isMargin ? max(6, (reach + 2).rounded(.up))
                : isChance ? (reach > 29 ? 50 : 30)
                : max(10, ((reach + 1) / 5).rounded(.up) * 5)
            let x = width * (0.5 + (market - middle) / (2 * radius))
            let y = width * (0.5 + (model - middle) / (2 * radius))
            // Labels spread apart when the values are close. The dots never move.
            let half = min(76, width * 0.24)
            let center = min(width - 2 * half, max(2 * half, (x + y) / 2))
            let left = max(half, min(min(x, y), center - half))
            let right = min(width - half, max(max(x, y), center + half))
            let marketX = x <= y ? left : right
            let modelX = x <= y ? right : left
            let stagger: CGFloat = abs(x - y) < 13 ? 6 : 0

            ZStack(alignment: .topLeading) {
                marker(market, wagerProof: false).frame(width: half * 2).position(x: marketX, y: 22)
                marker(model, wagerProof: true).frame(width: half * 2).position(x: modelX, y: 22)
                Path { path in
                    path.move(to: CGPoint(x: marketX, y: 48))
                    path.addLine(to: CGPoint(x: x, y: 63))
                    path.move(to: CGPoint(x: modelX, y: 48))
                    path.addLine(to: CGPoint(x: y, y: 63))
                }
                .stroke(Color.secondary.opacity(0.55))
                Capsule().fill(Color.secondary.opacity(0.25)).frame(height: 6).offset(y: 65)
                Capsule()
                    .fill(LinearGradient(colors: [ink(market), ink(model)],
                                         startPoint: x <= y ? .leading : .trailing,
                                         endPoint: x <= y ? .trailing : .leading))
                    .frame(width: abs(x - y), height: 7).offset(x: min(x, y), y: 64.5)
                Rectangle().fill(Color.secondary).frame(width: 1, height: 12).position(x: width / 2, y: 68)
                Circle().fill(Color.appSurface).stroke(Color.appTextPrimary, lineWidth: 2)
                    .frame(width: 12, height: 12).position(x: x, y: 68 + stagger)
                Circle().fill(CFBMatchupStyle.mint).stroke(Color.appSurface, lineWidth: 1.5)
                    .frame(width: 13, height: 13).position(x: y, y: 68 - stagger)
                HStack {
                    Text(caption(middle - radius))
                    Spacer()
                    Text(caption(middle + radius))
                }
                .overlay { Text(caption(middle)) }
                .font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                .offset(y: 84)
            }
        }
        .frame(height: 102)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vegas \(caption(market)). WagerProof \(caption(model)).")
    }
}
