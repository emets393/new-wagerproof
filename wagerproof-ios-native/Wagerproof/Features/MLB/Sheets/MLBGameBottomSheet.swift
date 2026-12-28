import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// Full MLB matchup page: header with the projected winner, a recommended-plays
/// summary, then one always-open widget per market.
///
/// Only the projected winner's avatar carries a check. The value pick can be the other team.
///
/// Postponed games short-circuit to a simple banner.
struct MLBGameBottomSheet: View {
    @Environment(AchievementsStore.self) private var achievements
    let game: MLBGame
    var onClose: () -> Void = {}
    /// False in carousel mode, where the carousel owns the shared team glow.
    var showAura: Bool = true
    /// Carousel-only safe-area insets. The carousel bleeds the page under the
    /// nav bar / home indicator, so it passes the real insets here to keep the
    /// header beside the back button and the last widget above the strip.
    var heroTopInset: CGFloat = 0
    var contentBottomInset: CGFloat = 0
    /// Player-props widget plumbing — the carousel owns the zoom namespace + the
    /// selected-prop navigation, so tapping a player here pushes its prop page.
    var propNamespace: Namespace.ID? = nil
    var onSelectProp: (PlayerPropSelection) -> Void = { _ in }

    @State private var bookOdds: SportsbookGameOdds?
    @AppStorage(SportsbookPreference.defaultsKey) private var preferredBookKeysRaw: String = ""
    /// Fallback zoom namespace for standalone use (no carousel parent).
    @Namespace private var fallbackPropNS
    /// Slate-wide trends store injected by the carousel — one fetch serves
    /// every page. nil (previews/standalone) falls back to a sheet-local
    /// store hydrated in `.task`.
    var trendsStore: MLBBettingTrendsStore? = nil
    @State private var localTrendsStore = MLBBettingTrendsStore()
    private var resolvedTrendsStore: MLBBettingTrendsStore { trendsStore ?? localTrendsStore }

    /// Slate-wide F5 splits store — same injected-or-local pattern as trends.
    var f5Store: MLBF5SplitsStore? = nil
    @State private var localF5Store = MLBF5SplitsStore()
    private var resolvedF5Store: MLBF5SplitsStore { f5Store ?? localF5Store }

