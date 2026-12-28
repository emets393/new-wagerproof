import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// NBA matchup page. One flat column of always-open widgets: header and lines,
/// recommended plays, public and agent summaries, each projected market, then
/// the research sections. Every title carries an info button that explains the
/// widget with this game's own numbers.
///
/// Building blocks live in `NbaGameMarkets.swift`.
struct NBAGameBottomSheet: View {
    @Environment(AchievementsStore.self) private var achievements
    @Environment(GamesStore.self) private var gamesStore
    // Optional: previews and the screenshot harness present this without the tab shell.
    @Environment(AgentConsensusStore.self) private var crowdStore: AgentConsensusStore?
    @Environment(ProAccessStore.self) private var access: ProAccessStore?
    @Environment(NbaPropBoardStore.self) private var propBoard: NbaPropBoardStore?
    @Environment(\.matchupStripHidden) private var stripHidden
    @Environment(\.colorScheme) private var colorScheme

    let game: NBAGame
    var onClose: () -> Void = {}
    /// False in the carousel, which owns the page chrome.
    var showAura: Bool = true
    /// Carousel-only safe-area insets (see `MLBGameBottomSheet`).
    var heroTopInset: CGFloat = 0
    var contentBottomInset: CGFloat = 0

    @State private var matchupStore = NBAMatchupOverviewStore()
    @State private var trendsStore = NBABettingTrendsStore()
    /// Expanded trends surface (full 5-section matrix sheet).
    @State private var trendsDetail: NBAGameTrendsData?
    @State private var openProp: NbaSlateProp?
    @State private var help: NBAHelp?
    @State private var board: PublicBettingGame?
    @State private var boardLoaded = false
    @State private var publicMarket: PublicMarket = .spread
    @Environment(\.matchupBar) private var barLayout
    private var pinHeight: CGFloat { barLayout.height }
    @State private var collapse = MatchupCollapse()

    private var canvas: Color { colorScheme == .dark ? Color(hex: 0x0A0B0D) : Color.appSurface }

