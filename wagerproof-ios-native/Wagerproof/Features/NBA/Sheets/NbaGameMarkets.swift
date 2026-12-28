import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

// Building blocks for the NBA matchup page. Everything here is plain layout:
// `NBAGameBottomSheet` owns the data and decides what each market says.

enum NBAMatchupStyle {
    static let mint = Color(hex: 0x6CE5AC)
    static let coral = Color(hex: 0xFF928F)
    static let gold = Color(hex: 0xEBC088)

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    static func nickname(_ team: String) -> String {
        let parts = TeamInitials.parts(of: team)
        return parts.name.isEmpty ? parts.city : parts.name
    }

    /// Navy and black team colors vanish on the dark canvas without a lift.
    static func ink(_ team: String) -> Color {
        NBATeams.colorPair(for: team).primary.mix(with: .white, by: 0.22)
    }
}

extension View {
    /// Titles and picks share one type style on this page.
    func nbaHeading() -> some View {
        font(.system(size: 22, weight: .bold)).tracking(-0.6).foregroundStyle(Color.appTextPrimary)
    }
}

/// Copy for one widget's explanatory sheet.
struct NBAHelp: Identifiable {
    let title: String
    let lead: String
    let intro: String
    var notes: [(heading: String, text: String)] = []
    var id: String { title + lead }
}

struct NBAHelpSheet: View {
    let help: NBAHelp

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(help.title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                note(help.lead, help.intro, lead: true)
                ForEach(help.notes, id: \.heading) { note($0.heading, $0.text, lead: false) }
            }
            .padding(.horizontal, 22).padding(.top, 30).padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func note(_ heading: String, _ text: String, lead: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(heading).font(.system(size: lead ? 22 : 17, weight: lead ? .bold : .semibold))
            Text(text).font(.system(size: 16)).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct NBAInfoButton: View {
    let help: NBAHelp
    let open: (NBAHelp) -> Void

    var body: some View {
        Button { open(help) } label: {
            Image(systemName: "info.circle").font(.system(size: 18)).foregroundStyle(.secondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, -13)
        .accessibilityLabel("Explain \(help.title.lowercased())")
    }
}

/// Always-open widget: title, info button, content, hairline.
struct NBAWidget<Content: View>: View {
    let title: String
    let help: NBAHelp
    let open: (NBAHelp) -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(title).nbaHeading().accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                NBAInfoButton(help: help, open: open)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .matchupSurface()
    }
}

// MARK: - Markets

enum NBALean: Int {
    case slim, light, medium, strong

    var label: String { ["Slim", "Light", "Medium", "Strong"][rawValue] }

    /// `cuts` are the smallest gaps that count as light, medium and strong.
    init(gap: Double, cuts: [Double]) {
        self = NBALean(rawValue: cuts.filter { gap >= $0 }.count) ?? .slim
    }
}

/// One projection, resolved once so the summary row, the market widget and the
/// help sheet can't disagree about the pick.
struct NBAMarketPick: Identifiable {
    enum Kind { case spread, total, moneyline }

    let id: String
    let kind: Kind
    let title: String
    var period: String? = nil
    /// Set on spreads and moneylines, nil on totals.
    var team: String? = nil
    var over: Bool = false
    let pick: String
    /// Spread values are HOME margins, totals are points, moneylines are win rates.
    let market: Double?
    let model: Double?
    let lean: NBALean
    /// The model publishes the number but does not back it as a bet.
    var tracking: Bool = false
    var note: String? = nil
}

struct NBALeanMeter: View {
    let pick: NBAMarketPick

    var body: some View {
        if pick.tracking {
            Text("Tracking").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
        } else {
            HStack(spacing: 6) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(1...3, id: \.self) { bar($0) }
                }
                Text(pick.lean.label).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(pick.lean.label) lean")
        }
    }

    private func bar(_ index: Int) -> some View {
        let height = CGFloat(4 + index * 4)
        // A slim lean still fills half the first bar, so it never reads as no pick.
        let share = index <= pick.lean.rawValue ? 1 : (index == 1 ? 0.5 : 0)
        return RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.28))
            .overlay(alignment: .bottom) { Rectangle().fill(NBAMatchupStyle.mint).frame(height: height * share) }
            .clipShape(RoundedRectangle(cornerRadius: 1.5))
            .frame(width: 5, height: height)
    }
}

/// True-position market and model markers. Labels slide apart when the numbers
/// are close; the dots never do.
struct NBARail: View {
    let pick: NBAMarketPick
    let market: Double
    let model: Double
    let away: String
    let home: String

    private var spread: Bool { pick.kind == .spread }
    private var percent: Bool { pick.kind == .moneyline }

    private func side(_ value: Double) -> String? { value == 0 ? nil : (value > 0 ? home : away) }

