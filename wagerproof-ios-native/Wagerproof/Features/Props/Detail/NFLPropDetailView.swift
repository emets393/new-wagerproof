import SwiftUI
import WagerproofStores
import WagerproofModels
import WagerproofDesign
import WagerproofServices

/// NFL player research with a live board and independent game-log fallback.
struct NFLPropDetailView: View {
    @Environment(AchievementsStore.self) private var achievements
    let selection: NFLPlayerPropSelection
    private let initialMarket: String

    @State private var detail: NFLPropPlayerDetailBundle?
    @State private var isLoadingDetail = true
    @State private var bookOddsByMarket: [String: SportsbookPropMarketOdds] = [:]
    @State private var activeMarket: String
    @State private var selectedSignal: SelectedPropSignal?
    @State private var propPerfByKey: [String: SignalPerformance] = [:]
    private var player: NFLPropPlayer { selection.player }

    init(selection: NFLPlayerPropSelection) {
        self.selection = selection
        let preferred = selection.preferredMarket
        let first = preferred.flatMap { m in selection.player.markets.first { $0.market == m } }
            ?? selection.player.markets.first { !$0.flags.isEmpty }
            ?? selection.player.markets.first
        initialMarket = first?.market ?? ""
        _activeMarket = State(initialValue: initialMarket)
    }

    // MARK: - Display markets (page order wins; feed rows are the fallback)

    /// One pickable market: the served page market (posted/pending, line,
    /// prices) joined with the props-feed row (best books, game log fallback).
    /// Key sets can differ between the two tables — union by page order.
    private struct DisplayMarket: Identifiable {
        let key: String
        let label: String
        let pageMarket: NFLPropPageMarket?
        let feedMarket: NFLPropMarket?
        var id: String { key }
        var isYesNo: Bool { key == "player_anytime_td" }
    }

