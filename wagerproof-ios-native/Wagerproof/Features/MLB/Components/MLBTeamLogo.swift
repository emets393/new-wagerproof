import SwiftUI
import WagerproofDesign
import WagerproofModels

/// Team logo on a team-tinted disc, with an abbreviation fallback. Mirrors
/// RN `TeamLogo` in MLBGameCard.tsx. Used by the MLB bottom sheet, the
/// betting trends sheet, and the trends situation section — extracted out
/// of `MLBGameCard.swift` when the home feed switched to the shared
/// `GameRowCard` (which handles avatar rendering itself).
struct MLBTeamLogo: View {
    let logoUrl: String?
    let abbrev: String
    let name: String
    var size: CGFloat = 42

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let pair = MLBTeams.colors(for: name.isEmpty ? abbrev : name)
        let primary = Color(hex: Int(pair.primary))
        // Disc is a neutral surface washed with the team's PRIMARY only. A
        // primary→secondary gradient filled half the disc with the team's
        // secondary (STL navy behind a red logo), which reads as another
        // team's background sitting behind the logo.
        let plate = logoContrastPlate(for: primary)

        ZStack {
            Circle()
                .fill(Color.appSurfaceElevated)
                .overlay(Circle().fill(primary).opacity(colorScheme == .dark ? 0.30 : 0.22))
                .overlay(Circle().strokeBorder(primary, lineWidth: 2))

            if let urlString = logoUrl, let url = URL(string: urlString) {
                CachedAsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        ZStack {
                            if let plate {
                                Circle().fill(plate).padding(size * 0.08)
                            }
                            image.resizable().scaledToFit()
                        }
                    default:
                        Text(abbrev)
                            .font(.system(size: size * 0.32, weight: .bold))
                            .foregroundStyle(Color.appTextPrimary)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
            } else {
                Text(abbrev)
                    .font(.system(size: size * 0.32, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
            }
        }
        .frame(width: size, height: size)
    }

    /// Navy marks such as NYY need a light backing on dark surfaces.
    private func logoContrastPlate(for primary: Color) -> Color? {
        if colorScheme == .dark {
            return primary.relativeLuminance < 0.10 ? Color.white.opacity(0.85) : nil
        }
        return primary.relativeLuminance > 0.6 ? Color.black.opacity(0.55) : nil
    }
}

/// Shared MLB-specific formatting helpers. Mirrors `types/mlb.ts`. Used by
/// the bottom sheet, betting trends sheet, and the row card; extracted out
/// of `MLBGameCard.swift` so the trimmed home-feed wrapper can stay
/// focused on adapting to `GameRowCard`.
enum MLBFormatting {
    static func moneyline(_ ml: Int?) -> String {
        guard let ml else { return "-" }
        return ml > 0 ? "+\(ml)" : "\(ml)"
    }

    static func spread(_ s: Double?) -> String {
        guard let s, !s.isNaN else { return "-" }
        let body: String = (s == s.rounded()) ? "\(Int(s))" : String(format: "%.1f", s)
        return s > 0 ? "+\(body)" : body
    }

    static func line(_ value: Double?) -> String {
        guard let value else { return "-" }
        if value == value.rounded() { return "\(Int(value))" }
        return String(format: "%.1f", value)
    }

    // Formatters are hoisted to statics because these helpers are called from
    // the detail hero's `topRow`, which SwiftUI re-evaluates on every scroll
    // frame. Constructing a DateFormatter is expensive (locale + timezone +
    // format parsing), and this was 4-5 of them per frame at 120Hz.
    private static let etTimeZone = TimeZone(identifier: "America/New_York")

    private static let dateParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = etTimeZone
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let dateLabelFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = etTimeZone
        f.dateFormat = "EEE, MMM d"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = etTimeZone
        f.dateFormat = "h:mm a"
        return f
    }()

    /// Two ISO parsers rather than one whose `formatOptions` get mutated —
    /// a shared static that rewrites its own options is not thread-safe.
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Mirrors RN `formatMLBDateLabel`: short weekday + month + day from
    /// `YYYY-MM-DD`.
    static func dateLabel(_ raw: String) -> String {
        guard let date = dateParser.date(from: raw) else { return raw }
        return dateLabelFormatter.string(from: date)
    }

    /// Mirrors RN `formatMLBGameTime` — parses ISO UTC, formats `h:mm a ET`.
    static func gameTime(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "TBD" }
        guard let date = isoFractional.date(from: raw) ?? isoPlain.date(from: raw) else { return "TBD" }
        return timeFormatter.string(from: date) + " ET"
    }
}

// MARK: - Matchup page design system

enum MLBMatchupStyle {
    static let green = Color(hex: 0x63EA97)
    static let red = Color(hex: 0xFF7B7B)

    /// Several clubs brand in near-black navy, which disappears on the matchup
    /// canvas. Marks that carry data use the first readable brand color instead.
    static func tint(for team: String) -> Color {
        let pair = MLBTeams.colors(for: team)
        let primary = Color(hex: Int(pair.primary))
        if primary.relativeLuminance > 0.08 { return primary }
        let secondary = Color(hex: Int(pair.secondary))
        if secondary.relativeLuminance > 0.08 { return secondary }
        return primary.mix(with: .white, by: 0.42)
    }