    private func savedPick(_ pick: NBAMarketPick) -> WatchlistPick? {
        let market: WatchlistPick.Market = pick.kind == .spread ? .spread : pick.kind == .total ? .total : .moneyline
        let home = pick.team == game.homeTeam
        let side: WatchlistPick.Side = market == .total ? (pick.over ? .over : .under) : (home ? .home : .away)
        let spread = pick.market.map { home ? -$0 : $0 } ?? (home ? game.homeSpread : game.awaySpread)
        let line = market == .spread ? spread : (pick.market ?? game.overLine)
        return .matchupPick(.nba, id: GameConsensusKey.nba(game), date: game.gameDate,
            time: game.gameTime, away: game.awayTeam, home: game.homeTeam,
            awayCode: abbr(game.awayTeam), homeCode: abbr(game.homeTeam),
            market: market, side: side, line: line, title: pick.pick,
            odds: market == .moneyline ? moneyline?.outcome.price : nil, qualifier: pick.period)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header.expandedMatchup(collapse, height: pinHeight).id("top")
                    VStack(spacing: 0) {
                        summary(proxy)
                        marketWidgets
                        priceWidgets
                        researchWidgets
                        // Renders only when the audit store holds a pick on this game.
                        AgentPickRationaleWidget(gameKeys: [String(game.gameId), game.trainingKey, game.uniqueId])
                            .padding(.top, 38)
                        MatchupAgentPicks(sport: .nba, gameID: GameConsensusKey.nba(game), away: game.awayTeam, home: game.homeTeam)
                    }
                    .padding(.horizontal, 19)
                }
                .frame(maxWidth: 570)
                .frame(maxWidth: .infinity)
                .padding(.bottom, contentBottomInset + 24)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(.container, edges: heroTopInset > 0 ? .top : [])
            // Compared in 12pt steps so tiny scroll jitter doesn't toggle the strip.
            .onScrollGeometryChange(for: Int.self) {
                Int(max(0, $0.contentOffset.y + $0.contentInsets.top) / 12)
            } action: { old, new in
                let hidden = new > 0 && new > old
                if stripHidden.wrappedValue != hidden { stripHidden.wrappedValue = hidden }
            }
            .compactMatchup(collapse, height: pinHeight) {
                pinnedLines(proxy)
            }
        }
        .background { if showAura { canvas.ignoresSafeArea() } }
        .toolbarBackground(.hidden, for: .navigationBar)
        .presentationDetents([.fraction(0.85), .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.disabled)
        .task { await achievements.record(.gameAnalysis) }
        .task(id: game.id) { await load() }
        .sheet(item: $help) { NBAHelpSheet(help: $0) }
        .sheet(item: $openProp) { row in propPage(row) }
        .sheet(item: $trendsDetail) { trends in
            BettingTrendsDetailSheet(
                awayName: trends.awayTeam.teamName,
                homeName: trends.homeTeam.teamName,
                timeDisplay: NBATrendsMatrixAdapter.timeDisplay(for: trends),
                stripeColors: NBATrendsMatrixAdapter.stripeColors(for: trends),
                accent: NBATrendsMatrixAdapter.accent,
                sections: NBATrendsMatrixAdapter.sections(for: trends),
                guide: .basketball,
                avatar: NBATrendsMatrixAdapter.avatarProvider(for: trends),
                onViewMatchup: nil   // already on the matchup page
            )
        }
    }

    private func load() async {
        matchupStore.reset()
        board = nil
        boardLoaded = false
        async let matchup: Void = matchupStore.load(awayTeam: game.awayTeam, homeTeam: game.homeTeam, gameDate: game.gameDate)
        async let trends: Void = trendsStore.refreshIfNeeded()
        async let splits: Void = loadBoard()
        async let crowd: Void = loadCrowd()
        async let props: Void? = propBoard?.refreshIfNeeded()
        _ = await (matchup, trends, splits, crowd, props)
    }

    private func loadBoard() async {
        let games = (try? await PublicBettingService.loadBoard()) ?? []
        guard !Task.isCancelled else { return }
        board = PublicGameMatch.find(in: games, sport: "nba", away: game.awayTeam, home: game.homeTeam, date: game.gameDate)
        publicMarket = [.spread, .ml, .total].first { board?.reads[$0] != nil } ?? .spread
        boardLoaded = true
    }

    private func loadCrowd() async {
        guard access?.isTierRestricted(.pro) != true else { return }
        await crowdStore?.ensureLoaded(sport: .nba, date: GameDateGrouping.dateKey(from: game.gameDate))
    }

    private func propPage(_ row: NbaSlateProp) -> some View {
        NavigationStack {
            TieredAccessGate(minimum: .premium, title: "Player Props") {
                if let propBoard { NbaPropDetailPage(row: row, store: propBoard) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { openProp = nil } }
            }
        }
    }

    // MARK: - Teams

    /// The one team allowed to wear a check, anywhere on the page. A pick on the
    /// other side (an underdog covering, say) never earns one.
    private var projectedWinner: String? {
        if let away = game.awayScorePred, let home = game.homeScorePred, away != home {
            return home > away ? game.homeTeam : game.awayTeam
        }
        if let spread = game.modelFairHomeSpread, spread != 0 { return spread < 0 ? game.homeTeam : game.awayTeam }
        if let win = game.homeAwayMlProb, win != 0.5 { return win > 0.5 ? game.homeTeam : game.awayTeam }
        return nil
    }

    private func crest(_ team: String, _ size: CGFloat, check: Bool = true) -> some View {
        GameCardTeamAvatar(teamName: team, sport: "nba", size: size, colors: NBATeams.colorPair(for: team))
            .overlay(alignment: .bottomTrailing) {
                if check && team == projectedWinner {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.black, NBAMatchupStyle.mint)
                        .font(.system(size: max(11, size * 0.42)))
                        .background(canvas, in: Circle()).offset(x: 3, y: 2)
                }
            }
            .accessibilityHidden(true)
    }

    private func abbr(_ team: String) -> String { NBATeams.abbreviation(for: team) }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(GameCardFormatting.formatCompactDate(game.gameDate)).font(.system(size: 14, weight: .semibold))
                Text(GameCardFormatting.convertTimeToEST(game.gameTime))
                    .font(.system(size: 14)).foregroundStyle(.secondary)
            }
            .frame(height: 30)
            HStack(spacing: 18) {
                headerTeam(game.awayTeam)
                Text("@").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                headerTeam(game.homeTeam)
            }
            .padding(.top, 20)
            HStack(spacing: 0) {
                line("Moneyline", pair(GameCardFormatting.formatMoneyline(game.awayMl), GameCardFormatting.formatMoneyline(game.homeMl)))
                Divider().frame(height: 34)
                line("Spread", pair(GameCardFormatting.formatSpread(game.awaySpread), GameCardFormatting.formatSpread(game.homeSpread)))
                Divider().frame(height: 34)
                line("Total", GameCardFormatting.roundToNearestHalf(game.overLine))
            }
            .padding(.horizontal, 14).padding(.top, 30)
        }
        .padding(.top, heroTopInset > 0 ? heroTopInset + 4 : 18).padding(.bottom, 24)
        .frame(maxWidth: .infinity)
        .background {
            if showAura {
                ZStack {
                    RadialGradient(colors: [NBATeams.colorPair(for: game.awayTeam).primary.opacity(0.42), .clear],
                                   center: .topLeading, startRadius: 0, endRadius: 270)
                    RadialGradient(colors: [NBATeams.colorPair(for: game.homeTeam).primary.opacity(0.42), .clear],
                                   center: .topTrailing, startRadius: 0, endRadius: 270)
                }
            }
        }
    }

    private func headerTeam(_ team: String) -> some View {
        let wins = team == projectedWinner
        let size: CGFloat = 62
        return HStack(spacing: 13) {
            crest(team, size, check: false)
                .overlay {
                    if wins { Circle().stroke(NBAMatchupStyle.mint, lineWidth: 2.5).padding(-4) }
                }
            // Lifted so the winner pill, which hangs off the logo, clears the name.
            Text(abbr(team)).font(.system(size: 17, weight: .bold)).offset(y: wins ? -10 : 0)
        }
        .overlay(alignment: .topLeading) {
            if wins {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.black, NBAMatchupStyle.mint).font(.system(size: 15))
                    Text("Projected\nWinner").font(.system(size: 11, weight: .medium)).lineSpacing(-1)
                        .foregroundStyle(Color(hex: 0x98F5BE))
                }
                .padding(.leading, 5).padding(.trailing, 9).padding(.vertical, 4)
                .background(Color(hex: 0x103321), in: Capsule())
                .overlay(Capsule().stroke(Color(hex: 0x4C996D)))
                .fixedSize().offset(x: size - 13, y: size * 0.6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(wins ? "\(team), projected winner" : team)
    }

    private func pair(_ away: String, _ home: String) -> String { "\(away) / \(home)" }

    private func line(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.65)
        }
        .padding(.horizontal, 5).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Compact lines once the header scrolls away. The left gutter is the
    /// system back button's.
    private func pinnedLines(_ proxy: ScrollViewProxy) -> some View {
        Button { withAnimation(.easeOut(duration: 0.24)) { proxy.scrollTo("top", anchor: .top) } } label: {
            HStack(spacing: 6) {
                crest(game.awayTeam, 28, check: false)
                pinnedCell(abbr(game.awayTeam), GameCardFormatting.formatMoneyline(game.awayMl))
                pinnedCell("SPREAD", GameCardFormatting.formatSpread(game.homeSpread))
                pinnedCell("O/U", GameCardFormatting.roundToNearestHalf(game.overLine))
                pinnedCell(abbr(game.homeTeam), GameCardFormatting.formatMoneyline(game.homeMl))
                crest(game.homeTeam, 28, check: false)
            }
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back to top")
    }

    private func pinnedCell(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 9, weight: .medium)).tracking(0.6).foregroundStyle(.secondary)
            Text(value).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth: .infinity)
    }

    // MARK: - Projections

    private func spreadPick(id: String, period: String?, marketHome: Double, modelHome: Double, cuts: [Double], note: String?) -> NBAMarketPick {
        let takesHome = modelHome < marketHome
        let team = takesHome ? game.homeTeam : game.awayTeam
        return NBAMarketPick(
            id: id, kind: .spread, title: "Spread", period: period, team: team,
            pick: "\(NBAMatchupStyle.nickname(team)) \(GameCardFormatting.formatSpread(takesHome ? marketHome : -marketHome))",
            // Fair spreads flip sign once, here, to become home margins.
            market: -marketHome, model: -modelHome,
            lean: NBALean(gap: abs(modelHome - marketHome), cuts: cuts), note: note
        )
    }

    private func totalPick(id: String, period: String?, market: Double, model: Double, cuts: [Double], tracking: Bool, note: String?) -> NBAMarketPick {
        let over = model > market
        return NBAMarketPick(
            id: id, kind: .total, title: "Total", period: period, over: over,
            pick: "\(over ? "Over" : "Under") \(GameCardFormatting.roundToNearestHalf(market))",
            market: market, model: model,
            lean: NBALean(gap: abs(model - market), cuts: cuts), tracking: tracking, note: note
        )
    }

    private var spreadMarket: NBAMarketPick? {
        if let model = game.modelFairHomeSpread, let market = game.homeSpread, model.isFinite, market.isFinite {
            return spreadPick(id: "spread", period: nil, marketHome: market, modelHome: model, cuts: [2, 3, 4], note: nil)
        }
        // No fair spread, only a cover probability: name the side, draw no graph.
        guard let cover = game.homeAwaySpreadCoverProb, cover.isFinite else { return nil }
        let takesHome = cover >= 0.5
        let team = takesHome ? game.homeTeam : game.awayTeam
        let chance = takesHome ? cover : 1 - cover
        return NBAMarketPick(
            id: "spread", kind: .spread, title: "Spread", team: team,
            pick: "\(NBAMatchupStyle.nickname(team)) \(GameCardFormatting.formatSpread(takesHome ? game.homeSpread : game.awaySpread))",
            market: nil, model: nil, lean: NBALean(gap: (chance - 0.5) * 20, cuts: [2, 3, 4]),
            note: "WagerProof gives this side a \(NBAMatchupStyle.number(chance * 100))% chance to cover."
        )
    }

    private var totalMarket: NBAMarketPick? {
        let warmup = game.totalTier == "warmup"
        let warmupNote = "Tracking only while the total model warms up. This number is not a bet."
        if let model = game.modelFairTotal, let market = game.overLine, model.isFinite, market.isFinite {
            return totalPick(id: "total", period: nil, market: market, model: model, cuts: [4, 6.5, 9],
                             tracking: warmup, note: warmup ? warmupNote : nil)
        }
        guard let chance = game.ouResultProb, chance.isFinite else { return nil }
        let over = chance >= 0.5
        let share = over ? chance : 1 - chance
        return NBAMarketPick(
            id: "total", kind: .total, title: "Total", over: over,
            pick: "\(over ? "Over" : "Under") \(GameCardFormatting.roundToNearestHalf(game.overLine))",
            market: nil, model: nil, lean: NBALean(gap: (share - 0.5) * 20, cuts: [4, 6.5, 9]), tracking: warmup,
            note: warmup ? warmupNote : "WagerProof gives the \(over ? "over" : "under") a \(NBAMatchupStyle.number(share * 100))% chance."
        )
    }

    /// The side the model expects to win, at the price it posts.
    private var moneyline: (team: String, outcome: MoneylineOutcome)? {
        guard let home = game.homeAwayMlProb, home.isFinite, home > 0, home < 1 else { return nil }
        let takesHome = home >= 0.5
        guard let price = takesHome ? game.homeMl : game.awayMl, abs(price) >= 100 else { return nil }
        return (takesHome ? game.homeTeam : game.awayTeam,
                MoneylineOutcome(price: price, modelProbability: takesHome ? home : 1 - home, scale: .nba))
    }

    private var moneylineMarket: NBAMarketPick? {
        guard let (team, outcome) = moneyline else { return nil }
        return NBAMarketPick(
            id: "moneyline", kind: .moneyline, title: "Moneyline", team: team,
            pick: "\(NBAMatchupStyle.nickname(team)) \(GameCardFormatting.formatMoneyline(outcome.price))",
            market: outcome.breakEvenPercent, model: outcome.modelPercent,
            // Signed on purpose: a favorite priced past its win rate stays slim.
            lean: NBALean(gap: outcome.edge, cuts: [3, 5.5, 8]),
            note: outcome.isPositiveValue ? nil : "The price asks for more than the model gives, so this is a winner, not a value play."
        )
    }

    private var halfMarkets: [NBAMarketPick] {
        gamesStore.nbaFirstHalf(gameId: game.gameId, date: game.gameDate, home: game.homeAbbr, away: game.awayAbbr).compactMap { row in
            guard let model = row.modelNumber, let market = row.marketNumber, model.isFinite, market.isFinite else { return nil }
            let tier = row.tier.map { "Model tier: \($0)." }
            if row.id == "h1_spread" {
                return spreadPick(id: row.id, period: "1st Half", marketHome: market, modelHome: model, cuts: [1, 1.5, 2], note: tier)
            }
            return totalPick(id: row.id, period: "1st Half", market: market, model: model, cuts: [2, 3.25, 4.5], tracking: row.trackingOnly,
                             note: row.trackingOnly ? "Tracking only. The first-half total is never a bet." : tier)
        }
    }

    private var fullMarkets: [NBAMarketPick] { [spreadMarket, totalMarket, moneylineMarket].compactMap { $0 } }

    private func pickLabel(_ pick: NBAMarketPick) -> some View {
        HStack(spacing: 9) {
            if let team = pick.team {
                crest(team, 28)
            } else {
                Image(systemName: pick.over ? "arrow.up" : "arrow.down").font(.system(size: 14, weight: .bold))
                    .foregroundStyle(pick.over ? NBAMatchupStyle.mint : Color(hex: 0x91BAFF))
                    .frame(width: 28, height: 28).background(Color.secondary.opacity(0.18), in: Circle())
            }
            Text(pick.pick).nbaHeading().lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    // MARK: - Summary

    @ViewBuilder
    private func summary(_ proxy: ScrollViewProxy) -> some View {
        NBAWidget(title: "Recommended Plays", help: playsHelp, open: { help = $0 }) {
            if fullMarkets.isEmpty {
                Text("Projections for this game aren't posted yet.").foregroundStyle(.secondary)
            }
            ForEach(fullMarkets) { pick in
                HStack(alignment: .bottom, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(pick.title).font(.system(size: 13)).foregroundStyle(.secondary)
                        pickLabel(pick)
                    }
                    Spacer(minLength: 0)
                    NBALeanMeter(pick: pick).padding(.bottom, 5)
                }
                .frame(minHeight: 58).contentShape(Rectangle())
                .matchupSave(open: { withAnimation(.easeOut(duration: 0.24)) { proxy.scrollTo("market-\(pick.id)", anchor: .top) } }) { savedPick(pick) }
                .accessibilityHint("Shows the full comparison")
            }
        }
        publicSummary(proxy)
        agentSummary
    }

    private var playsHelp: NBAHelp {
        NBAHelp(title: "Recommended Plays", lead: "Reading the lean",
                intro: "Each pick is the side WagerProof favors at the listed line. Tap a play to see the full comparison.",
                notes: [
                    ("Slim, light, medium or strong", "More green bars mean more distance between WagerProof and the market. Slim means the two nearly agree."),
                    ("What the bars measure", "Spreads and totals compare points. The moneyline compares win probability with the break-even rate at that price. A strong lean can still lose."),
                    ("Tracking", "Some totals are published while the model is still being tested. Those are not bets."),
                ])
    }

    // MARK: - Public betting

    /// The board can list a neutral-site game with the sides swapped.
    private var boardSwapped: Bool {
        guard let board else { return false }
        return abbr(board.away) == abbr(game.homeTeam)
    }

    private func boardTeam(_ side: PublicSide) -> String {
        (side == .away) != boardSwapped ? game.awayTeam : game.homeTeam
    }

    /// Bets and money for this page's away team (or the over). Money is nil when the feed left it blank.
    private func shares(_ market: PublicMarket) -> (bets: Double, money: Double?)? {
        guard let read = board?.reads[market], read.betsAway + read.betsHome > 0 else { return nil }
        let flip = boardSwapped && market != .total
        let hasMoney = read.moneyAway + read.moneyHome > 0
        return (flip ? read.betsHome : read.betsAway, hasMoney ? (flip ? read.moneyHome : read.moneyAway) : nil)
    }

    private func boardLine(_ market: PublicMarket, team: String) -> (open: Double?, now: Double?) {
        guard let read = board?.reads[market] else { return (nil, nil) }
        return team == boardTeam(.away) ? (read.open, read.current) : (read.homeOpen, read.homeCurrent)
    }

    @ViewBuilder
    private func publicSummary(_ proxy: ScrollViewProxy) -> some View {
        if let split = shares(.spread) {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 8) {
                    Text("Public spread bets").nbaHeading()
                    Spacer(minLength: 0)
                    NBAInfoButton(help: publicHelp, open: { help = $0 })
                }
                if split.bets != 50 {
                    let team = split.bets > 50 ? game.awayTeam : game.homeTeam
                    let line = boardLine(.spread, team: team).now ?? (team == game.homeTeam ? game.homeSpread : game.awaySpread)
                    HStack(spacing: 9) {
                        crest(team, 28)
                        Text("\(NBAMatchupStyle.nickname(team)) \(GameCardFormatting.formatSpread(line))").nbaHeading()
                    }
                } else {
                    Text("Even split").nbaHeading()
                }
                Button { proxy.scrollTo("public", anchor: .top) } label: {
                    HStack {
                        pieLabel("Tickets", split.bets)
                        Spacer()
                        if let money = split.money { pieLabel("Money", money) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if let move = moves.first(where: { $0.title == "Spread" }) {
                    HStack {
                        Text("Spread movement").font(.system(size: 14)).foregroundStyle(.secondary)
                        Spacer()
                        NBAMoveLabel(move: move)
                    }
                }
            }
            .matchupSurface()
        }
    }

    private func pieLabel(_ title: String, _ awayShare: Double) -> some View {
        let team = awayShare >= 50 ? game.awayTeam : game.homeTeam
        let share = Int(max(awayShare, 100 - awayShare).rounded())
        return HStack(spacing: 11) {
            NBASharePie(awayShare: awayShare, away: game.awayTeam, home: game.homeTeam)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(.secondary)
                Text("\(share)% \(abbr(team))").font(.system(size: 17, weight: .semibold))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var publicHelp: NBAHelp {
        let sample: String
        if let split = shares(.spread) {
            let away = Int(split.bets.rounded())
            sample = "\(abbr(game.awayTeam)) has \(away)% of spread tickets and \(abbr(game.homeTeam)) has \(100 - away)%. The logo sits in the larger slice."
        } else {
            sample = "Splits for this game appear once enough bets are counted."
        }
        return NBAHelp(title: "Public Betting", lead: "Tickets and money",
                       intro: "Tickets count individual bets. Money counts dollars wagered. A team can lead in tickets and trail in dollars if the other side draws larger bets.",
                       notes: [
                           ("Reading the percentages", sample),
                           ("Not a prediction", "These shares describe betting activity. They aren't WagerProof picks."),
                       ])
    }

    // MARK: - Agent agreement

    @ViewBuilder
    private var agentSummary: some View {
        if access?.isTierRestricted(.pro) != true,
           let crowd = crowdStore?.consensus(for: .nba, gameId: GameConsensusKey.nba(game)), crowd.agents > 0 {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    Text("Agents agree on").nbaHeading()
                    Spacer(minLength: 0)
                    NBAInfoButton(help: agentHelp(crowd), open: { help = $0 })
                }
                HStack(spacing: 9) {
                    if let team = team(in: crowd.side) { crest(team, 28) }
                    Text(crowd.side).nbaHeading().fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    let faces = Array(crowd.avatars.prefix(min(5, crowd.sideAgents)))
                    MatchupAgentStack(avatars: faces)
                    if crowd.sideAgents > faces.count {
                        Text("+\(crowd.sideAgents - faces.count)").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    // A percentage of two agents means nothing, so small markets show counts only.
                    if crowd.verdict != .tooFew {
                        Text("\(crowd.agreementPercent)%").font(.system(size: 21, weight: .bold))
                            .foregroundStyle(crowd.agreementPercent >= 70 ? Color.appPrimary : Color.orange)
                    }
                    Text("\(crowd.sideAgents)/\(crowd.marketAgents)").font(.system(size: 14)).foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }
            .matchupSurface()
        }
    }

    /// `side` is an agent's own wording, so match on nickname, then code.
    private func team(in side: String) -> String? {
        let words = Set(side.uppercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        return [game.awayTeam, game.homeTeam].first {
            side.localizedCaseInsensitiveContains(NBAMatchupStyle.nickname($0)) || words.contains(abbr($0))
        }
    }

    private func agentHelp(_ crowd: GameAgentConsensus) -> NBAHelp {
        var who = "\(crowd.agents) public agents made picks on this game. Only the \(crowd.marketAgents) who bet this market count toward the agreement."
        if let other = crowd.runnerUpSide, let count = crowd.runnerUpAgents { who += " The next most popular side was \(other), with \(count)." }
        var notes = [(heading: "Who counts?", text: who),
                     (heading: "Reading the number", text: "The percentage shows agreement among those agents. It is not the probability of the pick winning.")]
        if let rank = crowd.slateRankLabel { notes.append((heading: "Against today's slate", text: rank)) }
        return NBAHelp(title: "Agent agreement", lead: crowd.side,
                       intro: "\(crowd.sideAgents) of \(crowd.marketAgents) public agents who bet this market chose this side.", notes: notes)
    }

    // MARK: - Market widgets

    private var slateSignals: [NBASlateSignal] {
        gamesStore.nbaSignals(gameId: game.gameId, date: game.gameDate, home: game.homeAbbr, away: game.awayAbbr)
    }

    @ViewBuilder
    private var marketWidgets: some View {
        ForEach(fullMarkets) { marketWidget($0) }
        scoreWidget
        ForEach(halfMarkets) { marketWidget($0) }
    }

    private func marketWidget(_ pick: NBAMarketPick) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            // One line when it fits; the pick drops below the title when it doesn't.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    marketTitle(pick)
                    pickLabel(pick).fixedSize()
                    Spacer(minLength: 0)
                    NBALeanMeter(pick: pick)
                    NBAInfoButton(help: marketHelp(pick), open: { help = $0 })
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        marketTitle(pick)
                        Spacer(minLength: 0)
                        NBAInfoButton(help: marketHelp(pick), open: { help = $0 })
                    }
                    HStack {
                        pickLabel(pick)
                        Spacer(minLength: 8)
                        NBALeanMeter(pick: pick)
                    }
                }
            }
            if let market = pick.market, let model = pick.model {
                NBARail(pick: pick, market: market, model: model, away: game.awayTeam, home: game.homeTeam)
            }
            if let note = pick.note {
                Text(note).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if pick.period == nil { records(pick) }
            NbaAttachedSignals(
                signals: slateSignals.filter { $0.market == pick.id },
                market: pick.id,
                modelLikesHome: pick.team.map { $0 == game.homeTeam },
                modelLikesOver: pick.kind == .total ? pick.over : nil,
                homeName: game.homeTeam, awayName: game.awayTeam,
                homeAbbr: game.homeAbbr, awayAbbr: game.awayAbbr
            )
        }
        .matchupSurface()
        .matchupSave { savedPick(pick) }
        .background(alignment: .top) {
            Color.clear.frame(height: pinHeight).offset(y: -pinHeight).id("market-\(pick.id)")
        }
    }

    private func marketTitle(_ pick: NBAMarketPick) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let period = pick.period { Text(period).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
            Text(pick.title).nbaHeading().fixedSize()
        }.accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func records(_ pick: NBAMarketPick) -> some View {
        let trends = trendsStore.trends(for: game.gameId)
        switch pick.kind {
        case .spread:
            recordTable(title: "ATS", rate: "Season cover", rows: [
                (game.awayTeam, trends?.awayTeam.atsHomeAwayRecord, game.awayAtsPct, "road"),
                (game.homeTeam, trends?.homeTeam.atsHomeAwayRecord, game.homeAtsPct, "home"),
            ])
        case .total:
            recordTable(title: "O/U", rate: "Season over", rows: [
                (game.awayTeam, trends?.awayTeam.ouHomeAwayRecord, game.awayOverPct, "road"),
                (game.homeTeam, trends?.homeTeam.ouHomeAwayRecord, game.homeOverPct, "home"),
            ])
        case .moneyline:
            EmptyView()
        }
    }

    @ViewBuilder
    private func recordTable(title: String, rate: String, rows: [(team: String, record: String?, rate: Double?, place: String)]) -> some View {
        if rows.contains(where: { $0.record != nil || $0.rate != nil }) {
            VStack(spacing: 10) {
                HStack {
                    Text("Team").frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(title) record").frame(maxWidth: .infinity, alignment: .leading)
                    Text(rate).frame(maxWidth: .infinity, alignment: .trailing)
                }.font(.system(size: 12)).foregroundStyle(.secondary)
                ForEach(rows, id: \.team) { row in
                    HStack {
                        HStack(spacing: 7) {
                            crest(row.team, 23)
                            Text(abbr(row.team)).fontWeight(.semibold)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text(row.record.map { "\($0) \(row.place)" } ?? "–").frame(maxWidth: .infinity, alignment: .leading)
                        Text(percent(row.rate)).frame(maxWidth: .infinity, alignment: .trailing)
                    }.font(.system(size: 14)).monospacedDigit().frame(minHeight: 30)
                }
            }
            .padding(.top, 15)
            .overlay(alignment: .top) { Divider() }
        }
    }

    private func percent(_ value: Double?) -> String { value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }

    private func marketHelp(_ pick: NBAMarketPick) -> NBAHelp {
        let title = [pick.period, pick.title].compactMap { $0 }.joined(separator: " ")
        let when = pick.period == nil ? "final" : "halftime"
        var notes: [(heading: String, text: String)] = []
        let intro: String
        switch pick.kind {
        case .spread:
            intro = "Add the number to the team's \(when) score. If it still comes out ahead, the bet wins. An exact tie is a push and the stake is returned."
            if let market = pick.market, let model = pick.model {
                notes.append(("Reading the graph", "The white marker is the Vegas line: \(margin(market)). The green marker is WagerProof's projection: \(margin(model)). The center means a tie."))
                notes.append(("Why this lean?", "The two are \(NBAMatchupStyle.number(abs(model - market))) points apart. The bars measure that gap."))
            }
            if pick.period == nil {
                notes.append(("Reading the ATS record", "Wins, losses and pushes against the spread, home games for the home team and road games for the visitor. Season cover includes every game."))
            }
        case .total:
            intro = "Add both teams' \(when) points. The over wins above the line and the under wins below it. Landing exactly on a whole number is a push."
            if let market = pick.market, let model = pick.model {
                notes.append(("Reading the graph", "Vegas sets the line at \(NBAMatchupStyle.number(market)). WagerProof projects \(NBAMatchupStyle.number(model)) combined points."))
                if !pick.tracking {
                    notes.append(("Why this lean?", "The difference is \(NBAMatchupStyle.number(abs(model - market))) points. The bars measure that gap."))
                }
            }
            if pick.tracking { notes.append(("Tracking only", "This total is published to test the model. It is not a bet.")) }
            if pick.period == nil {
                notes.append(("Reading the O/U record", "Games over, under and exactly on the line, home games for the home team and road games for the visitor."))
            }
        case .moneyline:
            intro = "The team has to win outright. The margin doesn't matter."
            if let market = pick.market, let model = pick.model {
                notes.append(("Reading the graph", "The white marker is the break-even win rate at this price, \(NBAMatchupStyle.number(market))%. The green marker is WagerProof's estimate, \(NBAMatchupStyle.number(model))%."))
                notes.append(("Why this lean?", model > market
                    ? "The estimate sits \(NBAMatchupStyle.number(model - market)) points above break-even. The bars measure that difference."
                    : "The estimate sits below break-even. WagerProof expects this team to win, but the price is no bargain."))
            }
        }
        if slateSignals.contains(where: { $0.market == pick.id }) {
            notes.append(("Signals", "Green signals support the pick and amber ones argue against it. Tap one for its record."))
        }
        return NBAHelp(title: title, lead: pick.pick, intro: intro, notes: notes)
    }

    private func margin(_ value: Double) -> String {
        value == 0 ? "a tie" : "\(abbr(value > 0 ? game.homeTeam : game.awayTeam)) by \(NBAMatchupStyle.number(abs(value)))"
    }

    // MARK: - Projected score

    @ViewBuilder
    private var scoreWidget: some View {
        if let away = game.awayScorePred, let home = game.homeScorePred {
            // Rounding can turn a close call into a tie, so those keep a decimal.
            let tied = away.rounded() == home.rounded()
            let text = { (value: Double) in String(format: tied ? "%.1f" : "%.0f", value) }
            NBAWidget(title: "Projected Score", help: scoreHelp(away, home), open: { help = $0 }) {
                HStack(spacing: 14) {
                    crest(game.awayTeam, 34)
                    Text(abbr(game.awayTeam)).font(.system(size: 16, weight: .semibold))
                    Text(text(away)).foregroundStyle(away > home ? NBAMatchupStyle.mint : Color.appTextPrimary)
                        .font(.system(size: 32, weight: .bold))
                    Text("–").font(.system(size: 23)).foregroundStyle(.secondary)
                    Text(text(home)).foregroundStyle(home > away ? NBAMatchupStyle.mint : Color.appTextPrimary)
                        .font(.system(size: 32, weight: .bold))
                    Text(abbr(game.homeTeam)).font(.system(size: 16, weight: .semibold))
                    crest(game.homeTeam, 34)
                }
                .lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func scoreHelp(_ away: Double, _ home: Double) -> NBAHelp {
        NBAHelp(title: "Projected Score", lead: margin(home - away).capitalizedFirst,
                intro: "WagerProof projects \(NBAMatchupStyle.number(away)) points for \(game.awayTeam) and \(NBAMatchupStyle.number(home)) for \(game.homeTeam).",
                notes: [("Why the spread can point the other way", "A team can win outright and still miss the spread. The check marks the projected winner, not every pick.")])
    }

    // MARK: - Props, public, movement, lines, parlay

    private var matchupProps: [NbaSlateProp] {
        let day = GameDateGrouping.dateKey(from: game.gameDate)
        return (propBoard?.rows ?? []).filter { row in
            guard let away = row.awayAbbr, let home = row.homeAbbr else { return false }
            return abbr(away) == abbr(game.awayTeam) && abbr(home) == abbr(game.homeTeam) && row.gameDate.map { $0.hasPrefix(day) } != false
        }
    }

    @ViewBuilder
    private var priceWidgets: some View {
        let props = matchupProps
        if !NBAMatchupProps.featured(props).isEmpty {
            NBAWidget(title: "Player Props", help: propsHelp, open: { help = $0 }) {
                TieredAccessGate(minimum: .premium, title: "Player Props") {
                    NBAMatchupProps(rows: props, defs: propBoard?.defs ?? [:]) { openProp = $0 }
                }
            }
        }
        publicWidget.id("public")
        if !moves.isEmpty {
            NBAWidget(title: "Line Movement", help: moveHelp, open: { help = $0 }) {
                ForEach(moves) { move in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(move.title).font(.system(size: 16, weight: .medium))
                            Text(move.numbers).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                        NBAMoveLabel(move: move)
                    }.frame(minHeight: 48)
                }
            }
        }
        linesWidget
        parlayWidget(props)
    }

    private var propsHelp: NBAHelp {
        NBAHelp(title: "Player Props", lead: "Last five games",
                intro: "Select a player to compare recent games with the posted line. Each bar is one game, oldest on the left.",
                notes: [
                    ("Reading the bars", "Mint bars cleared the dashed line. Gray bars fell short. Every bar is measured against this matchup's line, even if the original lines differed."),
                    ("Prices", "Over and under show the listed American odds. Recent results don't tell you how likely another hit is."),
                ])
    }

    private var publicWidget: some View {
        NBAWidget(title: "Public Betting", help: publicHelp, open: { help = $0 }) {
            Picker("Public betting market", selection: $publicMarket) {
                Text("Spread").tag(PublicMarket.spread)
                Text("Moneyline").tag(PublicMarket.ml)
                Text("Total").tag(PublicMarket.total)
            }.pickerStyle(.segmented).padding(.bottom, 6)
            if !boardLoaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: 90)
            } else if let split = shares(publicMarket) {
                splitBar("Tickets", split.bets)
                if let money = split.money { splitBar("Money", money) }
                if let sentence = board?.reads[publicMarket]?.sentence, !sentence.isEmpty {
                    Text(sentence).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("No \(publicMarket.noun) splits for this game yet.").font(.system(size: 14)).foregroundStyle(.secondary)
            }
        }
    }

    private func splitBar(_ title: String, _ awayShare: Double) -> some View {
        let total = publicMarket == .total
        let away = Int(min(100, max(0, awayShare)).rounded())
        let left = total ? NBAMatchupStyle.mint : NBAMatchupStyle.ink(game.awayTeam)
        let right = total ? NBAMatchupStyle.coral : NBAMatchupStyle.ink(game.homeTeam)
        return VStack(spacing: 8) {
            HStack(spacing: 7) {
                if !total { crest(game.awayTeam, 22) }
                Text("\(total ? "Over" : abbr(game.awayTeam)) \(away)%").fontWeight(.semibold)
                Spacer()
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text("\(100 - away)% \(total ? "Under" : abbr(game.homeTeam))").fontWeight(.semibold)
                if !total { crest(game.homeTeam, 22) }
            }.font(.system(size: 15)).monospacedDigit()
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Rectangle().fill(left).frame(width: max(0, geo.size.width * CGFloat(away) / 100 - 1))
                    Rectangle().fill(right)
                }.clipShape(Capsule())
            }.frame(height: 8)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var moves: [NBAMove] {
        var result: [NBAMove] = []
        for (market, title) in [(PublicMarket.spread, "Spread"), (.ml, "Moneyline"), (.total, "Total")] {
            guard let read = board?.reads[market] else { continue }
            if market == .total {
                guard let open = read.open, let now = read.current else { continue }
                result.append(NBAMove(title: title, numbers: "\(NBAMatchupStyle.number(open)) to \(NBAMatchupStyle.number(now))",
                                      direction: now == open ? nil : (now > open ? "Moved up" : "Moved down"), rising: now > open))
            } else {
                let team = read.movedToward.map(boardTeam) ?? game.homeTeam
                let line = boardLine(market, team: team)
                guard let open = line.open, let now = line.now else { continue }
                let format = { (value: Double) in
                    market == .ml ? GameCardFormatting.formatMoneyline(Int(value.rounded())) : GameCardFormatting.formatSpread(value)
                }
                result.append(NBAMove(title: title, numbers: "\(abbr(team)) \(format(open)) to \(format(now))",
                                      direction: read.movedToward == nil ? nil : "Moved toward \(abbr(team))", rising: true))
            }
        }
        return result
    }

    private var moveHelp: NBAHelp {
        NBAHelp(title: "Line Movement", lead: "Open to now", intro: "Movement compares the opening number with the latest one. The arrows show direction, not a new pick.",
                notes: [
                    ("Spread and moneyline", "Moving toward a team means it got more expensive to back: it lays more points, gets fewer, or pays less."),
                    ("Total", "Up means the market now expects more points. Down means fewer."),
                ])
    }

    private var linesWidget: some View {
        NBAWidget(title: "Sportsbook Lines", help: linesHelp, open: { help = $0 }) {
            VStack(spacing: 0) {
                HStack {
                    Text("Market").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    lineTeam(game.awayTeam)
                    lineTeam(game.homeTeam)
                }.frame(minHeight: 34)
                lineRow("Spread", GameCardFormatting.formatSpread(game.awaySpread), GameCardFormatting.formatSpread(game.homeSpread))
                lineRow("Moneyline", GameCardFormatting.formatMoneyline(game.awayMl), GameCardFormatting.formatMoneyline(game.homeMl))
                if game.overLine != nil {
                    let total = GameCardFormatting.roundToNearestHalf(game.overLine)
                    lineRow("Total", "Over \(total)", "Under \(total)")
                }
                ForEach(halfMarkets) { half in
                    if let market = half.market {
                        if half.kind == .spread {
                            lineRow("1st Half Spread", GameCardFormatting.formatSpread(market), GameCardFormatting.formatSpread(-market))
                        } else {
                            let total = GameCardFormatting.roundToNearestHalf(market)
                            lineRow("1st Half Total", "Over \(total)", "Under \(total)")
                        }
                    }
                }
            }
        }
    }

    private func lineTeam(_ team: String) -> some View {
        HStack(spacing: 6) {
            crest(team, 22)
            Text(abbr(team)).font(.system(size: 14, weight: .semibold))
        }.frame(width: 104, alignment: .trailing)
    }

    private func lineRow(_ title: String, _ away: String, _ home: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            Text(away).fontWeight(.medium).frame(width: 104, alignment: .trailing)
            Text(home).fontWeight(.medium).frame(width: 104, alignment: .trailing)
        }.font(.system(size: 15)).monospacedDigit().frame(minHeight: 44)
    }

    private var linesHelp: NBAHelp {
        NBAHelp(title: "Sportsbook Lines", lead: "One line per market",
                intro: "These are the lines WagerProof measured its projections against. Your sportsbook may differ.",
                notes: [
                    ("Compare the same number", "A half point changes which final margins win, lose or push."),
                    ("Reading the moneyline", "Positive odds show the profit on a $100 stake. Negative odds show the stake needed to win $100."),
                ])
    }

    /// Two picks with posted prices: the projected winner's moneyline, when it
    /// has value, and the matchup's first signal-backed prop. Spreads and totals
    /// stay out because the NBA feed carries no price for them.
    private struct ParlayOffer {
        let team: String?
        let label: String
        let leg: WatchlistPick.SameGameLeg
        var price: Double { Double(leg.odds) }
    }

    private func parlayLegs(_ props: [NbaSlateProp]) -> [ParlayOffer]? {
        guard let (team, outcome) = moneyline, outcome.isPositiveValue,
              let ml = WatchlistPick.valid(outcome.price) else { return nil }
        let defs = propBoard?.defs ?? [:]
        let id = GameConsensusKey.nba(game)
        let day = GameDateGrouping.dateKey(from: game.gameDate)
        for row in props where !row.isOut {
            // matchupProps matches the two teams, but allows missing dates for display.
            let date = HomeFeedFormat.instant(row.commenceTime).map(HomeFeedFormat.dateKey)
                ?? row.gameDate.map { GameDateGrouping.dateKey(from: $0) }
            guard date == day, !day.isEmpty, let player = row.playerName,
                  let name = player.split(separator: " ").last, !row.athleteId.isEmpty,
                  let market = row.market, !market.isEmpty, let line = row.line, line.isFinite,
                  let side = NbaPropCopy.pickSide(row, defs: defs),
                  let raw = side == .over ? row.overPrice : row.underPrice,
                  let price = WatchlistPick.valid(Int(exactly: raw.rounded())) else { continue }
            let winner = "\(NBAMatchupStyle.nickname(team)) ML"
            let pick = NbaPropCopy.pickLabel(row, defs: defs)
            let club = row.team.flatMap { code in [game.awayTeam, game.homeTeam].first { abbr($0) == abbr(code) } }
            return [
                ParlayOffer(team: team, label: winner,
                            leg: .init(gameID: id, market: "moneyline", side: team == game.homeTeam ? .home : .away,
                                       title: winner, odds: ml)),
                ParlayOffer(team: club, label: "\(name) \(pick)",
                            leg: .init(gameID: id, market: market, side: side == .over ? .over : .under,
                                       title: "\(player) · \(pick)", odds: price, line: line, playerID: row.athleteId))
            ]
        }
        return nil
    }

    @ViewBuilder
    private func parlayWidget(_ props: [NbaSlateProp]) -> some View {
        if let legs = parlayLegs(props) {
            let decimal = legs.reduce(1.0) { $0 * NBAParlayMath.decimal($1.price) }
            NBAWidget(title: "Same Game Parlay", help: parlayHelp(decimal), open: { help = $0 }) {
                ProContentSection(title: "Matchup Parlays", minHeight: 200, minimumTier: .premium) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(legs, id: \.label) { leg in
                            HStack(spacing: 11) {
                                Circle().stroke(Color.secondary, lineWidth: 2).frame(width: 10, height: 10)
                                if let team = leg.team { crest(team, 28) }
                                Text(leg.label).nbaHeading().fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 6)
                                Text(NbaPropCopy.formatAmerican(leg.price)).font(.system(size: 15, weight: .medium))
                            }.frame(minHeight: 48)
                        }
                        Divider()
                        HStack(alignment: .top) {
                            payout("Est. odds", GameCardFormatting.formatMoneyline(NBAParlayMath.american(decimal)))
                            payout("Implied chance", String(format: "%.1f%%", 100 / decimal))
                            payout("$100 to win", String(format: "$%.2f", 100 * (decimal - 1)), tint: NBAMatchupStyle.mint)
                        }
                        Text("Estimate from individual prices").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .sameGameSave {
                        .sameGame(.nba, id: GameConsensusKey.nba(game), date: game.gameDate, time: game.gameTime,
                                  away: game.awayTeam, home: game.homeTeam, awayCode: abbr(game.awayTeam),
                                  homeCode: abbr(game.homeTeam), legs: legs.map(\.leg))
                    }
                }
            }
        }
    }

    private func payout(_ title: String, _ value: String, tint: Color = .appTextPrimary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 13)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 21, weight: .bold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func parlayHelp(_ decimal: Double) -> NBAHelp {
        NBAHelp(title: "Same Game Parlay", lead: "Both legs have to hit",
                intro: "It pairs WagerProof's moneyline pick with this matchup's first signal-backed player prop. Double-tap the ticket to save it to your wishlist.",
                notes: [
                    ("How we estimated the price", "We multiplied the two posted prices. Your book may pay less because outcomes in the same game are related."),
                    ("Implied chance", "The break-even rate at these odds is \(String(format: "%.1f", 100 / decimal))%. It comes from the prices, not a model forecast."),
                    ("$100 to win", "Profit on a $100 stake if both legs hit. The stake comes back on top."),
                ])
    }

    // MARK: - Research

    @ViewBuilder
    private var researchWidgets: some View {
        NBAWidget(title: "Injury Report", help: injuryHelp, open: { help = $0 }) {
            if matchupStore.injuriesState == .loaded {
                lead(GameWidgetHeadlines.injuries(
                    awayAbbr: game.awayAbbr, homeAbbr: game.homeAbbr,
                    awayImpact: matchupStore.awayInjuryImpact, homeImpact: matchupStore.homeInjuryImpact,
                    count: matchupStore.awayInjuries.count + matchupStore.homeInjuries.count
                ))
            }
            ProContentSection(title: "Injury Report", minHeight: 60) {
                NBAInjuryReportWidget(
                    awayTeam: game.awayTeam, homeTeam: game.homeTeam,
                    awayInjuries: matchupStore.awayInjuries, homeInjuries: matchupStore.homeInjuries,
                    awayInjuryImpact: matchupStore.awayInjuryImpact, homeInjuryImpact: matchupStore.homeInjuryImpact,
                    isLoading: matchupStore.injuriesState == .loading, errorMessage: injuryError
                )
            }
        }
        NBAWidget(title: "Recent Trends", help: recentHelp, open: { help = $0 }) {
            lead(GameWidgetHeadlines.recentTrends(awayAbbr: game.awayAbbr, homeAbbr: game.homeAbbr, trends: matchupStore.trends))
            ProContentSection(title: "Recent Trends", minHeight: 60) {
                NBARecentTrendsWidget(
                    awayTeam: game.awayTeam, homeTeam: game.homeTeam,
                    trends: matchupStore.trends, isLoading: matchupStore.trendsState == .loading
                )
            }
        }
        situationsWidget
        teamStatsWidget
    }

    @ViewBuilder
    private func lead(_ text: String?) -> some View {
        if let text { Text(text).font(.system(size: 16, weight: .medium)).fixedSize(horizontal: false, vertical: true) }
    }

    private var injuryError: String? {
        if case .failed(let message) = matchupStore.injuriesState { return message }
        return nil
    }

    private var injuryHelp: NBAHelp {
        NBAHelp(title: "Injury Report", lead: "Who's missing",
                intro: "Each team's current injury list, with the most involved players first.",
                notes: [
                    ("PIE", "Player Impact Estimate is a player's share of what happens while on the floor. A higher number means a bigger loss."),
                    ("Injury impact score", "It adds up the PIE of everyone listed for a team, as a negative. The score further below zero belongs to the team missing more."),
                ])
    }

    private var recentHelp: NBAHelp {
        NBAHelp(title: "Recent Trends", lead: "Form, side by side",
                intro: "Green marks the better number in each row and red the worse one.",
                notes: [
                    ("Last 3 trends", "These show how pace, offense and defense have shifted over three games. For defensive rating, lower is better."),
                    ("Over/Under %", "This row has no color because a high rate isn't good or bad for a team."),
                ])
    }

    @ViewBuilder
    private var situationsWidget: some View {
        if let trends = trendsStore.trends(for: game.gameId) {
            let digest = NBATrendsInsight.summary(for: trends)
            NBAWidget(title: "Betting Trends", help: situationsHelp, open: { help = $0 }) {
                lead(digest.headline)
                InsightVerdictLine(verdicts: digest.verdicts, accent: NBATrendsMatrixAdapter.accent)
                if digest.signals.isEmpty {
                    Text(digest.closestComparisons.isEmpty
                         ? "Open the full matrix to compare every available historical rate."
                         : "No single comparison clears the strong-edge threshold. Closest comparisons:")
                        .font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array((digest.signals.isEmpty ? digest.closestComparisons : digest.signals).prefix(3))) { TrendSignalRow(signal: $0) }
                Button { trendsDetail = trends } label: {
                    HStack {
                        Text("View all \(digest.totalSituations) situations")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }.font(.system(size: 15, weight: .medium)).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        } else if trendsStore.loadState == .loading, trendsStore.lastFetched == nil {
            NBAWidget(title: "Betting Trends", help: situationsHelp, open: { help = $0 }) { InsightWidgetSkeleton() }
        }
    }

    private var situationsHelp: NBAHelp {
        NBAHelp(title: "Betting Trends", lead: "Games like this one",
                intro: "Each row compares how the two teams have done in tonight's situation, such as coming off a loss or playing on short rest.",
                notes: [
                    ("ATS and O/U", "ATS is how often a team covered the spread. O/U is how often its games went over the total."),
                    ("Sample size", "Situations can cover only a few games, so check the record beside each rate."),
                ])
    }

    @ViewBuilder
    private var teamStatsWidget: some View {
        if game.homeAdjOffense != nil || game.awayAdjOffense != nil {
            NBAWidget(title: "Team Stats", help: statsHelp, open: { help = $0 }) {
                lead(GameWidgetHeadlines.teamStats(awayAbbr: game.awayAbbr, homeAbbr: game.homeAbbr,
                                                   awayOffense: game.awayAdjOffense, homeOffense: game.homeAdjOffense))
                VStack(spacing: 0) {
                    HStack {
                        Text("Stat").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        lineTeam(game.awayTeam)
                        lineTeam(game.homeTeam)
                    }.frame(minHeight: 34)
                    lineRow("Adj. Offense", decimal(game.awayAdjOffense), decimal(game.homeAdjOffense))
                    lineRow("Adj. Defense", decimal(game.awayAdjDefense), decimal(game.homeAdjDefense))
                    lineRow("Adj. Pace", decimal(game.awayAdjPace), decimal(game.homeAdjPace))
                    if game.homeAtsPct != nil || game.awayAtsPct != nil {
                        lineRow("ATS %", percent(game.awayAtsPct), percent(game.homeAtsPct))
                    }
                    if game.homeOverPct != nil || game.awayOverPct != nil {
                        lineRow("Over %", percent(game.awayOverPct), percent(game.homeOverPct))
                    }
                }
            }
        }
    }

    private func decimal(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "–" }

    private var statsHelp: NBAHelp {
        NBAHelp(title: "Team Stats", lead: "Adjusted for opponent",
                intro: "Offense and defense are points scored and allowed per 100 possessions, adjusted for who each team has played. Higher offense is better. Lower defense is better.",
                notes: [("Pace", "Possessions per game. Two fast teams create more chances to score."),
                        ("ATS % and Over %", "How often a team covered the spread, and how often its games went over the total.")])
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