    /// Which insight widget's expanded surface is presented (trends matrix /
    /// full props list / full F5 breakdown). One `.sheet(item:)` for all three.
    @State private var insightDetail: MLBInsightDetail?
    /// Tapped parlay → expanded ticket in a bottom sheet.
    @State private var selectedParlay: ParlayTicket?
    @State private var bookBoard: MLBBookLine?
    @State private var publicSplits: [PublicMarket: MLBPublicSplit] = [:]
    @State private var publicLoaded = false
    @State private var collapse = MatchupCollapse()

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.matchupStripHidden) private var stripHidden
    @Environment(PropsStore.self) private var propsStore
    @Environment(ParlayGodStore.self) private var parlayGodStore
    /// Optional: previews and the screenshot harness render without them.
    @Environment(AgentConsensusStore.self) private var consensusStore: AgentConsensusStore?
    @Environment(ProAccessStore.self) private var access: ProAccessStore?

    // Slate-wide companion stores, injected by the carousel (the live call
    // site). Kept optional so previews + parity screenshots can render
    // without DB wiring — their sections simply hide when nil.
    var accuracyStore: MLBBucketAccuracyStore? = nil
    var regressionStore: MLBRegressionReportStore? = nil

    private enum Anchor: String { case top, moneyline, total, publicBetting }

    /// Game keys used by `AgentPickRationaleWidget` to decide whether to
    /// render. Mirrors RN: `[game.game_pk, "{away}_{home}"]`. The audit
    /// store compares against the selected pick's `gameId`.
    private var agentGameKeys: [String?] {
        [
            String(game.gamePk),
            "\(game.awayAbbr)_\(game.homeAbbr)",
            game.awayTeamName.flatMap { aw in game.homeTeamName.map { "\(aw)_\($0)" } }
        ]
    }

    private var canvas: Color { colorScheme == .dark ? Color(hex: 0x0B0C0E) : Color.appSurface }
    @Environment(\.matchupBar) private var barLayout
    private var pinnedHeight: CGFloat { barLayout.height }
    private var selectedBooks: Set<String> { SportsbookPreference.decode(preferredBookKeysRaw) }

    private var away: MLBTeamRef {
        MLBTeamRef(logoUrl: game.awayLogoUrl, abbr: game.awayAbbr,
                   name: game.awayTeamFullName ?? game.awayTeamName ?? game.awayTeam ?? "")
    }
    private var home: MLBTeamRef {
        MLBTeamRef(logoUrl: game.homeLogoUrl, abbr: game.homeAbbr,
                   name: game.homeTeamFullName ?? game.homeTeamName ?? game.homeTeam ?? "")
    }
    private func team(isHome: Bool) -> MLBTeamRef { isHome ? home : away }

    private func pickLogo(_ ref: MLBTeamRef, _ size: CGFloat) -> some View {
        ref.logo(size).overlay(alignment: .bottomTrailing) {
            if let winnerIsHome, ref.abbr == team(isHome: winnerIsHome).abbr {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette).foregroundStyle(.black, MLBMatchupStyle.green)
                    .font(.system(size: 14)).background(canvas, in: Circle()).offset(x: 2, y: 2)
                    .accessibilityLabel("Projected winner")
            }
        }
    }

    /// Straight-up winner from the full-game win probability; nil when even.
    private var winnerIsHome: Bool? {
        if let p = game.mlHomeWinProb ?? game.mlAwayWinProb.map({ 1 - $0 }) {
            return p == 0.5 ? nil : p > 0.5
        }
        return nil
    }

    // MARK: - Body

    private func savedPick(_ pick: MoneylinePick, f5: Bool = false) -> WatchlistPick? {
        .matchupPick(.mlb, id: GameConsensusKey.mlb(game), date: game.officialDate, time: game.gameTimeEt,
                     away: away.name, home: home.name, awayCode: away.abbr, homeCode: home.abbr,
                     market: .moneyline, side: pick.isHome ? .home : .away, line: nil, title: moneylineText(pick),
                     odds: pick.price, qualifier: f5 ? "1st 5" : nil)
    }

    private func savedPick(_ pick: TotalPick, f5: Bool = false) -> WatchlistPick? {
        .matchupPick(.mlb, id: GameConsensusKey.mlb(game), date: game.officialDate, time: game.gameTimeEt,
                     away: away.name, home: home.name, awayCode: away.abbr, homeCode: home.abbr,
                     market: .total, side: pick.isOver ? .over : .under, line: pick.line, title: totalText(pick),
                     odds: pick.price, qualifier: f5 ? "1st 5" : nil)
    }

    var body: some View {
        Group {
            if game.isPostponed == true {
                ScrollView {
                    postponedBanner
                        .padding(16)
                        .padding(.top, heroTopInset > 0 ? heroTopInset + 44 : 0)
                }
                .compactMatchup(collapse, height: pinnedHeight) { Spacer() }
            } else {
                page
            }
        }
        .weatherPrecipitation(WeatherPrecipitationKind.from(sky: game.sky))
        .background { if showAura { canvas.ignoresSafeArea() } }
        .toolbarBackground(.hidden, for: .navigationBar)
        .presentationDetents([.fraction(0.85), .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.disabled)
        .task { await achievements.record(.gameAnalysis) }
        .task(id: game.gamePk) {
            bookOdds = nil
            publicSplits = [:]
            publicLoaded = false
            // No-ops when the carousel-injected stores are already fresh; only
            // the standalone/preview fallback stores actually fetch here. The
            // hydrates run concurrently — independent tables.
            async let t: () = resolvedTrendsStore.refreshIfNeeded()
            async let f: () = resolvedF5Store.refreshIfStale()
            async let p: () = propsStore.refreshMLB()
            async let g: () = parlayGodStore.refreshIfNeeded()
            async let b: () = loadSportsbookOdds()
            async let s: () = loadPublicSplits()
            _ = await (t, f, p, g, b, s)
        }
        // Keyed on access too: the entitlement often resolves after the page
        // appears, and the RPC is only worth calling for people who can see it.
        .task(id: "\(game.gamePk)-\(canSeeAgents)") {
            guard canSeeAgents else { return }
            await consensusStore?.ensureLoaded(sport: .mlb, date: GameDateGrouping.dateKey(from: game.officialDate))
        }
        // Expanded insight surfaces — full trends matrix / props list / F5
        // breakdown — share one sheet slot.
        .sheet(item: $insightDetail) { detail in
            switch detail {
            case .trends(let trends):
                BettingTrendsDetailSheet(
                    awayName: trends.awayTeam.teamName,
                    homeName: trends.homeTeam.teamName,
                    timeDisplay: MLBTrendsMatrixAdapter.timeDisplay(for: trends),
                    stripeColors: MLBTrendsMatrixAdapter.stripeColors(for: trends),
                    accent: MLBTrendsMatrixAdapter.accent,
                    sections: MLBTrendsMatrixAdapter.sections(for: trends),
                    guide: .mlb,
                    avatar: MLBTrendsMatrixAdapter.avatarProvider(for: trends),
                    onViewMatchup: nil   // already on the matchup page
                )
            case .props(let matchup):
                MatchupPropsDetailSheet(matchup: matchup)
            case .f5(let matchup):
                F5SplitsDetailSheet(matchup: matchup)
            }
        }
        .sheet(item: $selectedParlay) { ticket in
            ParlayGodDetailSheet(ticket: ticket, saveTicket: { savedParlay(ticket) })
        }
        .sheet(item: $bookBoard) { line in
            SportsbookLinesSheet(
                quotes: line.quotes,
                selectedBookKeys: selectedBooks,
                marketTitle: line.market,
                selectionTitle: line.selection,
                formatLine: { line.format($0) }
            )
            .presentationDetents([.medium, .large])
        }
    }

    private var page: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header.expandedMatchup(collapse, height: pinnedHeight).id(Anchor.top)
                    VStack(alignment: .leading, spacing: 0) {
                        recommendedPlays(proxy)
                        moneylineWidget(f5: false).background(alignment: .top) { anchor(.moneyline) }
                        projectedScoreWidget
                        totalWidget(f5: false).background(alignment: .top) { anchor(.total) }
                        moneylineWidget(f5: true)
                        totalWidget(f5: true)
                        firstFiveScoreWidget
                        f5SplitsSection
                        regressionPicksSection
                        playerPropsSection
                        publicBettingWidget.background(alignment: .top) { anchor(.publicBetting) }
                        lineMovementWidget
                        sportsbookLinesWidget
                        parlaysSection
                        bettingTrendsSection
                        signalsWidget
                        MatchupAgentPicks(
                            sport: .mlb,
                            gameID: GameConsensusKey.mlb(game),
                            away: game.awayTeam ?? away.name,
                            home: game.homeTeam ?? home.name
                        )
                        // Renders only when the audit store has a selected pick
                        // for this game; the widget self-gates.
                        AgentPickRationaleWidget(gameKeys: agentGameKeys)
                            .padding(.top, 24)
                    }
                    .padding(.horizontal, 20)
                    .id(game.gamePk)
                }
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
                .padding(.bottom, contentBottomInset + 42)
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Int.self) {
                Int(max(0, $0.contentOffset.y + $0.contentInsets.top) / 12)
            } action: { old, new in
                let hidden = new > 0 && new > old
                if stripHidden.wrappedValue != hidden { stripHidden.wrappedValue = hidden }
            }
            .compactMatchup(collapse, height: pinnedHeight) {
                Button { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Anchor.top, anchor: .top) } } label: { pinnedOdds }
                    .buttonStyle(.plain).accessibilityLabel("Back to top")
            }
        }
    }

    /// Scroll target raised above its widget so the pinned odds bar doesn't
    /// cover the title it lands on.
    private func anchor(_ id: Anchor) -> some View {
        Color.clear
            .frame(height: 1)
            .id(id)
            .padding(.top, 18 - pinnedHeight)
            .accessibilityHidden(true)
    }

    private func jump(_ proxy: ScrollViewProxy, to id: Anchor) {
        withAnimation(.easeOut(duration: 0.28)) { proxy.scrollTo(id, anchor: .top) }
    }

    // MARK: - Header

    private var pinnedOdds: some View {
        HStack(spacing: 8) {
            away.logo(28)
            pinnedCell(game.awayAbbr, MLBFormatting.moneyline(game.awayMl))
            pinnedCell("RUN LINE", "\(MLBFormatting.spread(game.awaySpread)) / \(MLBFormatting.spread(game.homeSpread))")
            pinnedCell("O/U", MLBFormatting.line(game.totalLine))
            pinnedCell(game.homeAbbr, MLBFormatting.moneyline(game.homeMl))
            home.logo(28)
        }
        .frame(height: 48)
        .contentShape(Rectangle())
    }

    private func pinnedCell(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.system(size: 9, weight: .medium)).tracking(0.6).foregroundStyle(Color.appTextSecondary)
            Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Color.appTextPrimary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        VStack(spacing: 22) {
            HStack(spacing: 8) {
                Text(MLBFormatting.dateLabel(game.officialDate)).foregroundStyle(Color.appTextPrimary)
                Text(MLBFormatting.gameTime(game.gameTimeEt)).foregroundStyle(Color.appTextSecondary)
                if let final = game.isFinalPrediction {
                    Text(final ? "Final" : "Preliminary")
                        .foregroundStyle(final ? MLBMatchupStyle.green : Color.appAccentAmber)
                        .accessibilityLabel(final ? "Final projection" : "Preliminary projection")
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(height: 34)
            .padding(.horizontal, heroTopInset > 0 ? 66 : 20)

            HStack(spacing: 12) {
                headerTeam(isHome: false)
                Text("@").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.appTextSecondary)
                headerTeam(isHome: true)
            }

            HStack(alignment: .top, spacing: 8) {
                oddsColumn("Moneyline", MLBFormatting.moneyline(game.awayMl), MLBFormatting.moneyline(game.homeMl))
                oddsColumn("Run line", MLBFormatting.spread(game.awaySpread), MLBFormatting.spread(game.homeSpread))
                VStack(spacing: 5) {
                    Text("Total").font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                    Text(MLBFormatting.line(game.totalLine))
                        .font(.system(size: 16, weight: .semibold)).monospacedDigit().foregroundStyle(Color.appTextPrimary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, 20)

            VStack(spacing: 11) {
                if game.awaySpName != nil || game.homeSpName != nil {
                    HStack(spacing: 12) {
                        pitcher(game.awaySpName, confirmed: game.awaySpConfirmed)
                        pitcher(game.homeSpName, confirmed: game.homeSpConfirmed)
                    }
                }
                weatherRow
            }
            .padding(.horizontal, 20)
        }
        .padding(.top, heroTopInset > 0 ? heroTopInset : 18)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background {
            if showAura {
                RadialGradient(colors: [away.tint.opacity(0.32), .clear], center: .topLeading, startRadius: 0, endRadius: 300)
                RadialGradient(colors: [home.tint.opacity(0.32), .clear], center: .topTrailing, startRadius: 0, endRadius: 300)
            }
        }
    }

    private func headerTeam(isHome: Bool) -> some View {
        let ref = team(isHome: isHome)
        let wins = winnerIsHome == isHome
        let disc = ref.logo(76)
            .overlay { if wins { Circle().stroke(MLBMatchupStyle.green, lineWidth: 2.5).padding(-3) } }
            .overlay(alignment: isHome ? .bottomLeading : .bottomTrailing) {
                if wins {
                    // Overlaps the disc, then runs outward under the team name.
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                        Text("Projected Winner")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MLBMatchupStyle.green)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(canvas, in: Capsule())
                    .overlay(Capsule().stroke(MLBMatchupStyle.green, lineWidth: 1))
                    .fixedSize()
                    .offset(x: isHome ? 18 : -18, y: 11)
                }
            }
        let label = Text(ref.abbr)
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(Color.appTextPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.bottom, wins ? 18 : 0)
        return HStack(spacing: 14) {
            if isHome { disc; label } else { label; disc }
        }
        .frame(maxWidth: .infinity, alignment: isHome ? .leading : .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ref.name.isEmpty ? ref.abbr : ref.name)\(wins ? ", projected winner" : "")")
    }

    private func oddsColumn(_ title: String, _ awayValue: String, _ homeValue: String) -> some View {
        VStack(spacing: 5) {
            Text(title).font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
            Text("\(awayValue) / \(homeValue)")
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Color.appTextPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(game.awayAbbr) \(awayValue), \(game.homeAbbr) \(homeValue)")
    }

    private func pitcher(_ name: String?, confirmed: Bool?) -> some View {
        HStack(spacing: 5) {
            Text("SP").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.appTextSecondary)
            Text(name ?? "TBD").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.appTextPrimary)
            if name != nil {
                Text(confirmed == true ? "Confirmed" : "Expected")
                    .font(.system(size: 11))
                    .foregroundStyle(confirmed == true ? Color.appTextSecondary : Color.appAccentAmber)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var weatherRow: some View {
        if game.temperatureF != nil || game.sky != nil || game.windSpeedMph != nil {
            HStack(spacing: 12) {
                if let sky = game.sky { Label(sky, systemImage: skyIcon(sky)) }
                if let temp = game.temperatureF {
                    Label("\(Int(temp.rounded()))°F", systemImage: "thermometer.medium").foregroundStyle(temperatureTint(temp))
                }
                if let wind = game.windSpeedMph {
                    Label(["\(Int(wind.rounded())) mph", game.windDirection].compactMap { $0 }.joined(separator: " "), systemImage: "wind")
                }
            }
            .labelStyle(MLBWeatherLabelStyle())
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.appTextSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        if let venue = game.venueName, !venue.isEmpty {
            Text(venue).font(.system(size: 12)).foregroundStyle(Color.appTextSecondary).lineLimit(1)
        }
    }

    private func temperatureTint(_ temp: Double) -> Color {
        if temp <= 35 { return Color.appAccentBlue }
        if temp >= 80 { return Color.appAccentRed }
        return Color.appAccentAmber
    }

    /// Mirrors RN `getSkyIcon` — maps a sky-condition string to a SF
    /// Symbols name closest to the MaterialCommunityIcons RN equivalent.
    private func skyIcon(_ sky: String) -> String {
        let s = sky.lowercased()
        if s.contains("storm") || s.contains("thunder") { return "cloud.bolt.rain" }
        if s.contains("rain") || s.contains("shower") { return "cloud.rain" }
        if s.contains("snow") || s.contains("flurr") { return "snowflake" }
        if s.contains("overcast") { return "cloud" }
        if s.contains("cloud") || s.contains("partly") { return "cloud.sun" }
        if s.contains("fog") || s.contains("haz") { return "cloud.fog" }
        if s.contains("clear") || s.contains("sunny") { return "sun.max" }
        return "cloud.sun"
    }

    // MARK: - Pick data

    private struct MoneylinePick {
        let isHome: Bool
        let probability: Double
        let implied: Double?
        let edge: Double?
        let storedEdge: Double?
        let price: Int?
        let board: SportsbookMarketQuotes?
        let outcome: MoneylineOutcome?
    }

    /// Higher edge if both sides have one, else higher win probability. Same
    /// precedence as web.
    private func moneylinePick(f5: Bool) -> MoneylinePick? {
        let homeProb = f5 ? game.f5HomeWinProb : game.mlHomeWinProb
        let awayProb = f5 ? game.f5AwayWinProb : game.mlAwayWinProb
        let homeEdge = f5 ? game.f5HomeMlEdgePct : game.homeMlEdgePct
        let awayEdge = f5 ? game.f5AwayMlEdgePct : game.awayMlEdgePct
        let isHome: Bool
        if let homeEdge, let awayEdge {
            isHome = homeEdge >= awayEdge
        } else if let homeProb, let awayProb {
            isHome = homeProb >= awayProb
        } else { return nil }
        guard let probability = isHome ? homeProb : awayProb, probability.isFinite else { return nil }

        let storedEdge = isHome ? homeEdge : awayEdge
        let board = quotes(f5 ? .firstFiveMoneyline(isHome: isHome) : .moneyline(isHome: isHome))
        // The break-even rate and edge both derive from this one price, so the
        // rail can't disagree with the number under it.
        let price = board?.preferred(selectedBooks)?.price
            ?? (isHome ? (f5 ? game.f5HomeMl : game.homeMl) : (f5 ? game.f5AwayMl : game.awayMl))
                .flatMap { abs($0) >= 100 ? $0 : nil }
        let outcome = price.flatMap { price in
            probability > 0 && probability < 1
                ? MoneylineOutcome(price: price, modelProbability: probability, scale: .mlb) : nil
        }
        let storedImplied = isHome
            ? (f5 ? game.f5HomeImpliedProb : game.homeImpliedProb)
            : (f5 ? game.f5AwayImpliedProb : game.awayImpliedProb)
        return MoneylinePick(
            isHome: isHome,
            probability: probability,
            implied: outcome.map { $0.breakEvenPercent / 100 } ?? storedImplied ?? storedEdge.map { probability - $0 / 100 },
            edge: outcome?.edge ?? storedEdge,
            storedEdge: storedEdge,
            price: price,
            board: board,
            outcome: outcome
        )
    }

    private struct TotalPick {
        let isOver: Bool
        let line: Double?
        let fair: Double?
        let storedEdge: Double?
        let price: Int?
        let board: SportsbookMarketQuotes?
        /// Runs in the pick's favor; negative when the shown line has moved past
        /// the projection.
        var gap: Double? {
            guard let line, let fair else { return nil }
            return isOver ? fair - line : line - fair
        }
    }

    private func totalPick(f5: Bool) -> TotalPick? {
        let storedEdge = f5 ? game.f5OuEdge : game.ouEdge
        let isOver: Bool
        if f5 {
            guard let storedEdge else { return nil }
            isOver = storedEdge >= 0
        } else {
            guard let direction = game.ouDirection else { return nil }
            isOver = direction == "OVER"
        }
        let board = quotes(f5 ? .firstFiveTotal(isOver: isOver) : .total(isOver: isOver))
        let quote = board?.preferred(selectedBooks)
        return TotalPick(
            isOver: isOver,
            line: quote?.line ?? (f5 ? game.f5TotalLine : game.totalLine),
            fair: f5 ? game.f5FairTotal : game.ouFairTotal,
            storedEdge: storedEdge,
            price: quote?.price,
            board: board
        )
    }

    private func quotes(_ market: SportsbookMarket) -> SportsbookMarketQuotes? {
        guard let found = bookOdds?.quotes(for: market), !found.quotes.isEmpty else { return nil }
        return found
    }

    private func loadSportsbookOdds() async {
        let odds = await SportsbookOddsService.shared.mlbOdds(gamePk: game.gamePk)
        if !Task.isCancelled { bookOdds = odds }
    }

    private func loadPublicSplits() async {
        let board = (try? await PublicBettingService.loadBoard()) ?? []
        guard !Task.isCancelled else { return }
        let awayName = game.awayTeamName ?? game.awayTeam ?? ""
        let homeName = game.homeTeamName ?? game.homeTeam ?? ""
        if let match = PublicGameMatch.find(in: board, sport: "mlb", away: awayName, home: homeName, date: game.officialDate) {
            // The matcher accepts a board that lists the clubs the other way round.
            let boardAway = MLBTeams.logoUrl(for: match.away)
            let swapped = boardAway != nil && boardAway == MLBTeams.logoUrl(for: homeName)
            publicSplits = match.reads.compactMapValues { MLBPublicSplit($0, swapped: swapped) }
        }
        publicMarket = publicMarkets.first { publicSplits[$0]?.hasTickets == true } ?? .spread
        publicLoaded = true
    }

    // MARK: - Recommended plays

    private var canSeeAgents: Bool {
        guard let access else { return true }
        return !access.isLoading && !access.isTierRestricted(.pro)
    }

    @ViewBuilder
    private func recommendedPlays(_ proxy: ScrollViewProxy) -> some View {
        let moneyline = moneylinePick(f5: false)
        let total = totalPick(f5: false)
        let spread = publicSplits[.spread].flatMap { $0.hasTickets ? $0 : nil }
        let consensus = canSeeAgents ? consensusStore?.consensus(for: .mlb, gameId: GameConsensusKey.mlb(game)) : nil
        if moneyline != nil || total != nil || spread != nil || consensus != nil {
            MLBMatchupWidget(title: "Recommended Plays", info: .recommendedPlays) {
                VStack(alignment: .leading, spacing: 26) {
                    if let moneyline {
                        pickRow(moneylineText(moneyline), detail: "Moneyline", strength: .moneyline(edge: moneyline.edge)) {
                            pickLogo(team(isHome: moneyline.isHome), 42)
                        }
                        .matchupSave(open: { jump(proxy, to: .moneyline) }) { savedPick(moneyline) }
                    }
                    if let total {
                        pickRow(totalText(total), detail: "Total", strength: .total(gap: total.gap)) {
                            totalMark(isOver: total.isOver, size: 42)
                        }
                        .matchupSave(open: { jump(proxy, to: .total) }) { savedPick(total) }
                    }
                    if let spread {
                        Rectangle().fill(Color.appTextPrimary.opacity(0.12)).frame(height: 1)
                        Button { jump(proxy, to: .publicBetting) } label: {
                            publicSummary(spread, title: "Public spread bets")
                        }
                        .buttonStyle(.plain)
                    }
                    if let consensus {
                        Rectangle().fill(Color.appTextPrimary.opacity(0.12)).frame(height: 1)
                        agentSummary(consensus)
                    }
                }
            }
        }
    }

    private func moneylineText(_ pick: MoneylinePick) -> String {
        [team(isHome: pick.isHome).nickname, "ML", pick.price.map { MLBFormatting.moneyline($0) }]
            .compactMap { $0 }.joined(separator: " ")
    }

    private func totalText(_ pick: TotalPick) -> String {
        [pick.isOver ? "Over" : "Under", pick.line.map { MLBFormatting.line($0) }].compactMap { $0 }.joined(separator: " ")
    }

    private func pickRow<Mark: View>(
        _ text: String, detail: String, strength: MLBPickStrength, @ViewBuilder mark: () -> Mark
    ) -> some View {
        HStack(spacing: 14) {
            mark()
            VStack(alignment: .leading, spacing: 3) {
                Text(text).mlbPickText().multilineTextAlignment(.leading)
                Text(detail).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
            }
            Spacer(minLength: 8)
            MLBStrengthBars(strength: strength)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func totalMark(isOver: Bool, size: CGFloat) -> some View {
        Image(systemName: isOver ? "arrow.up" : "arrow.down")
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(isOver ? MLBMatchupStyle.green : Color.appAccentBlue)
            .frame(width: size, height: size)
            .background((isOver ? MLBMatchupStyle.green : Color.appAccentBlue).opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }

    private func publicSummary(_ split: MLBPublicSplit, title: String?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                if let title { Text(title).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary) }
                Text(publicSelection(split)).mlbPickText().multilineTextAlignment(.leading)
                movementText(split)
            }
            HStack(spacing: 18) {
                publicPie("of bets", split, percents: (split.ticketsAway, split.ticketsHome))
                if split.hasMoney {
                    publicPie("of money", split, percents: (split.moneyAway, split.moneyHome))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func publicPie(_ title: String, _ split: MLBPublicSplit, percents: (Double, Double)) -> some View {
        let isFirst = percents.0 >= percents.1
        let isTotal = split.market == .total
        let side = team(isHome: !isFirst)
        return MLBSplitPie(
            title: title,
            percent: max(percents.0, percents.1),
            tint: isTotal ? (isFirst ? MLBMatchupStyle.green : Color.appAccentBlue) : side.tint
        ) {
            if isTotal {
                Image(systemName: isFirst ? "arrow.up" : "arrow.down")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(.black)
            } else {
                pickLogo(side, 24)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Majority side with its current number, falling back to the game line.
    private func publicSelection(_ split: MLBPublicSplit) -> String {
        guard split.ticketsAway != split.ticketsHome else { return "Even split" }
        let isFirst = split.ticketsAway > split.ticketsHome
        switch split.market {
        case .total:
            return "\(isFirst ? "Over" : "Under") \(MLBFormatting.line(split.awayNow ?? game.totalLine))"
        case .ml:
            let price = (isFirst ? split.awayNow : split.homeNow).map { PublicBetting.formatLine(.ml, $0) }
                ?? MLBFormatting.moneyline(isFirst ? game.awayMl : game.homeMl)
            return "\(team(isHome: !isFirst).nickname) ML \(price)"
        default:
            let line = (isFirst ? split.awayNow : split.homeNow) ?? (isFirst ? game.awaySpread : game.homeSpread)
            return "\(team(isHome: !isFirst).nickname) \(MLBFormatting.spread(line))"
        }
    }

    private func movement(_ split: MLBPublicSplit) -> (text: String, color: Color)? {
        if split.market == .total {
            guard let open = split.awayOpen, let now = split.awayNow, open != now else { return nil }
            return now > open
                ? ("Moved up from \(MLBFormatting.line(open))", MLBMatchupStyle.green)
                : ("Moved down from \(MLBFormatting.line(open))", MLBMatchupStyle.red)
        }
        guard let toward = split.movedToward else { return nil }
        let isHome = toward == .home
        let open = isHome ? split.homeOpen : split.awayOpen
        let from = open.map { " from \(PublicBetting.formatLine(split.market, $0))" } ?? ""
        // Green when the market moved with the majority of bets, red against it.
        let withPublic = (split.ticketsHome > split.ticketsAway) == isHome
        return ("Moved toward \(team(isHome: isHome).nickname)\(from)", withPublic ? MLBMatchupStyle.green : MLBMatchupStyle.red)
    }

    @ViewBuilder
    private func movementText(_ split: MLBPublicSplit) -> some View {
        if let move = movement(split) {
            Text(move.text).font(.system(size: 14, weight: .medium)).foregroundStyle(move.color)
        }
    }

    private func agentSummary(_ consensus: GameAgentConsensus) -> some View {
        let shown = Array(consensus.avatars.prefix(min(5, consensus.sideAgents)))
        let extra = max(0, consensus.sideAgents - shown.count)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(consensus.agreementPercent >= 50 ? "Agents agree on" : "Most popular with agents")
                    .font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
                HStack(spacing: 10) {
                    if let ref = agentTeam(consensus.side) { pickLogo(ref, 32) }
                    Text(consensus.side.replacingOccurrences(of: " Moneyline", with: " ML")).mlbPickText()
                }
            }
            HStack(spacing: 12) {
                HStack(spacing: -9) {
                    MatchupAgentStack(avatars: shown)
                    if extra > 0 {
                        Text("+\(extra)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.appTextPrimary)
                            .frame(width: 36, height: 36)
                            .background(Color.appSurfaceMuted, in: Circle())
                            .overlay(Circle().stroke(canvas, lineWidth: 2))
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    // A percentage of a handful of agents overstates the read.
                    if consensus.verdict != .tooFew {
                        Text("\(consensus.agreementPercent)% agree").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.appTextPrimary)
                    }
                    Text("\(consensus.sideAgents)/\(consensus.marketAgents) agents").font(.system(size: 13)).foregroundStyle(Color.appTextSecondary)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func agentTeam(_ side: String) -> MLBTeamRef? {
        [away, home].first { ref in
            side.localizedCaseInsensitiveContains(ref.nickname) || side.split(separator: " ").contains { $0 == ref.abbr }
        }
    }

    // MARK: - Projections

    @ViewBuilder
    private func moneylineWidget(f5: Bool) -> some View {
        if let pick = moneylinePick(f5: f5) {
            let ref = team(isHome: pick.isHome)
            // Axis runs from the away club (left) to the home club (right).
            let vegasHome = pick.implied.map { pick.isHome ? $0 : 1 - $0 }
            let modelHome = pick.isHome ? pick.probability : 1 - pick.probability
            let reach = max(abs(modelHome - 0.5), abs((vegasHome ?? 0.5) - 0.5)) > 0.28 ? 0.5 : 0.3
            let strength = MLBPickStrength.moneyline(edge: pick.edge)
            MLBMatchupWidget(title: f5 ? "1st 5 Innings Moneyline" : "Moneyline", info: f5 ? .firstFiveMoneyline : .moneyline) {
                VStack(alignment: .leading, spacing: 26) {
                    pickRow(moneylineText(pick), detail: f5 ? "1st 5 innings · leads after five" : "Full game", strength: strength) {
                        pickLogo(ref, 42)
                    }
                    MLBMarkerRail(
                        vegas: vegasHome.map { home in
                            .init(position: 0.5 + (home - 0.5) / (2 * reach), label: percent(pick.implied))
                        },
                        model: .init(position: 0.5 + (modelHome - 0.5) / (2 * reach), label: percent(pick.probability)),
                        team: ref,
                        tint: ref.tint,
                        axis: ("\(game.awayAbbr) favored", "50%", "\(game.homeAbbr) favored")
                    )
                    evidence(moneylineSentence(pick, team: ref, f5: f5))
                    bestBook(pick.board, market: f5 ? "1st 5 Moneyline" : "Moneyline", selection: "\(ref.abbr) moneyline")
                    records(moneylineRecords(pick, f5: f5))
                    if !f5 { situationalSignals(moneylineTrendSignals) }
                }
            }.matchupSave { savedPick(pick, f5: f5) }
        }
    }

    private func percent(_ value: Double?) -> String {
        value.map { String(format: "%.1f%%", $0 * 100) } ?? "-"
    }

    private func moneylineSentence(_ pick: MoneylinePick, team: MLBTeamRef, f5: Bool) -> String {
        if let outcome = pick.outcome { return outcome.headline(team: team.nickname) }
        var body = "The model gives \(team.nickname) a \(percent(pick.probability)) chance to \(f5 ? "lead through five" : "win")"
        if let edge = pick.edge { body += ", a \(String(format: "%+.1f", edge))-point gap to the market" }
        return body + "."
    }

    @ViewBuilder
    private func totalWidget(f5: Bool) -> some View {
        if let pick = totalPick(f5: f5) {
            let tint = pick.isOver ? MLBMatchupStyle.green : Color.appAccentBlue
            MLBMatchupWidget(title: f5 ? "1st 5 Innings Total" : "Total", info: f5 ? .firstFiveTotal : .total) {
                VStack(alignment: .leading, spacing: 26) {
                    pickRow(totalText(pick), detail: f5 ? "1st 5 innings runs" : "Full game runs", strength: .total(gap: pick.gap)) {
                        totalMark(isOver: pick.isOver, size: 42)
                    }
                    if let fair = pick.fair, fair.isFinite {
                        let middle = (((pick.line ?? fair) + fair) / 2).rounded()
                        let reach = max(2, ceil(max(abs(fair - middle), abs((pick.line ?? fair) - middle)) + 0.5))
                        MLBMarkerRail(
                            vegas: pick.line.map { .init(position: 0.5 + ($0 - middle) / (2 * reach), label: MLBFormatting.line($0)) },
                            model: .init(position: 0.5 + (fair - middle) / (2 * reach), label: String(format: "%.1f", fair)),
                            team: nil,
                            tint: tint,
                            axis: (MLBFormatting.line(middle - reach), "\(MLBFormatting.line(middle)) runs", MLBFormatting.line(middle + reach))
                        )
                        evidence(totalSentence(pick, fair: fair, f5: f5))
                    }
                    bestBook(pick.board, market: f5 ? "1st 5 Total" : "Total", selection: totalText(pick))
                    records(totalRecords(pick, f5: f5))
                    if !f5 { situationalSignals(totalTrendSignals) }
                }
            }.matchupSave { savedPick(pick, f5: f5) }
        }
    }

    private func totalSentence(_ pick: TotalPick, fair: Double, f5: Bool) -> String {
        let scope = f5 ? " through five innings" : ""
        guard let gap = pick.gap else { return String(format: "WagerProof projects %.1f runs\(scope).", fair) }
        if gap <= 0 {
            return String(format: "WagerProof projects %.1f runs\(scope). This line has already moved past that number.", fair)
        }
        return String(format: "WagerProof projects %.1f runs\(scope), %.1f \(pick.isOver ? "above" : "below") the line.", fair, gap)
    }

    private func evidence(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .lineSpacing(3)
            .foregroundStyle(Color.appTextSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func bestBook(_ board: SportsbookMarketQuotes?, market: String, selection: String) -> some View {
        if let board, board.best != nil {
            BestBookChip(
                quotes: board,
                selectedBookKeys: selectedBooks,
                marketTitle: market,
                selectionTitle: selection,
                formatLine: { MLBFormatting.line($0) }
            )
        }
    }

    // MARK: - Records & signals

    @ViewBuilder
    private func records(_ rows: [MLBRecordRow]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Records").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.appTextPrimary)
                ForEach(Array(rows.enumerated()), id: \.offset) { $0.element }
            }
        }
    }

    /// The historical buckets were fit against the STORED edge column, so a
    /// re-derived edge would look up the wrong bucket.
    private func bucketRecord(_ betType: String, edge: Double?, side: String? = nil, direction: String? = nil) -> MLBRecordRow? {
        guard let edge, let data = accuracyStore?.data,
              let hit = MLBBucketHelper.lookup(accuracy: data, betType: betType, edge: edge, side: side, direction: direction)
        else { return nil }
        return MLBRecordRow(team: nil, label: "WagerProof at this edge", value: "\(hit.record) · \(String(format: "%.0f%%", hit.winPct))")
    }

    private func moneylineRecords(_ pick: MoneylinePick, f5: Bool) -> [MLBRecordRow] {
        let bucket = bucketRecord(f5 ? "f5_ml" : "full_ml", edge: pick.storedEdge, side: pick.isHome ? "home" : "away")
        if f5 {
            return [bucket].compactMap { $0 } + splitRecords { "\($0.f5Record)" }
        }
        return [bucket].compactMap { $0 } + situationRecords(suffix: "wins", homeAway: \.winPctHomeAway, favDog: \.winPctFavDog)
    }

    private func totalRecords(_ pick: TotalPick, f5: Bool) -> [MLBRecordRow] {
        let bucket = bucketRecord(f5 ? "f5_ou" : "full_ou", edge: pick.storedEdge, direction: pick.isOver ? "OVER" : "UNDER")
        if f5 {
            return [bucket].compactMap { $0 } + splitRecords { "\($0.f5OuRecord) O/U" }
        }
        return [bucket].compactMap { $0 } + situationRecords(suffix: "over", homeAway: \.overPctHomeAway, favDog: \.overPctFavDog)
    }

    private func splitRecords(_ value: (MLBF5SplitRow) -> String) -> [MLBRecordRow] {
        guard let matchup = resolvedF5Store.matchup(for: game.gamePk) else { return [] }
        return [(away, matchup.awaySplit), (home, matchup.homeSplit)].compactMap { ref, split in
            guard let split, split.games > 0 else { return nil }
            return MLBRecordRow(
                team: ref,
                label: "\(ref.abbr) \(split.homeAway == "home" ? "at home" : "away") vs \(split.oppSpHand)HP",
                value: value(split)
            )
        }
    }

    private func situationRecords(
        suffix: String,
        homeAway: KeyPath<MLBSituationalTrendRow, Double?>,
        favDog: KeyPath<MLBSituationalTrendRow, Double?>
    ) -> [MLBRecordRow] {
        guard let trends = resolvedTrendsStore.trends(for: game.gamePk) else { return [] }
        return [(away, trends.awayTeam), (home, trends.homeTeam)].flatMap { ref, row -> [MLBRecordRow] in
            [(row.teamSide == "home" ? "at home" : "on the road", row[keyPath: homeAway]),
             (row.favDogSituation.map { "as \(formatMLBSituation($0).lowercased())" }, row[keyPath: favDog])]
                .compactMap { label, value in
                    guard let label, let value, value.isFinite else { return nil }
                    // The feed mixes 0–1 fractions and whole percentages.
                    let pct = value > 0 && value < 1 ? value * 100 : value
                    return MLBRecordRow(team: ref, label: "\(ref.abbr) \(label)", value: "\(Int(pct.rounded()))% \(suffix)")
                }
        }
    }

    /// Memoized on the store, so repeated reads per body pass are lookups.
    private var matchupTrendsSummary: TrendsInsightSummary? {
        resolvedTrendsStore.summary(forGamePk: game.gamePk)
    }

    private var moneylineTrendSignals: [TrendsSignal] {
        Array((matchupTrendsSummary?.signals ?? []).filter {
            if case .side = $0.kind { return true }
            return false
        }.prefix(2))
    }

    private var totalTrendSignals: [TrendsSignal] {
        Array((matchupTrendsSummary?.signals ?? []).filter {
            if case .side = $0.kind { return false }
            return true
        }.prefix(2))
    }

    @ViewBuilder
    private func situationalSignals(_ signals: [TrendsSignal]) -> some View {
        if !signals.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Signals").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.appTextPrimary)
                ForEach(signals) { TrendSignalRow(signal: $0) }
            }
            .padding(.leading, 16)
            .overlay(alignment: .leading) {
                Capsule().fill(Color.appTextPrimary.opacity(0.18)).frame(width: 2)
            }
        }
    }

    // MARK: - Projected scores

    @ViewBuilder
    private var projectedScoreWidget: some View {
        if let runs = game.fullGameRuns {
            MLBMatchupWidget(title: "Projected Score", info: .projectedScore) {
                scoreboard(away: runs.away, home: runs.home, segment: "full")
            }
        }
    }

    @ViewBuilder
    private var firstFiveScoreWidget: some View {
        if let runs = game.f5Runs {
            MLBMatchupWidget(title: "1st 5 Innings Projected Score", info: .firstFiveScore) {
                scoreboard(away: runs.away, home: runs.home, segment: "f5")
            }
        }
    }

    private func scoreboard(away awayRuns: Double, home homeRuns: Double, segment: String) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                scoreColumn(away, awayRuns, leads: awayRuns > homeRuns)
                Text("–").font(.system(size: 24, weight: .light)).foregroundStyle(Color.appTextSecondary)
                scoreColumn(home, homeRuns, leads: homeRuns > awayRuns)
            }
            if let line = GameWidgetHeadlines.projectedScore(
                segment: segment,
                awayName: away.name.isEmpty ? away.abbr : away.name,
                homeName: home.name.isEmpty ? home.abbr : home.name,
                awayScore: awayRuns,
                homeScore: homeRuns
            ) { evidence(line) }
        }
    }

    private func scoreColumn(_ ref: MLBTeamRef, _ runs: Double, leads: Bool) -> some View {
        HStack(spacing: 12) {
            ref.logo(48)
            VStack(alignment: .leading, spacing: 0) {
                Text(ref.abbr).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.appTextSecondary)
                Text(String(format: "%.1f", runs))
                    .font(.system(size: 34, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(leads ? Color.appTextPrimary : Color.appTextSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: - First-5 splits

    /// Hidden when the game isn't on the F5 slate or neither side clears the
    /// 2-game showable floor.
    @ViewBuilder
    private var f5SplitsSection: some View {
        if let matchup = resolvedF5Store.matchup(for: game.gamePk),
           let summary = resolvedF5Store.insightSummary(forGamePk: game.gamePk) {
            F5SplitsInsightWidget(summary: summary) { insightDetail = .f5(matchup) }
        } else if resolvedF5Store.isLoading, resolvedF5Store.lastFetched == nil {
            MLBMatchupWidget(title: "1st 5 Innings Splits", info: .firstFiveSplits) { InsightWidgetSkeleton() }
        }
    }

    // MARK: - Regression report picks

    @ViewBuilder
    private var regressionPicksSection: some View {
        if let picks = regressionStore?.suggestedPicks(for: game.gamePk), !picks.isEmpty {
            MLBMatchupWidget(title: "Regression Report Picks", info: .regression) {
                ProContentSection(title: "Regression Picks", minHeight: 120) {
                    MLBRegressionPicksSection(picks: picks)
                }
            }
        }
    }

    // MARK: - Player props

    /// First-hydrate-only skeleton; once the slate is stamped, a missing matchup
    /// hides the widget.
    @ViewBuilder
    private var playerPropsSection: some View {
        if let matchup = propsStore.matchup(for: game.gamePk) {
            MLBMatchupPropsWidget(
                matchup: matchup,
                namespace: propNamespace ?? fallbackPropNS,
                onSelect: onSelectProp,
                onExpand: { insightDetail = .props(matchup) }
            )
        } else if propsStore.isLoadingMLB, !propsStore.hasLoadedMLB {
            MLBMatchupWidget(title: "Player Props", info: .playerProps) { InsightWidgetSkeleton() }
        }
    }

    // MARK: - Public betting & line movement

    @State private var publicMarket: PublicMarket = .spread
    private let publicMarkets: [PublicMarket] = [.spread, .ml, .total]

    private var publicBettingWidget: some View {
        MLBMatchupWidget(title: "Public Betting", info: .publicBetting) {
            if !publicLoaded {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
            } else if publicSplits.values.contains(where: \.hasTickets) {
                VStack(alignment: .leading, spacing: 24) {
                    Picker("Market", selection: $publicMarket) {
                        Text("Run line").tag(PublicMarket.spread)
                        Text("Moneyline").tag(PublicMarket.ml)
                        Text("Total").tag(PublicMarket.total)
                    }
                    .pickerStyle(.segmented)
                    .sensoryFeedback(.selection, trigger: publicMarket)
                    if let split = publicSplits[publicMarket], split.hasTickets {
                        publicSummary(split, title: nil)
                        if !split.sentence.isEmpty { evidence(split.sentence) }
                    } else {
                        evidence("No splits for this market yet.")
                    }
                }
            } else {
                evidence("No public betting splits for this game yet.")
            }
        }
    }

    @ViewBuilder
    private var lineMovementWidget: some View {
        let moved = publicMarkets.compactMap { publicSplits[$0] }.filter { $0.awayOpen != nil && $0.awayNow != nil }
        if !moved.isEmpty {
            MLBMatchupWidget(title: "Line Movement", info: .lineMovement) {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(moved, id: \.market) { split in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(split.market == .spread ? "Run line" : split.market == .ml ? "Moneyline" : "Total")
                                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.appTextPrimary)
                                if let move = movement(split) {
                                    Text(move.text).font(.system(size: 14, weight: .medium)).foregroundStyle(move.color)
                                } else {
                                    Text("No move").font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
                                }
                            }
                            Spacer(minLength: 8)
                            Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 5) {
                                GridRow {
                                    Text("")
                                    Text("Open")
                                    Text("Now")
                                }
                                .font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                                if split.market == .total {
                                    movementRow("O/U", split.market, split.awayOpen, split.awayNow)
                                } else {
                                    movementRow(game.awayAbbr, split.market, split.awayOpen, split.awayNow)
                                    movementRow(game.homeAbbr, split.market, split.homeOpen, split.homeNow)
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func movementRow(_ label: String, _ market: PublicMarket, _ open: Double?, _ now: Double?) -> some View {
        GridRow {
            Text(label).foregroundStyle(Color.appTextSecondary)
            Text(open.map { PublicBetting.formatLine(market, $0) } ?? "-").foregroundStyle(Color.appTextSecondary)
            Text(now.map { PublicBetting.formatLine(market, $0) } ?? "-").fontWeight(.semibold).foregroundStyle(Color.appTextPrimary)
        }
        .font(.system(size: 14))
        .monospacedDigit()
    }

    // MARK: - Sportsbook lines

    private var bookGroups: [(title: String, lines: [MLBBookLine])] {
        let a = game.awayAbbr, h = game.homeAbbr
        let groups: [(String, [(String, SportsbookMarket, Bool)])] = [
            ("Moneyline", [(a, .moneyline(isHome: false), false), (h, .moneyline(isHome: true), false)]),
            ("Run line", [(a, .spread(isHome: false), true), (h, .spread(isHome: true), true)]),
            ("Total", [("Over", .total(isOver: true), false), ("Under", .total(isOver: false), false)]),
            ("1st 5 Moneyline", [(a, .firstFiveMoneyline(isHome: false), false), (h, .firstFiveMoneyline(isHome: true), false)]),
            ("1st 5 Run line", [(a, .firstFiveSpread(isHome: false), true), (h, .firstFiveSpread(isHome: true), true)]),
            ("1st 5 Total", [("Over", .firstFiveTotal(isOver: true), false), ("Under", .firstFiveTotal(isOver: false), false)])
        ]
        return groups.compactMap { title, sides in
            let lines = sides.compactMap { side, market, signed in
                quotes(market).map { MLBBookLine(market: title, selection: side, signed: signed, quotes: $0) }
            }
            return lines.isEmpty ? nil : (title, lines)
        }
    }

    @ViewBuilder
    private var sportsbookLinesWidget: some View {
        let groups = bookGroups
        if !groups.isEmpty {
            MLBMatchupWidget(title: "Sportsbook Lines", info: .sportsbookLines) {
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.title).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
                            ForEach(group.lines) { line in
                                Button { bookBoard = line } label: { bookRow(line) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func bookRow(_ line: MLBBookLine) -> some View {
        HStack(spacing: 10) {
            if line.selection == game.awayAbbr {
                away.logo(26)
            } else if line.selection == game.homeAbbr {
                home.logo(26)
            } else {
                totalMark(isOver: line.selection == "Over", size: 26)
            }
            Text(line.selection).font(.system(size: 16, weight: .semibold))
            Spacer(minLength: 8)
            if let quote = line.quotes.preferred(selectedBooks) {
                if let number = quote.line { Text(line.format(number)).font(.system(size: 16, weight: .semibold)).monospacedDigit() }
                if let price = quote.price {
                    Text(MLBFormatting.moneyline(price)).font(.system(size: 15)).monospacedDigit().foregroundStyle(Color.appTextSecondary)
                }
                SportsbookLogoView(logoURL: nil, bookKey: quote.bookKey, bookName: quote.bookName, style: .compact)
            }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.appTextSecondary)
        }
        .foregroundStyle(Color.appTextPrimary)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows every sportsbook")
    }

    // MARK: - Parlays

    private func savedParlay(_ ticket: ParlayTicket) -> WatchlistPick? {
        let id = GameConsensusKey.mlb(game)
        guard game.isPostponed != true, parlayGodStore.tickets(forGameKey: id).contains(ticket),
              let legs = ticket.wishlistLegs(sport: .mlb, gameID: id, sourceID: id,
                                             away: away.abbr, home: home.abbr) else { return nil }
        return .sameGame(.mlb, id: id, date: game.officialDate, time: game.gameTimeEt,
                         away: away.name, home: home.name, awayCode: away.abbr, homeCode: home.abbr, legs: legs)
    }

    @ViewBuilder
    private var parlaysSection: some View {
        let tickets = parlayGodStore.tickets(forGameKey: String(game.gamePk))
        if !tickets.isEmpty {
            MLBMatchupWidget(title: "Same Game Parlay\(tickets.count == 1 ? "" : "s")", info: .parlays) {
                ProContentSection(title: "Matchup Parlays", minHeight: 236, minimumTier: .premium) {
                    MLBParlayBoard(tickets: tickets, save: savedParlay) { selectedParlay = $0 }
                }
            }
        } else if parlayGodStore.isLoading, !parlayGodStore.hasContent {
            MLBMatchupWidget(title: "Same Game Parlays", info: .parlays) { InsightWidgetSkeleton() }
        }
    }

    // MARK: - Betting trends

    @ViewBuilder
    private var bettingTrendsSection: some View {
        if let trends = resolvedTrendsStore.trends(for: game.gamePk), let summary = matchupTrendsSummary {
            MLBMatchupWidget(title: "Betting Trends", info: .trends) {
                VStack(alignment: .leading, spacing: 20) {
                    if let headline = summary.headline { evidence(headline) }
                    InsightVerdictLine(verdicts: summary.verdicts, accent: MLBTrendsMatrixAdapter.accent)
                    if summary.signals.isEmpty {
                        evidence("No single comparison clears the strong-edge threshold. These are the closest.")
                        ForEach(Array(summary.closestComparisons.prefix(3))) { TrendSignalRow(signal: $0) }
                    } else {
                        ForEach(Array(summary.signals.prefix(3))) { TrendSignalRow(signal: $0) }
                    }
                    InsightExpandFooter(label: "View all \(summary.totalSituations) situations") {
                        insightDetail = .trends(trends)
                    }
                }
            }
        } else if resolvedTrendsStore.loading, resolvedTrendsStore.lastFetched == nil {
            // First hydrate only — once the slate is cached, a missing game
            // means "no trends" and the widget stays hidden.
            MLBMatchupWidget(title: "Betting Trends", info: .trends) { InsightWidgetSkeleton() }
        }
    }

    // MARK: - Signals

    private var signalsWidget: some View {
        MLBMatchupWidget(title: "Game Signals", info: .signals) {
            ProContentSection(title: "Game Signals", minHeight: 120) {
                VStack(alignment: .leading, spacing: 16) {
                    if game.signals.isEmpty {
                        evidence("No extra signals for this matchup right now. The projections above already include the full model.")
                    } else {
                        ForEach(game.signals, id: \.self) { signal in
                            HStack(alignment: .top, spacing: 11) {
                                Image(systemName: MLBSignalColors.iconFor(category: signal.category))
                                    .font(.system(size: 15))
                                    .foregroundStyle(MLBSignalColors.colorsFor(severity: signal.severity).text)
                                    .frame(width: 22)
                                Text(signal.message)
                                    .font(.system(size: 15, weight: .medium))
                                    .lineSpacing(2)
                                    .foregroundStyle(Color.appTextPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Postponed banner

    private var postponedBanner: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                away.logo(56)
                Text("\(game.awayAbbr) @ \(game.homeAbbr)").mlbPickText()
                home.logo(56)
            }
            Label("Postponed", systemImage: "calendar.badge.exclamationmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.appAccentRed)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

// MARK: - Supporting types

private struct MLBWeatherLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

/// One market of the public board, oriented to this page's away/home. For
/// totals "away" is the over, matching the board.
private struct MLBPublicSplit {
    let market: PublicMarket
    let ticketsAway: Double
    let ticketsHome: Double
    let moneyAway: Double
    let moneyHome: Double
    let awayOpen: Double?
    let awayNow: Double?
    let homeOpen: Double?
    let homeNow: Double?
    let movedToward: PublicSide?
    let sentence: String

    var hasTickets: Bool { ticketsAway + ticketsHome > 0 }
    var hasMoney: Bool { moneyAway + moneyHome > 0 }

    init?(_ read: PublicMarketRead, swapped: Bool) {
        // Over/under never flips with the team order.
        let flip = swapped && read.market != .total
        market = read.market
        ticketsAway = flip ? read.betsHome : read.betsAway
        ticketsHome = flip ? read.betsAway : read.betsHome
        moneyAway = flip ? read.moneyHome : read.moneyAway
        moneyHome = flip ? read.moneyAway : read.moneyHome
        awayOpen = flip ? read.homeOpen : read.open
        awayNow = flip ? read.homeCurrent : read.current
        homeOpen = flip ? read.open : read.homeOpen
        homeNow = flip ? read.current : read.homeCurrent
        movedToward = read.movedToward.map { flip ? ($0 == .away ? .home : .away) : $0 }
        sentence = read.sentence
    }
}

private struct MLBBookLine: Identifiable {
    let market: String
    let selection: String
    /// Run lines carry a sign; totals don't.
    let signed: Bool
    let quotes: SportsbookMarketQuotes
    var id: String { "\(market)-\(selection)" }

    func format(_ value: Double) -> String {
        signed ? MLBFormatting.spread(value) : MLBFormatting.line(value)
    }
}

/// Pick a ticket, read its legs, see what the price means.
private struct MLBParlayBoard: View {
    let tickets: [ParlayTicket]
    let save: (ParlayTicket) -> WatchlistPick?
    let onOpen: (ParlayTicket) -> Void
    @State private var selectedId: String?

    private var ticket: ParlayTicket? { tickets.first { $0.id == selectedId } ?? tickets.first }

    var body: some View {
        if let ticket {
            VStack(alignment: .leading, spacing: 24) {
                if tickets.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(tickets) { item in
                                let selected = item.id == ticket.id
                                Button { selectedId = item.id } label: {
                                    Text(item.category.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(selected ? Color.appSurface : Color.appTextSecondary)
                                        .padding(.horizontal, 14)
                                        .frame(height: 36)
                                        .background(selected ? Color.appTextPrimary : Color.appTextPrimary.opacity(0.08), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .sensoryFeedback(.selection, trigger: selectedId)
                }
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(ticket.legs) { leg in legRow(leg) }
                    payout(ticket)
                }
                .sameGameSave(open: { onOpen(ticket) }) { save(ticket) }
                .accessibilityHint("Opens the full ticket")
            }
        }
    }

    private func legRow(_ leg: ParlayLeg) -> some View {
        HStack(alignment: .top, spacing: 13) {
            if let playerId = leg.playerId {
                PlayerHeadshot(playerId: playerId, size: 40).frame(width: 40, height: 40)
            } else {
                let abbr = leg.teamAbbr ?? leg.subject
                MLBTeamLogo(logoUrl: MLBTeams.logoUrl(for: abbr), abbrev: abbr, name: "", size: 40)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(leg.subject).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
                Text(leg.betText).mlbPickText().multilineTextAlignment(.leading)
                Text(leg.evidence)
                    .font(.system(size: 14))
                    .foregroundStyle(MLBMatchupStyle.green)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            Text(leg.oddsText).font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(Color.appTextPrimary)
        }
    }

    /// Multiplies the leg prices. Books reprice correlated same-game legs, so
    /// this is labelled an estimate.
    private func payout(_ ticket: ParlayTicket) -> some View {
        let priced = ticket.legs.allSatisfy { abs($0.odds) >= 100 }
        let decimal = ticket.legs.reduce(1.0) { total, leg in
            total * (leg.odds > 0 ? 1 + Double(leg.odds) / 100 : 1 + 100 / Double(max(1, -leg.odds)))
        }
        return HStack(alignment: .top, spacing: 12) {
            stat("Odds", ticket.combinedOddsText)
            if priced, decimal > 1 {
                stat("Implied chance", String(format: "%.1f%%", 100 / decimal))
                stat("Est. profit on $100", (100 * (decimal - 1)).formatted(.currency(code: "USD").precision(.fractionLength(0))))
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
            Text(value).font(.system(size: 18, weight: .bold)).monospacedDigit().foregroundStyle(Color.appTextPrimary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Widget explainers

extension MLBInfoTopic {
    private static let strengthNote = Note("Lean strength", "One bar is slim and four is strong. Bars grow with the gap between WagerProof and the market.")
    private static let railNote = Note("Reading the line", "Both markers sit at their true position. The colored stretch between them is the gap in the pick's favor.")

    static let recommendedPlays = Self("Recommended Plays",
        "Every full-game projection for this matchup, including slim ones, next to what the public and WagerProof agents like.",
        strengthNote,
        Note("Projected winner and value", "The green check marks the team we project to win. A pick can be the other team when its price pays more than its risk."),
        Note("Public spread bets", "The side with more run-line tickets, with its share of bets and money."),
        Note("Agents", "The most popular selection among public agents that bet the same market."))
    static let moneyline = Self("Moneyline",
        "Which team's price is better than its chance to win the full game.",
        railNote,
        Note("Vegas percentage", "The break-even rate for the price shown. The pick needs to win more often than this to profit."),
        strengthNote,
        Note("Records", "How past WagerProof picks at a similar edge did, and each team's rate in the same spot this season."))
    static let firstFiveMoneyline = Self("1st 5 Innings Moneyline",
        "The same comparison, settled on the score after five innings. Starting pitchers matter most here.",
        railNote, strengthNote,
        Note("Records", "Team records cover the first five innings in the same venue and against the same starter hand, listed as wins, losses and ties."))
    static let total = Self("Total",
        "Projected runs for the full game against the sportsbook line.",
        railNote, strengthNote,
        Note("Records", "How often each team's games go over in the same spot this season."))
    static let firstFiveTotal = Self("1st 5 Innings Total",
        "Projected runs through five innings against the first-five line.",
        railNote, strengthNote,
        Note("Records", "Over, under and push results through five innings."))
    static let projectedScore = Self("Projected Score",
        "Average runs we project for each team over the full game.",
        Note("How to use it", "Real games end in whole runs. Treat this as the center of a range, not an exact score."))
    static let firstFiveScore = Self("1st 5 Innings Projected Score",
        "Average runs we project for each team through five innings.",
        Note("Why it can differ", "A team can lead early behind a better starter and still be projected to lose the full game."))
    static let firstFiveSplits = Self("1st 5 Innings Splits",
        "How each team has done through five innings in this venue type and against this starter hand.",
        Note("Runs", "The amber mark is the team's own average. Fewer runs allowed is better."),
        Note("Small samples", "A warning appears when a split covers only a few games."))
    static let regression = Self("Regression Report Picks",
        "Picks from the daily regression report for this game.",
        Note("Market", "Each pick is labeled full game or 1st 5 innings."),
        Note("Bucket win rate", "How often past picks with a similar edge won."))
    static let playerProps = Self("Player Props",
        "Posted player lines compared with recent results.",
        Note("Chart", "Each bar is one game. Green bars finished above the posted line."),
        Note("Not a projection", "Hit rates describe past games. They don't predict this one."))
    static let publicBetting = Self("Public Betting",
        "Where bettors are putting their tickets and their money.",
        Note("Bets and money", "Bets counts tickets. Money counts dollars. Money well ahead of bets means larger wagers on that side."),
        Note("Movement color", "On the run line and moneyline, green means the line moved with most bets and red means it moved against them. For totals, green is up and red is down."))
    static let lineMovement = Self("Line Movement",
        "The opening number next to the current one.",
        Note("Color", "On the run line and moneyline, green means the line moved with most bets and red means it moved against them. For totals, green is up and red is down."))
    static let sportsbookLines = Self("Sportsbook Lines",
        "The best available price for each side. Tap a row to see every sportsbook.",
        Note("Your books", "If you've chosen sportsbooks in settings, the best price among those is shown first."))
    static let parlays = Self("Same Game Parlays",
        "Legs from this matchup that have each hit in every game of their recent streak.",
        Note("Implied chance", "The chance the listed odds suggest if every leg were independent."),
        Note("Estimated profit", "Profit on a $100 bet from multiplying the leg prices. Sportsbooks reprice same-game legs, so your payout will differ."))
    static let trends = Self("Betting Trends",
        "How each team performs in situations like this one: venue, role, rest, league and last result.",
        Note("Comparisons", "Win rates apply to the moneyline. Over rates apply to the total."))
    static let signals = Self("Game Signals",
        "Pitching, bullpen, schedule, weather and park notes that stand out for this game.",
        Note("Color", "Green helps a team and orange hurts it. Amber points to the over and blue to the under."))
}

// MARK: - Insight expand routing

/// Which insight widget's expanded surface the MLB game sheet is presenting.
enum MLBInsightDetail: Identifiable {
    case trends(MLBGameTrends)
    case props(MLBPropMatchup)
    case f5(MLBF5Matchup)

    var id: String {
        switch self {
        case .trends(let t): return "trends-\(t.gamePk)"
        case .props(let m): return "props-\(m.gamePk)"
        case .f5(let m): return "f5-\(m.game.gamePk)"
        }
    }
}

// MARK: - Signal colors

/// Mirrors RN `getSignalSeverityColor` + `getSignalCategoryIcon`.
enum MLBSignalColors {
    static func colorsFor(severity: String) -> (bg: Color, border: Color, text: Color) {
        switch severity {
        case "negative":
            return (Color(hex: 0xF97316).opacity(0.15), Color(hex: 0xF97316).opacity(0.35), Color(hex: 0xFB923C))
        case "positive":
            return (Color(hex: 0x22C55E).opacity(0.12), Color(hex: 0x22C55E).opacity(0.3), Color(hex: 0x4ADE80))
        case "over":
            return (Color(hex: 0xF59E0B).opacity(0.15), Color(hex: 0xF59E0B).opacity(0.35), Color(hex: 0xFBBF24))
        case "under":
            return (Color(hex: 0x3B82F6).opacity(0.15), Color(hex: 0x3B82F6).opacity(0.35), Color(hex: 0x60A5FA))
        default:
            return (Color(hex: 0x94A3B8).opacity(0.1), Color(hex: 0x94A3B8).opacity(0.25), Color(hex: 0x94A3B8))
        }
    }

    static func iconFor(category: String) -> String {
        switch category.lowercased() {
        case "pitcher": return "person.fill"
        case "bullpen": return "flame.fill"
        case "batting": return "chart.line.uptrend.xyaxis"
        case "schedule": return "calendar"
        case "weather": return "cloud.sun"
        case "park": return "mappin"
        default: return "target"
        }
    }
}
