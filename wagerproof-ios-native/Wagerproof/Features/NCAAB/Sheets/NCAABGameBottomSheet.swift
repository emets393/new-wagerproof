import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// Full NCAAB matchup page. Every widget is open, sits on one flat canvas, and
/// has an info button that opens a plain-language explanation.
///
///   1. Matchup header (logos, projected winner, odds, tournament and TV chips)
///   2. Recommended Plays, public spread bets, agent agreement
///   3. Spread, Total, Moneyline, each with its records and signals
///   4. Projected Score, Team Total, first-half markets
///   5. Public Betting, Line Movement, Market Lines, Matchup History
///   6. Betting Trends, Model Accuracy, Team Stats, Thrill Score
///   7. Agent rationale (only for a selected pick) and Agent Picks
///
/// There are no NCAAB props, per-book prices or parlay legs in the feed, so
/// those football widgets have no counterpart here.
struct NCAABGameBottomSheet: View {
    @Environment(AchievementsStore.self) private var achievements
    let game: NCAABGame
    var onClose: () -> Void = {}
    /// False in the carousel, which owns navigation and the bottom strip.
    var showAura: Bool = true
    /// Carousel-only safe-area insets (see `MLBGameBottomSheet`).
    var heroTopInset: CGFloat = 0
    var contentBottomInset: CGFloat = 0

