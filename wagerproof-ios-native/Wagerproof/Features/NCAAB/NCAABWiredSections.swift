import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

// Building blocks for the NCAAB matchup page. The page itself lives in
// `Sheets/NCAABGameBottomSheet.swift`.

enum NCAABMatchupStyle {
    static let mint = Color(hex: 0x6CE5AC)
    static let red = Color(hex: 0xFF928F)
    static let amber = Color(hex: 0xF0BD73)
    /// Widget titles and every pick share this one size and weight.
    static let title: Font = .system(size: 22, weight: .bold)

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }

    /// School colors can be near-black, so lift them before drawing on the canvas.
    static func ink(_ pair: TeamColorPair) -> Color { pair.primary.mix(with: .white, by: 0.22) }
}

/// Copy for one info button.
struct NCAABGuide: Identifiable {
    struct Note { let heading: String; let text: String }
    let id: String
    let title: String
    let lead: String
    let text: String
    var notes: [Note] = []
}

struct NCAABGuideSheet: View {
    let guide: NCAABGuide
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text(guide.title).font(NCAABMatchupStyle.title)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close explanation")
                }
                note(guide.lead, guide.text)
                ForEach(Array(guide.notes.enumerated()), id: \.offset) { _, item in
                    note(item.heading, item.text)
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func note(_ heading: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading).font(.system(size: 17, weight: .semibold))
            Text(text).font(.system(size: 15)).lineSpacing(3).foregroundStyle(Color.appTextSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct NCAABInfoButton: View {
    let guide: NCAABGuide
    let open: (NCAABGuide) -> Void

    var body: some View {
        Button { open(guide) } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 18))
                .foregroundStyle(Color.appTextSecondary)
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Explain \(guide.title)")
    }
}

/// Always-open widget: title, info button, content, divider.
struct NCAABMatchupSection<Content: View>: View {
    let title: String
    var period: String? = nil
    let guide: NCAABGuide
    let open: (NCAABGuide) -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    if let period {
                        Text(period).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.appTextSecondary)
                    }
                    Text(title).font(NCAABMatchupStyle.title).tracking(-0.6)
                        .foregroundStyle(Color.appTextPrimary)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 8)
                NCAABInfoButton(guide: guide, open: open)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .matchupSurface()
    }
}

enum NCAABLean: Int {
    case slim, light, medium, strong

    /// Total and moneyline cutoffs come from `EdgeScale.ncaab`, which is still
    /// an estimate. Moneyline edges are percentage points of win probability.
    init(edge: Double, kind: NCAABMatchupPick.Kind, half: Bool = false) {
        let scale = EdgeScale.ncaab
        let cuts: [Double]
        switch kind {
        case .spread: cuts = [2, 3.5, 5]
        case .total: cuts = [scale.totalLean, (scale.totalLean + scale.totalStrong) / 2, scale.totalStrong]
        case .moneyline: cuts = [scale.moneylineLean, (scale.moneylineLean + scale.moneylineStrong) / 2, scale.moneylineStrong]
        }
        // A half has about half the points, so its gaps are about half the size.
        let factor = half ? 0.5 : 1
        self = NCAABLean(rawValue: cuts.filter { edge >= $0 * factor }.count) ?? .slim
    }

    var label: String { ["Slim", "Light", "Medium", "Strong"][rawValue] }
}

struct NCAABLeanMeter: View {
    let lean: NCAABLean

    var body: some View {
        HStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule().fill(Color.secondary.opacity(0.3))
                        .overlay(alignment: .bottom) {
                            if index < lean.rawValue {
                                Capsule().fill(NCAABMatchupStyle.mint)
                            } else if lean == .slim && index == 0 {
                                // Slim half-fills the first bar.
                                Rectangle().fill(NCAABMatchupStyle.mint).frame(height: 4)
                            }
                        }
                        .clipShape(Capsule())
                        .frame(width: 4, height: CGFloat(8 + index * 4))
                }
            }
            Text(lean.label).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.appTextPrimary.opacity(0.8))
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lean.label) lean")
    }
}

