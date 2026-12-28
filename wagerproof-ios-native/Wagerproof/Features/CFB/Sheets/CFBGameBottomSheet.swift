import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// CFB matchup page: matchup and odds on top, a short summary of the plays,
/// then one open widget per market. Data comes from `cfb_slate_feed` plus the
/// `cfb_slate_picks`, `cfb_team_trends` and sportsbook loads below.
struct CFBGameBottomSheet: View {
    @Environment(AchievementsStore.self) private var achievements
    let game: CFBPrediction
    var onClose: () -> Void = {}
    var showAura: Bool = true
    var heroTopInset: CGFloat = 0
    var contentBottomInset: CGFloat = 0

    @Environment(AgentPickAuditStore.self) private var auditStore
    @Environment(ProAccessStore.self) private var access
    // Optional: previews and the screenshot harness don't provide it.
    @Environment(AgentConsensusStore.self) private var crowdStore: AgentConsensusStore?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.matchupStripHidden) private var stripHidden
    @State private var selectedSignal: CFBSlateFlag?
    @State private var slatePicks: [CFBSlatePickRow] = []
    @State private var picksLoaded = false
    @State private var signalDefinitionsBySource: [String: CFBSignalDefinition] = [:]
    @State private var signalPerformanceByKey: [String: SignalPerformance] = [:]
    @State private var teamTrendsByTeam: [String: CFBTeamTrendRow] = [:]
    @State private var selectedTrendDetail: TrendDetailSelection?
    @State private var bookOdds: SportsbookGameOdds?
    @State private var publicBoard: PublicBettingGame?
    @State private var publicLoading = true
    @State private var guide: CFBGuide?
    @State private var linesBoard: LinesBoard?
    @State private var resultsHome = false
    @State private var collapse = MatchupCollapse()
    @AppStorage(SportsbookPreference.defaultsKey) private var preferredBookKeysRaw: String = ""

    private let dateLabel: String
    private let timeLabel: String

    init(
        game: CFBPrediction,
        onClose: @escaping () -> Void = {},
        showAura: Bool = true,
        heroTopInset: CGFloat = 0,
        contentBottomInset: CGFloat = 0
    ) {
        self.game = game
        self.onClose = onClose
        self.showAura = showAura
        self.heroTopInset = heroTopInset
        self.contentBottomInset = contentBottomInset
        dateLabel = GameCardFormatting.formatCompactDate(game.kickoff ?? game.gameDate)
        timeLabel = GameCardFormatting.convertTimeToEST(game.kickoff ?? game.gameTime)
    }

    private struct LinesBoard: Identifiable {
        let id: String
        let quotes: SportsbookMarketQuotes
        let market: String
        let selection: String
        let isSpread: Bool
    }

    private var canvas: Color { colorScheme == .dark ? Color(hex: 0x0B0C0E) : Color.appSurface }
    private var muted: Color { Color.appTextSecondary }
    private var edge: Color { .primary.opacity(0.13) }
    private var inks: (away: Color, home: Color) {
        MatchupTeamInk.pair(away: CFBTeamColors.colorPair(for: game.awayTeam), home: CFBTeamColors.colorPair(for: game.homeTeam), dark: colorScheme == .dark)
    }
    private var selectedBookKeys: Set<String> { SportsbookPreference.decode(preferredBookKeysRaw) }
    @Environment(\.matchupBar) private var barLayout
    private var pinHeight: CGFloat { barLayout.height }

    private func abbr(_ team: String) -> String { CFBTeamAssets.abbr(for: team) }
    private func school(_ team: String) -> String { CFBTeamAssets.displayName(for: team) }
    private func mark(_ team: String, _ size: CGFloat, showsWinner: Bool = true) -> some View {
        CFBTeamMark(team: team, size: size, isProjectedWinner: showsWinner && team == moneylinePickTeamName)
    }

    private func savedPick(_ play: Play) -> WatchlistPick? {
        let market: WatchlistPick.Market = play.isSpread ? .spread : play.isMoneyline ? .moneyline : .total
        let home = play.team == game.homeTeam
        guard market == .total ? play.direction != nil : play.team != nil else { return nil }
        let side: WatchlistPick.Side = market == .total ? (play.direction == "OVER" ? .over : .under) : (home ? .home : .away)
        let line = play.railMarket.map { play.isSpread && home ? -$0 : $0 }
        let qualifier = play.isTeamTotal ? play.name : (play.isHalf ? "1st Half" : nil)
        return .matchupPick(.cfb, id: GameConsensusKey.cfb(game), date: game.gameDate,
            time: game.kickoff ?? game.gameTime, away: game.awayTeam, home: game.homeTeam,
            awayCode: abbr(game.awayTeam), homeCode: abbr(game.homeTeam),
            market: market, side: side, line: line, title: play.title, odds: play.price, qualifier: qualifier)
    }

    var body: some View {
        let plays: [Play] = marketRows.map(play(for:)).filter(\.available)
        let full = plays.filter { !$0.isHalf }
        let halves = plays.filter(\.isHalf)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header.expandedMatchup(collapse, height: pinHeight).id("top")
                    VStack(spacing: 0) {
                        recommendedPlays(full.filter(\.hasProjection), proxy)
                        publicSummary(proxy)
                        agentSummary
                        ForEach(full.filter { !$0.isTeamTotal }) { predictionWidget($0) }
                        projectedScoreWidget
                        ForEach(full.filter(\.isTeamTotal)) { predictionWidget($0) }
                        ForEach(halves) { predictionWidget($0) }
                        publicWidget
                        movementWidget
                        sportsbookWidget(plays)
                        parlayWidget(full)
                        recentResultsWidget
                        displayNotesWidget
                        AgentPickRationaleWidget(gameKeys: [game.gameId, game.trainingKey, game.uniqueId, "\(game.awayTeam)_\(game.homeTeam)"])
                            .padding(.vertical, 24)
                        MatchupAgentPicks(sport: .cfb, gameID: GameConsensusKey.cfb(game), away: game.awayTeam, home: game.homeTeam)
                    }
                    .padding(.horizontal, 19)
                    .frame(maxWidth: 570)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, contentBottomInset + 44)
            }
            .scrollIndicators(.hidden)
            // Quantized so scrolling only writes state when direction matters.
            .onScrollGeometryChange(for: Int.self) {
                Int(max(0, $0.contentOffset.y + $0.contentInsets.top) / 12)
            } action: { old, new in
                let hidden = new > 0 && new > old
                if stripHidden.wrappedValue != hidden { stripHidden.wrappedValue = hidden }
            }
            .compactMatchup(collapse, height: pinHeight) {
                Button { withAnimation(.easeOut(duration: 0.24)) { proxy.scrollTo("top", anchor: .top) } } label: { pinnedOdds }
                    .buttonStyle(.plain).accessibilityLabel("Back to top")
            }
        }
        .foregroundStyle(Color.appTextPrimary)
        .weatherPrecipitation(weatherPrecipitationKind)
        .background { if showAura { canvas.ignoresSafeArea() } }
        .toolbarBackground(.hidden, for: .navigationBar)
        .presentationDetents([.fraction(0.85), .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.disabled)
        .onDisappear { auditStore.clear() }
        .task { await achievements.record(.gameAnalysis) }
        .task(id: game.gameId) {
            async let picks: () = loadSlatePicks()
            async let trends: () = loadTeamTrends()
            async let books: () = loadSportsbookOdds()
            async let splits: () = loadPublicBetting()
            async let performance = SignalPerformanceService.shared.performances(
                for: .cfb,
                // Fallback = CURRENT football season, not a hardcoded year — a nil
                // game.season quietly queried 2025 forever (no 2026 records shown).
                season: game.season ?? SignalPerformanceService.currentFootballSeason()
            )
            _ = await (picks, trends, books, splits)
            signalPerformanceByKey = await performance
        }
        .task(id: "\(game.gameId)-\(access.isLoading)") {
            guard !access.isLoading, !access.isTierRestricted(.pro) else { return }
            await crowdStore?.ensureLoaded(sport: .cfb, date: GameDateGrouping.dateKey(from: game.gameDate))
        }
        .sheet(item: $guide) { CFBGuideSheet(guide: $0) }
        .sheet(item: $linesBoard) { board in
            SportsbookLinesSheet(
                quotes: board.quotes,
                selectedBookKeys: selectedBookKeys,
                marketTitle: board.market,
                selectionTitle: board.selection,
                formatLine: { board.isSpread ? spreadText($0) : plain($0) }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $selectedSignal) { flag in
            signalDefinitionSheet(flag)
        }
        .sheet(item: $selectedTrendDetail) { selection in
            trendDetailSheet(selection)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 18) {
            HStack(spacing: 7) {
                Text(dateLabel).foregroundStyle(Color.appTextPrimary)
                Text(timeLabel).foregroundStyle(muted)
            }
            .font(.system(size: 13, weight: .medium))
            HStack(spacing: 13) {
                headerTeam(game.awayTeam, rank: game.awayRank, isAway: true)
                Text(game.neutralSite == true ? "vs" : "@").font(.system(size: 15, weight: .medium)).foregroundStyle(muted)
                headerTeam(game.homeTeam, rank: game.homeRank, isAway: false)
            }
            HStack(spacing: 0) {
                headerOdds("MONEYLINE", GameCardFormatting.formatMoneyline(game.awayMl), GameCardFormatting.formatMoneyline(game.homeMl))
                Rectangle().fill(edge).frame(width: 1, height: 34)
                headerOdds("SPREAD", spreadText(game.awaySpread), spreadText(game.homeSpread))
                Rectangle().fill(edge).frame(width: 1, height: 34)
                headerOdds("O/U", GameCardFormatting.roundToNearestHalf(game.overLine), nil)
            }
            .padding(.horizontal, 12)
            if hasWeather { weatherRow }
        }
        .frame(maxWidth: 570)
        .frame(maxWidth: .infinity)
        .padding(.top, heroTopInset > 0 ? heroTopInset : 26)
        .padding(.bottom, 20)
        .background {
            if showAura {
                ZStack {
                    RadialGradient(colors: [inks.away.opacity(0.34), .clear], center: .topLeading, startRadius: 0, endRadius: 290)
                    RadialGradient(colors: [inks.home.opacity(0.34), .clear], center: .topTrailing, startRadius: 0, endRadius: 290)
                }
            }
        }
    }

    private func headerTeam(_ team: String, rank: Int?, isAway: Bool) -> some View {
        let wins = team == moneylinePickTeamName
        let name = VStack(spacing: 1) {
            if let rank { Text("#\(rank)").font(.system(size: 12, weight: .medium)).foregroundStyle(muted) }
            Text(abbr(team)).font(.system(size: 17, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        // The pill sits under the abbreviation, so lift the label clear of it.
        .offset(y: wins ? -12 : 0)
        .frame(width: 58)
        return HStack(spacing: 10) {
            if isAway { name }
            CFBTeamMark(team: team, size: 62)
                .padding(3)
                .overlay { if wins { Circle().stroke(CFBMatchupStyle.mint, lineWidth: 2.5) } }
                .overlay(alignment: isAway ? .bottomLeading : .bottomTrailing) {
                    if wins {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color(hex: 0x0B2A1A), CFBMatchupStyle.mint)
                                .font(.system(size: 16, weight: .bold))
                            Text("Projected\nWinner").font(.system(size: 11, weight: .medium)).lineSpacing(-1)
                        }
                        .foregroundStyle(CFBMatchupStyle.mint)
                        .padding(.leading, 5).padding(.trailing, 9).padding(.vertical, 4)
                        .background(Color(hex: 0x103321), in: Capsule())
                        .overlay(Capsule().stroke(CFBMatchupStyle.mint.opacity(0.5)))
                        .fixedSize()
                        .offset(x: isAway ? -64 : 64, y: 3)
                    }
                }
            if !isAway { name }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((rank.map { "Number \($0) " } ?? "") + school(team) + (wins ? ", projected winner" : ""))
    }

    private func headerOdds(_ title: String, _ first: String, _ second: String?) -> some View {
        VStack(spacing: 5) {
            Text(title).font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundStyle(muted)
            HStack(spacing: 4) {
                Text(first)
                if let second {
                    Text("/").foregroundStyle(muted)
                    Text(second)
                }
            }
            .font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.65)
        }
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var pinnedOdds: some View {
        HStack(spacing: 0) {
            CFBTeamMark(team: game.awayTeam, size: 28)
            headerOdds(abbr(game.awayTeam), GameCardFormatting.formatMoneyline(game.awayMl), nil)
            headerOdds("SPREAD", spreadText(game.awaySpread), spreadText(game.homeSpread)).frame(minWidth: 108)
            headerOdds("O/U", GameCardFormatting.roundToNearestHalf(game.overLine), nil)
            headerOdds(abbr(game.homeTeam), GameCardFormatting.formatMoneyline(game.homeMl), nil)
            CFBTeamMark(team: game.homeTeam, size: 28)
        }
        .frame(height: 48)
        .contentShape(Rectangle())
    }

    private var weatherRow: some View {
        HStack(spacing: 12) {
            if game.wxIndoors == true {
                Label("Indoor / Dome", systemImage: "building.2.fill")
            } else {
                if let condition = weatherConditionDisplay {
                    HStack(spacing: 5) {
                        Image(systemName: condition.systemImage).foregroundStyle(condition.tint)
                        Text(condition.text)
                    }
                }
                if let temp = game.wxTempF ?? game.temperature { Text("\(Int(temp.rounded()))°F") }
                if let wind = game.wxWindMph ?? game.windSpeed {
                    HStack(spacing: 5) {
                        Image(systemName: "wind").foregroundStyle(Color(hex: 0x60A5FA))
                        Text("\(Int(wind.rounded())) mph")
                    }
                }
            }
        }
        .font(.system(size: 14)).foregroundStyle(muted)
        .accessibilityElement(children: .combine)
    }

    private var hasWeather: Bool {
        game.wxIndoors == true || hasOutdoorWeather
    }

    private var hasOutdoorWeather: Bool {
        weatherConditionDisplay != nil || game.wxTempF != nil || game.temperature != nil || game.wxWindMph != nil || game.windSpeed != nil
    }

    private var weatherPrecipitationKind: WeatherPrecipitationKind? {
        WeatherPrecipitationKind.from(
            icon: game.wxIcon ?? game.icon,
            summary: game.wxSummary,
            isIndoor: game.wxIndoors == true
        )
    }

    private var weatherConditionDisplay: (systemImage: String, text: String, tint: Color)? {
        let key = (game.wxIcon ?? game.icon ?? "").lowercased()
        let summary = game.wxSummary?.trimmingCharacters(in: .whitespacesAndNewlines)

        if key.contains("indoor") || key.contains("dome") {
            return ("building.2.fill", "Indoor", Color(hex: 0xA78BFA))
        }
        if key.contains("thunder") || key.contains("storm") {
            return ("cloud.bolt.rain.fill", "Storms", Color(hex: 0xFACC15))
        }
        if key.contains("rain") || key.contains("shower") {
            return ("cloud.rain.fill", "Rain", Color(hex: 0x38BDF8))
        }
        if key.contains("snow") || key.contains("sleet") {
            return ("cloud.snow.fill", "Snow", Color(hex: 0xBAE6FD))
        }
        if key.contains("fog") || key.contains("mist") {
            return ("cloud.fog.fill", "Fog", Color(hex: 0x94A3B8))
        }
        if key.contains("wind") {
            return ("wind", "Windy", Color(hex: 0x60A5FA))
        }
        if key.contains("cold") {
            return ("thermometer.snowflake", "Cold", Color(hex: 0x93C5FD))
        }
        if key.contains("hot") {
            return ("thermometer.sun.fill", "Hot", Color(hex: 0xFB923C))
        }
        if key.contains("partly") || key.contains("partly-cloudy") {
            return ("cloud.sun.fill", "Partly", Color(hex: 0xFBBF24))
        }
        if key.contains("cloud") || key.contains("overcast") {
            return ("cloud.fill", "Cloudy", Color(hex: 0xCBD5E1))
        }
        if key.contains("clear") || key.contains("sun") {
            return ("sun.max.fill", "Clear", Color(hex: 0xFACC15))
        }

        guard let summary, !summary.isEmpty else { return nil }
        let shortSummary = summary
            .replacingOccurrences(of: "°F", with: "°")
            .split(separator: "·")
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? summary
        return ("cloud.sun.fill", shortSummary, Color(hex: 0xFBBF24))
    }

    // MARK: - Widget shell

    /// One open section: title, info button, content, divider.
    private func widget<Content: View>(_ title: String, guide info: CFBGuide, @ViewBuilder content: () -> Content) -> some View {
        section {
            HStack(spacing: 8) {
                Text(title).font(CFBMatchupStyle.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                CFBInfoButton(title: title) { guide = info }
            }
            content().padding(.top, 14)
        }
    }

    private func section<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .matchupSurface()
    }

    /// Scroll target that lands a section clear of the pinned odds.
    private func anchored<Content: View>(_ id: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: pinHeight - 20).allowsHitTesting(false).id(id)
            content()
        }
        .padding(.top, 20 - pinHeight)
    }

    private func jump(_ proxy: ScrollViewProxy, _ id: String) {
        withAnimation(.easeOut(duration: 0.28)) { proxy.scrollTo(id, anchor: .top) }
    }

    // MARK: - Summary

    private func recommendedPlays(_ plays: [Play], _ proxy: ScrollViewProxy) -> some View {
        ProContentSection(title: "Recommended Plays", minHeight: 260) {
            widget("Recommended Plays", guide: CFBGuide(
                "Recommended Plays", "Reading the lean",
                "Each row shows the side WagerProof projects at the listed line. Tap one to see the full comparison.",
                ("Slim, light, medium or strong", "The bars show the model’s conviction. Slim means the projection is close to the line or doesn’t meet the bar for a play."),
                ("Team check", "The green check marks the projected winner of the game. A team can be the spread pick without being projected to win."),
                ("Moneyline", "The college moneyline shows the projected winner for context. It isn’t an official play.")
            )) {
                VStack(spacing: 0) {
                    ForEach(plays) { play in
                        HStack(spacing: 8) {
                            Text(play.summaryLabel).font(.system(size: 13)).foregroundStyle(muted)
                                .lineLimit(2).frame(width: 72, alignment: .leading)
                            pickText(play)
                            Spacer(minLength: 4)
                            if let tier = play.tier { CFBStrengthMeter(tier: tier) }
                        }
                        .frame(minHeight: 48).contentShape(Rectangle())
                        .matchupSave(open: { jump(proxy, play.id) }) { savedPick(play) }
                    }
                }
            }
        }
    }

    /// Logo or arrow plus the selection. Falls back to the abbreviation, then
    /// wraps, so long school names never shrink below the shared size.
    private func pickText(_ play: Play) -> some View {
        HStack(spacing: 9) {
            pickMark(play)
            ViewThatFits(in: .horizontal) {
                Text(play.title).fixedSize()
                Text(play.shortTitle).fixedSize()
                Text(play.shortTitle).lineLimit(2)
            }
            .font(CFBMatchupStyle.title)
        }
    }

    @ViewBuilder private func pickMark(_ play: Play) -> some View {
        if let team = play.team {
            mark(team, 28)
        } else {
            directionMark(play.direction)
        }
    }

    private func directionMark(_ direction: String?) -> some View {
        Image(systemName: direction == "UNDER" ? "arrow.down" : direction == "OVER" ? "arrow.up" : "minus")
            .font(.system(size: 14, weight: .bold)).foregroundStyle(Color(hex: 0x91BAFF))
            .frame(width: 28, height: 28).background(Color(hex: 0x192339), in: Circle())
            .accessibilityHidden(true)
    }

    @ViewBuilder private func publicSummary(_ proxy: ScrollViewProxy) -> some View {
        let split = CFBPublicSplit(publicBoard, market: .spread, away: game.awayTeam, home: game.homeTeam)
        let move = CFBLineMove.all(game: game).first { $0.market == "Spread" }
        if let split {
            let homeLeads = split.ticketsHome > split.ticketsAway
            let team = homeLeads ? game.homeTeam : game.awayTeam
            let line = spreadText(homeLeads ? game.homeSpread : game.awaySpread)
            section {
                HStack(alignment: .top, spacing: 8) {
                    Button { jump(proxy, "public") } label: {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 11) { Text("Public spread bets").fixedSize(); publicSide(team, school(team) + " " + line).fixedSize() }
                            HStack(spacing: 11) { Text("Public spread bets").fixedSize(); publicSide(team, abbr(team) + " " + line).fixedSize() }
                            VStack(alignment: .leading, spacing: 10) { Text("Public spread bets"); publicSide(team, school(team) + " " + line) }
                        }
                        .font(CFBMatchupStyle.title).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                    CFBInfoButton(title: "public spread bets") { guide = publicGuide }
                }
                HStack(spacing: 0) {
                    CFBPublicPie(title: "Tickets", away: split.ticketsAway, home: split.ticketsHome,
                                 awayTeam: game.awayTeam, homeTeam: game.homeTeam, awayInk: inks.away, homeInk: inks.home)
                    Spacer(minLength: 8)
                    if split.moneyAway + split.moneyHome > 0 {
                        CFBPublicPie(title: "Money", away: split.moneyAway, home: split.moneyHome,
                                     awayTeam: game.awayTeam, homeTeam: game.homeTeam, awayInk: inks.away, homeInk: inks.home)
                    }
                }
                .padding(.top, 22)
                if let move {
                    Button { jump(proxy, "movement") } label: {
                        HStack {
                            Text("Spread movement").font(.system(size: 15)).foregroundStyle(muted)
                            Spacer()
                            CFBLineMoveLabel(move: move)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.top, 14)
                }
            }
        }
    }

    private func publicSide(_ team: String, _ text: String) -> some View {
        HStack(spacing: 8) { mark(team, 28); Text(text) }
    }

    private var consensus: GameAgentConsensus? {
        guard !access.isLoading, !access.isTierRestricted(.pro) else { return nil }
        return crowdStore?.consensus(for: .cfb, gameId: GameConsensusKey.cfb(game))
    }

    @ViewBuilder private var agentSummary: some View {
        // No agents yet is normal: picks land through the day.
        if let crowd = consensus, crowd.agents > 0, crowd.marketAgents > 0 {
            let team = teamNamed(in: crowd.side)
            let agrees = crowd.verdict == .consensus || crowd.verdict == .lean
            let title = agrees ? "Agents agree on" : crowd.verdict == .split ? "Agents are split" : "Early agent picks"
            section {
                HStack(alignment: .top, spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 11) { Text(title).fixedSize(); agentSide(crowd.side, team).fixedSize() }
                        HStack(spacing: 11) { Text(title).fixedSize(); agentSide(shortSide(crowd.side, team), team).fixedSize() }
                        VStack(alignment: .leading, spacing: 10) { Text(title); agentSide(crowd.side, team) }
                    }
                    .font(CFBMatchupStyle.title).frame(minHeight: 44)
                    Spacer(minLength: 0)
                    CFBInfoButton(title: "agent agreement") {
                        guide = CFBGuide(
                            "Agent Agreement", crowd.side, crowd.headline,
                            ("Who counts?", "The percentage uses only agents who picked this market. \(crowd.agents) public agents have a pick on this game in total."),
                            ("The full split", (crowd.barLegend + [crowd.slateRankLabel.map { "Agreement ranks \($0)" }].compactMap { $0 }).joined(separator: " · ")),
                            ("What it means", "Agreement shows how many agents chose the same side. It isn’t the chance that the pick wins.")
                        )
                    }
                }
                HStack(spacing: 10) {
                    MatchupAgentStack(avatars: Array(crowd.avatars.prefix(min(5, crowd.sideAgents))))
                    let extra = crowd.sideAgents - min(5, crowd.avatars.count)
                    if extra > 0 { Text("+\(extra)").font(.system(size: 15, weight: .semibold)).foregroundStyle(muted) }
                    Spacer()
                    // A percentage of one or two agents says nothing.
                    if crowd.verdict != .tooFew {
                        Text("\(crowd.agreementPercent)%").font(.system(size: 22, weight: .bold))
                            .foregroundStyle(agrees ? CFBMatchupStyle.mint : Color.appTextPrimary)
                    }
                    Text("\(crowd.sideAgents)/\(crowd.marketAgents)").font(.system(size: 15)).foregroundStyle(muted)
                }
                .monospacedDigit().padding(.top, 14)
            }
        }
    }

    private func agentSide(_ text: String, _ team: String?) -> some View {
        HStack(spacing: 8) {
            if let team { mark(team, 28) } else { directionMark(pickDirection(text)) }
            Text(text)
        }
    }

    /// Longest name wins, so "Ohio State -3" never resolves to Ohio.
    private func teamNamed(in selection: String) -> String? {
        let text = selection.lowercased()
        let words = Set(text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "&" }).map(String.init))
        return [game.awayTeam, game.homeTeam]
            .filter { text.contains($0.lowercased()) || words.contains(abbr($0).lowercased()) }
            .max { $0.count < $1.count }
    }

    private func shortSide(_ side: String, _ team: String?) -> String {
        guard let team else { return side }
        return side.replacingOccurrences(of: team, with: abbr(team))
    }

    // MARK: - Prediction widgets

    private func predictionWidget(_ play: Play) -> some View {
        let buckets = signalBuckets(for: play.row)
        return anchored(play.id) {
            ProContentSection(title: play.fullName, minHeight: 210) {
                section {
                    predictionHeader(play)
                    if let note = play.note {
                        Text(note).font(.system(size: 14)).foregroundStyle(muted).padding(.top, 10)
                    }
                    if let market = play.railMarket, let model = play.railModel {
                        CFBMatchupRail(market: market, model: model, scale: play.scale,
                                       away: game.awayTeam, home: game.homeTeam,
                                       awayInk: inks.away, homeInk: inks.home)
                            .padding(.top, 20)
                    } else {
                        Text(missingText(play)).font(.system(size: 15)).foregroundStyle(muted).padding(.top, 14)
                    }
                    records(play)
                    signalRows(buckets)
                }.matchupSave { savedPick(play) }
            }
        }
    }

    private func predictionHeader(_ play: Play) -> some View {
        HStack(alignment: .top, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                headerLine(play, play.title)
                headerLine(play, play.shortTitle)
                VStack(alignment: .leading, spacing: 12) {
                    HStack { marketName(play); Spacer(minLength: 8); meter(play) }
                    HStack(spacing: 9) { pickMark(play); Text(play.title).font(CFBMatchupStyle.title) }
                }
            }
            .frame(minHeight: 44)
            CFBInfoButton(title: play.fullName) { guide = guide(for: play) }
        }
    }

    private func headerLine(_ play: Play, _ title: String) -> some View {
        HStack(alignment: .center, spacing: 0) {
            marketName(play).padding(.trailing, 12)
            pickMark(play).padding(.trailing, 8)
            Text(title).font(CFBMatchupStyle.title).fixedSize()
            Spacer(minLength: 8)
            meter(play)
        }
    }

    private func marketName(_ play: Play) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if play.isHalf { Text("1st Half").font(.system(size: 13, weight: .medium)).foregroundStyle(muted) }
            Text(play.name).font(CFBMatchupStyle.title)
        }
        .fixedSize()
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func meter(_ play: Play) -> some View {
        if let tier = play.tier { CFBStrengthMeter(tier: tier) }
    }

    private func missingText(_ play: Play) -> String {
        if let model = play.railModel {
            switch play.scale {
            case .chance: return "WagerProof gives this side a \(plain(model))% chance. The price isn’t posted yet."
            case .margin:
                guard abs(model) >= 0.05 else { return "WagerProof projects a tie. The line isn’t posted yet." }
                return "WagerProof projects \(abbr(model > 0 ? game.homeTeam : game.awayTeam)) by \(plain(abs(model))). The line isn’t posted yet."
            case .points: return "WagerProof projects \(plain(model)) points. The line isn’t posted yet."
            }
        }
        return play.railMarket == nil ? "The line and projection aren’t available yet." : "The projection isn’t available yet."
    }

    // MARK: Records

    @ViewBuilder private func records(_ play: Play) -> some View {
        let teams = play.id == "tt-home" ? [game.homeTeam] : play.id == "tt-away" ? [game.awayTeam] : [game.awayTeam, game.homeTeam]
        let rows = teams.compactMap { teamTrendsByTeam[$0] }
        if !rows.isEmpty {
            VStack(spacing: 0) {
                recordGrid("Team", recordHeader(play.id), rateHeader(play.id)) {
                    Text("Last 5")
                }
                .font(.system(size: 13)).foregroundStyle(muted).padding(.bottom, 4)
                ForEach(rows, id: \.teamName) { trend in
                    let metric = trendMetric(play.id, trend)
                    Button {
                        selectedTrendDetail = TrendDetailSelection(team: trend.teamName, rowId: play.id, trend: trend)
                    } label: {
                        HStack(spacing: 0) {
                            HStack(spacing: 7) {
                                CFBTeamMark(team: trend.teamName, size: 24)
                                Text(abbr(trend.teamName)).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(metric.record).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                            Text(metric.rate).foregroundStyle(muted).frame(width: 58, alignment: .leading)
                            HStack(spacing: 3) {
                                ForEach(Array(metric.chips.prefix(5).enumerated()), id: \.offset) { _, chip in resultDot(chip) }
                                if metric.chips.isEmpty { Text("—").foregroundStyle(muted) }
                            }
                            .frame(width: 118, alignment: .trailing)
                        }
                        .font(.system(size: 15)).monospacedDigit()
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Opens the season game log")
                }
            }
            .padding(.top, 16)
            .overlay(alignment: .top) { Rectangle().fill(edge).frame(height: 1) }
            .padding(.top, 20)
        }
    }

    private func recordGrid<Last: View>(_ a: String, _ b: String, _ c: String, @ViewBuilder last: () -> Last) -> some View {
        HStack(spacing: 0) {
            Text(a).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).frame(maxWidth: .infinity, alignment: .leading)
            Text(c).frame(width: 58, alignment: .leading)
            last().frame(width: 118, alignment: .trailing)
        }
    }

    private func resultDot(_ raw: String) -> some View {
        let value = String(raw.uppercased().prefix(1))
        let good = value == "W" || value == "O"
        let push = value == "P" || value == "T"
        let tint = push ? muted : good ? CFBMatchupStyle.mint : CFBMatchupStyle.coral
        return Text(value).font(.system(size: 10, weight: .bold)).foregroundStyle(tint)
            .frame(width: 21, height: 21).background(tint.opacity(0.18), in: Circle())
    }

    private func recordHeader(_ id: String) -> String {
        switch id {
        case "spread": "ATS record"
        case "h1-spread": "1H ATS record"
        case "h1-total": "1H O/U record"
        case "moneyline", "h1-ml": "Win–loss"
        default: "O/U record"
        }
    }

    private func rateHeader(_ id: String) -> String {
        switch id {
        case "spread", "h1-spread": "Cover %"
        case "moneyline", "h1-ml": "Win %"
        default: "Over %"
        }
    }

    private func trendMetric(_ id: String, _ trend: CFBTeamTrendRow) -> TrendMetric {
        func record(_ first: Int, _ second: Int, _ push: Int = 0) -> String {
            push > 0 ? "\(first)–\(second)–\(push)" : "\(first)–\(second)"
        }
        switch id {
        case "spread":
            return TrendMetric(record: record(trend.atsW, trend.atsL, trend.atsP), rate: pctText(trend.atsPct), chips: trend.last5Ats)
        case "total":
            return TrendMetric(record: record(trend.ouO, trend.ouU, trend.ouP), rate: pctText(trend.overPct), chips: trend.last5Ou)
        case "tt-home", "tt-away":
            return TrendMetric(record: record(trend.ttO, trend.ttU), rate: pctText(trend.ttOverPct), chips: trend.last5Logs.compactMap(\.tt))
        case "h1-spread":
            return TrendMetric(record: record(trend.h1AtsW, trend.h1AtsL, trend.h1AtsP), rate: pctText(trend.h1AtsPct), chips: trend.last5Logs.compactMap(\.h1Ats))
        case "h1-total":
            return TrendMetric(record: record(trend.h1OuO, trend.h1OuU), rate: pctText(trend.h1OverPct), chips: trend.last5Logs.compactMap(\.h1Ou))
        default:
            let games = trend.suW + trend.suL
            return TrendMetric(record: trend.suRecord.replacingOccurrences(of: "-", with: "–"),
                               rate: pctText(games > 0 ? 100 * Double(trend.suW) / Double(games) : nil), chips: trend.last5Su)
        }
    }

    // MARK: Signals

    @ViewBuilder private func signalRows(_ buckets: SignalBuckets) -> some View {
        if !buckets.isEmpty {
            VStack(spacing: 4) {
                ForEach(buckets.supporting) { signalRow($0, supports: true) }
                ForEach(buckets.contradicting) { signalRow($0, supports: false) }
            }
            .padding(.top, 14)
            .overlay(alignment: .top) { Rectangle().fill(edge).frame(height: 1) }
            .padding(.top, 18)
        }
    }

    private func signalRow(_ flag: CFBSlateFlag, supports: Bool) -> some View {
        let tint = supports ? CFBMatchupStyle.mint : Color(hex: 0xF0BD73)
        let name = (flag.signalDefinition ?? CFBSignalDefinitionsService.definition(for: flag.source, in: signalDefinitionsBySource))?.displayName ?? flag.source
        return Button { selectedSignal = flag } label: {
            HStack(spacing: 12) {
                Image(systemName: supports ? "checkmark" : "arrow.up.right")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 29, height: 29).background(tint.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.system(size: 16, weight: .semibold)).multilineTextAlignment(.leading)
                    Text(supports ? "Supports this pick" : "Favors the other side").font(.system(size: 13)).foregroundStyle(muted)
                }
                Spacer(minLength: 8)
                Text(signalDirectionLabel(flag)).font(.system(size: 16, weight: .semibold)).multilineTextAlignment(.trailing)
            }
            .frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the signal’s record")
    }

    // MARK: - Projected score

    @ViewBuilder private var projectedScoreWidget: some View {
        if let score = game.predictedScore {
            let awayWins = score.away > score.home
            let margin = abs(score.home - score.away)
            let winner = moneylinePickTeamName
            widget("Projected Score", guide: CFBGuide(
                "Projected Score",
                winner.map { "\(school($0)) by \(plain(margin))" } ?? "Even game",
                "WagerProof projects \(plain(score.away)) points for \(school(game.awayTeam)) and \(plain(score.home)) for \(school(game.homeTeam)). The scoreboard rounds each to the nearest point.",
                ("Why the spread can look different", "The projected margin and total use unrounded scores. A team can win outright and still miss the spread.")
            )) {
                HStack(spacing: 14) {
                    mark(game.awayTeam, 38)
                    Text(abbr(game.awayTeam)).font(.system(size: 17, weight: .semibold))
                    Text("\(Int(score.away.rounded()))").font(.system(size: 34, weight: .bold))
                        .foregroundStyle(awayWins ? CFBMatchupStyle.mint : Color.appTextPrimary)
                    Text("–").font(.system(size: 24)).foregroundStyle(muted)
                    Text("\(Int(score.home.rounded()))").font(.system(size: 34, weight: .bold))
                        .foregroundStyle(score.home > score.away ? CFBMatchupStyle.mint : Color.appTextPrimary)
                    Text(abbr(game.homeTeam)).font(.system(size: 17, weight: .semibold))
                    mark(game.homeTeam, 38)
                }
                .lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(school(game.awayTeam)) \(Int(score.away.rounded())), \(school(game.homeTeam)) \(Int(score.home.rounded()))")
            }
        }
    }

    // MARK: - Betting widgets

    private var publicGuide: CFBGuide {
        CFBGuide(
            "Public Betting", "Tickets and money",
            "Tickets count individual bets. Money counts dollars wagered. The two can point to different teams when one side draws larger bets.",
            ("Reading the shares", "The larger slice carries that team’s logo. These percentages describe betting activity, not WagerProof’s pick."),
            ("Tickets vs. money", "When a side’s money share is higher than its ticket share, its average bet was larger.")
        )
    }

    private var publicWidget: some View {
        anchored("public") {
            widget("Public Betting", guide: publicGuide) {
                CFBPublicBettingBars(board: publicBoard, isLoading: publicLoading,
                                     away: game.awayTeam, home: game.homeTeam,
                                     awayInk: inks.away, homeInk: inks.home)
            }
        }
    }

    private var movementWidget: some View {
        anchored("movement") {
            widget("Line Movement", guide: CFBGuide(
                "Line Movement", "Open to latest",
                "Each row compares the opening number with the latest one. The arrow shows direction. It isn’t a new pick.",
                ("Spread and moneyline", "Moving toward a team means its line now asks more of a bettor, through extra points or a higher price."),
                ("Total", "Green means the combined scoring line rose. Red means it fell.")
            )) {
                CFBLineMovementSection(game: game, board: publicBoard)
            }
        }
    }

    private struct PriceRow: Identifiable {
        let id: String
        let market: String
        let selection: String
        let book: String?
        let price: Int
        let board: LinesBoard?
    }

    private func priceRow(_ play: Play) -> PriceRow? {
        let quotes = sportsbookMarket(for: play).flatMap { market in bookOdds?.quotes(for: market) }
        let quote = quotes?.preferred(selectedBookKeys)
        let line: Double?
        let price: Int?
        let book: String?
        if let quote, let quoted = quote.price {
            (line, price, book) = (quote.line, quoted, quote.bookName)
        } else if let pick = play.pick, let odds = pick.bestOdds, abs(odds) >= 100, play.usesPickSide {
            (line, price, book) = (pick.bestLine, Int(odds.rounded()), pick.bestBookName ?? pick.bestBook)
        } else {
            return nil
        }
        guard let price else { return nil }
        let selection = play.selection(line: line, name: abbr, spread: spreadText, number: plain)
        let board = quotes.flatMap { $0.best == nil ? nil : LinesBoard(
            id: play.id, quotes: $0, market: play.fullName, selection: play.title, isSpread: play.isSpread) }
        return PriceRow(id: play.id, market: play.fullName, selection: selection, book: book, price: price, board: board)
    }

    @ViewBuilder private func sportsbookWidget(_ plays: [Play]) -> some View {
        let rows = plays.compactMap(priceRow)
        if !rows.isEmpty {
            ProContentSection(title: "Sportsbook Lines", minHeight: 210) {
                widget("Sportsbook Lines", guide: CFBGuide(
                    "Sportsbook Lines", "One quote per market",
                    "These are the best captured quotes for each projection, led by your own books when you’ve chosen some. They can differ from the line on the graphs. Tap a row to compare books.",
                    ("Compare the same selection", "A better price at a worse number may not be the better bet. Check the line and the odds together."),
                    ("Reading the odds", "Positive odds show the profit on a $100 stake. Negative odds show the stake needed to win $100.")
                )) {
                    VStack(spacing: 0) {
                        priceGrid(Text("Market"), Text("Selection"), Text("Odds"))
                            .font(.system(size: 13)).foregroundStyle(muted).padding(.bottom, 4)
                        ForEach(rows) { row in
                            Button { linesBoard = row.board } label: {
                                priceGrid(
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.market).foregroundStyle(muted)
                                        if let book = row.book { Text(book).font(.system(size: 12)).foregroundStyle(muted) }
                                    },
                                    Text(row.selection).fontWeight(.semibold),
                                    Text(GameCardFormatting.formatMoneyline(row.price))
                                )
                                .font(.system(size: 15)).multilineTextAlignment(.leading).monospacedDigit()
                                .frame(minHeight: 50).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .allowsHitTesting(row.board != nil)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }

    private func priceGrid<A: View, B: View, C: View>(_ a: A, _ b: B, _ c: C) -> some View {
        HStack(spacing: 8) {
            a.frame(maxWidth: .infinity, alignment: .leading)
            b.frame(maxWidth: .infinity, alignment: .leading)
            c.frame(width: 56, alignment: .trailing)
        }
    }

    private struct ParlayLeg: Identifiable {
        let id: String
        let team: String?
        let direction: String?
        let title: String
        let shortTitle: String
        let side: WatchlistPick.Side
        let line: Double
        let price: Int
        var decimal: Double { price > 0 ? 1 + Double(price) / 100 : 1 + 100 / Double(-price) }
    }

    /// Spread and total from the SAME book, and only when both are real plays.
    /// Mixing books would quote a ticket nobody can place.
    private func parlay(_ plays: [Play]) -> (book: String, legs: [ParlayLeg])? {
        let candidates = plays.filter { ($0.id == "spread" || $0.id == "total") && ($0.tier ?? 0) > 0 }
        guard candidates.count == 2, let bookOdds else { return nil }
        let boards = candidates.compactMap { play in sportsbookMarket(for: play).map { (play, bookOdds.quotes(for: $0)) } }
        guard boards.count == 2 else { return nil }
        func ticket(_ key: String) -> (book: String, legs: [ParlayLeg])? {
            let legs = boards.compactMap { play, board -> ParlayLeg? in
                guard let quote = board.quote(for: key), let line = quote.line,
                      line.isFinite, let price = WatchlistPick.valid(quote.price) else { return nil }
                let side: WatchlistPick.Side
                if play.isSpread {
                    guard play.team == game.homeTeam || play.team == game.awayTeam else { return nil }
                    side = play.team == game.homeTeam ? .home : .away
                } else {
                    guard play.direction == "OVER" || play.direction == "UNDER" else { return nil }
                    side = play.direction == "OVER" ? .over : .under
                }
                return ParlayLeg(id: play.id, team: play.team, direction: play.direction,
                                 title: play.selection(line: line, name: school, spread: spreadText, number: plain),
                                 shortTitle: play.selection(line: line, name: abbr, spread: spreadText, number: plain),
                                 side: side, line: line, price: price)
            }
            guard legs.count == 2 else { return nil }
            return (SportsbookCatalog.name(for: key), legs)
        }
        let keys = boards[0].1.quotes.map(\.bookKey)
        let mine = keys.filter(selectedBookKeys.contains)
        let best: ([String]) -> (book: String, legs: [ParlayLeg])? = { keys in
            keys.compactMap(ticket).max { $0.legs.reduce(1) { $0 * $1.decimal } < $1.legs.reduce(1) { $0 * $1.decimal } }
        }
        return best(mine) ?? best(keys)
    }

    @ViewBuilder private func parlayWidget(_ plays: [Play]) -> some View {
        if let ticket = parlay(plays) {
            let decimal = ticket.legs.reduce(1) { $0 * $1.decimal }
            let american = decimal >= 2 ? Int((100 * (decimal - 1)).rounded()) : -Int((100 / (decimal - 1)).rounded())
            let odds = GameCardFormatting.formatMoneyline(american)
            let implied = String(format: "%.1f%%", 100 / decimal)
            let profit = String(format: "$%.2f", 100 * (decimal - 1))
            ProContentSection(title: "Same Game Parlay", minHeight: 210) {
                widget("Same Game Parlay", guide: CFBGuide(
                    "Same Game Parlay", "Two legs · \(odds) estimated",
                    "A $100 stake would win \(profit) in profit if both legs hit at this price. Double-tap to save the ticket to your wishlist.",
                    ("How we estimate the price", "We multiply the two individual \(ticket.book) prices. The book may offer less because results from one game are related."),
                    ("Implied chance", "\(implied) is the break-even rate at the estimated odds. It isn’t a model forecast."),
                    ("What counts", "Both legs need to win. The sportsbook’s push rules apply if a result lands on the number.")
                )) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(ticket.legs) { leg in
                            HStack(spacing: 11) {
                                Circle().stroke(muted, lineWidth: 2).frame(width: 10, height: 10)
                                    .frame(maxHeight: .infinity)
                                    .overlay(alignment: .bottom) {
                                        if leg.id == ticket.legs.first?.id {
                                            Rectangle().fill(muted.opacity(0.7)).frame(width: 1, height: 42).offset(y: 21)
                                        }
                                    }
                                if let team = leg.team { mark(team, 28) } else { directionMark(leg.direction) }
                                ViewThatFits(in: .horizontal) {
                                    Text(leg.title).fixedSize()
                                    Text(leg.shortTitle)
                                }
                                .font(CFBMatchupStyle.title)
                                Spacer(minLength: 4)
                                Text(GameCardFormatting.formatMoneyline(leg.price)).font(.system(size: 16, weight: .medium))
                            }
                            .frame(height: 54)
                        }
                        HStack(spacing: 0) {
                            payout("Est. odds", odds, .leading)
                            Rectangle().fill(edge).frame(width: 1, height: 42)
                            payout("Implied chance", implied, .center)
                            Rectangle().fill(edge).frame(width: 1, height: 42)
                            payout("$100 to win", profit, .trailing, tint: CFBMatchupStyle.mint)
                        }
                        .padding(.top, 20)
                        .overlay(alignment: .top) { Rectangle().fill(edge).frame(height: 1) }
                        .padding(.top, 18)
                        Text("Estimate from individual \(ticket.book) prices").font(.system(size: 13)).foregroundStyle(muted).padding(.top, 15)
                    }
                    .sameGameSave {
                        let id = GameConsensusKey.cfb(game)
                        return .sameGame(.cfb, id: id, date: game.gameDate, time: game.kickoff ?? game.gameTime,
                                         away: game.awayTeam, home: game.homeTeam, awayCode: abbr(game.awayTeam),
                                         homeCode: abbr(game.homeTeam), legs: ticket.legs.map { leg in
                            .init(gameID: id, market: leg.id, side: leg.side, title: leg.title, odds: leg.price, line: leg.line)
                        }, book: ticket.book)
                    }
                }
            }
        }
    }

    private func payout(_ label: String, _ value: String, _ alignment: HorizontalAlignment, tint: Color = .appTextPrimary) -> some View {
        VStack(alignment: alignment, spacing: 5) {
            Text(label).font(.system(size: 13)).foregroundStyle(muted)
            Text(value).font(.system(size: 21, weight: .semibold)).foregroundStyle(tint).minimumScaleFactor(0.75)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Recent results

    /// CFB has no head-to-head feed, so this uses each team's season log.
    @ViewBuilder private var recentResultsWidget: some View {
        let hasAway = !(teamTrendsByTeam[game.awayTeam]?.gameLog.isEmpty ?? true)
        let hasHome = !(teamTrendsByTeam[game.homeTeam]?.gameLog.isEmpty ?? true)
        if hasAway || hasHome {
            let showHome = hasHome && (resultsHome || !hasAway)
            let team = showHome ? game.homeTeam : game.awayTeam
            let logs = teamTrendsByTeam[team]?.last5Logs ?? []
            ProContentSection(title: "Recent Results", minHeight: 210) {
                widget("Recent Results", guide: CFBGuide(
                    "Recent Results", "Last five games",
                    "Each row shows the selected team’s score first, then its opponent’s. Newest games come first.",
                    ("Winning margin", "The label and bar name the team that won that game. A longer bar means a wider margin."),
                    ("Game total", "The combined score against that game’s closing total. Over is green, under is red and a push is gray.")
                )) {
                    VStack(spacing: 0) {
                        if hasAway && hasHome {
                            HStack(spacing: 4) {
                                resultsTab(game.awayTeam, isHome: false, selected: !showHome)
                                resultsTab(game.homeTeam, isHome: true, selected: showHome)
                            }
                            .padding(3).background(.primary.opacity(0.07), in: Capsule()).padding(.bottom, 20)
                        }
                        resultGrid(Text("Opponent"), Text("Score"), Text("Margin"), Text("Total"))
                            .font(.system(size: 13)).foregroundStyle(muted).padding(.bottom, 4)
                        ForEach(Array(logs.enumerated()), id: \.offset) { _, log in resultRow(team, log) }
                    }
                }
            }
        }
    }

    private func resultsTab(_ team: String, isHome: Bool, selected: Bool) -> some View {
        Button { resultsHome = isHome } label: {
            HStack(spacing: 7) {
                CFBTeamMark(team: team, size: 22)
                Text(abbr(team)).font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(selected ? Color.appSurface : muted)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(selected ? Color.appTextPrimary : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func resultGrid<A: View, B: View, C: View, D: View>(_ a: A, _ b: B, _ c: C, _ d: D) -> some View {
        HStack(spacing: 6) {
            a.frame(maxWidth: .infinity, alignment: .leading)
            b.frame(width: 62, alignment: .leading)
            c.frame(width: 88, alignment: .leading)
            d.frame(width: 82, alignment: .trailing)
        }
    }

    private func resultRow(_ team: String, _ log: CFBTeamTrendGameLog) -> some View {
        let opponent = log.opp ?? "Opponent"
        let points = log.ptsFor.flatMap { mine in log.ptsAgainst.map { (mine, $0) } }
        let margin = points.map { $0.0 - $0.1 }
        let winner = margin.map { $0 >= 0 ? team : opponent }
        let outcome = log.ou?.uppercased() ?? ""
        let word = outcome.hasPrefix("O") ? "Over" : outcome.hasPrefix("U") ? "Under" : outcome.hasPrefix("P") ? "Push" : ""
        return resultGrid(
            HStack(spacing: 6) {
                CFBTeamMark(team: opponent, size: 24)
                Text(trendLocationMarker(for: log) + abbr(opponent)).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
            },
            Text(points.map { "\($0.0)–\($0.1)" } ?? "—"),
            VStack(alignment: .leading, spacing: 5) {
                if let margin, let winner {
                    Text(margin == 0 ? "Tie" : "\(abbr(winner)) +\(abs(margin))").fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
                    // 42 points fills the column; blowouts stop there.
                    Capsule().fill(winner == game.homeTeam ? inks.home : winner == game.awayTeam ? inks.away : muted.opacity(0.7))
                        .frame(width: CGFloat(min(42, abs(margin))) * 2, height: 4)
                } else { Text("—") }
            },
            Text(word.isEmpty ? "—" : word + (log.total.map { " " + plain($0) } ?? ""))
                .font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(word == "Over" ? CFBMatchupStyle.mint : word == "Under" ? CFBMatchupStyle.coral : muted)
        )
        .font(.system(size: 15)).monospacedDigit()
        .frame(minHeight: 53)
        .overlay(alignment: .bottom) { Rectangle().fill(edge.opacity(0.5)).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private var displayNotesWidget: some View {
        widget("Display Notes", guide: CFBGuide(
            "Display Notes", "What counts as a play",
            "Every market shows a projection. Only those that meet the model’s conviction bar count as official plays.",
            ("Tracking signals", "Signals with a small sample are followed on paper before they count as active.")
        )) {
            VStack(alignment: .leading, spacing: 12) {
                Text("The full-game moneyline is context for college games, never an official pick.")
                Text("When the spread projection is too far from the market, we mark it as off-market and make no play.")
                Text("Tracking signals cover small samples and stay separate from active picks.")
            }
            .font(.system(size: 15)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Plays

    /// One market, resolved once so the summary, header, graph and prices
    /// can't disagree about the side or the line.
    private struct Play: Identifiable {
        let row: MarketRow
        let pick: CFBSlatePickRow?
        /// "Spread", "OSU total"…
        let name: String
        let isHalf: Bool
        /// Side being picked, or the club a team total belongs to.
        var team: String?
        var direction: String?
        var title = ""
        var shortTitle = ""
        var price: Int?
        var railMarket: Double?
        var railModel: Double?
        var scale: CFBMatchupRail.Scale = .points
        var tier: Int?
        var note: String?
        /// False when the play was oriented by the projection rather than the
        /// stored pick, so the pick's own book price is for another side.
        var usesPickSide = false

        var id: String { row.id }
        var hasProjection: Bool {
            if isMoneyline { return team != nil }
            return railModel != nil || usesPickSide || direction != nil
        }
        var available: Bool { hasProjection || railMarket != nil || pick != nil }
        var isTeamTotal: Bool { row.id == "tt-home" || row.id == "tt-away" }
        var isSpread: Bool { row.id == "spread" || row.id == "h1-spread" }
        var isMoneyline: Bool { row.id == "moneyline" || row.id == "h1-ml" }
        var fullName: String { isHalf ? "1st Half \(name)" : name }
        var summaryLabel: String { name }

        func selection(line: Double?, name: (String) -> String, spread: (Double?) -> String, number: (Double) -> String) -> String {
            if isMoneyline { return team.map(name) ?? "Moneyline" }
            if isSpread { return (team.map(name) ?? "") + " " + spread(line) }
            let word = direction?.capitalized ?? "Total"
            return line.map { word + " " + number($0) } ?? word
        }
    }

    private func play(for row: MarketRow) -> Play {
        let pick = slatePick(for: row)
        let isHalf = row.id.hasPrefix("h1-")
        let name: String
        switch row.id {
        case "spread", "h1-spread": name = "Spread"
        case "total", "h1-total": name = "Total"
        case "tt-home": name = "\(abbr(game.homeTeam)) total"
        case "tt-away": name = "\(abbr(game.awayTeam)) total"
        default: name = "Moneyline"
        }
        var play = Play(row: row, pick: pick, name: name, isHalf: isHalf)
        play.tier = tier(row, pick)

        if play.isSpread {
            let line = resolveSpread(row, pick)
            play.scale = .margin
            play.railMarket = line.homeLine.map { -$0 }
            play.railModel = line.homeMargin
            play.usesPickSide = line.isExplicit
            if let side = line.side {
                let team = side == "HOME" ? game.homeTeam : game.awayTeam
                let number = line.homeLine.map { spreadText(side == "HOME" ? $0 : -$0) } ?? "spread"
                play.team = team
                play.title = "\(school(team)) \(number)"
                play.shortTitle = "\(abbr(team)) \(number)"
            } else {
                play.title = "No projection"
                play.shortTitle = play.title
            }
            if row.id == "spread", game.fgSpreadCapped == true {
                play.note = "The model is off-market here, so there’s no official play."
            }
        } else if play.isMoneyline {
            let side = moneylineSide(row, pick)
            let storedSide = pick.flatMap { normalizedHomeAway($0.pickSide ?? "") ?? self.side(ofTeam: $0.pickTeam) }
            play.usesPickSide = storedSide != nil && storedSide == side
            if let side {
                let isHome = side == "HOME"
                let team = isHome ? game.homeTeam : game.awayTeam
                let posted = isHalf ? (isHome ? game.h1MlHomeClose : game.h1MlAwayClose)
                    : (isHome ? game.fgMlHomeClose ?? game.homeMl : game.fgMlAwayClose ?? game.awayMl)
                let price = [play.usesPickSide ? (pick?.vegasPrice ?? pick?.bestOdds).map { Int($0.rounded()) } : nil, posted]
                    .compactMap { $0 }.first { abs($0) >= 100 }
                play.price = price
                let suffix = price.map { GameCardFormatting.formatMoneyline($0) } ?? "ML"
                play.team = team
                play.title = "\(school(team)) \(suffix)"
                play.shortTitle = "\(abbr(team)) \(suffix)"
                play.scale = .chance(team: team)
                play.railMarket = price.map { 100 * PublicBetting.impliedProbability(Double($0)) }
                let stored = play.usesPickSide ? pick?.modelLine.flatMap { $0 > 0 && $0 < 1 ? $0 : nil } : nil
                let chance = stored ?? (isHalf ? nil : game.fgHomeWinProb.map { isHome ? $0 : 1 - $0 })
                play.railModel = chance.flatMap { $0 > 0 && $0 < 1 ? $0 * 100 : nil }
            } else {
                play.title = "No projection"
                play.shortTitle = play.title
            }
        } else {
            let isHome = row.id == "tt-home"
            let close: Double?
            let model: Double?
            let stored: String?
            switch row.id {
            case "total": (close, model, stored) = (game.fgTotalClose ?? game.overLine, pick?.modelLine ?? game.fgPredTotal, game.fgTotalPick)
            case "h1-total": (close, model, stored) = (game.h1TotalClose, pick?.modelLine ?? game.h1PredTotal, game.h1TotalPick)
            default:
                let score = game.predictedScore
                close = isHome ? game.ttHomeClose : game.ttAwayClose
                model = teamTotalProjection(team: isHome ? game.homeTeam : game.awayTeam, storedPred: isHome ? game.ttHomePred : game.ttAwayPred)
                    ?? (isHome ? score?.home : score?.away)
                stored = isHome ? game.ttHomePick : game.ttAwayPick
                play.team = isHome ? game.homeTeam : game.awayTeam
            }
            let line = (pick?.vegasLine ?? close ?? pick?.bestLine).flatMap { $0.isFinite ? $0 : nil }
            let pickDirection = pickDirection(pick?.pickSide) ?? pickDirection(pick?.pickLabel)
            play.usesPickSide = pickDirection != nil
            play.direction = pickDirection ?? self.pickDirection(stored)
                ?? line.flatMap { line in model.flatMap { $0 == line ? nil : ($0 > line ? "OVER" : "UNDER") } }
            play.railMarket = line
            play.railModel = model.flatMap { $0.isFinite ? $0 : nil }
            play.title = play.selection(line: line, name: abbr, spread: spreadText, number: plain)
            if play.direction == nil {
                play.tier = nil
                if let model = play.railModel {
                    play.title = line == nil ? "\(plain(model)) pts" : "Even at \(plain(model))"
                }
            }
            play.shortTitle = play.title
        }
        if isMammothPick(pick) { play.note = "Rare 5-unit mammoth spot" }
        return play
    }

    private typealias SpreadRead = (side: String?, homeLine: Double?, homeMargin: Double?, isExplicit: Bool)

    /// Slate picks store the line and fair spread for the PICK side. The game
    /// row stores both for the HOME side. Everything leaves here home-side.
    private func resolveSpread(_ row: MarketRow, _ pick: CFBSlatePickRow?) -> SpreadRead {
        let isFull = row.id == "spread"
        let pickSide = pick.flatMap { normalizedHomeAway($0.pickSide ?? "") ?? self.side(ofTeam: $0.pickTeam) }
        let gameSide = normalizedHomeAway((isFull ? game.fgSpreadPick : game.h1SpreadPick) ?? "")
        let written = pickSide ?? gameSide ?? numbersSide(for: row, pick: pick)
        let sign: Double? = written.map { $0 == "HOME" ? 1 : -1 }
        func home(_ value: Double?) -> Double? { value.flatMap { value in sign.map { value * $0 } } }

        let close = isFull ? game.fgSpreadClose ?? game.homeSpread : game.h1SpreadClose
        let gameMargin = isFull ? game.fgPredMargin ?? game.fgPredSpread.map { -$0 } : game.h1PredMargin
        let pickMargin = home(pick?.modelLine).map { -$0 }
        let line = (isFull ? home(pick?.vegasLine) ?? close : close ?? home(pick?.vegasLine)) ?? home(pick?.bestLine)
        let margin = isFull ? pickMargin ?? gameMargin : gameMargin ?? pickMargin
        // No stored side: point at the team the projection has covering.
        let projected = line.flatMap { line in margin.map { $0 + line >= 0 ? "HOME" : "AWAY" } }
        return (pickSide ?? gameSide ?? projected ?? written,
                line.flatMap { $0.isFinite ? $0 : nil }, margin.flatMap { $0.isFinite ? $0 : nil }, pickSide != nil)
    }

    private func moneylineSide(_ row: MarketRow, _ pick: CFBSlatePickRow?) -> String? {
        if row.id == "h1-ml" {
            return pick.flatMap { normalizedHomeAway($0.pickSide ?? "") ?? self.side(ofTeam: $0.pickTeam) }
                ?? normalizedHomeAway(game.h1MlPick ?? "")
        }
        // Full game always shows the projected winner.
        return moneylinePickSide ?? pick.flatMap { normalizedHomeAway($0.pickSide ?? "") ?? self.side(ofTeam: $0.pickTeam) }
            ?? game.fgHomeWinProb.map { $0 >= 0.5 ? "HOME" : "AWAY" }
    }

    private func side(ofTeam team: String?) -> String? {
        team == game.homeTeam ? "HOME" : team == game.awayTeam ? "AWAY" : nil
    }

    /// Conviction tier of an official play. Everything else is Slim. Nil until
    /// the picks load, so a strong play never flashes as slim first.
    private func tier(_ row: MarketRow, _ pick: CFBSlatePickRow?) -> Int? {
        guard picksLoaded else { return nil }
        if row.id == "moneyline" { return 0 }
        guard let pick else {
            let stored: String? = switch row.id {
            case "spread": game.fgSpreadCapped == true ? nil : game.fgSpreadPick
            case "total": game.fgTotalPick
            case "tt-home": game.ttHomePick
            case "tt-away": game.ttAwayPick
            case "h1-spread": game.h1SpreadPick
            case "h1-total": game.h1TotalPick
            default: game.h1MlPick
            }
            return (stored ?? "").isEmpty ? 0 : 1
        }
        guard pick.hasPlay != false, pick.displayOnly != true,
              !(row.id == "spread" && game.fgSpreadCapped == true) else { return 0 }
        if isMammothPick(pick) { return 3 }
        switch pick.conviction?.lowercased() {
        case "high": return 3
        case "med", "medium": return 2
        case "low": return 1
        default: return pick.hasPlay == true ? 1 : 0
        }
    }

    private func guide(for play: Play) -> CFBGuide {
        let period = play.isHalf ? "Only points before halftime count. " : ""
        let rule: String
        let graph: String
        var recordNote = ("Reading the O/U record", "The record counts games over and under the line. Over % excludes pushes. Last 5 uses O, U and P.")
        switch play.id {
        case "spread", "h1-spread":
            rule = period + "Add the listed number to the picked team’s score. It covers if it still finishes ahead. An exact match is a push."
            graph = "The markers show each projected margin, with the away team on the left and the home team on the right. The center means a tie."
            recordNote = ("Reading the ATS record", "Wins are covers, losses are misses and the third number is pushes. Cover % excludes pushes. Last 5 uses W, L and P.")
        case "moneyline", "h1-ml":
            rule = play.isHalf ? "The pick needs to lead at halftime. Tie rules depend on the market."
                : "The pick needs to win outright. The margin doesn’t matter. For college games this is context, not an official play."
            graph = "Vegas marks the win rate needed to break even at the listed price. WagerProof marks the model’s estimated chance for the same team."
            recordNote = ("Reading the record", "These are full-game wins and losses this season. Last 5 uses W and L.")
        case "tt-home", "tt-away":
            rule = "Only \(play.team.map(school) ?? "this team")’s points count, whoever wins the game."
            graph = "Vegas marks the team’s posted total. WagerProof marks its projected points."
        default:
            rule = period + "Add both teams’ points and compare the sum with the line. An exact match is a push."
            graph = "Vegas marks the posted total. WagerProof marks the projected combined score."
        }
        return CFBGuide(play.fullName, play.title, rule,
                        ("Reading the graph", graph),
                        ("Reading the lean", "Slim, light, medium and strong follow the model’s conviction for this play. Slim means it’s close or isn’t an official play."),
                        recordNote,
                        ("Signals", "Green signals support the pick. Amber signals favor the other side. Tap one for its record."))
    }

    // MARK: - Bet board data

    private struct MarketRow: Identifiable {
        let id: String
        /// Raw pick from the game row, used to sort signals for and against.
        let pick: String
        let pickTitle: String
        let pickTeamName: String?
    }

    private struct SignalBuckets {
        let supporting: [CFBSlateFlag]
        let contradicting: [CFBSlateFlag]
        var isEmpty: Bool { supporting.isEmpty && contradicting.isEmpty }
    }

    private struct TrendMetric {
        let record: String
        let rate: String
        let chips: [String]
    }

    private struct TrendDetailSelection: Identifiable {
        let team: String
        let rowId: String
        let trend: CFBTeamTrendRow

        var id: String { "\(team)-\(rowId)" }
    }

    private struct TrendDetailGameRow: Identifiable {
        let id = UUID()
        let date: String
        let opponent: String
        let locationMarker: String
        let line: String
        let result: String
        let margin: Double?
        let extra: String?

        init(date: String, opponent: String, locationMarker: String, line: String, result: String, margin: Double? = nil, extra: String? = nil) {
            self.date = date
            self.opponent = opponent
            self.locationMarker = locationMarker
            self.line = line
            self.result = result
            self.margin = margin
            self.extra = extra
        }
    }

    /// Away before home, so team totals match the header order.
    private var marketRows: [MarketRow] {
        var rows = [
            MarketRow(id: "spread", pick: game.fgSpreadCapped == true ? "No Play" : spreadPickText,
                      pickTitle: spreadPickText, pickTeamName: teamName(forSide: game.fgSpreadPick)),
            MarketRow(id: "total", pick: overUnderPick(game.fgTotalPick), pickTitle: "", pickTeamName: nil),
            MarketRow(id: "moneyline", pick: "ML", pickTitle: "", pickTeamName: moneylinePickTeamName),
            MarketRow(id: "tt-away", pick: overUnderPick(game.ttAwayPick), pickTitle: "", pickTeamName: game.awayTeam),
            MarketRow(id: "tt-home", pick: overUnderPick(game.ttHomePick), pickTitle: "", pickTeamName: game.homeTeam),
            MarketRow(id: "h1-spread", pick: overUnderPick(game.h1SpreadPick), pickTitle: "",
                      pickTeamName: teamName(forSide: game.h1SpreadPick)),
            MarketRow(id: "h1-total", pick: overUnderPick(game.h1TotalPick), pickTitle: "", pickTeamName: nil)
        ]
        let halfMoneyline = MarketRow(id: "h1-ml", pick: "ML", pickTitle: "", pickTeamName: teamName(forSide: game.h1MlPick))
        // Only some slates carry a first-half moneyline.
        if slatePick(for: halfMoneyline) != nil || !(game.h1MlPick ?? "").isEmpty { rows.append(halfMoneyline) }
        return rows
    }

    // MARK: - Formatting

    private func spreadText(_ value: Double?) -> String {
        value == 0 ? "PK" : GameCardFormatting.formatSpread(value)
    }

    private func plain(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    private func num(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f", value)
    }

    private func signed(_ value: Double) -> String {
        value >= 0 ? "+\(num(value))" : num(value)
    }

    private func pctText(_ pct: Double?) -> String {
        guard let pct else { return "—" }
        return "\(Int(pct.rounded()))%"
    }

    private func overUnderPick(_ pick: String?) -> String {
        guard let pick, !pick.isEmpty else { return "—" }
        return pickDirection(pick) ?? pick.uppercased()
    }

    private func pickDirection(_ pick: String?) -> String? {
        let upper = (pick ?? "").uppercased()
        if upper.contains("UNDER") { return "UNDER" }
        if upper.contains("OVER") { return "OVER" }
        return nil
    }

    private var spreadPickText: String {
        guard let pick = game.fgSpreadPick, !pick.isEmpty else { return "—" }
        let isHome = pick.uppercased() == "HOME"
        let line = game.fgSpreadClose.map { isHome ? $0 : -$0 }
        return "\(abbr(isHome ? game.homeTeam : game.awayTeam)) \(GameCardFormatting.formatSpread(line))"
    }

    private func trendChipColor(_ value: String) -> Color {
        switch value.uppercased() {
        case "W", "O": return Color(hex: 0x22C55E)
        case "L", "U": return Color(hex: 0xEF4444)
        case "P": return Color.appTextMuted
        default: return Color.appTextMuted
        }
    }

    // MARK: - Season game log

    private func trendDetailSheet(_ selection: TrendDetailSelection) -> some View {
        let rows = trendDetailRows(for: selection)
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        GameCardTeamAvatar(teamName: selection.team, sport: "cfb", size: 34, colors: CFBTeamColors.colorPair(for: selection.team))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(CFBTeamAssets.abbr(for: selection.team)) \(trendDetailTitle(for: selection.rowId))")
                                .font(.system(size: 18, weight: .black))
                                .foregroundStyle(Color.appTextPrimary)
                            Text("Season game log · newest first")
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
                        VStack(alignment: .leading, spacing: 0) {
                            trendDetailHeader(for: selection.rowId)
                            ForEach(rows) { row in
                                trendDetailRow(row, rowId: selection.rowId)
                            }
                        }
                        .padding(10)
                        .frame(width: trendDetailTableWidth(for: selection.rowId), alignment: .leading)
                        .background(Color.appSurfaceElevated.opacity(0.56), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.appBorder.opacity(0.32), lineWidth: 0.8))
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .padding(8)
            }
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle("Team Trend Detail")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func trendDetailHeader(for rowId: String) -> some View {
        HStack(spacing: trendTableSpacing(for: rowId)) {
            tableHeader("Date", width: trendDateWidth(for: rowId))
            tableHeader("Opp", width: trendOppWidth(for: rowId))
            switch rowId {
            case "spread":
                tableHeader("Spread", width: 64)
                tableHeader("ATS", width: 42)
                tableHeader("Cover +/-", width: 78)
            case "total":
                tableHeader("Total", width: 54)
                tableHeader("O/U", width: 42)
                tableHeader("O/U +/-", width: 68)
                tableHeader("Final", width: 42)
            case "tt-home", "tt-away":
                tableHeader("TT", width: 48)
                tableHeader("O/U", width: 42)
                tableHeader("Pts", width: 42)
                tableHeader("TT +/-", width: 66)
            case "h1-spread":
                tableHeader("1H Spr", width: 64)
                tableHeader("ATS", width: 42)
                tableHeader("Cover +/-", width: 78)
            case "h1-total":
                tableHeader("1H Tot", width: 58)
                tableHeader("O/U", width: 42)
                tableHeader("O/U +/-", width: 72)
            default:
                tableHeader("Score", width: 84)
                tableHeader("SU", width: 42)
            }
        }
        .padding(.bottom, 10)
    }

    private func trendDetailTableWidth(for rowId: String) -> CGFloat {
        switch rowId {
        case "total":
            return 376
        case "tt-home", "tt-away":
            return 372
        case "spread", "h1-spread":
            return 370
        case "h1-total":
            return 342
        case "moneyline", "h1-ml":
            return 334
        default:
            return 370
        }
    }

    private func trendTableSpacing(for rowId: String) -> CGFloat {
        switch rowId {
        case "moneyline", "h1-ml": return 9
        default: return 7
        }
    }

    private func trendDateWidth(for rowId: String) -> CGFloat {
        switch rowId {
        case "moneyline", "h1-ml": return 54
        default: return 48
        }
    }

    private func trendOppWidth(for rowId: String) -> CGFloat {
        switch rowId {
        case "moneyline", "h1-ml": return 112
        case "spread", "h1-spread": return 96
        default: return 82
        }
    }

    private func trendDetailRow(_ row: TrendDetailGameRow, rowId: String) -> some View {
        HStack(spacing: trendTableSpacing(for: rowId)) {
            Text(row.date)
                .font(.system(size: trendBodyFontSize(for: rowId), weight: .bold, design: .monospaced))
                .foregroundStyle(Color.appTextSecondary)
                .frame(width: trendDateWidth(for: rowId), alignment: .leading)
            HStack(spacing: 4) {
                Text(row.locationMarker)
                    .font(.system(size: trendLocationFontSize(for: rowId), weight: .black, design: .rounded))
                    .foregroundStyle(Color.appTextMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: trendLocationMarkerWidth(for: rowId), alignment: .trailing)
                GameCardTeamAvatar(teamName: row.opponent, sport: "cfb", size: trendOpponentLogoSize(for: rowId), colors: CFBTeamColors.colorPair(for: row.opponent))
                Text(CFBTeamAssets.abbr(for: row.opponent))
                    .font(.system(size: trendOpponentFontSize(for: rowId), weight: .black))
                    .foregroundStyle(Color.appTextPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: trendOppWidth(for: rowId), alignment: .leading)

            switch rowId {
            case "spread":
                tableValue(row.line, width: 64, rowId: rowId)
                trendResultChip(row.result)
                tableMargin(row.margin, width: 78, rowId: rowId)
            case "total":
                tableValue(row.line, width: 54, rowId: rowId)
                trendResultChip(row.result)
                tableMargin(row.margin, width: 68, rowId: rowId)
                tableValue(row.extra ?? "—", width: 42, rowId: rowId)
            case "tt-home", "tt-away":
                tableValue(row.line, width: 48, rowId: rowId)
                trendResultChip(row.result)
                tableValue(row.extra ?? "—", width: 42, rowId: rowId)
                tableMargin(row.margin, width: 66, rowId: rowId)
            case "h1-spread":
                tableValue(row.line, width: 64, rowId: rowId)
                trendResultChip(row.result)
                tableMargin(row.margin, width: 78, rowId: rowId)
            case "h1-total":
                tableValue(row.line, width: 58, rowId: rowId)
                trendResultChip(row.result)
                tableMargin(row.margin, width: 72, rowId: rowId)
            default:
                tableValue(row.line, width: 84, rowId: rowId)
                trendResultChip(row.result)
            }
        }
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.appBorder.opacity(0.22))
                .frame(height: 0.7)
        }
    }

    private func tableHeader(_ text: String, width: CGFloat) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .black))
            .tracking(0.18)
            .foregroundStyle(Color.appTextMuted)
            .frame(width: width, alignment: .leading)
            .lineLimit(1)
            .minimumScaleFactor(0.62)
    }

    private func tableValue(_ text: String, width: CGFloat, rowId: String) -> some View {
        Text(text)
            .font(.system(size: trendBodyFontSize(for: rowId), weight: .bold, design: .monospaced))
            .foregroundStyle(Color.appTextSecondary)
            .frame(width: width, alignment: .leading)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
    }

    private func tableMargin(_ value: Double?, width: CGFloat, rowId: String) -> some View {
        Text(value.map(signed) ?? "—")
            .font(.system(size: trendBodyFontSize(for: rowId), weight: .black, design: .monospaced))
            .foregroundStyle(marginColor(value))
            .frame(width: width, alignment: .leading)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
    }

    private func trendResultChip(_ result: String) -> some View {
        Text(result.uppercased())
            .font(.system(size: 11, weight: .black))
            .foregroundStyle(Color.appSurface)
            .frame(width: 30, height: 24)
            .background(trendChipColor(result), in: Capsule())
            .frame(width: 42, alignment: .leading)
    }

    private func trendBodyFontSize(for rowId: String) -> CGFloat {
        switch rowId {
        case "moneyline", "h1-ml": return 15
        case "spread", "h1-spread": return 14
        default: return 13
        }
    }

    private func trendLocationMarkerWidth(for rowId: String) -> CGFloat {
        switch rowId {
        case "moneyline", "h1-ml": return 18
        default: return 16
        }
    }

    private func trendLocationFontSize(for rowId: String) -> CGFloat {
        switch rowId {
        case "moneyline", "h1-ml": return 11
        default: return 10
        }
    }

    private func trendOpponentFontSize(for rowId: String) -> CGFloat {
        switch rowId {
        case "moneyline", "h1-ml": return 15
        case "spread", "h1-spread": return 14
        default: return 13
        }
    }

    private func trendOpponentLogoSize(for rowId: String) -> CGFloat {
        switch rowId {
        case "moneyline", "h1-ml": return 28
        case "spread", "h1-spread": return 26
        default: return 24
        }
    }

    private func marginColor(_ value: Double?) -> Color {
        guard let value else { return Color.appTextMuted }
        if value > 0 { return Color(hex: 0x22C55E) }
        if value < 0 { return Color(hex: 0xEF4444) }
        return Color.appTextMuted
    }

    private func trendDetailTitle(for rowId: String) -> String {
        switch rowId {
        case "spread": return "ATS this season"
        case "total": return "O/U this season"
        case "tt-home", "tt-away": return "Team Total this season"
        case "h1-spread": return "1H ATS this season"
        case "h1-total": return "1H O/U this season"
        default: return "Moneyline this season"
        }
    }

    private func trendDetailRows(for selection: TrendDetailSelection) -> [TrendDetailGameRow] {
        selection.trend.gameLog.compactMap { log in
            guard let opp = log.opp else { return nil }
            let date = trendDateText(log.date, week: log.week)
            let locationMarker = trendLocationMarker(for: log)
            switch selection.rowId {
            case "spread":
                guard let spread = log.spread, let result = log.ats else { return nil }
                return TrendDetailGameRow(date: date, opponent: opp, locationMarker: locationMarker, line: formatSpreadValue(spread), result: result, margin: log.coverMargin)
            case "total":
                guard let total = log.total, let result = log.ou else { return nil }
                return TrendDetailGameRow(date: date, opponent: opp, locationMarker: locationMarker, line: num(total), result: result, margin: log.ouMargin, extra: log.totalPoints.map(String.init))
            case "tt-home", "tt-away":
                guard let line = log.ttLine, let result = log.tt else { return nil }
                return TrendDetailGameRow(date: date, opponent: opp, locationMarker: locationMarker, line: num(line), result: result, margin: log.ttMargin, extra: log.teamPts.map(String.init))
            case "h1-spread":
                guard let spread = log.h1Spread, let result = log.h1Ats else { return nil }
                return TrendDetailGameRow(date: date, opponent: opp, locationMarker: locationMarker, line: formatSpreadValue(spread), result: result, margin: log.h1CoverMargin)
            case "h1-total":
                guard let total = log.h1Total, let result = log.h1Ou else { return nil }
                return TrendDetailGameRow(date: date, opponent: opp, locationMarker: locationMarker, line: num(total), result: result, margin: log.h1OuMargin)
            default:
                guard let result = log.su else { return nil }
                let score = "\(log.ptsFor.map(String.init) ?? "—")-\(log.ptsAgainst.map(String.init) ?? "—")"
                return TrendDetailGameRow(date: date, opponent: opp, locationMarker: locationMarker, line: score, result: result)
            }
        }
    }

    private func trendLocationMarker(for log: CFBTeamTrendGameLog) -> String {
        if log.neutralSite == true { return "(n)" }
        if log.isHome == false { return "@" }
        return ""
    }

    private func trendDateText(_ raw: String?, week: Int?) -> String {
        if let raw, !raw.isEmpty {
            let normalized = raw.prefix(10)
            if normalized.count == 10 {
                let monthStart = normalized.index(normalized.startIndex, offsetBy: 5)
                let monthEnd = normalized.index(monthStart, offsetBy: 2)
                let dayStart = normalized.index(normalized.startIndex, offsetBy: 8)
                return "\(normalized[monthStart..<monthEnd])/\(normalized[dayStart...])"
            }
            return raw
        }
        if let week {
            return "W\(week)"
        }
        return "—"
    }

    private func isMammothPick(_ pick: CFBSlatePickRow?) -> Bool {
        pick?.isMammoth == true
            || pick?.conviction?.lowercased() == "mammoth"
            || pick?.recommendation?.uppercased().contains("MAMMOTH") == true
    }

    /// The team a NO-PICK spread card's numbers are written from. A card under the lean floor
    /// has no pick side, but its model_line / vegas_line are still stored on the model's side
    /// (the generator's rule). Everything the row shows — bar, sportsbook tile, book board —
    /// must use that same side; VT@BC wk4-2026 showed "Sportsbook -14" (VT, the board's
    /// default) next to "Model +11.6" (BC, the row) and no bar.
    private func numbersSide(for row: MarketRow, pick: CFBSlatePickRow?) -> String? {
        guard row.id == "spread" || row.id == "h1-spread" else { return nil }
        // model_line is a pick-side fair SPREAD; the game row's number is home-side.
        let homeModel: Double? = row.id == "spread" ? game.fgPredSpread : game.h1PredMargin.map { -$0 }
        if let ml = pick?.modelLine, let hm = homeModel, abs(hm) >= 0.05 {
            return abs(ml - hm) <= abs(ml + hm) ? "HOME" : "AWAY"
        }
        let homeClose: Double? = row.id == "spread" ? game.fgSpreadClose : game.h1SpreadClose
        if let vl = pick?.vegasLine, let hc = homeClose, abs(hc) >= 0.05 {
            return abs(vl - hc) <= abs(vl + hc) ? "HOME" : "AWAY"
        }
        return pick == nil ? nil : "HOME"
    }

    // MARK: - Signals

    /// The team a signal is betting, when it names a side. Totals signals
    /// (OVER/UNDER) name no team, so the caller falls back to the bolt glyph.
    private func signalTeam(_ flag: CFBSlateFlag) -> String? {
        let side = flag.side.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = side.uppercased()
        if upper.contains("HOME") { return game.homeTeam }
        if upper.contains("AWAY") { return game.awayTeam }
        // Team-total flags (and some structured sides) carry the club name.
        if side == game.homeTeam { return game.homeTeam }
        if side == game.awayTeam { return game.awayTeam }
        let homeAbbr = CFBTeamAssets.abbr(for: game.homeTeam).uppercased()
        let awayAbbr = CFBTeamAssets.abbr(for: game.awayTeam).uppercased()
        if upper == homeAbbr || upper.hasPrefix(homeAbbr + " ") { return game.homeTeam }
        if upper == awayAbbr || upper.hasPrefix(awayAbbr + " ") { return game.awayTeam }
        return nil
    }

    /// Concrete per-game pick copy — never raw HOME/AWAY.
    /// Mirrors web `resolveSignalDirectionDisplay` for the common cases.
    private func signalDirectionLabel(_ flag: CFBSlateFlag) -> String {
        let label = baseSignalDirectionLabel(flag)
        // Flags graded at the opener state the opener's number — tag it so it
        // doesn't read as a wrong "current" line once the market moves
        // (double_luck_fade "USA -4.5" while the book shows -7).
        if flag.gradeLine?.lowercased() == "open",
           flag.line != nil,
           label.rangeOfCharacter(from: .decimalDigits) != nil,
           !label.hasSuffix("ML") {
            return label + " (open)"
        }
        return label
    }

    private func baseSignalDirectionLabel(_ flag: CFBSlateFlag) -> String {
        let market = flag.market.lowercased()
        let side = flag.side.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = side.uppercased()
        let half = market.hasPrefix("h1_") ? "1H " : ""

        if upper == "OVER" || upper == "UNDER" || upper.hasPrefix("OVER ") || upper.hasPrefix("UNDER ") {
            let isOver = upper.hasPrefix("OVER")
            let dir = isOver ? "Over" : "Under"
            if let line = flag.line { return "\(half)\(dir) \(num(line))" }
            let rest = side.split(separator: " ").dropFirst().joined(separator: " ")
            return rest.isEmpty ? "\(half)\(dir)" : "\(half)\(dir) \(rest)"
        }

        if let team = signalTeam(flag) {
            let abbr = CFBTeamAssets.abbr(for: team)
            if market.contains("moneyline") || market.hasSuffix("_ml") || market == "ml" {
                return market.hasPrefix("h1_") ? "\(abbr) 1H ML" : "\(abbr) ML"
            }
            if market.contains("team_total") {
                let hay = upper
                let dir = hay.contains("UNDER") ? "Under" : hay.contains("OVER") ? "Over" : nil
                if let dir, let line = flag.line { return "\(abbr) \(dir) \(num(line))" }
                if let dir { return "\(abbr) \(dir)" }
            }
            let prefix = market.hasPrefix("h1_") ? "\(abbr) 1H" : abbr
            // `bet_line` is already signed for the bet team. `line` is the HOME-perspective
            // number, so an away-side signal must flip it (UK +16.5 showed as "UK -16.5").
            if let betLine = flag.betLine {
                return "\(prefix) \(GameCardFormatting.formatSpread(betLine))"
            }
            if let line = flag.line {
                let signed = (team == game.awayTeam) ? -line : line
                return "\(prefix) \(GameCardFormatting.formatSpread(signed))"
            }
            return prefix
        }

        let line = lineText(flag.line)
        if line.isEmpty { return side }
        return "\(side) \(line)".trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Static def copy that is not a per-game pick (web `isGenericBetDirection`).
    private func isGenericBetDirection(_ value: String?) -> Bool {
        guard let value else { return true }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.isEmpty { return true }
        return text == "side indicated by the rule"
            || text == "follow the indicated side"
            || text.hasPrefix("side indicated")
    }

    @ViewBuilder
    private func signalDefinitionSheet(_ flag: CFBSlateFlag) -> some View {
        let resolvedDefinition = flag.signalDefinition ?? CFBSignalDefinitionsService.definition(for: flag.source, in: signalDefinitionsBySource)
        let team = signalTeam(flag)
        let direction = signalDirectionLabel(flag)
        NavigationStack {
            ScrollView {
                // Chart first, then the numbers, then the prose — the reader
                // asks "does this actually win?" before "what is it?".
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 11) {
                        signalHeaderGlyph
                        VStack(alignment: .leading, spacing: 4) {
                            Text(resolvedDefinition?.displayName ?? flag.source)
                                .font(.system(size: 20, weight: .black))
                                .foregroundStyle(Color.appTextPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(marketLabel(flag.market))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.appTextMuted)
                        }
                    }

                    // Concrete pick — same job as web SignalDetail's Direction row.
                    HStack(spacing: 8) {
                        Text("DIRECTION")
                            .font(.system(size: 10, weight: .black))
                            .tracking(0.6)
                            .foregroundStyle(Color.appTextMuted)
                        if let team {
                            GameCardTeamAvatar(
                                teamName: team,
                                sport: "cfb",
                                size: 18,
                                colors: CFBTeamColors.colorPair(for: team)
                            )
                        }
                        Text(direction)
                            .font(.system(size: 15, weight: .black))
                            .foregroundStyle(Color.appTextPrimary)
                    }

                    if let oneLiner = resolvedDefinition?.oneLiner, !oneLiner.isEmpty {
                        Text(oneLiner)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.appTextPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    SignalBacktestChart(
                        backtestRaw: resolvedDefinition?.typicalHit,
                        performance: signalPerformance(for: flag)
                    )

                    if let def = resolvedDefinition {
                        VStack(alignment: .leading, spacing: 14) {
                            if let definition = def.definition { definitionLine("What it means", definition) }
                            if let why = def.whyItWorks { definitionLine("Why it works", why) }
                            // Skip generic "side indicated by the rule" — the Direction
                            // row above already names the concrete pick.
                            if let betDir = def.betDirection, !isGenericBetDirection(betDir) {
                                definitionLine("Bet direction", betDir)
                            }
                        }
                    } else {
                        Text("Signal definition unavailable.")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.appTextSecondary)
                    }
                }
                .padding(18)
            }
            .background(Color.appSurface.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        selectedSignal = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .black))
                            .foregroundStyle(Color.appTextPrimary)
                            .frame(width: 32, height: 32)
                            .background(Color.appSurfaceMuted.opacity(0.7), in: Circle())
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var signalHeaderGlyph: some View {
        Image(systemName: "waveform.path.ecg")
            .font(.system(size: 18, weight: .black))
            .foregroundStyle(Color.appAccentAmber)
            .frame(width: 42, height: 42)
            .background(Color.appAccentAmber.opacity(0.14), in: Circle())
            .accessibilityLabel("Signal")
    }

    private func signalPerformance(for flag: CFBSlateFlag) -> SignalPerformance? {
        let def = flag.signalDefinition ?? CFBSignalDefinitionsService.definition(
            for: flag.source,
            in: signalDefinitionsBySource
        )
        if let key = def?.signalKey, let row = signalPerformanceByKey[key] {
            return row
        }
        if let key = def?.sourceKey, let row = signalPerformanceByKey[key] {
            return row
        }
        return signalPerformanceByKey[flag.source]
    }

    /// Prose block in the signal sheet. Sized for reading, not for a card — 8pt
    /// over 11pt was card chrome that got reused in a full-height sheet.
    private func definitionLine(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .black))
                .tracking(0.6)
                .foregroundStyle(Color.appTextMuted)
            Text(value)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func teamTotalProjection(team: String, storedPred: Double?) -> Double? {
        projectionPick(forTeamTotal: team)?.modelLine ?? storedPred
    }

    private var moneylinePickTeamName: String? {
        guard let score = game.predictedScore else { return nil }
        if score.home > score.away { return game.homeTeam }
        if score.away > score.home { return game.awayTeam }
        return nil
    }

    private var moneylinePickSide: String? {
        guard let score = game.predictedScore else { return nil }
        if score.home > score.away { return "HOME" }
        if score.away > score.home { return "AWAY" }
        return nil
    }

    private func teamName(forSide side: String?) -> String? {
        guard let side else { return nil }
        let upper = side.uppercased()
        if upper.contains("HOME") { return game.homeTeam }
        if upper.contains("AWAY") { return game.awayTeam }
        return nil
    }

    private func signalBuckets(for row: MarketRow) -> SignalBuckets {
        let signals = relevantSignals(for: row)
        let supporting = signals.filter { signalSupportsPick($0, row: row) }
        let contradicting = signals.filter { !signalSupportsPick($0, row: row) }
        return SignalBuckets(supporting: supporting, contradicting: contradicting)
    }

    private func relevantSignals(for row: MarketRow) -> [CFBSlateFlag] {
        // Game-detail chips come from picks.signal_keys + counter_signal_keys (joined to
        // defs), not flags. Counter keys carry the OPPOSITE side so signalSupportsPick
        // sorts them into "Contradicts this pick" (e.g. the regime fade taking Tulsa
        // rendered under an Oklahoma State pick card).
        guard let pick = slatePick(for: row) else { return [] }
        let keys = FootballBlanketSignals.displayKeys(sport: "cfb", keys: pick.signalKeys)
        let counterKeys = FootballBlanketSignals.displayKeys(sport: "cfb", keys: pick.counterSignalKeys)
        guard !keys.isEmpty || !counterKeys.isEmpty else { return [] }

        func pickFlag(_ key: String, side: String?) -> CFBSlateFlag {
            let definition = CFBSignalDefinitionsService.definition(for: key, in: signalDefinitionsBySource)
            // `bestLine` is written for the pick side. `betLine` keeps that sign,
            // where `line` would be read as home-side and flipped for away picks.
            let isCounter = side != nil && side != pick.pickSide
            let betLine = normalizeCardGroup(pick.cardGroup).contains("spread")
                ? (pick.bestLine ?? pick.vegasLine).map { isCounter ? -$0 : $0 } : nil
            return CFBSlateFlag(
                id: "pick-\(pick.id.value)-\(signalIdentity(source: key, definition: definition))",
                gameId: game.gameId,
                source: key,
                market: normalizeCardGroup(pick.cardGroup),
                side: side ?? row.pick,
                line: pick.bestLine,
                price: pick.bestOdds.map { Int($0.rounded()) },
                edge: pick.edge,
                conviction: pickConvictionForFlag(pick.conviction),
                tier: pick.hasPlay == false ? "tracking" : "active",
                stakeUnits: nil,
                gradeLine: pick.bestBookName ?? pick.bestBook,
                mammoth: pick.isMammoth,
                betLine: betLine,
                signalDefinition: definition
            )
        }
        let opposite = ["HOME": "AWAY", "AWAY": "HOME", "OVER": "UNDER", "UNDER": "OVER"][pick.pickSide?.uppercased() ?? ""]
        return dedupedSignals(
            keys.map { pickFlag($0, side: pick.pickSide) }
            + counterKeys.map { pickFlag($0, side: opposite) }
        )
    }

    private func dedupedSignals(_ signals: [CFBSlateFlag]) -> [CFBSlateFlag] {
        var seen = Set<String>()
        return signals.filter { signal in
            seen.insert(signalIdentity(signal)).inserted
        }
    }

    private func signalIdentity(_ signal: CFBSlateFlag) -> String {
        signalIdentity(source: signal.source, definition: signal.signalDefinition ?? CFBSignalDefinitionsService.definition(for: signal.source, in: signalDefinitionsBySource))
    }

    private func signalIdentity(source: String, definition: CFBSignalDefinition?) -> String {
        if let definition {
            return CFBSignalDefinitionsService.normalize(definition.sourceKey)
        }
        return CFBSignalDefinitionsService.normalize(source)
    }

    private func signalSupportsPick(_ flag: CFBSlateFlag, row: MarketRow) -> Bool {
        // Signal-driven plays leave the games-row pick empty ("No bet") while the card
        // displays the picks-row side — stance must compare against what the card shows,
        // or a supporting OVER chip renders amber (UNC@TCU TT, 2026 wk1).
        var pick = row.pick.uppercased()
        if let side = slatePick(for: row)?.pickSide?.uppercased(), !side.isEmpty {
            pick = side
        }

        if pick == "OVER" || pick == "UNDER" {
            if let flagDirection = normalizedOverUnder(flag.side) {
                return flagDirection == pick
            }
            let haystack = "\(flag.side) \(flag.source) \(flag.signalDefinition?.displayName ?? "")".uppercased()
            return haystack.contains(pick)
        }

        if let pickSide = pickSide(for: row), let flagSide = normalizedHomeAway(flag.side) {
            return flagSide == pickSide
        }

        if row.id == "tt-home" || row.id == "tt-away" {
            let expectedTeamSide = row.id == "tt-home" ? "HOME" : "AWAY"
            if let flagTeam = normalizedHomeAway(flag.side), flagTeam != expectedTeamSide {
                return false
            }
            if pick.contains("OVER") || pick.contains("UNDER"),
               let flagDirection = normalizedOverUnder(flag.side) {
                return flagDirection == (pick.contains("OVER") ? "OVER" : "UNDER")
            }
            if let team = row.pickTeamName {
                let haystack = "\(flag.side) \(flag.source)".uppercased()
                return haystack.contains(team.uppercased())
                    || haystack.contains(CFBTeamAssets.abbr(for: team).uppercased())
            }
        }

        return true
    }

    private func pickSide(for row: MarketRow) -> String? {
        if let side = slatePick(for: row)?.pickSide,
           !side.isEmpty,
           let normalized = normalizedHomeAway(side) ?? teamSideMentioned(in: side) {
            return normalized
        }
        if row.pick == "HOME" || row.pick == "AWAY" {
            return row.pick
        }
        if let team = row.pickTeamName {
            if team == game.homeTeam { return "HOME" }
            if team == game.awayTeam { return "AWAY" }
        }
        if let side = teamSideMentioned(in: row.pick) {
            return side
        }
        if let side = teamSideMentioned(in: row.pickTitle) {
            return side
        }
        return nil
    }

    private func teamSideMentioned(in value: String) -> String? {
        let upper = value.uppercased()
        if upper.contains(game.homeTeam.uppercased()) || upper.contains(CFBTeamAssets.abbr(for: game.homeTeam).uppercased()) {
            return "HOME"
        }
        if upper.contains(game.awayTeam.uppercased()) || upper.contains(CFBTeamAssets.abbr(for: game.awayTeam).uppercased()) {
            return "AWAY"
        }
        return nil
    }

    private func normalizedHomeAway(_ value: String) -> String? {
        let upper = value.uppercased()
        if upper.contains("HOME") { return "HOME" }
        if upper.contains("AWAY") { return "AWAY" }
        return nil
    }

    private func normalizedOverUnder(_ value: String) -> String? {
        let upper = value.uppercased()
        if upper.contains("UNDER") { return "UNDER" }
        if upper.contains("OVER") { return "OVER" }
        return nil
    }

    private func pickConvictionForFlag(_ conviction: String?) -> String {
        switch conviction?.lowercased() {
        case "mammoth": return "mammoth"
        case "high": return "T1"
        case "med", "medium": return "T2"
        case "low", "lean": return "T3"
        default: return conviction ?? "track"
        }
    }

    private func marketLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "spread": return "Spread"
        case "total": return "Total"
        case "team_total": return "Team Total"
        case "h1_spread": return "1H Spread"
        case "h1_total": return "1H Total"
        case "h1_ml": return "1H ML"
        default:
            return raw.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func lineText(_ value: Double?) -> String {
        guard let value else { return "" }
        return num(value)
    }

    private func formatSpreadValue(_ value: Double?) -> String {
        guard let value else { return "—" }
        return GameCardFormatting.formatSpread(value)
    }

    private func slatePick(for row: MarketRow) -> CFBSlatePickRow? {
        slatePicks.first { pick in
            let group = normalizeCardGroup(pick.cardGroup)
            switch row.id {
            case "spread":
                return group == "spread"
            case "total":
                return group == "total"
            case "tt-home":
                return group == "team_total" && (pick.pickTeam == game.homeTeam || (pick.cardGroup ?? "").lowercased().contains("home"))
            case "tt-away":
                return group == "team_total" && (pick.pickTeam == game.awayTeam || (pick.cardGroup ?? "").lowercased().contains("away"))
            case "h1-spread":
                return group == "h1_spread"
            case "h1-total":
                return group == "h1_total"
            case "moneyline":
                return group == "moneyline"
            case "h1-ml":
                return group == "h1_ml"
            default:
                return false
            }
        }
    }

    private func sportsbookMarket(for play: Play) -> SportsbookMarket? {
        switch play.id {
        case "spread":
            return play.team.map { .spread(isHome: $0 == game.homeTeam) }
        case "total":
            return play.direction.map { .total(isOver: $0 == "OVER") }
        case "moneyline":
            return play.team.map { .moneyline(isHome: $0 == game.homeTeam) }
        default:
            // The full-game archive has no 1H or team-total columns.
            return nil
        }
    }

    private func projectionPick(forTeamTotal team: String) -> CFBSlatePickRow? {
        slatePicks.first { pick in
            normalizeCardGroup(pick.cardGroup) == "team_total" && pick.pickTeam == team
        }
    }

    private func normalizeCardGroup(_ group: String?) -> String {
        let key = (group ?? "other").lowercased()
        if key.hasPrefix("team_total") { return "team_total" }
        if key == "ml" { return "moneyline" }
        if key == "h1_moneyline" { return "h1_ml" }
        return key
    }

    private func loadPublicBetting() async {
        publicLoading = true
        let board = (try? await PublicBettingService.loadBoard()) ?? []
        publicBoard = PublicGameMatch.find(in: board, sport: "cfb", away: game.awayTeam, home: game.homeTeam, date: game.gameDate)
        publicLoading = false
    }

    private func loadSlatePicks() async {
        defer { picksLoaded = true }
        guard (game.runId ?? "").localizedCaseInsensitiveContains("slate") else {
            slatePicks = []
            return
        }
        await SportsbookCatalogService.shared.ensureLoaded()
        let cfb = await CFBSupabase.shared.client
        let definitions = await CFBSignalDefinitionsService.shared.definitionsBySource()
        signalDefinitionsBySource = definitions
        guard let rows: [CFBSlatePickRow] = try? await cfb
            .from("cfb_slate_picks")
            .select("id,game_id,card_group,bet_type,pick_team,pick_side,pick_label,model_number,model_line,vegas_line,vegas_price,edge,best_book,best_book_name,best_book_logo,best_line,best_odds,conviction,is_mammoth,stake_units,recommendation,display_only,signal_keys,counter_signal_keys,has_play")
            .eq("game_id", value: game.gameId)
            .order("sort_order", ascending: true)
            .execute()
            .value
        else {
            slatePicks = []
            return
        }
        slatePicks = rows
    }

    private func loadSportsbookOdds() async {
        let kickoff = game.kickoff.flatMap { raw -> Date? in
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            return fractional.date(from: raw) ?? plain.date(from: raw)
        }
        bookOdds = await SportsbookOddsService.shared.cfbOdds(
            gameId: game.gameId,
            awayTeam: game.awayTeam,
            homeTeam: game.homeTeam,
            kickoff: kickoff
        )
    }

    private func loadTeamTrends() async {
        let cfb = await CFBSupabase.shared.client
        let season = game.season ?? Calendar.current.component(.year, from: Date())
        guard let rows: [CFBTeamTrendRow] = try? await cfb
            .from("cfb_team_trends")
            .select("team_name,season,through_week,games,su_w,su_l,su_record,ats_w,ats_l,ats_p,ats_pct,ou_o,ou_u,ou_p,over_pct,tt_o,tt_u,tt_games,tt_over_pct,h1_ats_w,h1_ats_l,h1_ats_p,h1_ats_games,h1_ats_pct,h1_ou_o,h1_ou_u,h1_ou_games,h1_over_pct,last5_su,last5_ats,last5_ou,game_log")
            .eq("season", value: season)
            .in("team_name", values: [game.awayTeam, game.homeTeam])
            .execute()
            .value
        else {
            teamTrendsByTeam = [:]
            return
        }
        teamTrendsByTeam = Dictionary(uniqueKeysWithValues: rows.map { ($0.teamName, $0) })
    }

    private struct CFBTeamTrendRow: Decodable, Sendable {
        let teamName: String
        let season: Int?
        let throughWeek: Int?
        let games: Int
        let suW: Int
        let suL: Int
        let suRecord: String
        let atsW: Int
        let atsL: Int
        let atsP: Int
        let atsPct: Double?
        let ouO: Int
        let ouU: Int
        let ouP: Int
        let overPct: Double?
        let ttO: Int
        let ttU: Int
        let ttGames: Int
        let ttOverPct: Double?
        let h1AtsW: Int
        let h1AtsL: Int
        let h1AtsP: Int
        let h1AtsGames: Int
        let h1AtsPct: Double?
        let h1OuO: Int
        let h1OuU: Int
        let h1OuGames: Int
        let h1OverPct: Double?
        let last5Su: [String]
        let last5Ats: [String]
        let last5Ou: [String]
        let gameLog: [CFBTeamTrendGameLog]

        var last5Logs: [CFBTeamTrendGameLog] { Array(gameLog.prefix(5)) }

        var sampleLabel: String {
            if let throughWeek {
                return "\(games) games · thru W\(throughWeek)"
            }
            return "\(games) games"
        }

        enum CodingKeys: String, CodingKey {
            case teamName = "team_name"
            case season
            case throughWeek = "through_week"
            case games
            case suW = "su_w"
            case suL = "su_l"
            case suRecord = "su_record"
            case atsW = "ats_w"
            case atsL = "ats_l"
            case atsP = "ats_p"
            case atsPct = "ats_pct"
            case ouO = "ou_o"
            case ouU = "ou_u"
            case ouP = "ou_p"
            case overPct = "over_pct"
            case ttO = "tt_o"
            case ttU = "tt_u"
            case ttGames = "tt_games"
            case ttOverPct = "tt_over_pct"
            case h1AtsW = "h1_ats_w"
            case h1AtsL = "h1_ats_l"
            case h1AtsP = "h1_ats_p"
            case h1AtsGames = "h1_ats_games"
            case h1AtsPct = "h1_ats_pct"
            case h1OuO = "h1_ou_o"
            case h1OuU = "h1_ou_u"
            case h1OuGames = "h1_ou_games"
            case h1OverPct = "h1_over_pct"
            case last5Su = "last5_su"
            case last5Ats = "last5_ats"
            case last5Ou = "last5_ou"
            case gameLog = "game_log"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            teamName = try c.decode(String.self, forKey: .teamName)
            season = try c.decodeIfPresent(Int.self, forKey: .season)
            throughWeek = try c.decodeIfPresent(Int.self, forKey: .throughWeek)
            games = try c.decodeIfPresent(Int.self, forKey: .games) ?? 0
            suW = try c.decodeIfPresent(Int.self, forKey: .suW) ?? 0
            suL = try c.decodeIfPresent(Int.self, forKey: .suL) ?? 0
            suRecord = try c.decodeIfPresent(String.self, forKey: .suRecord) ?? "\(suW)-\(suL)"
            atsW = try c.decodeIfPresent(Int.self, forKey: .atsW) ?? 0
            atsL = try c.decodeIfPresent(Int.self, forKey: .atsL) ?? 0
            atsP = try c.decodeIfPresent(Int.self, forKey: .atsP) ?? 0
            atsPct = try c.decodeIfPresent(Double.self, forKey: .atsPct)
            ouO = try c.decodeIfPresent(Int.self, forKey: .ouO) ?? 0
            ouU = try c.decodeIfPresent(Int.self, forKey: .ouU) ?? 0
            ouP = try c.decodeIfPresent(Int.self, forKey: .ouP) ?? 0
            overPct = try c.decodeIfPresent(Double.self, forKey: .overPct)
            ttO = try c.decodeIfPresent(Int.self, forKey: .ttO) ?? 0
            ttU = try c.decodeIfPresent(Int.self, forKey: .ttU) ?? 0
            ttGames = try c.decodeIfPresent(Int.self, forKey: .ttGames) ?? 0
            ttOverPct = try c.decodeIfPresent(Double.self, forKey: .ttOverPct)
            h1AtsW = try c.decodeIfPresent(Int.self, forKey: .h1AtsW) ?? 0
            h1AtsL = try c.decodeIfPresent(Int.self, forKey: .h1AtsL) ?? 0
            h1AtsP = try c.decodeIfPresent(Int.self, forKey: .h1AtsP) ?? 0
            h1AtsGames = try c.decodeIfPresent(Int.self, forKey: .h1AtsGames) ?? 0
            h1AtsPct = try c.decodeIfPresent(Double.self, forKey: .h1AtsPct)
            h1OuO = try c.decodeIfPresent(Int.self, forKey: .h1OuO) ?? 0
            h1OuU = try c.decodeIfPresent(Int.self, forKey: .h1OuU) ?? 0
            h1OuGames = try c.decodeIfPresent(Int.self, forKey: .h1OuGames) ?? 0
            h1OverPct = try c.decodeIfPresent(Double.self, forKey: .h1OverPct)
            last5Su = (try? c.decodeIfPresent(FlexibleStringList.self, forKey: .last5Su))?.values ?? []
            last5Ats = (try? c.decodeIfPresent(FlexibleStringList.self, forKey: .last5Ats))?.values ?? []
            last5Ou = (try? c.decodeIfPresent(FlexibleStringList.self, forKey: .last5Ou))?.values ?? []
            gameLog = (try? c.decodeIfPresent([CFBTeamTrendGameLog].self, forKey: .gameLog)) ?? []
        }
    }

    private struct CFBTeamTrendGameLog: Decodable, Sendable {
        let week: Int?
        let date: String?
        let opp: String?
        let isHome: Bool?
        let neutralSite: Bool?
        let ptsFor: Int?
        let ptsAgainst: Int?
        let su: String?
        let spread: Double?
        let ats: String?
        let coverMargin: Double?
        let total: Double?
        let ou: String?
        let totalPoints: Int?
        let ouMargin: Double?
        let ttLine: Double?
        let tt: String?
        let teamPts: Int?
        let ttMargin: Double?
        let h1Spread: Double?
        let h1Ats: String?
        let h1CoverMargin: Double?
        let h1Total: Double?
        let h1Ou: String?
        let h1OuMargin: Double?

        enum CodingKeys: String, CodingKey {
            case week
            case date
            case opp
            case isHome = "is_home"
            case neutralSite = "neutral_site"
            case neutral
            case ptsFor = "pts_for"
            case ptsAgainst = "pts_against"
            case su
            case spread
            case ats
            case coverMargin = "cover_margin"
            case total
            case ou
            case totalPoints = "total_points"
            case ouMargin = "ou_margin"
            case ttLine = "tt_line"
            case tt
            case teamPts = "team_pts"
            case ttMargin = "tt_margin"
            case h1Spread = "h1_spread"
            case h1Ats = "h1_ats"
            case h1CoverMargin = "h1_cover_margin"
            case h1Total = "h1_total"
            case h1Ou = "h1_ou"
            case h1OuMargin = "h1_ou_margin"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            week = try c.decodeIfPresent(Int.self, forKey: .week)
            date = try c.decodeIfPresent(String.self, forKey: .date)
            opp = try c.decodeIfPresent(String.self, forKey: .opp)
            isHome = try c.decodeIfPresent(Bool.self, forKey: .isHome)
            neutralSite = try c.decodeIfPresent(Bool.self, forKey: .neutralSite) ?? c.decodeIfPresent(Bool.self, forKey: .neutral)
            ptsFor = try c.decodeIfPresent(Int.self, forKey: .ptsFor)
            ptsAgainst = try c.decodeIfPresent(Int.self, forKey: .ptsAgainst)
            su = try c.decodeIfPresent(String.self, forKey: .su)
            spread = try c.decodeIfPresent(Double.self, forKey: .spread)
            ats = try c.decodeIfPresent(String.self, forKey: .ats)
            coverMargin = try c.decodeIfPresent(Double.self, forKey: .coverMargin)
            total = try c.decodeIfPresent(Double.self, forKey: .total)
            ou = try c.decodeIfPresent(String.self, forKey: .ou)
            totalPoints = try c.decodeIfPresent(Int.self, forKey: .totalPoints)
            ouMargin = try c.decodeIfPresent(Double.self, forKey: .ouMargin)
            ttLine = try c.decodeIfPresent(Double.self, forKey: .ttLine)
            tt = try c.decodeIfPresent(String.self, forKey: .tt)
            teamPts = try c.decodeIfPresent(Int.self, forKey: .teamPts)
            ttMargin = try c.decodeIfPresent(Double.self, forKey: .ttMargin)
            h1Spread = try c.decodeIfPresent(Double.self, forKey: .h1Spread)
            h1Ats = try c.decodeIfPresent(String.self, forKey: .h1Ats)
            h1CoverMargin = try c.decodeIfPresent(Double.self, forKey: .h1CoverMargin)
            h1Total = try c.decodeIfPresent(Double.self, forKey: .h1Total)
            h1Ou = try c.decodeIfPresent(String.self, forKey: .h1Ou)
            h1OuMargin = try c.decodeIfPresent(Double.self, forKey: .h1OuMargin)
        }
    }

    private struct CFBSlatePickRow: Decodable, Sendable {
        let id: FlexibleText
        let gameId: FlexibleText
        let cardGroup: String?
        let betType: String?
        let pickTeam: String?
        let pickSide: String?
        let pickLabel: String?
        let modelLine: Double?
        let vegasLine: Double?
        let vegasPrice: Double?
        let edge: Double?
        let bestBook: String?
        let bestBookName: String?
        let bestBookLogo: String?
        let bestLine: Double?
        let bestOdds: Double?
        let conviction: String?
        let isMammoth: Bool?
        let stakeUnits: Double?
        let recommendation: String?
        let displayOnly: Bool?
        let signalKeys: [String]
        let counterSignalKeys: [String]
        let hasPlay: Bool?

        enum CodingKeys: String, CodingKey {
            case id
            case gameId = "game_id"
            case cardGroup = "card_group"
            case betType = "bet_type"
            case pickTeam = "pick_team"
            case pickSide = "pick_side"
            case pickLabel = "pick_label"
            case modelNumber = "model_number"
            case modelLine = "model_line"
            case vegasLine = "vegas_line"
            case vegasPrice = "vegas_price"
            case edge
            case bestBook = "best_book"
            case bestBookName = "best_book_name"
            case bestBookLogo = "best_book_logo"
            case bestLine = "best_line"
            case bestOdds = "best_odds"
            case conviction
            case isMammoth = "is_mammoth"
            case stakeUnits = "stake_units"
            case recommendation
            case displayOnly = "display_only"
            case signalKeys = "signal_keys"
            case counterSignalKeys = "counter_signal_keys"
            case hasPlay = "has_play"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(FlexibleText.self, forKey: .id)
            gameId = try c.decode(FlexibleText.self, forKey: .gameId)
            cardGroup = try c.decodeIfPresent(String.self, forKey: .cardGroup)
            betType = try c.decodeIfPresent(String.self, forKey: .betType)
            pickTeam = try c.decodeIfPresent(String.self, forKey: .pickTeam)
            pickSide = try c.decodeIfPresent(String.self, forKey: .pickSide)
            pickLabel = try c.decodeIfPresent(String.self, forKey: .pickLabel)
            modelLine = try c.decodeIfPresent(Double.self, forKey: .modelLine) ?? c.decodeIfPresent(Double.self, forKey: .modelNumber)
            vegasLine = try c.decodeIfPresent(Double.self, forKey: .vegasLine)
            vegasPrice = try c.decodeIfPresent(Double.self, forKey: .vegasPrice)
            edge = try c.decodeIfPresent(Double.self, forKey: .edge)
            bestBook = try c.decodeIfPresent(String.self, forKey: .bestBook)
            bestBookName = try c.decodeIfPresent(String.self, forKey: .bestBookName)
            bestBookLogo = try c.decodeIfPresent(String.self, forKey: .bestBookLogo)
            bestLine = try c.decodeIfPresent(Double.self, forKey: .bestLine)
            bestOdds = try c.decodeIfPresent(Double.self, forKey: .bestOdds)
            conviction = try c.decodeIfPresent(String.self, forKey: .conviction)
            isMammoth = try c.decodeIfPresent(Bool.self, forKey: .isMammoth)
            stakeUnits = try c.decodeIfPresent(Double.self, forKey: .stakeUnits)
            recommendation = try c.decodeIfPresent(String.self, forKey: .recommendation)
            displayOnly = try c.decodeIfPresent(Bool.self, forKey: .displayOnly)
            signalKeys = (try? c.decodeIfPresent(FlexibleStringList.self, forKey: .signalKeys))?.values ?? []
            counterSignalKeys = (try? c.decodeIfPresent(FlexibleStringList.self, forKey: .counterSignalKeys))?.values ?? []
            hasPlay = try c.decodeIfPresent(Bool.self, forKey: .hasPlay)
        }
    }

    private struct FlexibleStringList: Decodable, Sendable {
        let values: [String]

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let array = try? c.decode([String].self) {
                values = array.filter { !$0.isEmpty }
            } else if let string = try? c.decode(String.self) {
                if let data = string.data(using: .utf8),
                   let parsed = try? JSONDecoder().decode([String].self, from: data) {
                    values = parsed.filter { !$0.isEmpty }
                } else {
                    values = string
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                }
            } else {
                values = []
            }
        }
    }

    private struct FlexibleText: Decodable, Sendable {
        let value: String

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) {
                value = s
            } else if let i = try? c.decode(Int.self) {
                value = String(i)
            } else if let d = try? c.decode(Double.self) {
                value = d.rounded() == d ? String(Int(d)) : String(d)
            } else {
                value = ""
            }
        }
    }
}