    private func caption(_ value: Double) -> String {
        let text = NBAMatchupStyle.number(abs(value))
        if percent { return text + "%" }
        guard spread else { return text }
        guard let team = side(value) else { return "Tie" }
        return "\(NBATeams.abbreviation(for: team)) by \(text)"
    }

    private var middle: Double {
        spread ? 0 : percent ? 50 : ((market + model) / 10).rounded() * 5
    }

    private var radius: Double {
        let reach = max(abs(market - middle), abs(model - middle))
        if spread { return max(8, (reach + 2).rounded(.up)) }
        if percent { return reach > 30 ? 50 : 30 }
        return max(10, ((reach + 1) / 5).rounded(.up) * 5)
    }

    /// Runs from the market's favorite to the model's, so a flipped favorite
    /// shows as a change of color.
    private var gradient: [Color] {
        if spread {
            let from = side(market) ?? side(model) ?? home
            let to = side(model) ?? from
            return [NBAMatchupStyle.ink(from).opacity(from == to ? 0.45 : 1), NBAMatchupStyle.ink(to)]
        }
        if let team = pick.team { return [NBAMatchupStyle.ink(team).opacity(0.45), NBAMatchupStyle.ink(team)] }
        return [NBAMatchupStyle.mint.opacity(0.45), NBAMatchupStyle.mint]
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let x = place(market, width)
            let y = place(model, width)
            let labels = labelCenters(min(x, y), max(x, y), width)
            let close: CGFloat = abs(x - y) < 14 ? 6 : 0
            ZStack(alignment: .topLeading) {
                marker(market, wagerProof: false).frame(width: labels.half * 2)
                    .position(x: x <= y ? labels.left : labels.right, y: 22)
                marker(model, wagerProof: true).frame(width: labels.half * 2)
                    .position(x: x <= y ? labels.right : labels.left, y: 22)
                Path { path in
                    path.move(to: CGPoint(x: labels.left, y: 46))
                    path.addLine(to: CGPoint(x: min(x, y), y: 60))
                    path.move(to: CGPoint(x: labels.right, y: 46))
                    path.addLine(to: CGPoint(x: max(x, y), y: 60))
                }.stroke(Color.secondary.opacity(0.55))
                Capsule().fill(Color.secondary.opacity(0.22)).frame(width: width, height: 6).position(x: width / 2, y: 66)
                Capsule()
                    .fill(LinearGradient(colors: gradient, startPoint: x <= y ? .leading : .trailing, endPoint: x <= y ? .trailing : .leading))
                    .frame(width: abs(x - y), height: 7).position(x: (x + y) / 2, y: 66)
                Rectangle().fill(Color.secondary).frame(width: 1, height: 12).position(x: width / 2, y: 66)
                Circle().fill(Color.white).stroke(Color.black.opacity(0.6), lineWidth: 1)
                    .frame(width: 11, height: 11).position(x: x, y: 66 + close)
                Circle().fill(NBAMatchupStyle.mint).stroke(Color.black.opacity(0.6), lineWidth: 1)
                    .frame(width: 11, height: 11).position(x: y, y: 66 - close)
                HStack {
                    Text(caption(middle - radius))
                    Spacer()
                    Text(caption(middle + radius))
                }
                .overlay { Text(caption(middle)) }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: width).position(x: width / 2, y: 90)
            }
        }
        .frame(height: 100)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vegas \(caption(market)). WagerProof \(caption(model)).")
    }

    private func place(_ value: Double, _ width: CGFloat) -> CGFloat {
        let raw = 0.5 + (value - middle) / (2 * radius)
        return width * CGFloat(min(0.98, max(0.02, raw)))
    }

    private func labelCenters(_ low: CGFloat, _ high: CGFloat, _ width: CGFloat) -> (left: CGFloat, right: CGFloat, half: CGFloat) {
        let half = min(75, width * 0.24)
        var left = low, right = high
        if right - left < half * 2 {
            let mid = (low + high) / 2
            left = mid - half
            right = mid + half
        }
        left = max(half, left)
        right = min(width - half, max(right, left + half * 2))
        return (min(left, right - half * 2), right, half)
    }

    private func marker(_ value: Double, wagerProof: Bool) -> some View {
        VStack(spacing: 4) {
            MatchupMarkerLabel(model: wagerProof).font(.system(size: 12, weight: .medium))

            HStack(spacing: 5) {
                if spread, let team = side(value) {
                    GameCardTeamAvatar(teamName: team, sport: "nba", size: 20, colors: NBATeams.colorPair(for: team))
                }
                Text(caption(value)).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(wagerProof ? NBAMatchupStyle.mint : Color.appTextPrimary)
            }
        }
    }
}

// MARK: - Shares and movement