/// One market projection, oriented to the side the model favors.
struct NCAABMatchupPick: Identifiable {
    enum Kind { case spread, total, moneyline }
    let id: String
    let kind: Kind
    var half = false
    /// Set for spread and moneyline.
    var isHome: Bool? = nil
    /// Set for totals.
    var isOver: Bool? = nil
    /// The number after the team or direction, such as "+2.5" or "147.5".
    let line: String
    /// Rail positions. Spread uses home margin, moneyline uses percent.
    var market: Double? = nil
    var model: Double? = nil
    /// Nil when there is no market number to compare with.
    var lean: NCAABLean? = nil
    var edge: Double? = nil
}

/// Vegas and WagerProof placed at their true positions on one scale.
struct NCAABMatchupRail: View {
    struct Team { let name: String; let abbr: String; let logo: String?; let colors: TeamColorPair }
    let pick: NCAABMatchupPick
    let market: Double
    let model: Double
    let away: Team
    let home: Team

    private var spread: Bool { pick.kind == .spread }
    private var probability: Bool { pick.kind == .moneyline }

    private func caption(_ value: Double) -> String {
        if probability { return NCAABMatchupStyle.number(value) + "%" }
        if !spread { return NCAABMatchupStyle.number(value) }
        if abs(value) < 0.05 { return "Tie" }
        return (value > 0 ? home : away).abbr + " by " + NCAABMatchupStyle.number(abs(value))
    }

    private func marker(_ value: Double, wagerproof: Bool) -> some View {
        VStack(spacing: 4) {
            MatchupMarkerLabel(model: wagerproof).font(.system(size: 12, weight: .medium))

            HStack(spacing: 5) {
                if let team = logoTeam(value) {
                    GameCardTeamAvatar(teamName: team.name, sport: "ncaab", size: 20, colors: team.colors, logoURL: team.logo)
                }
                Text(caption(value)).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(wagerproof ? NCAABMatchupStyle.mint : Color.appTextPrimary)
    }

    private func logoTeam(_ value: Double) -> Team? {
        if spread { return abs(value) < 0.05 ? nil : (value > 0 ? home : away) }
        if probability { return pick.isHome == true ? home : away }
        return nil
    }

    private var gradient: [Color] {
        guard let isHome = pick.isHome else { return [NCAABMatchupStyle.mint.opacity(0.35), NCAABMatchupStyle.mint] }
        let ink = NCAABMatchupStyle.ink((isHome ? home : away).colors)
        return [ink.opacity(0.4), ink]
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let mid = spread ? 0.0 : probability ? 50.0 : ((market + model) / 10).rounded() * 5
            let distance = max(abs(market - mid), abs(model - mid))
            let radius = spread ? max(6, ceil(distance + 2))
                : probability ? (distance > 28 ? 50.0 : 30.0)
                : max(10, ceil((distance + 1) / 5) * 5)
            let x = width * (0.5 + (market - mid) / (2 * radius))
            let y = width * (0.5 + (model - mid) / (2 * radius))
            // Labels are pushed apart; the dots never move off their values.
            let half = min(75.0, width * 0.24)
            let center = min(width - 2 * half, max(2 * half, (x + y) / 2))
            let left = max(half, min(min(x, y), center - half))
            let right = min(width - half, max(max(x, y), center + half))
            let stagger: CGFloat = abs(x - y) < 14 ? 6 : 0
            ZStack(alignment: .topLeading) {
                marker(market, wagerproof: false).frame(width: half * 2).position(x: x <= y ? left : right, y: 22)
                marker(model, wagerproof: true).frame(width: half * 2).position(x: x <= y ? right : left, y: 22)
                Path { path in
                    path.move(to: CGPoint(x: left, y: 46))
                    path.addLine(to: CGPoint(x: min(x, y), y: 61))
                    path.move(to: CGPoint(x: right, y: 46))
                    path.addLine(to: CGPoint(x: max(x, y), y: 61))
                }
                .stroke(.secondary.opacity(0.6))
                Capsule().fill(.secondary.opacity(0.25)).frame(height: 6).offset(y: 60)
                Capsule()
                    .fill(LinearGradient(colors: gradient, startPoint: x <= y ? .leading : .trailing, endPoint: x <= y ? .trailing : .leading))
                    .frame(width: abs(x - y), height: 7)
                    .offset(x: min(x, y), y: 59.5)
                Rectangle().fill(.secondary).frame(width: 1, height: 12).position(x: width / 2, y: 63)
                Circle().fill(Color.appSurface).stroke(Color.appTextPrimary, lineWidth: 2)
                    .frame(width: 11, height: 11).position(x: x, y: 63 + stagger)
                Circle().fill(NCAABMatchupStyle.mint).stroke(Color.appSurface, lineWidth: 1)
                    .frame(width: 11, height: 11).position(x: y, y: 63 - stagger)
                HStack {
                    Text(caption(mid - radius))
                    Spacer()
                    Text(caption(mid + radius))
                }
                .overlay { Text(caption(mid)) }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .offset(y: 78)
            }
        }
        .frame(height: 94)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vegas \(caption(market)). WagerProof \(caption(model)).")
    }
}

/// Two-slice pie with the bigger side's logo sitting on its slice.
struct NCAABPublicPie: View {
    let label: String
    /// Percent on the away team.
    let awayShare: Double
    let away: NCAABMatchupRail.Team
    let home: NCAABMatchupRail.Team
    private let size: CGFloat = 54