    private var displayMarkets: [DisplayMarket] {
        let feedByKey = Dictionary(
            selection.player.markets.map { ($0.market, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        if let pageMarkets = detail?.page?.markets, !pageMarkets.isEmpty {
            let available = pageMarkets.map { pm in
                DisplayMarket(key: pm.key, label: pm.label, pageMarket: pm, feedMarket: feedByKey[pm.key])
            }
            let keys = Set(available.map(\.key))
            let remaining = selection.player.markets.filter { !keys.contains($0.market) }.map {
                DisplayMarket(key: $0.market, label: $0.label, pageMarket: nil, feedMarket: $0)
            }
            return available + remaining
        }
        return selection.player.markets.map { fm in
            DisplayMarket(key: fm.market, label: fm.label, pageMarket: nil, feedMarket: fm)
        }
    }

    private var teamColor: Color {
        NFLTeamColors.colors(for: player.team ?? "").primary
    }
    private var oppColor: Color {
        NFLTeamColors.colors(for: player.opponent ?? "").primary
    }

    var body: some View {
        TieredAccessGate(minimum: .premium, title: "Player Props") { tierContent }
    }

    @ViewBuilder
    private var tierContent: some View {
        let all = displayMarkets
        let markets = all.filter { $0.key == initialMarket } + all.filter { $0.key != initialMarket }
        PropDetailPage(name: player.playerName,
                       subtitle: [subtitle, player.opponentLabel, heroDateLabel].filter { !$0.isEmpty }.joined(separator: " · "),
                       team: teamColor, opponent: oppColor,
                       markets: markets.map { PropMarketOption(id: $0.key, label: $0.label) },
                       selected: $activeMarket) { size in
            NFLPlayerHeadshot(playerName: player.playerName, playerId: player.playerId, headshotUrl: player.headshotUrl, size: size)
        } content: { key in
            if let market = markets.first(where: { $0.key == key }) {
                marketStack(market)
            }
        }
        .task(id: selection.id) {
            await loadDetail()
            if !displayMarkets.isEmpty { await achievements.record(.props) }
        }
    }

    // MARK: - Data

    private func loadDetail() async {
        isLoadingDetail = true
        if let playerId = player.playerId, !playerId.isEmpty {
            detail = await NFLPropPageService.shared.detail(playerId: playerId)
        } else {
            detail = NFLPropPlayerDetailBundle(page: nil, trends: nil)
        }
        isLoadingDetail = false
        // Handle a page-only player without a preferred feed market.
        let markets = displayMarkets
        if !markets.isEmpty, !markets.contains(where: { $0.key == activeMarket }) {
            activeMarket = markets[0].key
        }
        await loadSportsbookOdds()
        await loadPropSignalPerformance()
    }

    private func loadPropSignalPerformance() async {
        let season = player.season ?? 2026
        propPerfByKey = await SignalPerformanceService.shared.performances(for: .nfl, season: season)
    }

    private func loadSportsbookOdds() async {
        guard let playerId = player.playerId, !playerId.isEmpty else {
            bookOddsByMarket = [:]
            return
        }
        // Union of feed + page market keys: the board is the chart-line
        // fallback for pending page markets and the live Best Lines source.
        var requested = Set(selection.player.markets.map(\.market))
        if let pageMarkets = detail?.page?.markets {
            requested.formUnion(pageMarkets.map(\.key))
        }
        // Scope to the player's (season, week) — without it the board serves a
        // player's LAST-SEASON closing line for a market with no line this week
        // (backup QBs rendered 2023-25 pass-TD lines as a live 2026 board).
        let season = player.season
        let week = player.week
        var loaded: [String: SportsbookPropMarketOdds] = [:]
        await withTaskGroup(of: (String, SportsbookPropMarketOdds?).self) { group in
            for market in requested {
                group.addTask {
                    let odds = await SportsbookPropOddsService.shared.odds(
                        playerId: playerId,
                        market: market,
                        season: season,
                        week: week
                    )
                    return (market, odds)
                }
            }
            for await (market, odds) in group {
                if let odds { loaded[market] = odds }
            }
        }
        bookOddsByMarket = loaded
    }

    // MARK: - Per-market derived values (web PropBreakdownPage)

    /// Today's grading threshold: the page's posted line, else the props-feed
    /// close, else the best over-board line, else 0.5 for ATD.
    private func chartLine(for market: DisplayMarket) -> Double? {
        if let line = market.pageMarket?.line { return line }
        if let line = market.feedMarket?.closeLine { return line }
        if let boardLine = bookOddsByMarket[market.key]?.over.quotes.first(where: { $0.line != nil })?.line {
            return boardLine
        }
        return market.isYesNo ? 0.5 : nil
    }

    /// Best over price for the Vegas marker / ATD implied probability.
    private func bestOverOdds(for market: DisplayMarket) -> Double? {
        if let price = bookOddsByMarket[market.key]?.over.quotes.first?.price { return Double(price) }
        if let price = market.pageMarket?.overPrice { return Double(price) }
        if let price = market.feedMarket?.overPrice { return Double(price) }
        return nil
    }

    /// Trends game log, falling back to the props-feed season log so the
    /// Recent Games chart still renders when the trends row is missing.
    private func trendGames(for marketKey: String) -> [NFLPropTrendGame] {
        if let log = detail?.trends?.recentGameLog, !log.isEmpty { return log }
        guard let feed = displayMarkets.first(where: { $0.key == marketKey })?.feedMarket else { return [] }
        // Feed log is oldest→newest; the trends contract is newest-first.
        return feed.recentGames.reversed().compactMap { game in
            guard let actual = game.actual else { return nil }
            return NFLPropTrendGame(
                season: player.season ?? 0,
                week: game.week ?? 0,
                opp: game.opp ?? "",
                actuals: [feed.market: actual]
            )
        }
    }

    /// Last-10 grading vs today's line — feeds the hero badge + headline.
    private func l10Grading(marketKey: String, line: Double?) -> (hits: Int, graded: Int) {
        guard let line else { return (0, 0) }
        let actuals = trendGames(for: marketKey).prefix(10).compactMap { $0.actuals[marketKey] }.filter { $0 != line }
        return (actuals.filter { $0 > line }.count, actuals.count)
    }

    private var heroDateLabel: String {
        if let kickoff = kickoffShort { return kickoff }
        let date = MLBFormatting.dateLabel(player.gameDate)
        if let slot = player.slotLabel { return "\(date) · \(slot)" }
        return date
    }

    /// "Sun, 1:00 PM" in ET from the page's kickoff ISO timestamp.
    private var kickoffShort: String? {
        guard let iso = detail?.page?.kickoff else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        guard let date = parser.date(from: iso) ?? plain.date(from: iso) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = TimeZone(identifier: "America/New_York")
        formatter.dateFormat = "E, h:mm a"
        return formatter.string(from: date)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let pos = player.position, !pos.isEmpty { parts.append(pos) }
        if let team = player.team { parts.append(team) }
        if let status = player.reportStatus, !status.isEmpty { parts.append(status) }
        return parts.joined(separator: " · ")
    }

    // MARK: - The six sections (web widget stack per market)

    @ViewBuilder
    private func marketStack(_ market: DisplayMarket) -> some View {
        let page = detail?.page
        let line = chartLine(for: market)
        let values = trendGames(for: market.key).prefix(10).reversed().compactMap { $0.actuals[market.key] }
        let count = market.pageMarket?.signals.count ?? 0
        let board = bookOddsByMarket[market.key]
        let feed = market.feedMarket
        let overs = (board?.over.quotes ?? []).compactMap {
            PropLinePrice(line: $0.line, odds: $0.price, book: $0.bookKey)
        } + [PropLinePrice(line: feed?.bestOver.line, odds: feed?.bestOver.price, book: feed?.bestOver.bookKey),
             PropLinePrice(line: feed?.closeLine, odds: feed?.overPrice)].compactMap { $0 }
        let unders = (board?.under.quotes ?? []).compactMap {
            PropLinePrice(line: $0.line, odds: $0.price, book: $0.bookKey)
        } + [PropLinePrice(line: feed?.bestUnder.line, odds: feed?.bestUnder.price, book: feed?.bestUnder.bookKey),
             PropLinePrice(line: feed?.closeLine, odds: feed?.underPrice)].compactMap { $0 }
        let posted = market.pageMarket?.isPosted == true
        let offer = posted ? market.pageMarket?.line : market.feedMarket?.closeLine
        PropMarketWidget(label: market.label, values: values, threshold: line,
                         projection: page?.projection[market.key],
                         signals: count > 0 ? count : market.feedMarket?.flags.count ?? 0, isTouchdown: market.isYesNo,
                         canAdjust: offer != nil, overs: overs, unders: unders) { adjustment, scrubber in
            let over = posted ? market.pageMarket?.overPrice : market.feedMarket?.overPrice
            let under = posted ? market.pageMarket?.underPrice : market.feedMarket?.underPrice
            PropPrices(sport: .nfl, player: player.playerName, playerID: player.playerId ?? player.playerName,
                       gameID: player.gameId, team: player.team ?? "", opponent: player.opponent ?? "",
                       date: player.gameDate, time: player.kickoff ?? page?.kickoff, market: market.key,
                       label: market.label, postedLine: offer, adjustment: adjustment, scrubber: scrubber, over: over, under: under)
        } analysis: { _ in
            VStack(spacing: 0) {
                research(market)
                footnote
            }
            .sheet(item: $selectedSignal) { selection in
                NFLPropSignalDetailSheet(
                    signal: selection.signal,
                    seasonRecord: selection.performanceKey.flatMap { propPerfByKey[$0] }
                )
            }
        }
    }

    @ViewBuilder
    private func research(_ market: DisplayMarket) -> some View {
        let line = chartLine(for: market)
        let odds = bestOverOdds(for: market)
        let page = detail?.page
        let trends = detail?.trends
        let grading = l10Grading(marketKey: market.key, line: line)
        let opponent = page?.scheme?.opponent ?? page?.opponent ?? player.opponent ?? ""
        let pageSignals = market.pageMarket?.signals ?? []
        let flags = !pageSignals.isEmpty
            ? pageSignals.map(\.key)
            : (market.feedMarket?.flags ?? [])
        let recordsByKey = Dictionary(
            pageSignals.compactMap { sig -> (String, String)? in
                guard let record = sig.record, !record.isEmpty else { return nil }
                return (sig.key, record)
            },
            uniquingKeysWith: { first, _ in first }
        )

        // 0. Fired prop signals for THIS market (web chips under market toggle).
        if !flags.isEmpty {
            PropSection(
                title: "Prop Signals",
                help: "These signals identify patterns that apply to this market. Tap one to see its criteria and historical record.",
                headline: flags.count == 1 ? "1 signal fired on this market." : "\(flags.count) signals fired on this market."
            ) {
                NFLPropSignalGroup(flags: flags, recordsByKey: recordsByKey) {
                    selectedSignal = SelectedPropSignal(signal: $0, marketKey: market.key)
                }
            }
        }

        // 1. WagerProof Projection.
        if isLoadingDetail {
            skeletonSection(title: "Projection")
        } else {
            PropSection(
                title: "Projection",
                help: NFLPropMetricHelp.all["projection"]?.body ?? "",
                headline: NFLPropVerdicts.projectionHeadline(
                    projection: page?.projection[market.key],
                    marketKey: market.key,
                    marketLabel: market.label,
                    line: line,
                    vegasOdds: odds
                )
            ) {
                NFLProjectionStrip(
                    projection: page?.projection[market.key],
                    rookie: page?.rookie ?? false,
                    marketKey: market.key,
                    line: market.isYesNo ? nil : line,
                    vegasOdds: odds
                )
            }
        }

        // 1b. Fantasy-Points prop model + Player Prop Report. Only the markets that backtested
        // carry this, so the whole section is omitted rather than rendered empty.
        if NFLPropResearchStrip.hasContent(page?.research[market.key]) {
            PropSection(
                title: "Prop Model & Report",
                help: "This report compares the player’s expected workload and historical results for this specific stat."
            ) {
                NFLPropResearchStrip(research: page?.research[market.key])
            }
        }

        // 2. Recent Games (renders from the feed log until trends arrive).
        PropSection(
            title: "Recent Games",
            help: NFLPropMetricHelp.all["recent_games"]?.body ?? "",
            headline: NFLPropVerdicts.recentGamesHeadline(
                hits: grading.hits,
                graded: grading.graded,
                isTd: market.isYesNo,
                hasLine: line != nil
            )
        ) {
            NFLRecentGamesChart(
                games: trendGames(for: market.key),
                marketKey: market.key,
                line: line,
                lineLabel: market.isYesNo ? "TD" : nil
            )
        }

        // 3. Matchup vs the opponent's look — needs the page's scheme payload.
        if isLoadingDetail {
            skeletonSection(title: "Matchup")
        } else if let page, page.scheme != nil {
            PropSection(
                title: opponent.isEmpty ? "Matchup" : "Matchup vs \(opponent)",
                help: NFLPropMetricHelp.all["matchup"]?.body ?? "",
                headline: NFLPropVerdicts.matchupHeadline(
                    opponent: opponent,
                    identity: page.scheme?.defense?.identity
                )
            ) {
                NFLMatchupComparison(page: page, marketKey: market.key)
            }
        }

        // 4. Head-to-Head.
        if let trends {
            PropSection(
                title: "Head-to-Head",
                help: NFLPropMetricHelp.all["h2h"]?.body ?? "",
                headline: NFLPropVerdicts.headToHeadHeadline(
                    matchup: trends.matchups[opponent],
                    marketKey: market.key,
                    opponent: opponent
                )
            ) {
                NFLHeadToHeadBlock(
                    matchup: trends.matchups[opponent],
                    marketKey: market.key,
                    marketLabel: market.label,
                    opponent: opponent
                )
            }
        }

        // 5. Situations — only when this market has served splits (web parity).
        if let buckets = trends?.splits[market.key], !buckets.isEmpty {
            PropSection(
                title: "Situations",
                help: NFLPropMetricHelp.all["situations"]?.body ?? "",
                headline: NFLPropVerdicts.situationsHeadline(
                    overall: buckets["overall"].flatMap(NFLPropTrendsDetail.preferredWindow),
                    marketKey: market.key
                )
            ) {
                NFLSituationsGrid(buckets: buckets, marketKey: market.key)
            }
        }

        // 6. Best Lines — live board or the loader's precomputed best shops.
        if let feedMarket = market.feedMarket,
           feedMarket.hasBestBooks || bookOddsByMarket[market.key] != nil {
            PropSection(
                title: "Best Lines",
                help: NFLPropMetricHelp.all["book_odds"]?.body ?? ""
            ) {
                NFLBestLinesBlock(market: feedMarket, live: bookOddsByMarket[market.key])
            }
        }
    }

    private func skeletonSection(title: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).matchupTitle()
            SkeletonBlock(height: 92, cornerRadius: 12).shimmering()
        }.matchupSurface(top: 30, bottom: 22)
    }

    private var footnote: some View {
        Text("Projections and matchup splits update weekly. Book boards are point-in-time snapshots — confirm at the book before betting.")
            .font(.system(size: 10))
            .italic()
            .foregroundStyle(Color.appTextMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
    }

}

// MARK: - Metric help

struct NFLPropMetricHelp: Identifiable, Hashable {
    let id: String
    let title: String
    let body: String

    static let all: [String: NFLPropMetricHelp] = {
        let entries: [(String, String, String)] = [
            ("projection", "Projection",
             "Our projected stat total for this market, placed against the Vegas line. \"Model\" means the live projection model produced the number; \"Preview\" means it comes from the player's recent game-by-game distribution until the model takes over. For anytime TD we project a probability to score and translate it into fair odds you can compare against the posted price."),
            ("recent_games", "Recent Games",
             "Each bar is the player’s actual stat total in one of the last ten games, oldest first. Green cleared today’s line, red fell short and gray indicates a tie or missing data. The dashed line shows today’s threshold."),
            ("matchup", "Matchup",
             "The player's career production against the defensive look this week's opponent plays most — yards per target for receivers, EPA per dropback for QBs, EPA per rush for backs — compared with his career average. Below it: his per-game averages against similar defenses, how often he cleared this market's line against them, and how often the opponent actually uses each look (with the league percentile)."),
            ("h2h", "Head-to-Head",
             "The player's career record for this market against this week's opponent. Needs at least 2 career meetings and 2 graded lines before it renders — otherwise the sample is noise."),
            ("situations", "Situations",
             "The player's recent record for this market by game setting — home, away, division, primetime, and so on — over his last few graded games in each spot. Green is above 75%, amber above 60%."),
            ("book_odds", "Best Lines",
             "The best available over and under across sportsbooks. Live boards come from hourly snapshots of each book's posted prop; when no live board exists, the precomputed best shop from the props loader is shown. Confirm at the book before betting."),
        ]
        return Dictionary(uniqueKeysWithValues: entries.map {
            ($0.0, NFLPropMetricHelp(id: $0.0, title: $0.1, body: $0.2))
        })
    }()
}

private struct SelectedPropSignal: Identifiable {
    let signal: NFLPropSignalDefinition
    let performanceKey: String?

    init(signal: NFLPropSignalDefinition, marketKey _: String) {
        self.signal = signal
        self.performanceKey = SelectedPropSignal.performanceKey(for: signal)
    }

    var id: String { "\(signal.id)|\(performanceKey ?? "")" }

    private static func performanceKey(for signal: NFLPropSignalDefinition) -> String? {
        switch signal.id.uppercased() {
        case "P1": return "P1_pass_yds_form_over"
        case "P2": return "P2_pass_yds_form_under"
        case "P3": return "P3_pass_tds_form_over"
        case "P4": return "P4_no_history_qb_under"
        case "P5": return "P5_atd_drift_yes"
        case "P6": return nil
        case "P7": return "P7_rush_yds_tough_d_under"
        case "P9": return "P9_pass_tds_regression_over"
        case "P10": return "P10_receptions_raised_under"
        case "P12": return "P12_featured_wr_over"
        case "P13": return "P13_featured_rb_over"
        case "P14": return "P14_attempts_model_under"
        case "P15": return "P15_attempts_steam_under"
        case "P16": return "P16_attempts_confluence"
        case "P17": return "P17_rush_yds_model_under"
        case "P18": return "P18_pass_tds_model_over"
        default: return nil
        }
    }
}