/// Two-slice pie with the leading team's logo centered in its own slice.
struct NBASharePie: View {
    let awayShare: Double
    let away: String
    let home: String
    var size: CGFloat = 46

    var body: some View {
        let share = min(1, max(0, awayShare / 100))
        let awayLeads = share >= 0.5
        let lead = awayLeads ? share : 1 - share
        // Centroid of the leading slice, measured from the center of the pie.
        let half = Double.pi * lead
        let distance = lead >= 0.999 ? 0 : Double(size) / 2 * 2 * sin(half) / (3 * half)
        let angle = awayLeads ? half : 2 * Double.pi - half
        ZStack {
            Circle().fill(NBAMatchupStyle.ink(home))
            NBASlice(share: share).fill(NBAMatchupStyle.ink(away))
            NBASlice(share: share).stroke(Color.appSurface, lineWidth: 1.5)
            if share != 0.5 {
                let team = awayLeads ? away : home
                GameCardTeamAvatar(teamName: team, sport: "nba", size: size * 0.5, colors: NBATeams.colorPair(for: team), showsTeamRing: false)
                    .offset(x: distance * sin(angle), y: -distance * cos(angle))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct NBASlice: Shape {
    let share: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: center)
        path.addArc(center: center, radius: rect.width / 2, startAngle: .degrees(-90),
                    endAngle: .degrees(-90 + 360 * share), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// A market's move from open, in words and color.
struct NBAMove: Identifiable {
    let title: String
    let numbers: String
    /// nil when the line sits where it opened.
    let direction: String?
    let rising: Bool
    var id: String { title }
}

struct NBAMoveLabel: View {
    let move: NBAMove

    var body: some View {
        if let direction = move.direction {
            HStack(spacing: 6) {
                Image(systemName: move.rising ? "arrow.up" : "arrow.down").font(.system(size: 13, weight: .bold))
                Text(direction)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(move.rising ? NBAMatchupStyle.mint : NBAMatchupStyle.coral)
        } else {
            Text("No change").font(.system(size: 15)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Player props

struct NBAMatchupProps: View {
    let rows: [NbaSlateProp]
    let defs: [String: NbaPropDef]
    let onOpen: (NbaSlateProp) -> Void
    @State private var selectedID: String?

    /// Up to three players, one market each. Flagged props come first.
    static func featured(_ rows: [NbaSlateProp]) -> [NbaSlateProp] {
        let usable = rows.filter { !$0.isOut && $0.line != nil && !$0.recentGames.isEmpty }
        let ordered = usable.filter { !$0.flags.isEmpty }
            + usable.filter { $0.flags.isEmpty && $0.market == "player_points" }
            + usable.filter { $0.flags.isEmpty && $0.market != "player_points" }
        var seen = Set<String>()
        return Array(ordered.filter { seen.insert($0.athleteId).inserted }.prefix(3))
    }

    var body: some View {
        let players = Self.featured(rows)
        if let row = players.first(where: { $0.id == selectedID }) ?? players.first {
            VStack(alignment: .leading, spacing: 20) {
                if players.count > 1 {
                    HStack(spacing: 4) {
                        ForEach(players) { player in tab(player, selected: player.id == row.id) }
                    }
                    .padding(3).background(Color.secondary.opacity(0.14), in: Capsule())
                }
                detail(row)
            }
        }
    }

    private func tab(_ row: NbaSlateProp, selected: Bool) -> some View {
        Button { selectedID = row.id } label: {
            HStack(spacing: 6) {
                if let team = row.team { crest(team, 22) }
                Text(row.playerName?.split(separator: " ").last.map(String.init) ?? "Player")
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(selected ? Color.appSurface : Color.appTextPrimary)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(selected ? Color.appTextPrimary : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(row.playerName ?? "Player")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func crest(_ team: String, _ size: CGFloat) -> some View {
        GameCardTeamAvatar(teamName: team, sport: "nba", size: size, colors: NBATeams.colorPair(for: team))
    }

    @ViewBuilder
    private func detail(_ row: NbaSlateProp) -> some View {
        let form = NbaPropCopy.recentForm(row, limit: 5)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.playerName ?? "Player").font(.system(size: 17, weight: .semibold))
                Text([row.position, row.team].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Text("\(form.hits)/\(form.games) over").font(.system(size: 14, weight: .semibold))
            }
            Text("\(row.marketLabel ?? "Prop") \(NbaPropCopy.formatNumber(row.line))")
                .font(.system(size: 14)).foregroundStyle(.secondary)
        }
        if NbaPropCopy.pickSide(row, defs: defs) != nil {
            Text(NbaPropCopy.pickLabel(row, defs: defs)).nbaHeading()
        }
        NBAPropBars(bars: form.bars, line: row.line ?? 0)
        HStack {
            price("Over", row.overPrice)
            Spacer()
            price("Under", row.underPrice)
        }
        Button { onOpen(row) } label: {
            HStack {
                Text("All props and history")
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .font(.system(size: 15, weight: .medium)).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func price(_ side: String, _ value: Double?) -> some View {
        HStack(spacing: 6) {
            Text(side).foregroundStyle(.secondary)
            Text(NbaPropCopy.formatAmerican(value)).fontWeight(.semibold)
        }.font(.system(size: 15))
    }
}

private struct NBAPropBars: View {
    let bars: [NbaRecentBar]
    let line: Double

    var body: some View {
        let peak = max(bars.map(\.value).max() ?? line, line, 1)
        let plot: CGFloat = 110
        VStack(spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { _, bar in
                        VStack(spacing: 4) {
                            Text(NbaPropCopy.formatNumber(bar.value)).font(.system(size: 13, weight: .semibold))
                            UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5)
                                .fill(bar.cleared ? NBAMatchupStyle.mint : Color.secondary.opacity(0.5))
                                .frame(width: 28, height: max(2, CGFloat(bar.value / peak) * plot))
                        }.frame(maxWidth: .infinity)
                    }
                }.padding(.trailing, 36)
                HStack(spacing: 6) {
                    NBARule().stroke(NBAMatchupStyle.gold, style: StrokeStyle(lineWidth: 1, dash: [4, 3])).frame(height: 1)
                    Text(NbaPropCopy.formatNumber(line)).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NBAMatchupStyle.gold).frame(width: 30, alignment: .trailing)
                }
                .frame(height: 16).offset(y: 8 - CGFloat(line / peak) * plot)
            }
            .frame(height: plot + 24, alignment: .bottom)
            HStack(spacing: 0) {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, bar in
                    Text(bar.opponent ?? "–").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }.padding(.trailing, 36)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last \(bars.count) games: " + bars.map { NbaPropCopy.formatNumber($0.value) }.joined(separator: ", "))
    }
}

private struct NBARule: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

// MARK: - Parlay math

enum NBAParlayMath {
    static func decimal(_ american: Double) -> Double {
        american > 0 ? 1 + american / 100 : 1 + 100 / abs(american)
    }

    static func american(_ decimal: Double) -> Int {
        Int((decimal >= 2 ? (decimal - 1) * 100 : -100 / (decimal - 1)).rounded())
    }
}

/// Signals nested under one market. Amber when the flag disagrees with the model.
struct NbaAttachedSignals: View {
    let signals: [NBASlateSignal]
    let market: String
    var modelLikesHome: Bool? = nil
    var modelLikesOver: Bool? = nil
    var homeName: String = ""
    var awayName: String = ""
    var homeAbbr: String = ""
    var awayAbbr: String = ""
    @State private var selected: NBASlateSignal?

    private var ordered: [NBASlateSignal] {
        BasketballSignalMarket.supportingFirst(signals) { isCounter($0) }
    }

    var body: some View {
        if !ordered.isEmpty {
            VStack(spacing: 4) {
                ForEach(ordered) { signal in row(signal) }
            }
            .padding(.top, 14)
            .overlay(alignment: .top) { Divider() }
            .sheet(item: $selected) { signal in
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(signal.title).font(.system(size: 20, weight: .bold))
                            if let side = signal.side, !side.isEmpty {
                                Text(side).font(.system(size: 14, weight: .semibold))
                            }
                            if let definition = signal.definition {
                                Text(definition).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
                            }
                            record("Back-test", signal.recordText)
                            record("This season", signal.seasonRecordText)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .navigationTitle("Signal")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { selected = nil } } }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func isCounter(_ signal: NBASlateSignal) -> Bool {
        BasketballSignalMarket.contradicts(
            side: signal.side, market: market, modelLikesHome: modelLikesHome, modelLikesOver: modelLikesOver,
            homeName: homeName, awayName: awayName, homeAbbr: homeAbbr, awayAbbr: awayAbbr
        )
    }

    private func row(_ signal: NBASlateSignal) -> some View {
        let counter = isCounter(signal)
        let tint = counter ? NBAMatchupStyle.gold : NBAMatchupStyle.mint
        return Button { selected = signal } label: {
            HStack(spacing: 12) {
                Image(systemName: counter ? "arrow.up.right" : "checkmark").font(.system(size: 13, weight: .bold))
                    .foregroundStyle(tint).frame(width: 28, height: 28).background(tint.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(signal.title).font(.system(size: 15, weight: .medium))
                    Text(counter ? "Argues against this pick" : "Supports this pick")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let side = signal.side, !side.isEmpty {
                    Text(side).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.trailing)
                }
            }
            .frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the back-test")
    }

    private func record(_ title: String, _ text: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(Color.appTextSecondary)
            Text(text ?? "—").font(.system(size: 13))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