    // Owned per sheet so only an opened NCAAB game pays for these fetches.
    @State private var trendsStore = NCAABBettingTrendsStore()
    @State private var accuracyStore = NCAABModelAccuracyStore()
    @State private var detailStore = NCAABGameDetailStore()
    /// Expanded trends surface (full 5-section matrix sheet).
    @State private var trendsDetail: NCAABGameTrendsData?
    @State private var selectedSignal: NCAABSignalLine?
    @State private var trendLog: NCAABTrendOpen?
    @State private var guide: NCAABGuide?
    @State private var publicSplits: [PublicMarket: NCAABPublicSplit] = [:]
    @State private var publicLoading = true
    @State private var publicMarket: PublicMarket = .spread
    @State private var collapse = MatchupCollapse()

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.matchupStripHidden) private var stripHidden
    // Optional so previews without the tab shell still render.
    @Environment(AgentConsensusStore.self) private var consensusStore: AgentConsensusStore?
    @Environment(ProAccessStore.self) private var tierAccess: ProAccessStore?

    private let inset: CGFloat = 19
    private var canvas: Color { colorScheme == .dark ? Color(hex: 0x0B0C0E) : Color.appSurface }
    @Environment(\.matchupBar) private var barLayout
    private var pinHeight: CGFloat { barLayout.height }

    private var awayColors: TeamColorPair { NCAABTeamColors.colorPair(for: game.awayTeam) }
    private var homeColors: TeamColorPair { NCAABTeamColors.colorPair(for: game.homeTeam) }
    private var awayLabel: String {
        game.awayTeamAbbrev?.trimmingCharacters(in: .whitespaces).nonEmpty ?? TeamInitials.from(game.awayTeam)
    }
    private var homeLabel: String {
        game.homeTeamAbbrev?.trimmingCharacters(in: .whitespaces).nonEmpty ?? TeamInitials.from(game.homeTeam)
    }
    private var awaySide: NCAABMatchupRail.Team {
        .init(name: game.awayTeam, abbr: awayLabel, logo: game.awayTeamLogo, colors: awayColors)
    }
    private var homeSide: NCAABMatchupRail.Team {
        .init(name: game.homeTeam, abbr: homeLabel, logo: game.homeTeamLogo, colors: homeColors)
    }
    private func team(_ isHome: Bool) -> NCAABMatchupRail.Team { isHome ? homeSide : awaySide }

    private func savedPick(_ pick: NCAABMatchupPick) -> WatchlistPick? {
        let market: WatchlistPick.Market = pick.kind == .spread ? .spread : pick.kind == .total ? .total : .moneyline
        let home = pick.isHome == true
        let side: WatchlistPick.Side = market == .total ? (pick.isOver == true ? .over : .under) : (home ? .home : .away)
        let line = market == .spread ? pick.market.map { home ? -$0 : $0 } : (pick.market ?? game.overLine)
        return .matchupPick(.ncaab, id: GameConsensusKey.ncaab(game), date: game.gameDate,
            time: game.gameTime, away: game.awayTeam, home: game.homeTeam,
            awayCode: awayLabel, homeCode: homeLabel,
            market: market, side: side, line: line, title: pickTitle(pick),
            odds: market == .moneyline ? (home ? game.homeMl : game.awayMl) : nil,
            qualifier: pick.half ? "1st Half" : nil)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header.expandedMatchup(collapse, height: pinHeight)
                    VStack(spacing: 0) {
                        recommendedPlays(proxy)
                        publicSummary(proxy)
                        agentSummary
                        predictionSections
                        publicSection.modifier(NCAABAnchor(id: "public", height: pinHeight))
                        movementSection.modifier(NCAABAnchor(id: "movement", height: pinHeight))
                        linesSection
                        historySection
                        bettingTrendsSection
                        modelAccuracySection
                        teamStatsSection
                        thrillSection
                        otherSignalsSection
                        // Renders nothing unless a pick from this game is selected.
                        AgentPickRationaleWidget(gameKeys: [String(game.gameId), game.trainingKey, game.uniqueId])
                            .padding(.top, 38)
                        MatchupAgentPicks(sport: .ncaab, gameID: GameConsensusKey.ncaab(game),
                                          away: game.awayTeam, home: game.homeTeam)
                    }
                    .padding(.horizontal, inset)
                }
                .padding(.bottom, contentBottomInset + 42)
                .frame(maxWidth: 570)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Int.self) {
                Int(max(0, $0.contentOffset.y + $0.contentInsets.top) / 12)
            } action: { old, new in
                let hidden = new > 0 && new > old
                if stripHidden.wrappedValue != hidden { stripHidden.wrappedValue = hidden }
            }
            .compactMatchup(collapse, height: pinHeight) {
                pinnedOdds
            }
        }
        .background { if showAura { canvas.ignoresSafeArea() } }
        .toolbarBackground(.hidden, for: .navigationBar)
        .presentationDetents([.fraction(0.85), .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.disabled)
        .task { await achievements.record(.gameAnalysis) }
        .task(id: game.id) {
            selectedSignal = nil
            // Refresh is idempotent and cheap when the cache is warm.
            await trendsStore.refreshIfNeeded()
            await accuracyStore.refresh()
        }
        .task(id: game.id) {
            await detailStore.load(
                gameId: game.gameId,
                gameDate: game.gameDate,
                home: game.homeTeam,
                away: game.awayTeam
            )
        }
        .task(id: game.id) { await loadPublicBetting() }
        .task(id: game.id) {
            guard tierAccess?.isTierRestricted(.pro) != true else { return }
            await consensusStore?.ensureLoaded(sport: .ncaab, date: GameDateGrouping.dateKey(from: game.gameDate))
        }
        .sheet(item: $guide) { NCAABGuideSheet(guide: $0) }
        .sheet(item: $trendsDetail) { trends in
            BettingTrendsDetailSheet(
                awayName: trends.awayTeam.teamName,
                homeName: trends.homeTeam.teamName,
                timeDisplay: NCAABTrendsMatrixAdapter.timeDisplay(for: trends),
                stripeColors: NCAABTrendsMatrixAdapter.stripeColors(for: trends),
                accent: NCAABTrendsMatrixAdapter.accent,
                sections: NCAABTrendsMatrixAdapter.sections(for: trends),
                guide: .basketball,
                avatar: NCAABTrendsMatrixAdapter.avatarProvider(for: trends),
                onViewMatchup: nil   // already on the matchup page
            )
        }
        .sheet(item: $selectedSignal) { signal in
            signalDetail(signal)
        }
        .sheet(item: $trendLog) { selection in
            trendLogSheet(selection)
        }
    }

    private func open(_ item: NCAABGuide) { guide = item }

    private func jump(_ proxy: ScrollViewProxy, _ id: String) {
        withAnimation(.easeOut(duration: 0.24)) { proxy.scrollTo(id, anchor: .top) }
    }

    private func loadPublicBetting() async {
        publicLoading = true
        let board = (try? await PublicBettingService.loadBoard()) ?? []
        guard !Task.isCancelled else { return }
        publicSplits = NCAABPublicMatch.splits(in: board, game: game)
        publicMarket = [PublicMarket.spread, .ml, .total].first { publicSplits[$0] != nil } ?? .spread
        publicLoading = false
    }

    // MARK: - Header

    /// Score first, because it is the number the page shows. The other model
    /// outputs only fill in when no score is published.
    private var winnerIsHome: Bool? {
        if let home = game.homeScorePred, let away = game.awayScorePred, home != away { return home > away }
        if let margin = game.predHomeMargin ?? homeMargin, margin != 0 { return margin > 0 }
        if let probability = game.homeAwayMlProb, probability != 0.5 { return probability > 0.5 }
        return nil
    }

    /// The check marks the projected winner and nobody else, even when the
    /// pick itself is on the other team.
    private func avatar(_ isHome: Bool, _ size: CGFloat, check: Bool = false) -> some View {
        let side = team(isHome)
        return GameCardTeamAvatar(teamName: side.name, sport: "ncaab", size: size, colors: side.colors, logoURL: side.logo)
            .overlay(alignment: .bottomTrailing) {
                if check && winnerIsHome == isHome {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black, NCAABMatchupStyle.mint)
                        .font(.system(size: 13))
                        .background(canvas, in: Circle())
                        .offset(x: 3, y: 2)
                        .accessibilityLabel("Projected winner")
                }
            }
    }

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(GameCardFormatting.formatCompactDate(game.gameDate))
                Text(GameCardFormatting.convertTimeToEST(game.gameTime)).foregroundStyle(Color.appTextSecondary)
            }
            .font(.system(size: 14, weight: .semibold))
            HStack(alignment: .top, spacing: 26) {
                headerTeam(false, ranking: game.awayRanking)
                Text("@").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.appTextSecondary).padding(.top, 25)
                headerTeam(true, ranking: game.homeRanking)
            }
            .padding(.top, 20)
            HStack(spacing: 0) {
                headerOdds("Moneyline", "\(GameCardFormatting.formatMoneyline(game.awayMl)) / \(GameCardFormatting.formatMoneyline(game.homeMl))")
                Divider().frame(height: 34)
                headerOdds("Spread", "\(GameCardFormatting.formatSpread(game.awaySpread)) / \(GameCardFormatting.formatSpread(game.homeSpread))")
                Divider().frame(height: 34)
                headerOdds("Total", GameCardFormatting.roundToNearestHalf(game.overLine))
            }
            .padding(.horizontal, 12)
            .padding(.top, 22)
            if !contextLabels.isEmpty {
                Text(contextLabels.joined(separator: "  ·  "))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.appTextSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, inset)
                    .padding(.top, 17)
            }
        }
        .foregroundStyle(Color.appTextPrimary)
        .frame(maxWidth: .infinity)
        .padding(.top, heroTopInset > 0 ? heroTopInset + 4 : 30)
        .padding(.bottom, 22)
        .background {
            if showAura {
                ZStack {
                    RadialGradient(colors: [awayColors.primary.opacity(0.42), .clear], center: .topLeading, startRadius: 0, endRadius: 290)
                    RadialGradient(colors: [homeColors.primary.opacity(0.42), .clear], center: .topTrailing, startRadius: 0, endRadius: 290)
                }
            }
        }
    }

    private var contextLabels: [String] {
        var labels: [String] = []
        if game.conferenceGame == true { labels.append("Conference game") }
        if game.neutralSite == true { labels.append("Neutral site") }
        if let tournament = detailStore.tournament { labels.append(tournament) }
        if let tv = detailStore.tv { labels.append(tv) }
        return labels
    }

    private func headerTeam(_ isHome: Bool, ranking: Int?) -> some View {
        let wins = winnerIsHome == isHome
        return VStack(spacing: 6) {
            avatar(isHome, 66)
                .overlay {
                    if wins { Circle().stroke(NCAABMatchupStyle.mint, lineWidth: 2.5).padding(-4) }
                }
                .overlay(alignment: .bottom) {
                    if wins {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 13))
                            Text("Projected Winner").font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(NCAABMatchupStyle.mint)
                        .padding(.leading, 5).padding(.trailing, 9).padding(.vertical, 4)
                        .background(Color(hex: 0x103321), in: Capsule())
                        .overlay(Capsule().stroke(Color(hex: 0x4C996D)))
                        .fixedSize()
                        .offset(y: 14)
                    }
                }
                .padding(.bottom, 14)
            HStack(spacing: 5) {
                // AP poll only lists the top 25.
                if let ranking, ranking <= 25 {
                    Text("#\(ranking)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.appTextSecondary)
                }
                Text(team(isHome).abbr).font(.system(size: 18, weight: .bold)).lineLimit(1)
            }
        }
        .frame(width: 116)
    }

    private func headerOdds(_ label: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(label.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Color.appTextSecondary)
            Text(value).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Odds stay in view after the header scrolls away. Leaves the leading edge
    /// clear for the navigation back button and never takes its taps.
    private var pinnedOdds: some View {
        HStack(spacing: 8) {
            avatar(false, 28)
            Text(GameCardFormatting.formatMoneyline(game.awayMl))
            Spacer(minLength: 0)
            Text("\(awayLabel) \(GameCardFormatting.formatSpread(game.awaySpread))")
            Text("O/U \(GameCardFormatting.roundToNearestHalf(game.overLine))").foregroundStyle(Color.appTextSecondary)
            Spacer(minLength: 0)
            Text(GameCardFormatting.formatMoneyline(game.homeMl))
            avatar(true, 28)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(Color.appTextPrimary)
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(height: 48)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Projections

    private func modelLine(_ id: String) -> NCAABModelLine? {
        ((detailStore.board?.fullGame ?? []) + (detailStore.board?.firstHalf ?? [])).first { $0.id == id }
    }

    /// Projected home margin: the college board, then the older model fields.
    private var homeMargin: Double? {
        modelLine("spread")?.modelMargin ?? game.modelFairHomeSpread.map { -$0 } ?? game.predHomeMargin
    }

    private func spreadPick(id: String, homeMargin: Double, homeLine: Double, half: Bool = false) -> NCAABMatchupPick {
        let gap = homeMargin + homeLine
        let isHome = gap >= 0
        return NCAABMatchupPick(
            id: id, kind: .spread, half: half, isHome: isHome,
            line: PublicBetting.formatLine(.spread, isHome ? homeLine : -homeLine),
            market: -homeLine, model: homeMargin,
            lean: NCAABLean(edge: abs(gap), kind: .spread, half: half), edge: abs(gap)
        )
    }

    private func totalPick(id: String, model: Double, line: Double, half: Bool = false) -> NCAABMatchupPick {
        NCAABMatchupPick(
            id: id, kind: .total, half: half, isOver: model >= line, line: NCAABMatchupStyle.number(line),
            market: line, model: model,
            lean: NCAABLean(edge: abs(model - line), kind: .total, half: half), edge: abs(model - line)
        )
    }

    /// Judged against the live line shown in the header, so a move after the
    /// model run cannot leave this page quoting two different spreads.
    private var spread: NCAABMatchupPick? {
        let line = game.homeSpread ?? modelLine("spread")?.marketSpread
        if let margin = homeMargin, let line, margin.isFinite, line.isFinite {
            return spreadPick(id: "spread", homeMargin: margin, homeLine: line)
        }
        guard let cover = game.homeAwaySpreadCoverProb, let line else { return nil }
        // A cover probability has no projected margin, so there is no rail.
        let isHome = cover >= 0.5
        return NCAABMatchupPick(id: "spread", kind: .spread, isHome: isHome,
                                line: PublicBetting.formatLine(.spread, isHome ? line : -line),
                                lean: NCAABLean(edge: abs(cover - 0.5) * 100, kind: .moneyline))
    }

    private var total: NCAABMatchupPick? {
        let line = game.overLine ?? modelLine("total")?.marketTotal
        if let model = modelLine("total")?.modelTotal ?? game.predTotalPoints, let line, model.isFinite, line.isFinite {
            return totalPick(id: "total", model: model, line: line)
        }
        guard let over = game.ouResultProb, let line else { return nil }
        return NCAABMatchupPick(id: "total", kind: .total, isOver: over >= 0.5, line: NCAABMatchupStyle.number(line),
                                lean: NCAABLean(edge: abs(over - 0.5) * 100, kind: .moneyline))
    }

    private var moneyline: NCAABMatchupPick? {
        guard let homeChance = game.homeAwayMlProb, homeChance.isFinite, homeChance > 0, homeChance < 1 else { return nil }
        let isHome = homeChance >= 0.5
        let chance = (isHome ? homeChance : 1 - homeChance) * 100
        guard let price = isHome ? game.homeMl : game.awayMl, abs(price) >= 100 else {
            return NCAABMatchupPick(id: "moneyline", kind: .moneyline, isHome: isHome, line: "ML")
        }
        let implied = PublicBetting.impliedProbability(Double(price)) * 100
        return NCAABMatchupPick(id: "moneyline", kind: .moneyline, isHome: isHome,
                                line: GameCardFormatting.formatMoneyline(price), market: implied, model: chance,
                                lean: NCAABLean(edge: chance - implied, kind: .moneyline), edge: chance - implied)
    }

    private var firstHalfSpread: NCAABMatchupPick? {
        guard let row = modelLine("h1_spread"), let margin = row.modelMargin, let line = row.marketSpread else { return nil }
        return spreadPick(id: "h1_spread", homeMargin: margin, homeLine: line, half: true)
    }

    private var firstHalfTotal: NCAABMatchupPick? {
        guard let row = modelLine("h1_total"), let model = row.modelTotal, let line = row.marketTotal else { return nil }
        return totalPick(id: "h1_total", model: model, line: line, half: true)
    }

    private var fullGamePicks: [NCAABMatchupPick] { [spread, total, moneyline].compactMap { $0 } }

    private func marketName(_ kind: NCAABMatchupPick.Kind) -> String {
        switch kind {
        case .spread: return "Spread"
        case .total: return "Total"
        case .moneyline: return "Moneyline"
        }
    }

    private func pickTitle(_ pick: NCAABMatchupPick, short: Bool = false) -> String {
        if let isHome = pick.isHome { return "\(short ? team(isHome).abbr : team(isHome).name) \(pick.line)" }
        return "\(pick.isOver == true ? "Over" : "Under") \(pick.line)"
    }

    /// Logo or arrow plus the pick. Long school names fall back to the
    /// abbreviation so the type size never has to change.
    private func pickLabel(_ pick: NCAABMatchupPick) -> some View {
        HStack(spacing: 10) {
            if let isHome = pick.isHome { avatar(isHome, 28, check: true) } else { arrow(over: pick.isOver == true) }
            fittedTitle(pickTitle(pick), short: pickTitle(pick, short: true))
        }
        .accessibilityElement(children: .combine)
    }

    private func fittedTitle(_ full: String, short: String) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(full).fixedSize()
            Text(short).lineLimit(1)
        }
        .font(NCAABMatchupStyle.title).tracking(-0.6)
        .foregroundStyle(Color.appTextPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func arrow(over: Bool) -> some View {
        Image(systemName: over ? "arrow.up" : "arrow.down")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(Color(hex: 0x91BAFF))
            .frame(width: 28, height: 28)
            .background(Color(hex: 0x192339), in: Circle())
            .accessibilityHidden(true)
    }

    // MARK: - Summary

    @ViewBuilder
    private func recommendedPlays(_ proxy: ScrollViewProxy) -> some View {
        NCAABMatchupSection(title: "Recommended Plays", guide: leanGuide, open: open) {
            if fullGamePicks.isEmpty {
                note(detailStore.loading ? "Loading projections…" : "No projections posted for this game yet.")
            } else {
                VStack(spacing: 4) {
                    ForEach(fullGamePicks) { pick in
                        HStack(spacing: 8) {
                            Text(marketName(pick.kind))
                                .font(.system(size: 13)).foregroundStyle(Color.appTextSecondary)
                                .frame(width: 68, alignment: .leading)
                            pickLabel(pick)
                            if let lean = pick.lean { NCAABLeanMeter(lean: lean) }
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                        .matchupSave(open: { jump(proxy, pick.id) }) { savedPick(pick) }
                        .accessibilityHint("Shows the full comparison")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func publicSummary(_ proxy: ScrollViewProxy) -> some View {
        if let split = publicSplits[.spread] {
            NCAABMatchupSection(title: "Public spread bets", guide: publicGuide, open: open) {
                Button { publicMarket = .spread; jump(proxy, "public") } label: {
                    VStack(alignment: .leading, spacing: 22) {
                        if split.betsAway != split.betsHome {
                            let isHome = split.betsHome > split.betsAway
                            let line = (isHome ? game.homeSpread : game.awaySpread) ?? (isHome ? split.nowHome : split.nowAway)
                            let suffix = line.map { " " + PublicBetting.formatLine(.spread, $0) } ?? ""
                            HStack(spacing: 10) {
                                avatar(isHome, 28, check: true)
                                fittedTitle(team(isHome).name + suffix, short: team(isHome).abbr + suffix)
                            }
                        } else {
                            fittedTitle("Even split", short: "Even split")
                        }
                        HStack {
                            NCAABPublicPie(label: "Tickets", awayShare: split.betsAway, away: awaySide, home: homeSide)
                            Spacer(minLength: 8)
                            if let money = split.moneyAway {
                                NCAABPublicPie(label: "Money", awayShare: money, away: awaySide, home: homeSide)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button { jump(proxy, "movement") } label: {
                    HStack {
                        Text("Spread movement").font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
                        Spacer()
                        movementLabel(split)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Same gate the consensus card used: hidden on tiers without agents.
    private var consensus: GameAgentConsensus? {
        guard tierAccess?.isTierRestricted(.pro) != true,
              let value = consensusStore?.consensus(for: .ncaab, gameId: GameConsensusKey.ncaab(game)),
              value.agents > 0 else { return nil }
        return value
    }

    @ViewBuilder
    private var agentSummary: some View {
        if let c = consensus {
            let faces = Array(c.avatars.prefix(min(5, c.sideAgents)))
            let extra = c.sideAgents - faces.count
            // A split or a two-agent sample is not agreement, so don't call it that.
            let agreed = c.verdict == .consensus || c.verdict == .lean
            NCAABMatchupSection(title: agreed ? "Agents agree on" : "Top agent side", guide: agentGuide(c), open: open) {
                HStack(spacing: 10) {
                    if let isHome = consensusTeam(c.side) {
                        avatar(isHome, 28, check: true)
                    } else if c.side.lowercased().hasPrefix("over") || c.side.lowercased().hasPrefix("under") {
                        arrow(over: c.side.lowercased().hasPrefix("over"))
                    }
                    Text(c.side).font(NCAABMatchupStyle.title).tracking(-0.6)
                        .foregroundStyle(Color.appTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    MatchupAgentStack(avatars: faces)
                    if extra > 0 {
                        Text("+\(extra)").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.appTextSecondary)
                    }
                    Spacer(minLength: 8)
                    if c.verdict != .tooFew {
                        Text("\(c.agreementPercent)%").font(.system(size: 21, weight: .bold))
                            .foregroundStyle(agreed ? NCAABMatchupStyle.mint : Color.appTextPrimary)
                    }
                    Text("\(c.sideAgents)/\(c.marketAgents)").font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
                }
                .monospacedDigit()
            }
        }
    }

    /// Which team a free-text selection names, or nil for totals and ambiguity.
    private func consensusTeam(_ side: String) -> Bool? {
        let text = side.lowercased()
        let words = Set(text.split(separator: " ").map(String.init))
        let away = text.hasPrefix(game.awayTeam.lowercased()) || words.contains(awayLabel.lowercased())
        let home = text.hasPrefix(game.homeTeam.lowercased()) || words.contains(homeLabel.lowercased())
        if away && home {
            // "North Carolina State" also starts with "North Carolina".
            return game.homeTeam.count == game.awayTeam.count ? nil : game.homeTeam.count > game.awayTeam.count
        }
        return away || home ? home : nil
    }

    // MARK: - Market widgets

    @ViewBuilder
    private var predictionSections: some View {
        if let spread { marketSection(spread) }
        if let total { marketSection(total) }
        if let moneyline { marketSection(moneyline) }
        projectedScoreSection
        teamTotalSection
        if let firstHalfSpread { marketSection(firstHalfSpread) }
        if let firstHalfTotal { marketSection(firstHalfTotal) }
    }

    private func marketSection(_ pick: NCAABMatchupPick) -> some View {
        NCAABMatchupSection(title: marketName(pick.kind), period: pick.half ? "1st Half" : nil,
                            guide: marketGuide(pick), open: open) {
            HStack(spacing: 8) {
                pickLabel(pick)
                if let lean = pick.lean { NCAABLeanMeter(lean: lean) }
            }
            if let market = pick.market, let model = pick.model {
                NCAABMatchupRail(pick: pick, market: market, model: model, away: awaySide, home: homeSide)
            } else if let chance = fallbackChance(pick) {
                note(chance)
            }
            if pick.id == "h1_total" {
                note("Tracking only. The first-half total is never a bet.")
            }
            signalRows(market: pick.id, likesHome: pick.isHome, likesOver: pick.isOver)
            records(pick.id)
        }
        .matchupSave { savedPick(pick) }
        .modifier(NCAABAnchor(id: pick.id, height: pinHeight))
    }

    private func fallbackChance(_ pick: NCAABMatchupPick) -> String? {
        func percent(_ value: Double) -> String { "\(Int((max(value, 1 - value) * 100).rounded()))%" }
        switch pick.kind {
        case .spread: return game.homeAwaySpreadCoverProb.map { "WagerProof gives this side a \(percent($0)) chance to cover." }
        case .total: return game.ouResultProb.map { "WagerProof gives this side a \(percent($0)) chance to hit." }
        case .moneyline: return game.homeAwayMlProb.map { "WagerProof gives this team a \(percent($0)) chance to win. No price is posted." }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var projectedScoreSection: some View {
        if let home = game.homeScorePred, let away = game.awayScorePred {
            // Whole points, unless rounding would hide who is ahead.
            let tied = home.rounded() == away.rounded() && home != away
            let shown: (Double) -> String = { tied ? String(format: "%.1f", $0) : "\(Int($0.rounded()))" }
            NCAABMatchupSection(title: "Projected Score", guide: scoreGuide(away: away, home: home), open: open) {
                HStack(spacing: 14) {
                    avatar(false, 36, check: true)
                    Text(awayLabel).font(.system(size: 16, weight: .semibold))
                    Text(shown(away)).font(.system(size: 32, weight: .bold))
                        .foregroundStyle(away > home ? NCAABMatchupStyle.mint : Color.appTextPrimary)
                    Text("–").font(.system(size: 22)).foregroundStyle(Color.appTextSecondary)
                    Text(shown(home)).font(.system(size: 32, weight: .bold))
                        .foregroundStyle(home > away ? NCAABMatchupStyle.mint : Color.appTextPrimary)
                    Text(homeLabel).font(.system(size: 16, weight: .semibold))
                    avatar(true, 36, check: true)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        } else if let margin = homeMargin, let points = modelLine("total")?.modelTotal ?? game.predTotalPoints {
            NCAABMatchupSection(title: "Model Projections", guide: projectionsGuide, open: open) {
                valueRow("Projected margin", "\(margin > 0 ? homeLabel : awayLabel) by \(NCAABMatchupStyle.number(abs(margin)))")
                valueRow("Projected total", "\(NCAABMatchupStyle.number(points)) points")
            }
        }
    }

    private func valueRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(Color.appTextSecondary)
            Spacer()
            Text(value).fontWeight(.semibold).foregroundStyle(Color.appTextPrimary)
        }
        .font(.system(size: 15))
        .frame(minHeight: 36)
    }

    @ViewBuilder
    private var teamTotalSection: some View {
        if detailStore.board?.markets.contains(where: { $0.id == "team_total" }) == true {
            NCAABMatchupSection(title: "Team Total", guide: teamTotalGuide, open: open) {
                if let away = game.awayScorePred, let home = game.homeScorePred {
                    projectedPoints(false, away)
                    projectedPoints(true, home)
                }
                signalRows(market: "team_total")
                records("team_total")
            }
        }
    }

    private func projectedPoints(_ isHome: Bool, _ points: Double) -> some View {
        HStack(spacing: 10) {
            avatar(isHome, 28, check: true)
            Text(team(isHome).abbr).font(.system(size: 16, weight: .semibold))
            Spacer()
            Text("Projected \(NCAABMatchupStyle.number(points))").font(.system(size: 15)).foregroundStyle(Color.appTextSecondary)
        }
        .frame(minHeight: 36)
    }

    // MARK: - Signals

    @ViewBuilder
    private func signalRows(market: String, likesHome: Bool? = nil, likesOver: Bool? = nil) -> some View {
        let rows = (detailStore.board?.signals ?? []).filter { BasketballSignalMarket.canonical($0.market) == market }
        let against: (NCAABSignalLine) -> Bool = { signal in
            BasketballSignalMarket.contradicts(
                side: signal.side, market: market, modelLikesHome: likesHome, modelLikesOver: likesOver,
                homeName: game.homeTeam, awayName: game.awayTeam, homeAbbr: homeLabel, awayAbbr: awayLabel
            )
        }
        if !rows.isEmpty {
            VStack(spacing: 0) {
                Divider().padding(.bottom, 8)
                ForEach(BasketballSignalMarket.supportingFirst(rows, contradicts: against)) { signal in
                    signalRow(signal, against: against(signal))
                }
            }
            .padding(.top, 4)
        }
    }

    private func signalRow(_ signal: NCAABSignalLine, against: Bool) -> some View {
        Button { selectedSignal = signal } label: {
            HStack(spacing: 12) {
                Image(systemName: against ? "arrow.up.right" : signal.play ? "checkmark" : "eye")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(against ? NCAABMatchupStyle.amber : signal.play ? NCAABMatchupStyle.mint : Color.appTextSecondary)
                    .frame(width: 28, height: 28)
                    .background((against ? NCAABMatchupStyle.amber : signal.play ? NCAABMatchupStyle.mint : Color.secondary).opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(signal.name).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.appTextPrimary)
                    Text(against ? "Points the other way" : signal.play ? "Active signal" : "Tracking, not a play")
                        .font(.system(size: 13)).foregroundStyle(Color.appTextSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if !signal.side.isEmpty {
                    Text(signal.side).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.appTextPrimary)
                        .multilineTextAlignment(.trailing)
                }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.appTextMuted)
            }
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Signals on a market that has no widget on this page. They would
    /// otherwise disappear.
    @ViewBuilder
    private var otherSignalsSection: some View {
        let shown = Set([spread, total, moneyline, firstHalfSpread, firstHalfTotal].compactMap { $0?.id } + ["team_total"])
        let rows = (detailStore.board?.signals ?? []).filter { !shown.contains(BasketballSignalMarket.canonical($0.market) ?? "") }
        if !rows.isEmpty {
            NCAABMatchupSection(title: "Other Signals", guide: signalsGuide, open: open) {
                VStack(spacing: 0) { ForEach(rows) { signalRow($0, against: false) } }
            }
        }
    }

    // MARK: - Records

    @ViewBuilder
    private func records(_ marketId: String) -> some View {
        if let market = detailStore.board?.markets.first(where: { $0.id == marketId }) {
            let isTotal = BasketballSignalMarket.isTotal(marketId)
            let wins = marketId == "moneyline"
            VStack(spacing: 0) {
                Divider().padding(.bottom, 14)
                HStack(spacing: 6) {
                    Text("Team").frame(width: 86, alignment: .leading)
                    Text(isTotal ? "O/U record" : wins ? "Record" : "ATS record").frame(maxWidth: .infinity, alignment: .leading)
                    if !wins { Text(isTotal ? "Over %" : "Cover %").frame(width: 54, alignment: .leading) }
                    Text("Last 5").frame(width: 112, alignment: .trailing)
                }
                .font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                .padding(.bottom, 6)
                recordRow(false, market: market, record: market.awayRecord, chips: market.awayChips, rate: !wins)
                recordRow(true, market: market, record: market.homeRecord, chips: market.homeChips, rate: !wins)
                note(market.series).padding(.top, 10)
            }
            .padding(.top, 4)
        }
    }

    private func recordRow(_ isHome: Bool, market: NCAABMarketLine, record: String, chips: [String], rate: Bool) -> some View {
        // The store formats these as "12-8-1 60%".
        let parts = record.split(separator: " ")
        let hasRate = parts.last?.hasSuffix("%") == true
        let base = hasRate ? parts.dropLast().joined(separator: " ") : record
        return Button {
            trendLog = NCAABTrendOpen(
                team: team(isHome).name, abbr: team(isHome).abbr, logoURL: team(isHome).logo, colors: team(isHome).colors,
                marketId: market.id, label: market.label,
                games: (isHome ? detailStore.board?.homeTrend : detailStore.board?.awayTrend)?.gameLog ?? []
            )
        } label: {
            HStack(spacing: 6) {
                HStack(spacing: 7) {
                    avatar(isHome, 23)
                    Text(team(isHome).abbr).fontWeight(.semibold)
                }
                .frame(width: 86, alignment: .leading)
                Text(base).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                if rate {
                    Text(hasRate ? String(parts.last ?? "") : "—").foregroundStyle(Color.appTextSecondary)
                        .frame(width: 54, alignment: .leading)
                }
                HStack(spacing: 3) {
                    if chips.isEmpty { Text("—").foregroundStyle(Color.appTextMuted) }
                    ForEach(Array(chips.prefix(5).enumerated()), id: \.offset) { _, raw in
                        let letter = String(raw.prefix(1)).uppercased()
                        Text(letter).font(.system(size: 10, weight: .bold))
                            .foregroundStyle(trendChipFill(letter))
                            .frame(width: 20, height: 20)
                            .background(trendChipFill(letter).opacity(0.18), in: Circle())
                    }
                }
                .frame(width: 112, alignment: .trailing)
            }
            .font(.system(size: 14))
            .monospacedDigit()
            .foregroundStyle(Color.appTextPrimary)
            .lineLimit(1).minimumScaleFactor(0.75)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the season game log")
    }

    // MARK: - Public betting and lines

    private var publicSection: some View {
        NCAABMatchupSection(title: "Public Betting", guide: publicGuide, open: open) {
            HStack(spacing: 4) {
                ForEach([PublicMarket.spread, .ml, .total], id: \.self) { item in
                    Button { publicMarket = item } label: {
                        Text(item.label).font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(publicMarket == item ? Color.appSurface : Color.appTextSecondary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(publicMarket == item ? Color.appTextPrimary : .clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(publicMarket == item ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Color.appTextPrimary.opacity(0.07), in: Capsule())
            if publicLoading {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            } else if let split = publicSplits[publicMarket] {
                splitBar("Tickets", split.betsAway, split.betsHome)
                if let away = split.moneyAway, let home = split.moneyHome { splitBar("Money", away, home) }
            } else {
                note(publicSplits.isEmpty ? "No public betting splits for this game yet." : "No \(publicMarket.noun) splits for this game yet.")
            }
        }
    }

    private func splitBar(_ label: String, _ away: Double, _ home: Double) -> some View {
        let isTotal = publicMarket == .total
        let left = isTotal ? Color(hex: 0x91BAFF) : NCAABMatchupStyle.ink(awayColors)
        let right = isTotal ? Color(hex: 0x4A5A7D) : NCAABMatchupStyle.ink(homeColors)
        return VStack(spacing: 7) {
            HStack(spacing: 7) {
                if !isTotal { avatar(false, 22) }
                Text("\(isTotal ? "Over" : awayLabel) \(Int(away.rounded()))%")
                Spacer()
                Text(label).font(.system(size: 13)).foregroundStyle(Color.appTextSecondary)
                Spacer()
                Text("\(isTotal ? "Under" : homeLabel) \(Int(home.rounded()))%")
                if !isTotal { avatar(true, 22) }
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.appTextPrimary)
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Capsule().fill(left).frame(width: max(0, (geo.size.width - 2) * away / max(1, away + home)))
                    Capsule().fill(right)
                }
            }
            .frame(height: 8)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private func movementLabel(_ split: NCAABPublicSplit) -> some View {
        let up: Bool?
        let text: String
        if split.openAway == nil || split.nowAway == nil {
            (up, text) = (nil, "No opener")
        } else if let away = split.towardAway {
            if split.market == .total {
                (up, text) = (away, away ? "Moved up" : "Moved down")
            } else {
                (up, text) = (true, "Moved toward \(away ? awayLabel : homeLabel)")
            }
        } else {
            (up, text) = (nil, "No change")
        }
        return HStack(spacing: 6) {
            if let up { Image(systemName: up ? "arrow.up" : "arrow.down").font(.system(size: 13, weight: .bold)) }
            Text(text).font(.system(size: 15, weight: .semibold))
        }
        .foregroundStyle(up.map { $0 ? NCAABMatchupStyle.mint : NCAABMatchupStyle.red } ?? Color.appTextSecondary)
        .lineLimit(1)
    }

    @ViewBuilder
    private var movementSection: some View {
        if !publicSplits.isEmpty {
            NCAABMatchupSection(title: "Line Movement", guide: movementGuide, open: open) {
                VStack(spacing: 0) {
                    ForEach([PublicMarket.spread, .ml, .total].filter { publicSplits[$0] != nil }, id: \.self) { market in
                        if let split = publicSplits[market] {
                            HStack {
                                Text(market.label).font(.system(size: 16)).foregroundStyle(Color.appTextPrimary)
                                Spacer()
                                movementLabel(split)
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
            }
        }
    }

    /// The feed has one consensus number per market, not a price per book.
    @ViewBuilder
    private var linesSection: some View {
        let hasLines = game.homeSpread != nil || game.homeMl != nil || game.overLine != nil
        if hasLines {
            NCAABMatchupSection(title: "Market Lines", guide: linesGuide, open: open) {
                VStack(spacing: 0) {
                    lineRow("Market", awayLabel, homeLabel, head: true)
                    if game.awaySpread != nil || game.homeSpread != nil {
                        lineRow("Spread", GameCardFormatting.formatSpread(game.awaySpread), GameCardFormatting.formatSpread(game.homeSpread))
                    }
                    if game.awayMl != nil || game.homeMl != nil {
                        lineRow("Moneyline", GameCardFormatting.formatMoneyline(game.awayMl), GameCardFormatting.formatMoneyline(game.homeMl))
                    }
                    if let line = game.overLine {
                        lineRow("Total", "O \(NCAABMatchupStyle.number(line))", "U \(NCAABMatchupStyle.number(line))")
                    }
                    if let line = modelLine("h1_spread")?.marketSpread {
                        lineRow("1st Half Spread", PublicBetting.formatLine(.spread, -line), PublicBetting.formatLine(.spread, line))
                    }
                    if let line = modelLine("h1_total")?.marketTotal {
                        lineRow("1st Half Total", "O \(NCAABMatchupStyle.number(line))", "U \(NCAABMatchupStyle.number(line))")
                    }
                }
            }
        }
    }

    private func lineRow(_ label: String, _ away: String, _ home: String, head: Bool = false) -> some View {
        HStack {
            Text(label).foregroundStyle(Color.appTextSecondary).frame(maxWidth: .infinity, alignment: .leading)
            Text(away).frame(width: 84, alignment: .trailing)
            Text(home).frame(width: 84, alignment: .trailing)
        }
        .font(.system(size: head ? 12 : 15, weight: head ? .regular : .semibold))
        .foregroundStyle(head ? Color.appTextSecondary : Color.appTextPrimary)
        .monospacedDigit()
        .frame(minHeight: head ? 28 : 42)
    }

    // MARK: - Matchup history

    @ViewBuilder
    private var historySection: some View {
        if let board = detailStore.board {
            let meetings = NCAABMeeting.find(away: board.awayTrend, home: board.homeTrend)
            NCAABMatchupSection(title: "Matchup History", guide: historyGuide, open: open) {
                if meetings.isEmpty {
                    note(board.markets.first { $0.id == "moneyline" }?.series ?? "No meetings in the window on file.")
                } else {
                    let widest = max(1, meetings.map { abs($0.home - $0.away) }.max() ?? 1)
                    VStack(spacing: 0) {
                        HStack(spacing: 6) {
                            Text("Date").frame(width: 58, alignment: .leading)
                            Text(awayLabel).frame(maxWidth: .infinity)
                            Text(homeLabel).frame(maxWidth: .infinity)
                            Text("Margin").frame(width: 92, alignment: .leading)
                            Text("Total").frame(width: 78, alignment: .trailing)
                        }
                        .font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(minHeight: 28)
                        ForEach(meetings) { meetingRow($0, widest: widest) }
                    }
                }
            }
        }
    }

    private func meetingRow(_ meeting: NCAABMeeting, widest: Int) -> some View {
        let homeWon = meeting.home > meeting.away
        let margin = abs(meeting.home - meeting.away)
        let result = meeting.total?.prefix(1).uppercased()
        let word = result == "O" ? "Over " : result == "U" ? "Under " : result == "P" ? "Push " : ""
        return HStack(spacing: 6) {
            Text(trendDate(meeting.date)).foregroundStyle(Color.appTextSecondary).frame(width: 58, alignment: .leading)
            Text("\(meeting.away)").foregroundStyle(homeWon ? Color.appTextPrimary : NCAABMatchupStyle.mint).frame(maxWidth: .infinity)
            Text("\(meeting.home)").foregroundStyle(homeWon ? NCAABMatchupStyle.mint : Color.appTextPrimary).frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 5) {
                Text("\(team(homeWon).abbr) +\(margin)")
                Capsule().fill(NCAABMatchupStyle.ink(team(homeWon).colors))
                    .frame(width: max(4, 80 * CGFloat(margin) / CGFloat(widest)), height: 4)
            }
            .frame(width: 92, alignment: .leading)
            Text("\(word)\(meeting.away + meeting.home)")
                .foregroundStyle(word.isEmpty ? Color.appTextSecondary : trendChipFill(result ?? ""))
                .frame(width: 78, alignment: .trailing)
        }
        .font(.system(size: 14, weight: .semibold))
        .monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.75)
        .frame(minHeight: 53)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }

    // MARK: - Betting trends and model accuracy

    /// Situational digest from `NCAABBettingTrendsStore`. The button opens the
    /// full matrix.
    @ViewBuilder
    private var bettingTrendsSection: some View {
        if let trends = trendsStore.trends(for: game.gameId) {
            let summary = NCAABTrendsInsight.summary(for: trends)
            let rows = summary.signals.isEmpty ? summary.closestComparisons : summary.signals
            NCAABMatchupSection(title: "Betting Trends", guide: trendsGuide, open: open) {
                if let headline = summary.headline { note(headline) }
                InsightVerdictLine(verdicts: summary.verdicts, accent: NCAABTrendsMatrixAdapter.accent)
                if summary.signals.isEmpty {
                    note(rows.isEmpty
                        ? "Open the full table to compare every available historical rate."
                        : "No single comparison clears the strong-edge threshold. Closest comparisons:")
                }
                ForEach(Array(rows.prefix(3))) { TrendSignalRow(signal: $0) }
                Button { trendsDetail = trends } label: {
                    HStack {
                        Text("View all \(summary.totalSituations) situations")
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } else if trendsStore.loadState == .loading, trendsStore.lastFetched == nil {
            NCAABMatchupSection(title: "Betting Trends", guide: trendsGuide, open: open) { InsightWidgetSkeleton() }
        }
    }

    @ViewBuilder
    private var modelAccuracySection: some View {
        if let accuracy = accuracyStore.accuracy(forGameId: game.gameId) {
            NCAABMatchupSection(title: "Model Accuracy", guide: accuracyGuide, open: open) {
                if let diff = accuracy.homeSpreadDiff {
                    let isHome = diff > 0
                    let line = accuracy.homeSpread.map { " " + PublicBetting.formatLine(.spread, isHome ? $0 : -$0) } ?? ""
                    accuracyRow("Spread", isHome: isHome, suffix: line,
                                detail: "\(NCAABMatchupStyle.number(abs(diff)))-point gap", bucket: accuracy.spreadAccuracy)
                }
                if let isHome = accuracy.mlPickIsHome {
                    let chance = (isHome ? accuracy.homeWinProb : accuracy.awayWinProb).map { "\(Int(($0 * 100).rounded()))% to win" } ?? ""
                    accuracyRow("Moneyline", isHome: isHome, suffix: " ML", detail: chance, bucket: accuracy.mlAccuracy)
                }
                if let diff = accuracy.overLineDiff {
                    let line = accuracy.overLine.map { " " + NCAABMatchupStyle.number($0) } ?? ""
                    accuracyRow("Total", isOver: diff > 0, suffix: line,
                                detail: "\(NCAABMatchupStyle.number(abs(diff)))-point gap", bucket: accuracy.ouAccuracy)
                }
            }
        }
    }

    private func accuracyRow(_ market: String, isHome: Bool? = nil, isOver: Bool = false, suffix: String,
                             detail: String, bucket: NCAABAccuracyBucket?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(market)
                Spacer()
                Text(detail)
            }
            .font(.system(size: 13)).foregroundStyle(Color.appTextSecondary)
            HStack(spacing: 10) {
                if let isHome {
                    avatar(isHome, 28, check: true)
                    fittedTitle(team(isHome).name + suffix, short: team(isHome).abbr + suffix)
                } else {
                    arrow(over: isOver)
                    fittedTitle((isOver ? "Over" : "Under") + suffix, short: (isOver ? "Over" : "Under") + suffix)
                }
                if let bucket {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(Int(bucket.accuracyPct.rounded()))%").font(.system(size: 17, weight: .bold))
                            .foregroundStyle(bucket.accuracyPct >= 60 ? NCAABMatchupStyle.mint
                                : bucket.accuracyPct >= 50 ? NCAABMatchupStyle.amber : NCAABMatchupStyle.red)
                        Text("\(bucket.games) games").font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                    }
                    .fixedSize()
                } else {
                    Text("—").foregroundStyle(Color.appTextSecondary)
                }
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: - Team stats and thrill score

    @ViewBuilder
    private var teamStatsSection: some View {
        let ratings = detailStore.board?.ratings ?? []
        if !ratings.isEmpty || game.homeAdjOffense != nil || game.awayAdjOffense != nil {
            NCAABMatchupSection(title: "Team Stats", guide: statsGuide, open: open) {
                VStack(spacing: 12) {
                    HStack {
                        Color.clear.frame(height: 1).frame(maxWidth: .infinity)
                        ForEach([false, true], id: \.self) { isHome in
                            HStack(spacing: 6) {
                                avatar(isHome, 22)
                                Text(team(isHome).abbr).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    if let away = detailStore.board?.awayRecord, let home = detailStore.board?.homeRecord {
                        statsRow(label: "Record", away: away, home: home, better: nil)
                    }
                    if ratings.isEmpty {
                        statsRow(label: "Adj. offense", away: stat(game.awayAdjOffense), home: stat(game.homeAdjOffense), better: nil)
                        statsRow(label: "Adj. defense", away: stat(game.awayAdjDefense), home: stat(game.homeAdjDefense), better: nil)
                        statsRow(label: "Adj. pace", away: stat(game.awayAdjPace), home: stat(game.homeAdjPace), better: nil)
                    } else {
                        ForEach(ratings) { row in
                            statsRow(label: row.label, away: row.away, home: row.home, better: row.better)
                        }
                    }
                    if detailStore.board?.earlySeason == true { note(NCAABCopy.earlyNote) }
                }
            }
        }
    }

    private func stat(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "—" }

    @ViewBuilder
    private func statsRow(label: String, away: String, home: String, better: String?) -> some View {
        let betterColor = Color(red: 0.02, green: 0.59, blue: 0.41)
        HStack {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.appTextSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(away)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(better == "away" ? betterColor : Color.appTextPrimary)
                .frame(maxWidth: .infinity, alignment: .center)
            Text(home)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(better == "home" ? betterColor : Color.appTextPrimary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    @ViewBuilder
    private var thrillSection: some View {
        if let board = detailStore.board {
            NCAABMatchupSection(title: "Thrill Score", guide: thrillGuide, open: open) {
                if let score = board.thrillScore, !score.isEmpty {
                    Text(score).font(.system(size: 32, weight: .bold)).foregroundStyle(Color.appTextPrimary)
                    if !board.thrillDetail.isEmpty { note(board.thrillDetail) }
                } else {
                    note(board.thrillDetail.isEmpty ? NCAABCopy.thrillEmpty : board.thrillDetail)
                }
            }
        }
    }

    // MARK: - Signal and game log sheets

    private func signalDetail(_ signal: NCAABSignalLine) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(signal.name).font(.system(size: 20, weight: .bold))
                    if !signal.side.isEmpty {
                        Text(signal.side).font(.system(size: 14, weight: .semibold))
                    }
                    if !signal.trigger.isEmpty {
                        Text(signal.trigger).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
                    }
                    if !signal.play {
                        Text("Tracking read. Not a play.")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.appTextSecondary)
                    }
                    recordBlock("Back-test", signal.record)
                    recordBlock("This season", signal.seasonRecord)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Signal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { selectedSignal = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func recordBlock(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(Color.appTextSecondary)
            Text(text.isEmpty ? "—" : text).font(.system(size: 13))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func trendChipFill(_ letter: String) -> Color {
        switch letter.uppercased() {
        case "W", "O": return Color(red: 0.13, green: 0.77, blue: 0.37)
        case "L", "U": return Color(red: 0.94, green: 0.27, blue: 0.27)
        default: return Color.appTextMuted
        }
    }

    private func trendLogSheet(_ selection: NCAABTrendOpen) -> some View {
        let rows = selection.games.filter { ($0.result(for: selection.marketId) ?? "").isEmpty == false }
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        GameCardTeamAvatar(teamName: selection.team, sport: "ncaab", size: 34, colors: selection.colors, logoURL: selection.logoURL)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(selection.abbr) \(selection.label)")
                                .font(.system(size: 18, weight: .black))
                                .foregroundStyle(Color.appTextPrimary)
                            Text("Season game log, newest first")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color.appTextMuted)
                        }
                    }
                    if rows.isEmpty {
                        Text("No games have been played this season yet.")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.appTextMuted)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 24)
                    } else {
                        VStack(spacing: 0) {
                            HStack {
                                Text("DATE").frame(width: 72, alignment: .leading)
                                Text("OPP").frame(maxWidth: .infinity, alignment: .leading)
                                Text("SCORE").frame(width: 64, alignment: .trailing)
                                Text("RESULT").frame(width: 52, alignment: .trailing)
                            }
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.appTextMuted)
                            .padding(.bottom, 6)
                            ForEach(Array(rows.enumerated()), id: \.offset) { _, gameLog in
                                HStack(alignment: .center) {
                                    Text(trendDate(gameLog.date))
                                        .frame(width: 72, alignment: .leading)
                                    Text(trendOpponent(gameLog))
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(gameLog.scoreText)
                                        .frame(width: 64, alignment: .trailing)
                                    Text((gameLog.result(for: selection.marketId) ?? "—").uppercased())
                                        .foregroundStyle(trendChipFill(gameLog.result(for: selection.marketId) ?? ""))
                                        .frame(width: 52, alignment: .trailing)
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.appTextPrimary)
                                .padding(.vertical, 8)
                            }
                        }
                        .padding(10)
                        .background(Color.appSurfaceElevated.opacity(0.56), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .padding(16)
            }
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle("Team Trend Detail")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func trendDate(_ raw: String?) -> String {
        guard let raw, raw.count >= 10 else { return raw ?? "—" }
        let parts = raw.prefix(10).split(separator: "-")
        guard parts.count == 3 else { return String(raw.prefix(10)) }
        return "\(parts[1])/\(parts[2])"
    }

    private func trendOpponent(_ gameLog: NCAABGameLog) -> String {
        let name = gameLog.opp?.isEmpty == false ? gameLog.opp! : "—"
        return gameLog.isHome == false ? "@ \(name)" : name
    }

    // MARK: - Explanations

    private var leanGuide: NCAABGuide {
        NCAABGuide(id: "lean", title: "Recommended Plays", lead: "Reading the lean",
            text: "Each row shows the side WagerProof favors at the listed line, even when the lean is slim. Tap a row to see the full comparison.",
            notes: [
                .init(heading: "Slim, light, medium or strong", text: "More green bars mean a bigger gap between WagerProof and the market. Slim means the projection sits close to the line, or the price already covers it."),
                .init(heading: "What the bars measure", text: "Spread and total compare points. Moneyline compares win probability with the rate implied by the price. A strong lean can still lose."),
                .init(heading: "The check mark", text: "The check marks the team WagerProof projects to win the game. A spread pick can be on the other team.")
            ])
    }

    private func marketGuide(_ pick: NCAABMatchupPick) -> NCAABGuide {
        let period = pick.half ? " in the first half" : ""
        var text: String
        var notes: [NCAABGuide.Note] = []
        switch pick.kind {
        case .spread:
            let line = (pick.isHome == true ? pick.market.map { -$0 } : pick.market) ?? 0
            text = pick.market == nil
                ? "Apply the listed line to the final score. The pick covers if the team is still ahead."
                : spreadRule(team(pick.isHome == true).name, line, half: pick.half)
        case .total:
            text = "Add both teams’ points\(period). \(pick.isOver == true ? "Over" : "Under") wins if the sum lands \(pick.isOver == true ? "above" : "below") \(pick.line)."
            if pick.market.map({ $0 == $0.rounded() }) == true { text += " Exactly \(pick.line) is a push and the stake is returned." }
        case .moneyline:
            text = "\(team(pick.isHome == true).name) needs to win outright. The margin doesn’t matter."
            if let price = pick.isHome == true ? game.homeMl : game.awayMl, abs(price) >= 100 {
                let profit = price > 0 ? Double(price) : 10_000 / Double(-price)
                text += " At \(pick.line), a $100 stake would earn about $\(Int(profit.rounded())) in profit on a win."
            }
        }
        if let market = pick.market, let model = pick.model, let edge = pick.edge {
            switch pick.kind {
            case .spread:
                notes.append(.init(heading: "Reading the graph", text: "Vegas has \(marginText(market)). WagerProof has \(marginText(model)). The two are \(NCAABMatchupStyle.number(edge)) points apart, and the center line means a tie."))
            case .total:
                notes.append(.init(heading: "Reading the graph", text: "Vegas sets the line at \(NCAABMatchupStyle.number(market)). WagerProof projects \(NCAABMatchupStyle.number(model)) points, a gap of \(NCAABMatchupStyle.number(edge))."))
            case .moneyline:
                notes.append(.init(heading: "Reading the graph", text: "The price implies a \(NCAABMatchupStyle.number(market))% win rate. WagerProof estimates \(NCAABMatchupStyle.number(model))%." + (edge < 0 ? " The price asks for more than the model gives, so this is a likely winner and not good value." : "")))
                notes.append(.init(heading: "About this price", text: "College moneylines here have the bookmaker’s margin removed. The price at a sportsbook will usually be a little worse."))
            }
        }
        if let lean = pick.lean {
            var why = "\(lean.label) is based on the gap between the model and the market for this kind of bet."
            // The model's own bet tag was set at its line, for its side.
            if let row = modelLine(pick.id) { why += row.play ? " The model also tagged this market as a play at \(row.posted)." : " The model did not tag this market as a play." }
            notes.append(.init(heading: "Why \(lean.label.lowercased())?", text: why))
        }
        if pick.kind != .moneyline {
            notes.append(pick.kind == .total
                ? .init(heading: "Reading the records", text: "O is a game that went over, U is under and P is a push. Over % shows how often the over hit. Tap a team for its game log.")
                : .init(heading: "Reading the records", text: "W is a cover, L is a miss and P is a push. Tap a team for its game log."))
        } else {
            notes.append(.init(heading: "Reading the records", text: "Wins and losses this season, with the last five games beside them. Tap a team for its game log."))
        }
        notes.append(.init(heading: "Signals", text: "A check supports the pick. An amber arrow points the other way. An eye marks a read we are tracking that is not a play."))
        return NCAABGuide(id: pick.id, title: (pick.half ? "1st Half " : "") + marketName(pick.kind), lead: pickTitle(pick), text: text, notes: notes)
    }

    private func marginText(_ homeMargin: Double) -> String {
        abs(homeMargin) < 0.05 ? "a tie" : "\(team(homeMargin > 0).name) ahead by \(NCAABMatchupStyle.number(abs(homeMargin)))"
    }

    private func spreadRule(_ name: String, _ line: Double, half: Bool) -> String {
        let end = half ? " at halftime" : ""
        let points = abs(line)
        let whole = points == points.rounded()
        if points < 0.01 { return "\(name) needs to be ahead\(end). A tie is a push." }
        let push = whole ? " A margin of exactly \(Int(points)) is a push." : ""
        if line < 0 {
            return "\(name) needs to lead by \(Int(points.rounded(.down)) + 1) or more\(end)." + push
        }
        let cushion = Int(points.rounded(.up)) - 1
        return (cushion == 0
            ? "\(name) covers with a lead or a tie\(end)."
            : "\(name) covers with a lead, a tie, or a deficit of \(cushion) or less\(end).") + push
    }

    private func agentGuide(_ c: GameAgentConsensus) -> NCAABGuide {
        var notes: [NCAABGuide.Note] = [
            .init(heading: "Who counts?", text: "\(c.agents) public agents made picks on this game. The percentage only uses the \(c.marketAgents) that bet this market."),
            .init(heading: "Where the picks landed", text: c.barLegend.joined(separator: " · ")),
            .init(heading: "Reading the stack", text: "The faces belong to agents on this side, and the plus number counts the rest. The percentage shows agreement among agents, not the chance of winning.")
        ]
        if let rank = c.slateRankLabel { notes.append(.init(heading: "Compared with today’s games", text: "This game ranks \(rank) for agent agreement.")) }
        return NCAABGuide(id: "agents", title: "Agent Agreement", lead: c.side, text: c.headline, notes: notes)
    }

    private var publicGuide: NCAABGuide {
        NCAABGuide(id: "public", title: "Public Betting", lead: "Tickets and money",
            text: "Tickets count individual bets. Money counts dollars wagered. A team can lead in tickets and trail in dollars if the other side attracts larger bets.",
            notes: [
                .init(heading: "Who leads?", text: "The logo sits in the larger slice. The team and line above the pies are the side with more spread tickets."),
                .init(heading: "What it tells you", text: "These shares describe how people are betting. They are not a WagerProof pick.")
            ])
    }

    private var movementGuide: NCAABGuide {
        var notes: [NCAABGuide.Note] = []
        for market in [PublicMarket.spread, .ml, .total] {
            guard let split = publicSplits[market], let open = split.openAway, let now = split.nowAway else { continue }
            let format: (Double) -> String = { PublicBetting.formatLine(market, $0) }
            var text = "\(market == .total ? "" : awayLabel + " ")\(format(open)) → \(format(now))"
            if market != .total, let homeOpen = split.openHome, let homeNow = split.nowHome {
                text += "\n\(homeLabel) \(format(homeOpen)) → \(format(homeNow))"
            }
            notes.append(.init(heading: market.label, text: text))
        }
        return NCAABGuide(id: "movement", title: "Line Movement", lead: "Opening line to now",
            text: "Movement compares the opening number with the latest consensus number. Toward a team means its line got harder to beat. The arrows show direction, not a new pick.", notes: notes)
    }

    private var linesGuide: NCAABGuide {
        NCAABGuide(id: "lines", title: "Market Lines", lead: "One number per market",
            text: "These are the market numbers this page compares with WagerProof. They are not quotes from a single sportsbook, so check your book before betting.",
            notes: [
                .init(heading: "Reading the odds", text: "Positive odds show the profit on a $100 stake. Negative odds show how much you would stake to win $100 in profit."),
                .init(heading: "1st half", text: "First-half lines settle on the halftime score. They come from the last model run and may have moved since.")
            ])
    }

    private var historyGuide: NCAABGuide {
        NCAABGuide(id: "history", title: "Matchup History", lead: "Meetings on file",
            text: "Each row is a game between these two teams that appears in both season logs, newest first.",
            notes: [
                .init(heading: "Winning margin", text: "Mint marks the winning score. The bar uses the winner’s color and grows with the margin."),
                .init(heading: "Total", text: "Both scores added together, with over, under or push against that game’s line when it is on file.")
            ])
    }

    private func scoreGuide(away: Double, home: Double) -> NCAABGuide {
        NCAABGuide(id: "score", title: "Projected Score", lead: home == away ? "A projected tie" : "\(team(home > away).name) by \(NCAABMatchupStyle.number(abs(home - away)))",
            text: "WagerProof projects \(NCAABMatchupStyle.number(away)) points for \(game.awayTeam) and \(NCAABMatchupStyle.number(home)) for \(game.homeTeam). The scoreboard rounds to the nearest point.",
            notes: [.init(heading: "Why the picks can differ", text: "A team can win the game and still miss the spread. The spread and total picks also have their own projections, so they may not add up to this exact score.")])
    }

    private var projectionsGuide: NCAABGuide {
        NCAABGuide(id: "projections", title: "Model Projections", lead: "Margin and total",
            text: "Team scores are not posted for this game. These are the model’s projected winning margin and combined points.")
    }

    private var teamTotalGuide: NCAABGuide {
        NCAABGuide(id: "team_total", title: "Team Total", lead: "One team’s points",
            text: "A team total counts only that team’s points, regardless of who wins. No team total line is posted in our college feed, so there is no pick here.",
            notes: [.init(heading: "Reading the records", text: "The record counts how often each team went over or under its own total. O is over, U is under. Tap a team for its game log.")])
    }

    private var trendsGuide: NCAABGuide {
        NCAABGuide(id: "trends", title: "Betting Trends", lead: "Records in similar spots",
            text: "Each row compares how both teams have done in the situation they face today, such as after a loss or as a home favorite.",
            notes: [.init(heading: "Sample size", text: "Situational records can come from a small number of games. Open the full table to see every record.")])
    }

    private var accuracyGuide: NCAABGuide {
        NCAABGuide(id: "accuracy", title: "Model Accuracy", lead: "How similar picks have done",
            text: "The percentage shows how often the model was right on past games with a gap about this size. The number of games is listed underneath.",
            notes: [.init(heading: "Different run, different pick", text: "These rows use the line from the accuracy run. If the line has moved, the pick here can differ from the one above.")])
    }

    private var statsGuide: NCAABGuide {
        NCAABGuide(id: "stats", title: "Team Stats", lead: "Season ratings",
            text: "Adjusted offense and defense are points scored and allowed per 100 possessions, adjusted for the opponent. Lower is better on defense. Green marks the better team.",
            notes: [
                .init(heading: "Tempo", text: "Possessions per 40 minutes. A faster pace usually means more points for both teams."),
                .init(heading: "Luck", text: "How far a team’s record sits above or below what its scoring would suggest.")
            ])
    }

    private var thrillGuide: NCAABGuide {
        NCAABGuide(id: "thrill", title: "Thrill Score", lead: "How watchable this looks",
            text: "A higher score points to a closer or better matchup. It says nothing about which side to bet.")
    }

    private var signalsGuide: NCAABGuide {
        NCAABGuide(id: "signals", title: "Other Signals", lead: "Reads on other markets",
            text: "These signals fired on this game for a market without its own widget here. Tap one for its trigger and record.")
    }
}

/// Gives `scrollTo` a target that clears the pinned odds without adding space.
private struct NCAABAnchor: ViewModifier {
    let id: String
    let height: CGFloat
    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: height).allowsHitTesting(false).id(id)
            content
        }
        .padding(.top, -height)
    }
}

struct NCAABTrendOpen: Identifiable {
    let team: String
    let abbr: String
    let logoURL: String?
    let colors: TeamColorPair
    let marketId: String
    let label: String
    let games: [NCAABGameLog]
    var id: String { "\(team)-\(marketId)" }
}

// Local helper — same shape as the one in NCAABGameCard.swift.
private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