    var body: some View {
        let majority: NCAABMatchupRail.Team? = awayShare == 50 ? nil : (awayShare > 50 ? away : home)
        // Slices start at twelve o'clock, away first, clockwise.
        let turn = awayShare > 50 ? awayShare / 200 : (awayShare + 100) / 200
        let angle = turn * 2 * .pi - .pi / 2
        let shown = Int(awayShare.rounded())
        HStack(spacing: 11) {
            ZStack {
                Circle().fill(NCAABMatchupStyle.ink(home.colors))
                NCAABPieSlice(fraction: awayShare / 100).fill(NCAABMatchupStyle.ink(away.colors))
                NCAABPieSlice(fraction: awayShare / 100).stroke(Color.appSurface, lineWidth: 1.5)
                if let majority {
                    GameCardTeamAvatar(teamName: majority.name, sport: "ncaab", size: 25, colors: majority.colors, logoURL: majority.logo)
                        .offset(x: cos(angle) * size * 0.23, y: sin(angle) * size * 0.23)
                }
            }
            .frame(width: size, height: size)
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.system(size: 13)).foregroundStyle(Color.appTextSecondary)
                Text("\(away.abbr) \(shown)%")
                Text("\(home.abbr) \(100 - shown)%")
            }
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(away.name) \(shown) percent, \(home.name) \(100 - shown) percent")
    }
}

