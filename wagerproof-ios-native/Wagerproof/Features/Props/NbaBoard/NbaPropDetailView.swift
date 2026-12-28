import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

struct NbaPropDetailPage: View {
    let row: NbaSlateProp
    let store: NbaPropBoardStore
    @State private var selected: String
    #if DEBUG
    var samples: [NbaSlateProp]?
    #endif

    init(row: NbaSlateProp, store: NbaPropBoardStore) {
        self.row = row
        self.store = store
        _selected = State(initialValue: row.id)
    }

    private var rows: [NbaSlateProp] {
        #if DEBUG
        if let samples { return samples }
        #endif
        return store.rows
    }

    var body: some View {
        let siblings = NbaPropCopy.siblings(rows, of: row)
        let first = siblings.first { $0.id == row.id } ?? row
        let choices = [first] + siblings.filter { $0.id != row.id }
        let names = NbaPropCopy.athleteNames(rows)
        PropDetailPage(name: row.playerName ?? "Player", subtitle: (row.isOut ? "Out · " : "") + headerMeta,
                       team: NBATeams.colorPair(for: row.team ?? "").primary,
                       opponent: NBATeams.colorPair(for: row.opponent ?? "").primary,
                       markets: choices.map { PropMarketOption(id: $0.id, label: $0.marketLabel ?? $0.market ?? "Prop") },
                       selected: $selected) { size in
            NbaHeadshot(url: row.headshotURL, fallback: row.position ?? "NBA", size: size)
        } content: { key in
            if let market = choices.first(where: { $0.id == key }) {
                NbaMarketWidget(row: market, names: names, defs: store.defs)
            }
        }
    }