    /// "Philadelphia Phillies" → "Phillies". City-only names are left whole.
    static func nickname(_ name: String) -> String {
        for pair in ["Red Sox", "White Sox", "Blue Jays"] where name.hasSuffix(pair) { return pair }
        guard MLBTeams.byNormalizedName[name.lowercased()] != nil else { return name }
        return name.split(separator: " ").last.map(String.init) ?? name
    }
}

extension View {
    /// Widget titles and every pick share this one style.
    func mlbPickText() -> some View {
        font(.system(size: 22, weight: .bold))
            .tracking(-0.5)
            .foregroundStyle(Color.appTextPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct MLBTeamRef: Hashable {
    let logoUrl: String?
    let abbr: String
    let name: String
    var tint: Color { MLBMatchupStyle.tint(for: name.isEmpty ? abbr : name) }
    var nickname: String { name.isEmpty ? abbr : MLBMatchupStyle.nickname(name) }

    func logo(_ size: CGFloat) -> MLBTeamLogo {
        MLBTeamLogo(logoUrl: logoUrl, abbrev: abbr, name: name, size: size)
    }
}

/// Copy behind a widget's info button.
struct MLBInfoTopic {
    struct Note: Hashable {
        let heading: String
        let body: String
        init(_ heading: String, _ body: String) {
            self.heading = heading
            self.body = body
        }
    }
    let title: String
    let summary: String
    let notes: [Note]
    init(_ title: String, _ summary: String, _ notes: Note...) {
        self.title = title
        self.summary = summary
        self.notes = notes
    }
}

struct MLBInfoButton: View {
    let topic: MLBInfoTopic
    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.appTextSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Full 44pt target without growing the title row or shifting the glyph
        // away from the page margin.
        .padding(.vertical, -9)
        .padding(.trailing, -12)
        .accessibilityLabel("About \(topic.title)")
        .sheet(isPresented: $isPresented) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        Text(topic.summary)
                            .font(.body)
                            .foregroundStyle(Color.appTextPrimary)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.appTextPrimary.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        ForEach(topic.notes, id: \.self) { note in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(note.heading).font(.headline).foregroundStyle(Color.appTextPrimary)
                                Text(note.body).font(.body).foregroundStyle(Color.appTextSecondary)
                            }
                        }
                    }
                    .padding(21)
                }
                .navigationTitle(topic.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Close", systemImage: "xmark") { isPresented = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

/// Always-open matchup section: title, explainer, content, divider.
struct MLBMatchupWidget<Content: View>: View {
    let title: String
    let info: MLBInfoTopic
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 8) {
                Text(title).mlbPickText().accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                MLBInfoButton(topic: info)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .matchupSurface()
    }
}

// MARK: - Strength

enum MLBPickStrength: Int {
    case slim = 1, light, medium, strong

    /// Edges in percentage points, on the same cut-offs as the accuracy buckets.
    static func moneyline(edge: Double?) -> Self { tier(edge, 2, 4, 7) }
    /// Runs between the market line and the projection, in the pick's favor.
    static func total(gap: Double?) -> Self { tier(gap, 0.5, 1.0, 1.5) }

    private static func tier(_ value: Double?, _ light: Double, _ medium: Double, _ strong: Double) -> Self {
        guard let value, value.isFinite else { return .slim }
        if value >= strong { return .strong }
        if value >= medium { return .medium }
        return value >= light ? .light : .slim
    }

    var label: String {
        switch self {
        case .slim: "Slim"
        case .light: "Light"
        case .medium: "Medium"
        case .strong: "Strong"
        }
    }
}

struct MLBStrengthBars: View {
    let strength: MLBPickStrength

    var body: some View {
        VStack(spacing: 5) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(1...4, id: \.self) { index in
                    Capsule()
                        .fill(index <= strength.rawValue ? MLBMatchupStyle.green : Color.appTextPrimary.opacity(0.16))
                        .frame(width: 5, height: 6 + CGFloat(index) * 4)
                }
            }
            Text(strength.label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(strength == .slim ? Color.appTextSecondary : MLBMatchupStyle.green)
        }
        .frame(width: 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(strength.label) lean")
    }
}

// MARK: - Vegas vs WagerProof rail

/// Both markers sit at their true position on the axis. Captions separate to
/// stay readable and leader lines tie them back to the dots.
struct MLBMarkerRail: View {
    struct Marker {
        let position: Double
        let label: String
    }
    let vegas: Marker?
    let model: Marker
    let team: MLBTeamRef?
    let tint: Color
    let axis: (leading: String, middle: String, trailing: String)

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let half = min(76, width * 0.24)
            let modelX = clamp(model.position) * width
            let vegasX = vegas.map { clamp($0.position) * width }
            let low = min(modelX, vegasX ?? modelX)
            let high = max(modelX, vegasX ?? modelX)
            let center = min(width - 2 * half, max(2 * half, (low + high) / 2))
            let left = max(half, min(low, center - half))
            let right = min(width - half, max(high, center + half))
            let vegasLeads = (vegasX ?? modelX) <= modelX
            let modelCaptionX = vegas == nil ? min(width - half, max(half, modelX)) : (vegasLeads ? right : left)
            // Near-equal numbers keep exact x positions, so stagger vertically.
            let stagger: CGFloat = vegas != nil && high - low < 14 ? 6 : 0