private struct NCAABPieSlice: Shape {
    let fraction: Double
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.move(to: center)
        path.addArc(center: center, radius: rect.width / 2, startAngle: .degrees(-90),
                    endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// One market of public betting, always in this page's away/home order.
struct NCAABPublicSplit {
    let market: PublicMarket
    /// Totals use away for the over and home for the under, as the board does.
    let betsAway: Double
    let betsHome: Double
    let moneyAway: Double?
    let moneyHome: Double?
    let openAway: Double?
    let nowAway: Double?
    let openHome: Double?
    let nowHome: Double?
    let towardAway: Bool?

    /// Neutral-site games can list the teams the other way round.
    init(_ read: PublicMarketRead, flipped: Bool) {
        let swap = flipped && read.market != .total
        market = read.market
        betsAway = swap ? read.betsHome : read.betsAway
        betsHome = swap ? read.betsAway : read.betsHome
        // The read stores 0 and 0 when the money split is missing.
        let hasMoney = read.moneyAway + read.moneyHome > 0
        moneyAway = hasMoney ? (swap ? read.moneyHome : read.moneyAway) : nil
        moneyHome = hasMoney ? (swap ? read.moneyAway : read.moneyHome) : nil
        openAway = swap ? read.homeOpen : read.open
        nowAway = swap ? read.homeCurrent : read.current
        openHome = swap ? read.open : read.homeOpen
        nowHome = swap ? read.current : read.homeCurrent
        towardAway = read.movedToward.map { ($0 == .away) != swap }
    }
}

@MainActor
enum NCAABPublicMatch {
    static func splits(in board: [PublicBettingGame], game: NCAABGame) -> [PublicMarket: NCAABPublicSplit] {
        guard let match = PublicGameMatch.find(in: board, sport: "ncaab", away: game.awayTeam, home: game.homeTeam, date: game.gameDate)
        else { return [:] }
        let direct = overlap(match.away, game.awayTeam) + overlap(match.home, game.homeTeam)
        let swapped = overlap(match.away, game.homeTeam) + overlap(match.home, game.awayTeam)
        return match.reads.mapValues { NCAABPublicSplit($0, flipped: swapped > direct) }
    }

    private static func overlap(_ a: String, _ b: String) -> Double {
        func words(_ raw: String) -> Set<Substring> {
            Set(raw.lowercased().replacingOccurrences(of: ".", with: "").split(separator: " "))
        }
        let left = words(a), right = words(b)
        return left.isEmpty || right.isEmpty ? 0 : Double(left.intersection(right).count) / Double(left.union(right).count)
    }
}

/// A past meeting, confirmed by both teams' game logs.
struct NCAABMeeting: Identifiable {
    let id: String
    let date: String
    let away: Int
    let home: Int
    let total: String?

    /// Logs name opponents in a different style from the slate, so pair the two
    /// logs on date and mirrored score instead of on names.
    static func find(away: NCAABTrendRow?, home: NCAABTrendRow?) -> [NCAABMeeting] {
        guard let away, let home else { return [] }
        return away.gameLog.enumerated().compactMap { index, row in
            guard let date = row.date, let us = row.ptsFor, let them = row.ptsAgainst,
                  home.gameLog.contains(where: {
                      $0.date?.prefix(10) == date.prefix(10) && $0.ptsFor == them && $0.ptsAgainst == us
                  }) else { return nil }
            return NCAABMeeting(id: "\(date)-\(index)", date: date, away: us, home: them, total: row.ou)
        }
        .sorted { $0.date > $1.date }
    }
}

struct NCAABSignalsIndex: View {
    let rows: [NCAABCatalogLine]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    Text("Every college basketball read, with its back-test and this season.")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.appTextSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if rows.isEmpty {
                        Text("No signals are on file yet.")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.appTextSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top) {
                                Text(row.name)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Color.appTextPrimary)
                                Spacer(minLength: 8)
                                Text(row.active ? "ACTIVE" : "TRACKING")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(row.active ? Color.white : Color.appTextSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(row.active ? Color(red: 0.02, green: 0.59, blue: 0.41) : Color.appTextPrimary.opacity(0.08), in: Capsule())
                            }
                            if !row.market.isEmpty {
                                Text(row.market.uppercased())
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.appTextMuted)
                            }
                            if !row.oneLiner.isEmpty {
                                Text(row.oneLiner)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Color.appTextPrimary)
                            }
                            if !row.record.isEmpty {
                                Text(row.record).font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                            }
                            if !row.seasonRecord.isEmpty {
                                Text(row.seasonRecord).font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
                .padding(16)
            }
            .background(Color.appSurface)
            .navigationTitle("College signals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