    private var headerMeta: String {
        let matchup = (row.team?.isEmpty == false && row.opponent?.isEmpty == false)
            ? "\(row.team!) vs \(row.opponent!)"
            : (row.game ?? "")
        return [row.position, matchup, tipLabel(row.commenceTime)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func tipLabel(_ iso: String?) -> String? {
        guard let iso else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        guard let date = fractional.date(from: iso) ?? plain.date(from: iso) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = TimeZone(identifier: "America/New_York")
        formatter.setLocalizedDateFormatFromTemplate("EEE MMM d jmm")
        return "\(formatter.string(from: date)) ET"
    }
}

private struct NbaMarketWidget: View {
    let row: NbaSlateProp
    let names: [String: String]
    let defs: [String: NbaPropDef]
    @State private var loadedID: String?
    @State private var currentBooks: [NbaBookQuote] = []
    private var books: [NbaBookQuote] { booksLoading ? [] : currentBooks }
    @State private var history: [NbaBookQuote] = []
    private var booksLoading: Bool { loadedID != row.id }

    @State private var requested = false
    private var form: NbaRecentForm { NbaPropCopy.recentForm(row) }
    private var last5: NbaRecentForm { NbaPropCopy.recentForm(row, limit: 5) }
    private var side: NbaPickSide? { NbaPropCopy.pickSide(row, defs: defs) }
    private var market: String { row.marketLabel ?? row.market ?? "Prop" }

    var body: some View {
        let prices = books.filter { $0.line == row.line }
        let over = NbaPropCopy.bestQuote(prices, side: .over)
        let under = NbaPropCopy.bestQuote(prices, side: .under)
        PropMarketWidget(label: market, values: form.bars.map(\.value), threshold: row.line, signals: row.flags.count,
                         canAdjust: !row.isOut,
                         overs: books.compactMap { PropLinePrice(line: $0.line, odds: $0.overOdds.flatMap { Int(exactly: $0.rounded()) }, book: $0.bookmaker) },
                         unders: books.compactMap { PropLinePrice(line: $0.line, odds: $0.underOdds.flatMap { Int(exactly: $0.rounded()) }, book: $0.bookmaker) }) { adjustment, scrubber in
            if !row.isOut {
                PropPrices(sport: .nba, player: row.playerName ?? "", playerID: row.athleteId,
                           gameID: row.gameKey, team: row.awayAbbr.flatMap { $0.isEmpty ? nil : $0 } ?? row.team ?? "",
                           opponent: row.homeAbbr.flatMap { $0.isEmpty ? nil : $0 } ?? row.opponent ?? "",
                           date: row.gameDate ?? "", time: row.commenceTime, market: row.market ?? "",
                           label: market, postedLine: row.line, adjustment: adjustment, scrubber: scrubber,
                           over: (over?.price ?? row.overPrice).flatMap { Int(exactly: $0.rounded()) },
                           under: (under?.price ?? row.underPrice).flatMap { Int(exactly: $0.rounded()) },
                           lean: side.map { $0 == .over ? .over : .under }, overBook: over?.book, underBook: under?.book)
            } else {
                Text(market + " · Out").matchupTitle()
            }
        } analysis: { _ in
            if !row.flags.isEmpty {
                PropSection(title: "Prop Signals", help: "These patterns come from the player’s current role, teammate availability and past games. Read each signal’s conditions before interpreting its record.") {
                    ForEach(row.flags, id: \.self) { key in signalCard(key) }
                }
            }
            PropSection(title: "Recent Games", help: "The bars show the player’s actual totals against the current line. The percentage counts games above the line, regardless of which side is highlighted.") {
                hitRate
                formChart
            }
            PropSection(title: "Form", help: "Compare the average and number of games above this line across short and long samples.") {
                HStack(alignment: .top, spacing: 8) {
                    formStat("Last 5", avg: row.l5Avg, hits: last5.games > 0 ? last5.hits : nil, games: last5.games > 0 ? last5.games : nil)
                    formStat("Last 10", avg: row.l10Avg, hits: form.games > 0 ? form.hits : nil, games: form.games > 0 ? form.games : nil)
                    formStat("Season", avg: row.sznAvg, hits: NbaPropCopy.clearedCount(rate: row.overRateSzn, games: row.gpPrior), games: row.gpPrior.map { Int($0) })
                }
            }
            shop(bestOver: over, bestUnder: under)
            movement
        }
        .onScrollVisibilityChange(threshold: 0.1) { visible in
            if visible { requested = true }
        }
        .task(id: requested) {
            guard requested, !row.isOut, loadedID != row.id else { return }
            let result = await NBAPropsService.shared.books(for: row)
            guard !Task.isCancelled else { return }
            currentBooks = result.current
            history = result.history
            loadedID = row.id
        }
    }

    private func signalCard(_ key: String) -> some View {
        let def = defs[key]
        let specific = NbaPropCopy.signalSentence(key: key, detail: row.flagDetail) { names[$0] }
        let oneLiner = def?.oneLiner?.trimmingCharacters(in: .whitespacesAndNewlines)
        let definition = def?.definition?.trimmingCharacters(in: .whitespacesAndNewlines)
        let why = def?.whyItWorks?.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 4) {
            Text(def?.displayName ?? key).font(.system(size: 15, weight: .bold))
            if let oneLiner, !oneLiner.isEmpty { Text(oneLiner).font(.system(size: 13)) }
            if let specific, specific != oneLiner { Text(specific).font(.system(size: 13)) }
            if let definition, !definition.isEmpty, definition != oneLiner {
                Text(definition).font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
            }
            if let why, !why.isEmpty, why != definition, why != oneLiner {
                Text(why).font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
            }
            if def?.recordText != nil || def?.seasonRecordText != nil {
                Text([def?.seasonRecordText, def?.recordText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appPrimary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.appPrimary.opacity(0.28), lineWidth: 1))
    }

    private var hitRate: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(form.pct.map { "\(Int($0.rounded()))%" } ?? "—")
                .font(.system(size: 32, weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.appPrimary)
            Text(form.games > 0 ? "Cleared the line · \(form.hits)/\(form.games) last \(form.games)" : "Cleared the line")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
        }
    }

    private var formChart: some View {
        Group {
            if row.line == nil {
                Text("No line posted")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.appTextMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            } else if form.bars.isEmpty {
                Text("No recent games logged.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.appTextMuted)
            } else {
                NbaRecentChart(bars: form.bars, line: row.line ?? 0, market: market)
            }
        }
    }

    private func shop(bestOver: NbaBookPrice?, bestUnder: NbaBookPrice?) -> some View {
        PropSection(title: "Sportsbook Lines", help: "Compare each book’s line and price together. Best marks the highest payout at the displayed threshold for each side.") {
            if booksLoading {
                Text("Loading posted prices…").font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
            } else if books.isEmpty {
                Text("No posted prices yet.").font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
            } else {
                ForEach(books.sorted { ($0.bookmaker ?? "") < ($1.bookmaker ?? "") }, id: \.self) { quote in
                    bookRow(quote, bestOver: bestOver, bestUnder: bestUnder)
                }
            }
        }
    }

    private func bookRow(_ quote: NbaBookQuote, bestOver: NbaBookPrice?, bestUnder: NbaBookPrice?) -> some View {
        let book = quote.bookmaker ?? ""
        let overBest = quote.line == row.line && bestOver?.book == book && bestOver?.price == quote.overOdds
        let underBest = quote.line == row.line && bestUnder?.book == book && bestUnder?.price == quote.underOdds
        return HStack(alignment: .top, spacing: 8) {
            NbaBookMark(book: book, style: .regular)
            VStack(alignment: .leading, spacing: 2) {
                Text(SportsbookCatalog.name(for: SportsbookCatalog.key(forDisplayName: book) ?? book))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(NbaPropCopy.formatNumber(quote.line))
                        .foregroundStyle(Color(hex: 0x0EA5E9))
                    Text("O \(NbaPropCopy.formatAmerican(quote.overOdds))\(overBest ? " Best" : "")")
                        .foregroundStyle(overBest ? Color.appPrimary : Color.appTextSecondary)
                        .fontWeight(overBest ? .bold : .semibold)
                    Text("U \(NbaPropCopy.formatAmerican(quote.underOdds))\(underBest ? " Best" : "")")
                        .foregroundStyle(underBest ? Color.appPrimary : Color.appTextSecondary)
                        .fontWeight(underBest ? .bold : .semibold)
                }
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
            }
        }
    }

    private var movement: some View {
        let summary = NbaPropCopy.lineMovement(history)
        return PropSection(title: "Line Movement", help: "The chart follows posted lines over time. The opening and current values show how the market has moved.") {
            if booksLoading {
                Text("Loading the line history…").font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
            } else {
                NbaMovementChart(summary: summary, openLine: row.openLine, currentLine: row.line)
            }
        }
    }

    private func formStat(_ window: String, avg: Double?, hits: Int?, games: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(window.uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color.appTextMuted)
                .lineLimit(2)
            Text(avg.map { String(format: "%.1f", $0) } ?? "—")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text("\(market) per game")
                .font(.system(size: 11))
                .foregroundStyle(Color.appTextSecondary)
                .lineLimit(2)
            if let hits, let games, games > 0, row.line != nil {
                Text("Over \(NbaPropCopy.formatNumber(row.line)) in \(hits) of \(games)")
                    .font(.system(size: 11, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            } else if let games, games > 0 {
                Text("\(games) games")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appTextSecondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }


}

private enum NbaMarketEmoji {
    static func glyph(_ key: String) -> String {
        switch key {
        case "player_points": return "🏀"
        case "player_rebounds": return "💪"
        case "player_assists": return "🎯"
        case "player_threes": return "🔥"
        case "player_blocks": return "🛑"
        case "player_steals": return "🧤"
        case "player_points_rebounds_assists": return "📊"
        case "player_points_rebounds": return "📈"
        case "player_points_assists": return "🤝"
        case "player_rebounds_assists": return "🧩"
        default: return "🎯"
        }
    }
}

private struct NbaHeadshot: View {
    let url: String?
    let fallback: String
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color.appSurfaceMuted)
            if let url, let imageURL = URL(string: url) {
                CachedAsyncImage(url: imageURL) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        fallbackText
                    }
                }
            } else {
                fallbackText
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }

    private var fallbackText: some View {
        Text(fallback)
            .font(.system(size: max(9, size * 0.28), weight: .bold))
            .foregroundStyle(Color.appTextMuted)
    }
}

private struct NbaBookMark: View {
    let book: String?
    var style: SportsbookLogoView.Style = .compact

    var body: some View {
        SportsbookLogoView(
            logoURL: nil,
            bookKey: SportsbookCatalog.key(forDisplayName: book),
            bookName: book,
            style: style
        )
    }
}

private struct NbaRecentChart: View {
    let bars: [NbaRecentBar]
    let line: Double
    let market: String

    var body: some View {
        let peak = max(bars.map(\.value).max() ?? line, line)
        VStack(alignment: .leading, spacing: 6) {
            Text(market)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.appTextMuted)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, bar in
                    VStack(spacing: 4) {
                        Text(NbaPropCopy.formatNumber(bar.value))
                            .font(.system(size: 9, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(bar.cleared ? Color.appPrimary : Color.appTextMuted)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(bar.cleared ? Color.appPrimary : Color.appTextMuted.opacity(0.35))
                            .frame(height: max(8, CGFloat(bar.value / max(peak, 1)) * 88))
                        if let opponent = bar.opponent, !opponent.isEmpty {
                            GameCardTeamAvatar(teamName: opponent, sport: "nba", size: 16, colors: NBATeams.colorPair(for: opponent))
                        } else {
                            Color.clear.frame(height: 16)
                        }
                        Text(shortDate(bar.date))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.appTextMuted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 140, alignment: .bottom)
        }
    }

    private func shortDate(_ iso: String?) -> String {
        guard let iso, iso.count >= 10 else { return "" }
        let month = iso.dropFirst(5).prefix(2)
        let day = iso.dropFirst(8).prefix(2)
        return "\(Int(month) ?? 0)/\(Int(day) ?? 0)"
    }
}

private struct NbaMovementChart: View {
    let summary: NbaLineMovement
    let openLine: Double?
    let currentLine: Double?

    var body: some View {
        let openValue = summary.open?.line ?? openLine
        let currentValue = summary.current?.line ?? currentLine
        if openValue == nil && currentValue == nil {
            Text("Not charted.").font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    stamp("Opening", openValue)
                    Spacer()
                    if let mid = summary.mid { stamp("Middle", mid.line) }
                    Spacer()
                    stamp("Current", currentValue)
                }
                chart(open: openValue, current: currentValue)
            }
        }
    }

    private func stamp(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color.appTextMuted)
            Text(NbaPropCopy.formatNumber(value))
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
        }
    }

    private func chart(open: Double?, current: Double?) -> some View {
        let points = summary.moves.map(\.line)
        let series = points.isEmpty ? [open, current].compactMap { $0 } : points
        return GeometryReader { geo in
            let minLine = series.min() ?? 0
            let maxLine = series.max() ?? 0
            let span = max(maxLine - minLine, 0.5)
            Path { path in
                for (index, line) in series.enumerated() {
                    let x = series.count == 1 ? geo.size.width / 2 : geo.size.width * CGFloat(index) / CGFloat(series.count - 1)
                    let y = geo.size.height - (CGFloat((line - minLine) / span) * (geo.size.height - 8)) - 4
                    if index == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(Color.appPrimary, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .frame(height: 72)
    }
}