            ZStack(alignment: .topLeading) {
                caption("WagerProof", model.label, color: MLBMatchupStyle.green)
                    .frame(width: half * 2)
                    .position(x: modelCaptionX, y: 22)
                leader(from: modelCaptionX, to: modelX)
                Capsule().fill(Color.appTextPrimary.opacity(0.16))
                    .frame(width: width, height: 6)
                    .position(x: width / 2, y: 66)
                Rectangle().fill(Color.appTextSecondary)
                    .frame(width: 1, height: 14)
                    .position(x: width / 2, y: 66)
                if let vegas, let vegasX {
                    let vegasCaptionX = vegasLeads ? left : right
                    caption("Vegas", vegas.label, color: Color.appTextPrimary)
                        .frame(width: half * 2)
                        .position(x: vegasCaptionX, y: 22)
                    leader(from: vegasCaptionX, to: vegasX)
                    Capsule()
                        .fill(LinearGradient(
                            colors: [tint.opacity(0.3), tint],
                            startPoint: vegasLeads ? .leading : .trailing,
                            endPoint: vegasLeads ? .trailing : .leading
                        ))
                        .frame(width: max(high - low, 2), height: 8)
                        .position(x: (low + high) / 2, y: 66)
                    Circle().fill(Color.appSurface)
                        .stroke(Color.appTextPrimary, lineWidth: 2)
                        .frame(width: 12, height: 12)
                        .position(x: vegasX, y: 66 + stagger)
                }
                Circle().fill(MLBMatchupStyle.green)
                    .stroke(Color.appSurface, lineWidth: 1.5)
                    .frame(width: 13, height: 13)
                    .position(x: modelX, y: 66 - stagger)
                HStack {
                    Text(axis.leading)
                    Spacer()
                    Text(axis.trailing)
                }
                .overlay { Text(axis.middle) }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.appTextSecondary)
                .frame(width: width)
                .position(x: width / 2, y: 90)
            }
        }
        .frame(height: 100)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([vegas.map { "Vegas \($0.label)" }, "WagerProof \(model.label)"].compactMap { $0 }.joined(separator: ", "))
    }

    private func clamp(_ value: Double) -> CGFloat {
        value.isFinite ? CGFloat(min(0.98, max(0.02, value))) : 0.5
    }

    private func caption(_ title: String, _ value: String, color: Color) -> some View {
        VStack(spacing: 3) {
            MatchupMarkerLabel(model: title == "WagerProof").font(.system(size: 12, weight: .medium))
            HStack(spacing: 5) {
                if let team { team.logo(20) }
                Text(value).font(.system(size: 17, weight: .bold)).monospacedDigit()
            }
        }
        .foregroundStyle(color)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func leader(from top: CGFloat, to bottom: CGFloat) -> some View {
        Path { path in
            path.move(to: CGPoint(x: top, y: 46))
            path.addLine(to: CGPoint(x: bottom, y: 60))
        }
        .stroke(Color.appTextSecondary.opacity(0.6), lineWidth: 1)
    }
}

// MARK: - Split pie

/// Share of bets or money, with the majority side's mark on its own slice.
struct MLBSplitPie<Mark: View>: View {
    let title: String
    let percent: Double
    let tint: Color
    var size: CGFloat = 62
    @ViewBuilder let mark: () -> Mark

    private struct Slice: Shape {
        let fraction: Double
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let center = CGPoint(x: rect.midX, y: rect.midY)
            path.move(to: center)
            path.addArc(center: center, radius: rect.width / 2, startAngle: .degrees(-90),
                        endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
            path.closeSubpath()
            return path
        }
    }

    var body: some View {
        let share = min(1, max(0, percent / 100))
        let middle = (-90 + 180 * share) * .pi / 180
        // A full circle has no slice to sit on, so ease the mark to the center.
        let reach = size * 0.27 * min(1, 2 * (1 - share) + 0.25)
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(Color.appTextPrimary.opacity(0.16))
                Slice(fraction: share).fill(tint)
                mark().offset(x: cos(middle) * reach, y: sin(middle) * reach)
            }
            .frame(width: size, height: size)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(Int(percent.rounded()))%")
                    .font(.system(size: 17, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.appTextPrimary)
                Text(title).font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Int(percent.rounded())) percent \(title)")
    }
}

/// Label on the left, evidence on the right.
struct MLBRecordRow: View {
    let team: MLBTeamRef?
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            if let team {
                team.logo(24)
            } else {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(MLBMatchupStyle.green)
                    .frame(width: 24, height: 24)
            }
            Text(label).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Color.appTextPrimary)
        }
        .accessibilityElement(children: .combine)
    }
}
