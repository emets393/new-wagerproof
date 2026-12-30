import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

struct NFLGameBottomSheet: View {
    @Environment(AchievementsStore.self) private var achievements
    let game: NFLPrediction
    var onClose: () -> Void = {}
    var showAura: Bool = true
    var heroTopInset: CGFloat = 0
    var contentBottomInset: CGFloat = 0
    /// Player-props widget plumbing — the carousel owns the zoom namespace +
    /// the selected-prop navigation, so tapping a player here pushes its page.
    var propNamespace: Namespace.ID? = nil
    var onSelectProp: (NFLPlayerPropSelection) -> Void = { _ in }

    @Environment(AgentPickAuditStore.self) private var auditStore
    @Environment(\.colorScheme) private var colorScheme
    // Optional like SearchView's env stores — the sheet also presents from
    // previews/harness contexts that don't hoist the props slate.
    @Environment(PropsStore.self) private var propsStore: PropsStore?

    @State private var picks: [NFLSlatePickRow] = []
    /// Mammoth bets from `nfl_slate_flags` that still match the live model.
    /// A flag left on an old total is not the play.
    @State private var mammothFlags: [MammothPlayLabel.Flag] = []
    /// Same-game perfect-streak parlays built from this matchup's props.
    @State private var matchupParlayTickets: [ParlayTicket] = []
    @State private var selectedParlay: ParlayTicket?
    @State private var showAllMatchupProps = false
    @Namespace private var fallbackPropNS
    @State private var signalsByKey: [String: NFLSignalDefinition] = [:]
    @State private var signalPerformanceByKey: [String: SignalPerformance] = [:]
    @State private var teamTrendsByAbbr: [String: NFLTeamTrendRow] = [:]
    @State private var matchupHistory: [NFLMatchupHistoryRow] = []
    /// Holds the DISPLAY, not the definition: the sheet needs `team` to show a
    /// logo, and only the display row carries which side the signal is on.
    @State private var selectedSignal: NFLSignalDisplay?
    @State private var selectedTrendDetail: NFLTrendDetailSelection?
    /// Every book's number on this game, one snapshot. Nil until loaded, and
    /// stays nil when the capture has no rows — cards fall back to the pick
    /// row's own `best_book` rather than showing an empty board.
    @State private var bookOdds: SportsbookGameOdds?
    /// Empty string = "best available"; `@AppStorage` can't hold a nil String.
    @AppStorage(SportsbookPreference.defaultsKey) private var preferredBookKey: String = ""

    private var awayColors: TeamColorPair { NFLTeamColors.colorPair(for: game.awayTeam) }
    private var homeColors: TeamColorPair { NFLTeamColors.colorPair(for: game.homeTeam) }
    private var awayAbbr: String { game.awayAb ?? NFLTeamAssets.abbr(for: game.awayTeam) }
    private var homeAbbr: String { game.homeAb ?? NFLTeamAssets.abbr(for: game.homeTeam) }

    @Environment(ProAccessStore.self) private var access
    @Environment(AgentConsensusStore.self) private var crowdStore: AgentConsensusStore?
    @State private var publicMarket = 0
    @State private var openingML: Double?
    @State private var showAgents = false
    @Environment(\.matchupStripHidden) private var stripHidden
    @State private var collapse = MatchupCollapse()
    @State private var boardPick: NFLSlatePickRow?
    @State private var narrow = false
    @State private var shortScreen = false
    private var inset: CGFloat { narrow ? 15 : shortScreen ? 21 : 19 }
    private var canvas: Color { colorScheme == .dark ? Color(hex: 0x0B0C0E) : Color.appSurface }
    private var full: [NFLPickGroup] { groupedPicks.filter { !$0.cardGroup.hasPrefix("h1_") } }
    private var halves: [NFLPickGroup] { groupedPicks.filter { $0.cardGroup.hasPrefix("h1_") } }

    private var detailBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header(proxy).expandedMatchup(collapse, height: pinHeight).id("home")
                    VStack(alignment: .leading, spacing: 0) {
                        overview(proxy)
                        predictionSections
                        playerPropsSection.matchupAnchor("props", pinHeight)
                        if hasPublicBettingData {
                            publicBettingSection.matchupAnchor("public", pinHeight)
                        } else {
                            marketOddsSection.matchupAnchor("public", pinHeight)
                        }
                        movements.matchupAnchor("movement", pinHeight)
                        sportsbook.matchupAnchor("books", pinHeight)
                        matchupParlaysSection.matchupAnchor("parlay", pinHeight)
                        matchupHistorySection.matchupAnchor("history", pinHeight)
                        if auditStore.selectedPick != nil {
                            AgentPickRationaleWidget(gameKeys: [GameConsensusKey.nfl(game), game.uniqueId, "\(game.awayTeam)_\(game.homeTeam)"])
                        }
                        MatchupAgentPicks(sport: .nfl, gameID: GameConsensusKey.nfl(game), away: game.awayTeam, home: game.homeTeam)
                            .matchupAnchor("agents", pinHeight)
                    }.padding(.horizontal, inset)
                }.frame(maxWidth: 570).frame(maxWidth: .infinity).padding(.bottom, contentBottomInset + 42)
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Int.self) {
                Int(max(0, $0.contentOffset.y + $0.contentInsets.top) / 12)
            } action: { old, new in
                let hidden = new > 0 && new > old
                if stripHidden.wrappedValue != hidden { stripHidden.wrappedValue = hidden }
            }
            .compactMatchup(collapse, height: pinHeight) {
                Button { jump(proxy, "home") } label: { oddsStrip }.buttonStyle(.plain)
                    .accessibilityLabel("Back to top")
            }
            #if DEBUG
            .task(id: [picks.count, matchupParlayTickets.count]) {
                guard ScreenshotHarness.isActive,
                      let section = UserDefaults.standard.string(forKey: "nflSection"), section != "top",
                      section == "parlay" ? !matchupParlayTickets.isEmpty : !picks.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(450))
                proxy.scrollTo("detail-" + section, anchor: .top)
            }
            #endif
        }.background { if showAura { canvas.ignoresSafeArea() } }
    }

    private func savedPick(_ p: NFLSlatePickRow) -> WatchlistPick? {
        let market: WatchlistPick.Market = isMoneylineCard(p) ? .moneyline : isSpreadCard(p) ? .spread : .total
        let value = vegasValue(p)
        let side: WatchlistPick.Side
        if market == .total {
            guard let direction = shownDirection(for: p)?.lowercased(), direction == "over" || direction == "under" else { return nil }
            side = direction == "over" ? .over : .under
        } else {
            guard let team = pickAbbrev(for: p), team == homeAbbr || team == awayAbbr else { return nil }
            side = team == homeAbbr ? .home : .away
        }
        let qualifier = isTeamTotalCard(p) ? marketLabel(p) : (p.cardGroup?.hasPrefix("h1_") == true ? "1st Half" : nil)
        let odds = market == .moneyline ? value.flatMap { Int(exactly: $0) } :
            (p.vegasPrice ?? (p.bestLine == value ? p.bestOdds : nil)).flatMap { Int(exactly: $0) }
        return .matchupPick(.nfl, id: GameConsensusKey.nfl(game), date: game.gameDate,
            time: game.kickoff ?? game.gameTime, away: game.awayTeam, home: game.homeTeam,
            awayCode: awayAbbr, homeCode: homeAbbr,
            market: market, side: side, line: value, title: pickName(p, value: value), odds: odds, qualifier: qualifier)
    }

    var body: some View {
        detailBody
        .onGeometryChange(for: Bool.self) { $0.size.width < 389 } action: { narrow = $0 }
        .onGeometryChange(for: Bool.self) { $0.size.height < 740 && $0.size.width < 520 } action: { shortScreen = $0 }
        .sheet(isPresented: $showAgents) {
            ScrollView {
                AgentConsensusSection(sport: .nfl, gameId: GameConsensusKey.nfl(game), gameDate: game.gameDate)
                    .padding(.vertical, 24)
            }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .sheet(item: $boardPick) { pick in
            if let board = quotes(for: pick) {
                SportsbookLinesSheet(quotes: board, selectedBookKeys: selectedBookKeys, marketTitle: marketTitle(for: pick),
                    selectionTitle: displayPickLabel(pick), formatLine: { formatPickLine($0, pick: pick) })
                    .presentationDetents([.medium, .large])
            }
        }
        .task(id: game.gameId) {
            if !access.isTierRestricted(.pro) {
                await crowdStore?.ensureLoaded(sport: .nfl, date: GameDateGrouping.dateKey(from: game.gameDate))
            }
        }

        .toolbarBackground(.hidden, for: .navigationBar)
        .presentationDetents([.fraction(0.85), .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.disabled)
        .task { await achievements.record(.gameAnalysis) }
        .task(id: game.gameId) {
            async let slate: () = loadSlateData()
            async let props: () = loadMatchupParlays()
            _ = await (slate, props)
        }
        .sheet(item: $selectedSignal) { signal in
            signalDefinitionSheet(signal)
        }
        .sheet(item: $selectedParlay) { ticket in
            ParlayGodDetailSheet(ticket: ticket, saveTicket: { savedParlay(ticket) })
        }
        .sheet(item: $selectedTrendDetail) { selection in
            trendDetailSheet(selection)
        }
        .sheet(isPresented: $showAllMatchupProps) {
            NFLMatchupPropsDetailSheet(awayTeam: game.awayTeam, homeTeam: game.homeTeam)
        }
        .onDisappear {
            auditStore.clear()
        }
    }

    // MARK: - Hero

    private var winner: String? {
        guard let score = game.predictedScore, score.away != score.home else { return nil }
        return score.home > score.away ? homeAbbr : awayAbbr
    }

    private func isWinner(_ team: String) -> Bool {
        guard let winner else { return false }
        return team == winner || NFLTeamAssets.abbr(for: team) == winner
    }

    private var topRoom: CGFloat { shortScreen ? 32 : max(12, heroTopInset - 4) }
    @Environment(\.matchupBar) private var barLayout
    private var pinHeight: CGFloat { barLayout.height }
    private func jump(_ proxy: ScrollViewProxy, _ id: String) {
        withAnimation(.easeOut(duration: 0.24)) { proxy.scrollTo(id == "home" ? id : "detail-" + id, anchor: .top) }
    }

    private func avatar(_ team: String, _ size: CGFloat, checked: Bool = false) -> some View {
        GameCardTeamAvatar(teamName: team, sport: "nfl", size: size, colors: NFLTeamColors.colorPair(for: team))
            .overlay(alignment: .bottomTrailing) {
                if checked && isWinner(team) {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.black, mint)
                        .font(.system(size: 13)).background(canvas, in: Circle()).offset(x: 2, y: 2)
                        .accessibilityLabel("Projected winner")
                }
            }
    }

    private var mint: Color { colorScheme == .dark ? Color(hex: 0x72E5A6) : Color(hex: 0x087944) }
    private var spreadText: String {
        let away = game.awaySpread ?? game.fgSpreadClose.map { -$0 }
        return GameCardFormatting.formatSpread(away) + " / " + GameCardFormatting.formatSpread(game.homeSpread ?? game.fgSpreadClose)
    }
    private var awayML: String { GameCardFormatting.formatMoneyline(game.awayMl ?? game.fgMlAwayClose) }
    private var homeML: String { GameCardFormatting.formatMoneyline(game.homeMl ?? game.fgMlHomeClose) }
    private var totalText: String { GameCardFormatting.roundToNearestHalf(game.overLine ?? game.fgTotalClose) }

    private var oddsStrip: some View {
        HStack(spacing: 4) {
            avatar(game.awayTeam, 25)
            Spacer(minLength: 0)
            oddsCell(awayAbbr, awayML)
            Spacer(minLength: 0)
            oddsCell("Spread", spreadText)
            Spacer(minLength: 0)
            oddsCell("O/U", totalText)
            Spacer(minLength: 0)
            oddsCell(homeAbbr, homeML)
            Spacer(minLength: 0)
            avatar(game.homeTeam, 25)
        }.frame(height: 48).contentShape(Rectangle())
    }

    private func oddsCell(_ key: String, _ value: String, large: Bool = false) -> some View {
        VStack(spacing: 3) {
            Text(key.uppercased()).font(.system(size: large ? 10 : 9, weight: .medium)).tracking(1).foregroundStyle(.secondary)
            Text(value).font(.system(size: large ? 17 : 12, weight: large ? .semibold : .regular))
        }.lineLimit(1).minimumScaleFactor(0.74)
    }

    private func heroSide(_ team: String, _ abbr: String, home: Bool) -> some View {
        let won = isWinner(team)
        let size: CGFloat = shortScreen ? 54 : 60
        return HStack(spacing: 10) {
            if !home { Text(abbr).offset(y: won ? -9 : 0) }
            avatar(team, size)
                .overlay { if won { Circle().stroke(mint, lineWidth: 2) } }
                .overlay(alignment: home ? .bottomTrailing : .bottomLeading) {
                    if won {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 16))
                            Text("Projected\nWinner").font(.system(size: 11, weight: .semibold))
                        }.fixedSize().padding(.vertical, 4).padding(.horizontal, 7)
                            .foregroundStyle(mint).background(canvas, in: Capsule())
                            .background(.clear).overlay(Capsule().fill(mint.opacity(0.095)).stroke(mint.opacity(0.55)))
                            .offset(x: home ? 65 : -65, y: 10)
                    }
                }
            if home { Text(abbr).offset(y: won ? -9 : 0) }
        }.font(.system(size: 16, weight: .semibold))
    }

    private func header(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                heroSide(game.awayTeam, awayAbbr, home: false)
                Text("@").font(.caption).foregroundStyle(.secondary)
                heroSide(game.homeTeam, homeAbbr, home: true)
            }
            HStack(spacing: 0) {
                Button { jump(proxy, "moneyline") } label: { oddsCell("Moneyline", awayML + " / " + homeML, large: true).frame(maxWidth: .infinity) }
                Divider().frame(height: 27)
                Button { jump(proxy, "spread") } label: { oddsCell("Spread", spreadText, large: true).frame(maxWidth: .infinity) }
                Divider().frame(height: 27)
                Button { jump(proxy, "total") } label: { oddsCell("O/U", totalText, large: true).frame(maxWidth: .infinity) }
            }.buttonStyle(.plain).padding(.top, 25).padding(.horizontal, 12)
            if hasWeather {
                HStack(spacing: 9) {
                    if let c = weatherConditionDisplay { Image(systemName: c.icon).foregroundStyle(c.tint); Text(c.title) }
                    if let temp = game.wxTempF { Text("·   \(Int(temp.rounded()))°F") }
                    if let wind = game.wxWindMph { Text("·"); Image(systemName: "wind"); Text("\(Int(wind.rounded())) mph") }
                }.font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 16)
            }
        }.frame(maxWidth: .infinity).padding(.top, topRoom).padding(.bottom, shortScreen ? 17 : 21)
        .background {
            if showAura {
                RadialGradient(colors: [awayColors.primary.opacity(0.32), .clear], center: .topLeading, startRadius: 0, endRadius: 242)
                RadialGradient(colors: [homeColors.primary.opacity(0.32), .clear], center: .topTrailing, startRadius: 0, endRadius: 242)
            }
        }
    }

    private var hasWeather: Bool {
        game.wxIndoors == true || game.wxSummary != nil || game.wxTempF != nil || game.wxWindMph != nil
    }

    private var weatherConditionDisplay: (icon: String, title: String, tint: Color)? {
        let icon = (game.wxIcon ?? "").lowercased()
        let summary = game.wxSummary?.lowercased() ?? ""
        let key = icon.isEmpty ? summary : icon
        if key.contains("indoor") || key.contains("dome") { return ("building.2.crop.circle", "Indoor", Color.appAccentBlue) }
        if key.contains("thunder") || key.contains("storm") { return ("cloud.bolt.rain.fill", "Storms", Color.appAccentAmber) }
        if key.contains("rain") || key.contains("shower") { return ("cloud.rain.fill", "Rain", Color.appAccentBlue) }
        if key.contains("snow") || key.contains("sleet") { return ("cloud.snow.fill", "Snow", Color.appAccentBlue) }
        if key.contains("fog") || key.contains("mist") { return ("cloud.fog.fill", "Fog", Color.appTextSecondary) }
        if key.contains("wind") { return ("wind", "Windy", Color.appAccentAmber) }
        if key.contains("cold") { return ("snowflake", "Cold", Color.appAccentBlue) }
        if key.contains("partly") { return ("cloud.sun.fill", "Partly cloudy", Color.appAccentAmber) }
        if key.contains("cloud") || key.contains("overcast") { return ("cloud.fill", "Cloudy", Color.appTextSecondary) }
        if key.contains("clear") || key.contains("sun") { return ("sun.max.fill", "Clear", Color.appAccentAmber) }
        return icon.isEmpty && summary.isEmpty ? nil : ("cloud.sun.fill", "Weather", Color.appAccentBlue)
    }

    private func widgetTitle(_ info: MatchupInfo) -> some View {
        HStack(spacing: 10) {
            Text(info.title).matchupTitle()
            Spacer(minLength: 0)
            MatchupInfoButton(info: info)
        }.frame(minHeight: 44)
    }

    private var publicGuide: MatchupInfo {
        MatchupInfo("Public Betting",
            "Tickets and money\nTickets count individual bets. Money measures dollars wagered. A side can lead in tickets and trail in money when bets on the other side are larger.",
            "Reading the pies\nEach logo sits on the larger slice. The headline follows the ticket majority when available. Public support can differ from the model’s projection.",
            "Reading the bars\nChoose Spread, Moneyline or Total. Each bar splits the reported market between the two displayed sides.")
    }

    @ViewBuilder private var marketOddsSection: some View {
        VStack(alignment: .leading, spacing: 15) {
            widgetTitle(publicGuide)
            GamePublicBettingCard(sport: "nfl", awayTeam: game.awayTeam, homeTeam: game.homeTeam,
                gameDate: game.gameDate, awayColor: awayColors.primary, homeColor: homeColors.primary)
        }.matchupWidget()
    }

    @ViewBuilder private var predictionSections: some View {
        ForEach(full.filter { $0.cardGroup != "team_total" }) { marketSection($0) }
        if let score = game.predictedScore {
            VStack(alignment: .leading, spacing: 19) {
                widgetTitle(MatchupInfo("Projected Score",
                    "\(awayAbbr) \(rounded(score.away)) · \(homeAbbr) \(rounded(score.home))\nWagerProof projects each team’s points before rounding them for this scoreboard.",
                    "Reading the margin\nThe spread compares the unrounded difference. The total uses the sum. The projected winner can still miss the spread."))
                HStack(spacing: 13) {
                    avatar(game.awayTeam, 34, checked: true)
                    Text(awayAbbr)
                    scoreNumber(score.away, team: game.awayTeam)
                    Text("–").font(.title2).foregroundStyle(.secondary)
                    scoreNumber(score.home, team: game.homeTeam)
                    Text(homeAbbr)
                    avatar(game.homeTeam, 34, checked: true)
                }.font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 8)
            }.matchupWidget().matchupAnchor("score", pinHeight)
        }
        ForEach(full.filter { $0.cardGroup == "team_total" }) { marketSection($0) }
        ForEach(halves) { marketSection($0) }.matchupAnchor("half", pinHeight)
    }

    private func scoreNumber(_ value: Double, team: String) -> some View {
        Text(String(Int(value.rounded()))).font(.system(size: 32, weight: .semibold))
            .foregroundStyle(isWinner(team) ? mint : .primary)
    }

    private func pickAnchor(_ p: NFLSlatePickRow) -> String {
        isTeamTotalCard(p) ? "team_total-" + (pickAbbrev(for: p) ?? String(p.id)) : (p.cardGroup ?? String(p.id))
    }

    private func marketSection(_ group: NFLPickGroup) -> some View {
        ForEach(group.picks) { p in
            ProContentSection(title: group.title, minHeight: 154) {
                VStack(alignment: .leading, spacing: 0) {
                    pickStrip(p, compact: false)
                    graph(p).padding(.horizontal, 3).padding(.top, 14).padding(.bottom, 11)
                    if let kind = trendKind(for: group.cardGroup) { trends(group, kind, p) }
                    signalRows(p)
                }.matchupWidget().matchupSave { savedPick(p) }
            }.matchupAnchor(pickAnchor(p), pinHeight)
        }
    }

    @ViewBuilder private func signalRows(_ p: NFLSlatePickRow) -> some View {
        let counters = p.signals.filter { ["counter", "contradict"].contains($0.stance?.lowercased() ?? "") }.map(\.key)
        let rows = signalDisplays(keys: p.signalKeys + counters.filter { !p.signalKeys.contains($0) }, pick: p)
        if !rows.isEmpty {
            Divider().padding(.vertical, 17)
            ForEach(rows) { row in
                let counter = row.stance == "counter"
                Button { selectedSignal = row } label: {
                    HStack(spacing: 12) {
                        Image(systemName: counter ? "arrow.up.right" : "checkmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(counter ? Color.orange : mint)
                            .frame(width: 28, height: 28).background((counter ? Color.orange : mint).opacity(0.14), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.displayName).font(.system(size: 15, weight: .medium))
                            Text(counter ? "Opposes the pick" : "Supports the pick").font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if let label = row.label ?? row.action, label != row.displayName {
                            Text(label.capitalized).font(.system(size: 16, weight: .semibold))
                        }
                    }.frame(minHeight: 56).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func trends(_ group: NFLPickGroup, _ kind: NFLTrendKind, _ p: NFLSlatePickRow) -> some View {
        let rows = trendRows(for: group).filter { !isTeamTotalCard(p) || $0.teamAbbr.uppercased() == pickAbbrev(for: p) }
        if !rows.isEmpty {
            let label = (group.cardGroup.hasPrefix("h1_") ? "1H " : "") + (isSpreadCard(p) ? "ATS" : "O/U")
            Divider().padding(.top, 17).padding(.bottom, 15)
            HStack(spacing: 0) {
                Text("Team").frame(width: 71, alignment: .leading)
                Text("\(label) record").frame(width: 89, alignment: .leading)
                Text(isSpreadCard(p) ? "Cover %" : "Over %")
                Spacer(minLength: 3)
                Text("Last 5")
            }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.bottom, 6)
            ForEach(rows, id: \.teamAbbr) { row in
                let item = record(row, kind)
                Button { selectedTrendDetail = NFLTrendDetailSelection(team: row, kind: kind) } label: {
                    HStack(spacing: 0) {
                        HStack(spacing: 6) {
                            avatar(row.teamAbbr == awayAbbr ? game.awayTeam : game.homeTeam, 23)
                            Text(row.teamAbbr)
                        }.frame(width: 71, alignment: .leading)
                        Text(item.0).fontWeight(.semibold).frame(width: 89, alignment: .leading)
                        Text(item.1).foregroundStyle(.secondary)
                        Spacer(minLength: 2)
                        HStack(spacing: narrow ? 2 : 4) {
                            ForEach(Array(lastChips(row, kind: kind).enumerated()), id: \.offset) { _, raw in
                                let code = String(raw.uppercased().prefix(1))
                                let tint = ["W","O"].contains(code) ? mint : ["L","U"].contains(code) ? Color.appLoss : .secondary
                                Text(code).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
                                    .frame(width: narrow ? 18 : 20, height: narrow ? 18 : 20).background(tint.opacity(0.16), in: Circle())
                            }
                        }
                    }.font(.system(size: 14, weight: .medium)).frame(minHeight: 36).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func record(_ row: NFLTeamTrendRow, _ kind: NFLTrendKind) -> (String, String) {
        let (a,b,push): (Int?,Int?,Int?)
        switch kind {
        case .spread: (a,b,push) = (row.atsW,row.atsL,row.atsP ?? 0)
        case .h1Spread: (a,b,push) = (row.h1AtsW,row.h1AtsL,row.h1AtsP ?? 0)
        case .teamTotal: (a,b,push) = (row.ttO,row.ttU,nil)
        case .total: (a,b,push) = (row.ouO,row.ouU,nil)
        case .h1Total: (a,b,push) = (row.h1OuO,row.h1OuU,nil)
        case .moneyline: (a,b,push) = (row.suW,row.suL,nil)
        }
        guard let a, let b else { return ("—","—") }
        let record = "\(a)–\(b)" + (push.map { "–\($0)" } ?? "")
        return (record, a+b == 0 ? "—" : percent(Double(a)/Double(a+b)))
    }

    private var movements: some View {
        Group {
            if game.fgSpreadOpen != nil || game.fgTotalOpen != nil || openingML != nil {
                VStack(alignment: .leading, spacing: 0) {
                    widgetTitle(MatchupInfo("Line Movement",
                        "Open to now\nEach row compares the opening number to the latest available line. Direction describes a change in the market.",
                        "Spread and moneyline\nMoving toward a team means that side has become more favored. On the moneyline its price becomes more expensive.",
                        "Total\nAn upward move means the market expects more combined points. A downward move means fewer.")).padding(.bottom, 15)
                    movement(0)
                    movement(1)
                    movement(2)
                }.matchupWidget()
            }
        }
    }

    @ViewBuilder private func movement(_ index: Int, mini: Bool = false) -> some View {
        let opening = [game.fgSpreadOpen, openingML, game.fgTotalOpen][index]
        let now = [game.homeSpread ?? game.fgSpreadClose, (game.homeMl ?? game.fgMlHomeClose).map(Double.init), game.overLine ?? game.fgTotalClose][index]
        if let opening, let now {
            let rising = index == 2 ? now > opening : now < opening
            let flat = opening == now || (index == 1 && abs(opening) == 100 && abs(now) == 100)
            HStack(spacing: 6) {
                Text(mini ? "Spread movement" : ["Spread","Moneyline","Total"][index])
                    .font(.system(size: mini ? 14 : 16)).foregroundStyle(mini ? Color.secondary : .primary)
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    Image(systemName: flat ? "arrow.right" : rising || index != 2 ? "arrow.up" : "arrow.down")
                    Text(flat ? "No change" : index == 2 ? (rising ? "Moved up" : "Moved down") : "Moved toward \(rising ? homeAbbr : awayAbbr)")
                }.font(.system(size: 15, weight: .semibold)).foregroundStyle(flat ? Color.secondary : rising || index != 2 ? mint : Color.appLoss)
            }.lineLimit(1).minimumScaleFactor(0.8).frame(minHeight: 44)
        }
    }

    private func price(_ p: NFLSlatePickRow) -> Int? {
        preferredQuote(for: p)?.price ?? (p.bestOdds ?? p.vegasPrice).flatMap { Int(exactly: $0) }
    }

    @ViewBuilder private var sportsbook: some View {
        let rows = (full + halves).flatMap(\.picks).filter { price($0) != nil }
        if unlocked && !rows.isEmpty {
            VStack(spacing: 0) {
                widgetTitle(MatchupInfo("Sportsbook Lines",
                    "One quote per selection\nThis board uses your preferred books when available, then the best available quote or the market price. Tap an available quote to compare books.",
                    "Why the lines can differ\nA spread of +3 returns the stake on a three-point loss. At +2.5 the same result misses. The price can change with the line.",
                    "American odds\nPositive odds show the profit for a $100 stake. Negative odds show how much you stake for a $100 profit.")).padding(.bottom, 15)
                HStack {
                    Text("Market").frame(width: 138, alignment: .leading)
                    Text("Selection")
                    Spacer()
                    Text("Odds")
                }.font(.caption).foregroundStyle(.secondary).frame(height: 28)
                ForEach(rows) { p in
                    let quote = preferredQuote(for: p)
                    let line = quote?.line ?? p.bestLine ?? vegasValue(p)
                    Button { boardPick = p } label: {
                        HStack {
                            Text((p.cardGroup?.hasPrefix("h1_") == true ? "1st Half " : "") + marketLabel(p))
                                .foregroundStyle(.secondary).frame(width: 138, alignment: .leading)
                            Text(pickName(p, value: line, priceOnly: true)).fontWeight(.medium)
                            Spacer(minLength: 0)
                            Text(GameCardFormatting.formatMoneyline(price(p)))
                        }.lineLimit(1).minimumScaleFactor(0.78).font(.system(size: 14)).frame(minHeight: 42).contentShape(Rectangle())
                    }.buttonStyle(.plain).allowsHitTesting(quote != nil)
                }
            }.matchupWidget()
        }
    }

    // MARK: - Public betting

    @ViewBuilder
    private var publicBettingSection: some View {
        if hasPublicBettingData {
            let names = ["Spread", "Moneyline", "Total"]
            let sides = publicMarket == 2 ? ("Over", "Under") : (awayAbbr, homeAbbr)
            let tickets = split([game.awaySpreadBets, game.awayMlBets, game.overBets][publicMarket], [game.homeSpreadBets, game.homeMlBets, game.underBets][publicMarket])
            let money = split([game.awaySpreadHandle, game.awayMlHandle, game.overHandle][publicMarket], [game.homeSpreadHandle, game.homeMlHandle, game.underHandle][publicMarket])
            VStack(alignment: .leading, spacing: 12) {
                widgetTitle(publicGuide)
                Picker("Public betting market", selection: $publicMarket) {
                    ForEach(names.indices, id: \.self) { i in Text(names[i]).tag(i) }
                }.pickerStyle(.segmented)
                HStack {
                    if publicMarket != 2 { avatar(game.awayTeam, 20) }
                    Text(sides.0).foregroundStyle(awayInk)
                    Spacer()
                    if publicMarket != 2 { avatar(game.homeTeam, 20) }
                    Text(sides.1).foregroundStyle(homeInk)
                }.font(.subheadline.bold())
                if let tickets { splitBar("Tickets", tickets) }
                if let money { splitBar("Money", money) }
                if tickets == nil && money == nil {
                    Text("Splits pending").font(.subheadline).foregroundStyle(.secondary)
                }
            }.matchupWidget(top: 62, bottom: 62)
        }
    }

    private func splitBar(_ name: String, _ value: Double) -> some View {
        let share = min(100, max(0, Int(value.rounded())))
        return VStack(spacing: 6) {
            HStack {
                Text("\(share)%").foregroundStyle(awayInk)
                Spacer()
                Text(name).foregroundStyle(.secondary)
                Spacer()
                Text("\(100-share)%").foregroundStyle(homeInk)
            }.font(.subheadline)
            GeometryReader { geo in
                Capsule().fill(homeInk).overlay(alignment: .leading) {
                    Rectangle().fill(awayInk).frame(width: geo.size.width * CGFloat(share)/100)
                }.clipShape(Capsule())
            }.frame(height: 6)
        }
    }

    private var hasPublicBettingData: Bool {
        [
            game.homeMlBets, game.awayMlBets, game.homeMlHandle, game.awayMlHandle,
            game.homeSpreadBets, game.awaySpreadBets, game.homeSpreadHandle, game.awaySpreadHandle,
            game.overBets, game.underBets, game.overHandle, game.underHandle,
            game.mlSplitsLabel, game.spreadSplitsLabel, game.totalSplitsLabel
        ].contains { value in
            guard let value else { return false }
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func splitPercent(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
              guard !value.isEmpty else { return nil }
        value = value.replacingOccurrences(of: "%", with: "")
        guard let number = Double(value), number.isFinite, number >= 0 else { return nil }
        guard number <= 100 else { return nil }
        return number <= 1 && !raw.contains("%") ? number * 100 : number
    }

    /// Totals and team totals get the centred edge rail, spreads get the cover
    /// bar, moneylines get the price-vs-probability bar. Anything without both
    /// numbers falls back to the two metric boxes rather than drawing an empty
    /// chart.
    ///
    /// Every number here comes from the same fields the card's headline reads,
    /// so the sentence at the top and the graphic below it can't disagree.
    @ViewBuilder
    private func edgeVisual(_ pick: NFLSlatePickRow) -> some View {
        if projectionValue(for: pick) == nil && marketValue(for: pick) == nil {
            pendingMarketState(pick)
        } else if isTotalHeader(for: pick),
           let market = preferredMarketLine(for: pick),
           let model = pick.modelLine ?? pick.modelNumber,
           market.isFinite, model.isFinite {
            ModelEdgeRail(market: market, model: model, scale: .nfl)
        } else if isTeamTotalCard(pick),
                  let market = teamTotalMarket(for: pick),
                  let model = pick.modelLine ?? pick.modelNumber,
                  market.isFinite, model.isFinite {
            // Team-total pick rows carry no line of their own — the market
            // number lives on the game row (`tt_*_close` / `tt_*_best_*`).
            ModelEdgeRail(
                market: market,
                model: model,
                marketCaption: "Market TT",
                modelCaption: "Proj Pts",
                scale: .nfl
            )
        } else if isSpreadCard(pick),
                  let line = preferredMarketLine(for: pick),
                  let modelLine = pick.modelLine ?? pick.modelNumber,
                  line.isFinite, modelLine.isFinite {
            // `model_line` is the pick team's fair SPREAD; the bar works in
            // margin, so it's negated exactly once, here.
            SpreadCoverBar(
                line: line,
                modelMargin: -modelLine,
                scale: .nfl,
                pickAbbrev: pickAbbrev(for: pick),
                opponentAbbrev: opponentAbbrev(for: pick)
            )
        } else if isMoneylineCard(pick),
                  let price = moneylinePrice(for: pick),
                  let probability = pick.modelNumber,
                  probability.isFinite, probability > 0, probability < 1 {
            MoneylineEdgeBar(
                price: price,
                modelProbability: probability,
                scale: .nfl,
                teamAbbrev: pickAbbrev(for: pick)
            )
        } else {
            metricGrid(pick)
        }
    }

    private func projectionValue(for pick: NFLSlatePickRow) -> Double? {
        let raw = isMoneylineCard(pick) ? pick.modelNumber ?? pick.modelLine : pick.modelLine ?? pick.modelNumber
        guard let value = raw, value.isFinite else { return nil }
        return value
    }

    private func marketValue(for pick: NFLSlatePickRow) -> Double? {
        if isMoneylineCard(pick) { return moneylinePrice(for: pick).map(Double.init) }
        if isTeamTotalCard(pick) { return teamTotalMarket(for: pick) }
        return preferredMarketLine(for: pick)
    }

    private func pendingMarketState(_ pick: NFLSlatePickRow) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "clock")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.appTextMuted)
                .frame(width: 24, height: 24)
                .background(Color.appSurfaceMuted.opacity(0.7), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Market data is still taking shape.")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
                Text("WagerProof's projection and the Vegas line for \(marketTitle(for: pick).lowercased()) will appear here as soon as they're available.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func isSpreadCard(_ pick: NFLSlatePickRow) -> Bool {
        pick.cardGroup == "spread" || pick.cardGroup == "h1_spread"
    }

    private func isTeamTotalCard(_ pick: NFLSlatePickRow) -> Bool {
        pick.cardGroup == "team_total"
    }

    private func isMoneylineCard(_ pick: NFLSlatePickRow) -> Bool {
        pick.cardGroup == "moneyline" || pick.cardGroup == "h1_ml"
    }

    /// American price for a moneyline pick. `vegas_price` is the closing number
    /// the model was measured against; `best_odds` is what a bettor could get.
    /// Same precedence as `metricGrid`, so swapping in the bar can't change
    /// which price the card is talking about.
    private func moneylinePrice(for pick: NFLSlatePickRow) -> Int? {
        if let price = preferredQuote(for: pick)?.price, abs(price) >= 100 {
            return price
        }
        guard let raw = pick.vegasPrice ?? pick.bestOdds, raw.isFinite else { return nil }
        let price = Int(raw.rounded())
        // ±100 is the smallest real American price; 0 means "no market".
        return abs(price) >= 100 ? price : nil
    }

    /// Team-total market number, which the pick row never carries — `vegas_line`
    /// and `best_line` are both null on `team_total` rows for every game in the
    /// slate capture. Falls back through the game row's best over/under for the
    /// side actually being bet, then the close.
    private func teamTotalMarket(for pick: NFLSlatePickRow) -> Double? {
        if let line = pick.bestLine ?? pick.vegasLine, line.isFinite { return line }
        guard let team = pick.pickTeam else { return nil }
        let isHome = team == game.homeTeam || NFLTeamAssets.abbr(for: team) == homeAbbr
        let close = isHome ? game.ttHomeClose : game.ttAwayClose
        let bestOver = isHome ? game.ttHomeBestOver : game.ttAwayBestOver
        let bestUnder = isHome ? game.ttHomeBestUnder : game.ttAwayBestUnder
        let directed: Double? = {
            switch overUnderDirection(for: pick) {
            case "OVER": return bestOver
            case "UNDER": return bestUnder
            default: return nil
            }
        }()
        guard let value = directed ?? close, value.isFinite else { return nil }
        return value
    }

    /// The per-book board for this pick's market, or nil when the capture has no
    /// rows for the game (out of season, or a fixture it never covered).
    private func quotes(for pick: NFLSlatePickRow) -> SportsbookMarketQuotes? {
        guard let odds = bookOdds, let market = market(for: pick) else { return nil }
        let board = odds.quotes(for: market)
        return board.quotes.isEmpty ? nil : board
    }

    private var selectedBookKeys: Set<String> {
        SportsbookPreference.decode(preferredBookKey)
    }

    private func preferredQuote(for pick: NFLSlatePickRow) -> SportsbookQuote? {
        quotes(for: pick)?.preferred(selectedBookKeys)
    }

    /// The number the card quotes: the user's books first, then the pick row.
    private func preferredMarketLine(for pick: NFLSlatePickRow) -> Double? {
        if let line = preferredQuote(for: pick)?.line, line.isFinite { return line }
        if let value = pick.bestLine ?? pick.vegasLine, value.isFinite { return value }
        return nil
    }

    /// Maps a card group + picked side onto the market the odds table stores.
    /// `pick_side` is AWAY/HOME on sides and OVER/UNDER on totals.
    private func market(for pick: NFLSlatePickRow) -> SportsbookMarket? {
        let side = (shownDirection(for: pick) ?? pick.pickSide ?? "").uppercased()
        guard !side.isEmpty else { return nil }
        let isHome = side == "HOME"
        switch pick.cardGroup {
        case "spread": return .spread(isHome: isHome)
        case "h1_spread": return .firstHalfSpread(isHome: isHome)
        case "total": return .total(isOver: side != "UNDER")
        case "h1_total": return .firstHalfTotal(isOver: side != "UNDER")
        case "moneyline": return .moneyline(isHome: isHome)
        // Team totals aren't in the capture's column set yet.
        default: return nil
        }
    }

    private func marketTitle(for pick: NFLSlatePickRow) -> String {
        NFLPickGroup(cardGroup: pick.cardGroup ?? "", picks: []).title
    }

    /// The bar's axis runs "opponent wins by ← tie → pick team wins by", so it
    /// needs both ends named. `pick_team` is a full club name; the abbreviations
    /// come off the game so they match the hero and the feed card.
    private func pickAbbrev(for pick: NFLSlatePickRow) -> String? {
        guard let team = pick.pickTeam else { return nil }
        return NFLTeamAssets.abbr(for: team)
    }

    private func opponentAbbrev(for pick: NFLSlatePickRow) -> String? {
        guard let picked = pickAbbrev(for: pick) else { return nil }
        return picked == homeAbbr ? awayAbbr : homeAbbr
    }

    @ViewBuilder
    private func metricGrid(_ pick: NFLSlatePickRow) -> some View {
        if pick.cardGroup == "moneyline" || pick.cardGroup == "h1_ml" {
            HStack(spacing: 10) {
                metricBox(
                    label: "Market Price",
                    value: moneylinePrice(for: pick).map { GameCardFormatting.formatMoneyline($0) } ?? "TBD",
                    tint: Color.appTextPrimary
                )
                Image(systemName: "arrow.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.appTextMuted)
                metricBox(
                    label: "Model Win",
                    value: formatMetric(pick.modelNumber, suffix: "%"),
                    tint: Color.appPrimary,
                    highlighted: true
                )
            }
        } else {
            HStack(spacing: 10) {
                metricBox(
                    label: lineLabel(for: pick),
                    value: marketValue(for: pick).map { formatPickLine($0, pick: pick) } ?? "TBD",
                    tint: Color.appTextPrimary
                )
                Image(systemName: "arrow.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.appTextMuted)
                metricBox(label: modelLabel(for: pick), value: modelMetricValue(for: pick), tint: Color.appPrimary, highlighted: true)
            }
        }
    }

    private func metricBox(label: String, value: String, tint: Color, highlighted: Bool = false) -> some View {
        VStack(spacing: 4) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .black))
                .tracking(0.6)
                .foregroundStyle(Color.appTextMuted)
            Text(value)
                .font(.system(size: 20, weight: .black, design: .rounded))
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .background(highlighted ? tint.opacity(0.14) : Color.appSurfaceElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke((highlighted ? tint : Color.appBorder).opacity(0.25), lineWidth: 0.8))
    }

    @ViewBuilder
    private func bestBookRow(_ pick: NFLSlatePickRow) -> some View {
        HStack(spacing: 10) {
            SportsbookLogoView(
                logoURL: pick.bestBookLogo,
                bookKey: pick.bestBook,
                bookName: pick.bestBookName,
                style: .regular
            )
            VStack(alignment: .leading, spacing: 2) {
                Text("Best Book")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(0.6)
                    .foregroundStyle(Color.appTextSecondary)
                Text(pick.bestBookName ?? pick.bestBook ?? "Best Available")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
            }
            Spacer()
            Text(bestBookValue(pick))
                .font(.system(size: 15, weight: .heavy, design: .monospaced))
                .foregroundStyle(Color.appPrimary)
        }
        .padding(10)
        .background(Color.appPrimary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.appPrimary.opacity(0.18), lineWidth: 1))
    }

    @ViewBuilder
    private func signalGroups(keys: [String], pick: NFLSlatePickRow) -> some View {
        let resolved = signalDisplays(keys: keys, pick: pick)
        // Supporting first, then counters, so the amber pills group at the end.
        let ordered = resolved.filter { $0.stance != "counter" }
            + resolved.filter { $0.stance == "counter" }
        PickSignalsSection(
            signals: ordered.map { display in
                PickSignalPillModel(
                    id: display.id,
                    title: display.displayName,
                    contradicts: display.stance == "counter",
                    tint: Color.appAccentBlue
                )
            }
        ) { selected in
            selectedSignal = ordered.first { $0.id == selected.id }
        }
    }

    /// The signal's team as one of THIS game's sides, or nil. `signals.team`
    /// arrives as either an abbreviation or a club name depending on the row, and
    /// an unmatched value must not render an avatar — a hashed fallback disc for
    /// a team that isn't playing is worse than no logo.
    private func signalTeamAbbr(_ signal: NFLSignalDisplay) -> String? {
        guard let raw = signal.team?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return nil
        }
        let upper = raw.uppercased()
        if upper == homeAbbr.uppercased() || raw == game.homeTeam { return homeAbbr }
        if upper == awayAbbr.uppercased() || raw == game.awayTeam { return awayAbbr }
        let mapped = NFLTeamAssets.abbr(for: raw)
        if mapped == homeAbbr { return homeAbbr }
        if mapped == awayAbbr { return awayAbbr }
        return nil
    }

    private func signalContextDefinition(_ signal: NFLSignalDisplay) -> NFLSignalDefinition {
        let definition = signal.definition
        return NFLSignalDefinition(
                signalKey: signal.key,
                displayName: signal.displayName,
                // Keep one-liner as prose only — concrete side lives in the Direction row.
                oneLiner: definition?.oneLiner,
                definition: definition?.definition,
                whyItWorks: definition?.whyItWorks,
                betDirection: definition?.betDirection,
                typicalHit: definition?.typicalHit ?? signal.tier
        )
    }

    // MARK: - Trends

    @ViewBuilder
    private func teamTrendStrip(kind: NFLTrendKind, group: NFLPickGroup) -> some View {
        let trends = trendRows(for: group)
        if !trends.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(trends) { trend in
                        trendCard(trend, kind: kind)
                    }
                }
            }
        }
    }

    private func trendRows(for group: NFLPickGroup) -> [NFLTeamTrendRow] {
        guard let kind = trendKind(for: group.cardGroup) else { return [] }
        return [teamTrendsByAbbr[awayAbbr], teamTrendsByAbbr[homeAbbr]].compactMap { $0 }.filter { row in
            switch kind {
            case .spread: return row.atsW != nil && row.atsL != nil
            case .total: return row.ouO != nil && row.ouU != nil
            case .teamTotal: return row.ttO != nil && row.ttU != nil
            case .h1Spread: return row.h1AtsW != nil && row.h1AtsL != nil
            case .h1Total: return row.h1OuO != nil && row.h1OuU != nil
            case .moneyline: return row.suRecord != nil
            }
        }
    }

    private func trendCard(_ trend: NFLTeamTrendRow, kind: NFLTrendKind) -> some View {
        Button {
            selectedTrendDetail = NFLTrendDetailSelection(team: trend, kind: kind)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    GameCardTeamAvatar(teamName: trend.teamAbbr, sport: "nfl", size: 22, colors: NFLTeamColors.colorPair(for: trend.teamAbbr))
                    Text(trend.teamAbbr)
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(Color.appTextPrimary)
                    Spacer()
                    Image(systemName: "chevron.up.forward")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(Color.appTextSecondary)
                }
                Text(trendSeasonText(trend, kind: kind))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                HStack(spacing: 4) {
                    Text("L\(lastChips(trend, kind: kind).count)")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(Color.appTextSecondary)
                    ForEach(Array(lastChips(trend, kind: kind).enumerated()), id: \.offset) { _, chip in
                        trendResultChip(chip)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appSurfaceMuted.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func trendResultChip(_ raw: String) -> some View {
        let value = raw.uppercased()
        return Text(value)
            .font(.system(size: 9, weight: .heavy))
            .frame(width: 21, height: 21)
            .foregroundStyle(.white)
            .background(trendChipColor(value), in: Circle())
    }

    @ViewBuilder
    private func trendDetailSheet(_ selection: NFLTrendDetailSelection) -> some View {
        let rows = detailRows(selection)
        NavigationStack {
            ScrollView {
                VStack(alignment: .center, spacing: 14) {
                    HStack(spacing: 10) {
                        GameCardTeamAvatar(teamName: selection.team.teamAbbr, sport: "nfl", size: 38, colors: NFLTeamColors.colorPair(for: selection.team.teamAbbr))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(selection.team.teamAbbr) \(selection.kind.title)")
                                .font(.system(size: 18, weight: .heavy))
                                .foregroundStyle(Color.appTextPrimary)
                            Text("Season game log, newest first")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.appTextSecondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)

                    if rows.isEmpty {
                        Text("No games have been played this season yet.")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.appTextSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 24)
                    } else {
                        VStack(spacing: 0) {
                            trendDetailHeader(kind: selection.kind)
                            ForEach(rows) { row in
                                trendDetailRow(row, kind: selection.kind)
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                }
                .padding(.vertical, 16)
            }
            .background(Color.appSurface.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { selectedTrendDetail = nil }
                }
            }
        }
    }

    @ViewBuilder
    private func trendDetailHeader(kind: NFLTrendKind) -> some View {
        HStack(spacing: 7) {
            tableHeader("Date", width: 42)
            tableHeader("Opp", width: 92, alignment: .leading)
            tableHeader(kind.lineHeader, width: 50)
            tableHeader(kind.resultHeader, width: 42)
            tableHeader(kind.marginHeader, width: 58)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 8)
        .background(Color.appSurfaceMuted.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func trendDetailRow(_ row: NFLTrendGameDetailRow, kind: NFLTrendKind) -> some View {
        HStack(spacing: 7) {
            tableValue(trendDateText(row.date), width: 42)
            HStack(spacing: 4) {
                Text(row.locationMarker)
                    .font(.system(size: row.locationMarker == "(n)" ? 8 : 11, weight: .heavy))
                    .frame(width: 16, alignment: .trailing)
                    .foregroundStyle(Color.appTextSecondary)
                GameCardTeamAvatar(teamName: row.opponent, sport: "nfl", size: 20, colors: NFLTeamColors.colorPair(for: row.opponent))
                Text(row.opponent)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(Color.appTextPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: 92, alignment: .leading)
            tableValue(row.lineText, width: 50)
            trendResultChip(row.result)
                .frame(width: 42)
            tableValue(formatSigned(row.margin), width: 58, color: marginColor(row.margin))
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 8)
        .background(Color.appSurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    private func tableHeader(_ text: String, width: CGFloat, alignment: Alignment = .center) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(Color.appTextSecondary)
            .frame(width: width, alignment: alignment)
    }

    private func tableValue(_ text: String, width: CGFloat, color: Color = Color.appTextPrimary) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: width)
    }

    // MARK: - Matchup History

    private func historyScores(_ row: NFLMatchupHistoryRow) -> (Int, Int)? {
        guard let a = row.awayScore, let b = row.homeScore else { return nil }
        func matches(_ raw: String, _ name: String, _ abbr: String) -> Bool {
            raw.uppercased() == abbr || raw == name || NFLTeamAssets.abbr(for: raw) == abbr
        }
        if matches(row.awayTeam, game.awayTeam, awayAbbr) || matches(row.homeTeam, game.homeTeam, homeAbbr) { return (a,b) }
        if matches(row.homeTeam, game.awayTeam, awayAbbr) || matches(row.awayTeam, game.homeTeam, homeAbbr) { return (b,a) }
        return nil
    }

    private var matchupHistorySection: some View {
        let margins = matchupHistory.compactMap { historyScores($0) }.map { $0.1 - $0.0 }
        let homeWins = margins.filter { $0 > 0 }.count
        let awayWins = margins.filter { $0 < 0 }.count
        let leader = homeWins > awayWins ? homeAbbr : awayAbbr
        let wins = max(homeWins, awayWins)
        let maxMargin = max(margins.map(abs).max() ?? 1, 1)
        let summary = homeWins == awayWins ? "Tied \(awayWins)–\(homeWins)" :
            wins == margins.count ? "\(leader) won all \(wins)" : "\(leader) won \(wins)/\(margins.count)"
        return VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 9) {
                Text("Matchup History").matchupTitle().lineLimit(1).minimumScaleFactor(0.87)
                Spacer(minLength: 0)
                if unlocked && !margins.isEmpty {
                    Text(summary).font(.system(size: 13, weight: .semibold)).foregroundStyle(mint)
                }
                MatchupInfoButton(info: MatchupInfo("Matchup History",
                    "Last five meetings\nScores stay under each team’s current column even when home and away switched. The winning score is highlighted.",
                    "Margin\nThe abbreviation names the winner. The number and bar show how many points separated the teams.",
                    "Total\nThe two scores are compared with that game’s closing total. A push means the scores added up to the line."))
            }.frame(minHeight: 44)
            ProContentSection(title: "Matchup History", minHeight: 100) {
                VStack(spacing: 0) {
                    if matchupHistory.isEmpty {
                        Text("No previous meetings available.").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 0) {
                            Text("Season").frame(width: 50, alignment: .leading)
                            ForEach([awayAbbr,homeAbbr], id: \.self) { key in
                                HStack(spacing: 3) {
                                    avatar(key == awayAbbr ? game.awayTeam : game.homeTeam, 19)
                                    Text(key)
                                }.frame(width: narrow ? 48 : 54)
                            }
                            Text("Margin").frame(maxWidth: .infinity)
                            Text("Total").frame(width: 83, alignment: .trailing)
                        }.font(.system(size: 12)).foregroundStyle(.secondary).frame(height: 28)
                        ForEach(matchupHistory) { row in
                            if let (a,b) = historyScores(row) {
                                historyResult(row, a, b, maxMargin)
                            } else { matchupHistoryRow(row) }
                        }
                    }
                }
            }
        }.matchupWidget(top: 62, bottom: 62)
    }

    private func historyResult(_ row: NFLMatchupHistoryRow, _ a: Int, _ b: Int, _ largest: Int) -> some View {
        let diff = abs(a-b)
        let name = a > b ? awayAbbr : homeAbbr
        let total = row.closingTotal.map { " " + rounded($0) } ?? ""
        return HStack(spacing: 0) {
            Text(row.season.map(String.init) ?? String((row.date ?? "—").prefix(4)))
                .frame(width: 50, alignment: .leading)
            Text(String(a)).bold(a>b).foregroundStyle(a>b ? mint : .primary).frame(width: narrow ? 48 : 54)
            Text(String(b)).bold(b>a).foregroundStyle(b>a ? mint : .primary).frame(width: narrow ? 48 : 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(diff == 0 ? "Tie" : "\(name) +\(diff)").font(.system(size: 14, weight: .semibold))
                Capsule().fill(a>b ? awayColors.primary : homeColors.primary)
                    .frame(width: 48*CGFloat(diff)/CGFloat(largest), height: 4)
            }.frame(maxWidth: .infinity)
            Text((row.ouResult?.capitalized ?? "—") + total)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(ouColor(row.ouResult))
                .frame(width: 83, alignment: .trailing)
        }.font(.system(size: 15)).lineLimit(1).minimumScaleFactor(0.72).frame(height: 53)
            .overlay(alignment: .bottom) { Divider().opacity(0.4) }
    }

    private func matchupHistoryRow(_ row: NFLMatchupHistoryRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(matchupHistoryDateLabel(row))
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Color.appTextSecondary)
                Spacer()
                if row.neutralSite == true {
                    Text("Neutral")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(Color.appAccentBlue)
                }
            }
            HStack(spacing: 8) {
                matchupTeam(row.awayTeam, score: row.awayScore)
                Text("@")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(Color.appTextSecondary)
                matchupTeam(row.homeTeam, score: row.homeScore)
                Spacer()
                Text("Total \(row.totalPoints ?? ((row.awayScore ?? 0) + (row.homeScore ?? 0)))")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.appTextSecondary)
            }
            HStack(spacing: 6) {
                historyPill("Winner", row.winnerTeam ?? "—", color: Color.appPrimary)
                historyPill("Covered", row.coverTeam ?? row.atsResult ?? "Push", color: row.coverTeam == nil ? Color.appTextSecondary : Color(hex: 0x22C55E))
                historyPill("O/U", row.ouResult ?? "—", color: ouColor(row.ouResult))
            }
            HStack(spacing: 8) {
                Text("Spread \(GameCardFormatting.formatSpread(row.closingSpreadHome))")
                Text("Total \(GameCardFormatting.roundToNearestHalf(row.closingTotal))")
                Text("ML \(GameCardFormatting.formatMoneyline(row.closingMlAway)) / \(GameCardFormatting.formatMoneyline(row.closingMlHome))")
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color.appTextSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .padding(11)
        .background(Color.appSurfaceMuted.opacity(0.4), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    @ViewBuilder
    private func matchupTeam(_ abbr: String, score: Int?) -> some View {
        HStack(spacing: 6) {
            GameCardTeamAvatar(teamName: abbr, sport: "nfl", size: 24, colors: NFLTeamColors.colorPair(for: abbr))
            Text(abbr)
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(Color.appTextPrimary)
            Text(score.map(String.init) ?? "—")
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.appTextPrimary)
        }
    }

    private func historyPill(_ label: String, _ value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label.uppercased())
                .font(.system(size: 8, weight: .heavy))
                .foregroundStyle(Color.appTextSecondary)
            Text(value.uppercased())
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(color.opacity(0.1), in: Capsule())
    }

    // MARK: - Data

    // MARK: - Player props

    /// Live player-pages digest for this matchup. Hidden until the slate
    /// hydrates and this game has at least one usable market.
    @ViewBuilder private var playerPropsSection: some View {
        if let propsStore {
            let players = propsStore.nflPlayers(matchingAway: game.awayTeam, home: game.homeTeam)
            let items = NFLPropFeed.items(from: players)
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 15) {
                    widgetTitle(MatchupInfo("Player Props",
                        "Choose a player\nThe dashed line marks the current prop. Each bar is one game, with the most recent on the right. The green bars cleared that line.",
                        "How often it hit\nThe fraction compares the last five available results to today’s line. A touchdown yes/no market counts games with a touchdown.",
                        "Prices\nThese are individual over and under prices. Tap a chart for the player’s full profile."))
                    MatchupPropChart(items: items, namespace: propNamespace ?? fallbackPropNS, onSelect: onSelectProp)
                    Button("All player props") { showAllMatchupProps = true }.font(.subheadline.weight(.medium)).tint(mint)
                }.matchupWidget()
            }
        }
    }

    @ViewBuilder private var matchupParlaysSection: some View {
        if let ticket = matchupParlayTickets.first {
            VStack(alignment: .leading, spacing: 15) {
                widgetTitle(MatchupInfo("Same Game Parlay",
                    "One game, multiple legs\nAll legs must win for the full payout. A push is handled according to the sportsbook’s rules.",
                    "Estimated odds\nWagerProof multiplies the legs’ individual decimal prices. A sportsbook may adjust the combined price for related outcomes. The implied chance is the break-even rate from these prices.",
                    "$100 to win\nThe green amount is profit on a $100 stake. Your stake is returned separately on a win. Tap for history. Double-tap to save the whole ticket to your wishlist."))
                ProContentSection(title: "Same Game Parlay", minHeight: 180, minimumTier: .premium) {
                    VStack(spacing: 0) {
                        parlay(ticket)
                        ForEach(matchupParlayTickets.dropFirst()) { other in
                            Divider().padding(.vertical, 30)
                            parlay(other)
                        }
                    }
                }
            }.matchupWidget()
        }
    }

    private func parlay(_ ticket: ParlayTicket) -> some View {
        let combined = ticket.legs.reduce(1.0) { $0 * ParlayGodEngine.decimalOdds($1.odds) }
        return VStack(spacing: 0) {
            ForEach(ticket.legs) { leg in
                HStack(spacing: 10) {
                    Circle().stroke(.secondary, lineWidth: 1.5).frame(width: 9, height: 9)
                    if let abbr = leg.teamAbbr { avatar(abbr == homeAbbr ? game.homeTeam : game.awayTeam, 26, checked: true) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(leg.subject).font(.caption).foregroundStyle(.secondary)
                        Text(leg.betText).matchupTitle()
                    }
                    Spacer(minLength: 0)
                    Text(GameCardFormatting.formatMoneyline(leg.odds)).font(.subheadline)
                }.frame(minHeight: 58)
            }
            Divider().padding(.vertical, 18)
            HStack {
                payout("Est. odds", ticket.combinedOddsText, .leading)
                Divider().frame(height: 42)
                payout("Implied chance", String(format: "%.1f%%", 100 / combined), .center)
                Divider().frame(height: 42)
                payout("$100 to win", String(format: "$%.2f", (combined - 1)*100), .trailing)
            }
            Text("Estimate from individual prices").font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 15)
        }
        .sameGameSave(open: { selectedParlay = ticket }) { savedParlay(ticket) }
        .accessibilityHint("Opens the ticket. Double-tap to save it to your wishlist.")
    }

    private func savedParlay(_ ticket: ParlayTicket) -> WatchlistPick? {
        let id = GameConsensusKey.nfl(game)
        guard matchupParlayTickets.contains(ticket), let source = ticket.legs.first?.gameKey,
              let legs = ticket.wishlistLegs(sport: .nfl, gameID: id, sourceID: source,
                                             away: awayAbbr, home: homeAbbr) else { return nil }
        return .sameGame(.nfl, id: id, date: game.gameDate, time: game.kickoff ?? game.gameTime,
                         away: game.awayTeam, home: game.homeTeam, awayCode: awayAbbr, homeCode: homeAbbr,
                         legs: legs)
    }

    private func payout(_ label: String, _ value: String, _ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 5) {
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 21, weight: .semibold)).foregroundStyle(alignment == .trailing ? mint : .primary)
        }.lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }

    /// Predictions and props can use different keys. Only allow an alias
    /// when the teams and ET date identify a single props game.
    private func loadMatchupParlays() async {
        guard let propsStore else { return }
        await propsStore.refreshNFL()
        guard !Task.isCancelled else { return }
        let id = GameConsensusKey.nfl(game)
        let teams = Set([awayAbbr.uppercased(), homeAbbr.uppercased()])
        let day = GameDateGrouping.dateKey(from: game.gameDate)
        let players = propsStore.nflPlayers.filter { player in
            guard let team = player.team?.uppercased(), let opp = player.opponent?.uppercased(),
                  !player.gameId.isEmpty, team != opp, teams == Set([team, opp]) else { return false }
            let date = HomeFeedFormat.instant(player.kickoff).map(HomeFeedFormat.dateKey)
                ?? GameDateGrouping.dateKey(from: player.gameDate)
            return date.isEmpty ? player.gameId == id : date == day
        }
        let keys = Set(players.map(\.gameId))
        guard let gameKey = keys.contains(id) ? id : (keys.count == 1 ? keys.first : nil) else {
            matchupParlayTickets = []
            return
        }
        let legs = ParlayGodEngine.nflPropLegs(players: players)
        matchupParlayTickets = ParlayGodEngine.gameTickets(from: legs, gameKey: gameKey)
    }

    private func loadSlateData() async {
        #if DEBUG
        if ScreenshotHarness.isActive, game.trainingKey == "nfl-fixture-1" {
            let history = """
            [
              {"game_id":"qa-a","season":2025,"date":"2025-11-23","away_team":"PHI","home_team":"DAL","away_score":21,"home_score":24,"winner_team":"DAL","ou_result":"UNDER"},
              {"game_id":"qa-b","season":2025,"date":"2025-09-04","away_team":"DAL","home_team":"PHI","away_score":17,"home_score":31,"winner_team":"PHI","ou_result":"OVER"}
            ]
            """
            matchupHistory = (try? JSONDecoder().decode([NFLMatchupHistoryRow].self, from: Data(history.utf8))) ?? []
            let trends = """
            [{"team_abbr":"DAL","ats_w":5,"ats_l":7,"ats_p":0,"last5_ats":["L","W","L","W","W"]},
             {"team_abbr":"PHI","ats_w":8,"ats_l":4,"ats_p":0,"last5_ats":["W","W","L","W","L"]}]
            """
            for team in (try? JSONDecoder().decode([NFLTeamTrendRow].self, from: Data(trends.utf8))) ?? [] {
                teamTrendsByAbbr[team.teamAbbr] = team
            }
            let sample = """
            [
              {"id":1,"card_group":"spread","pick_side":"HOME","pick_team":"Philadelphia Eagles","vegas_line":-3.5,"vegas_price":-110,"model_line":-6,"has_play":true,"conviction":"high"},
              {"id":2,"card_group":"total","pick_side":"OVER","vegas_line":48.5,"vegas_price":-110,"model_line":50,"has_play":true,"conviction":"med"},
              {"id":3,"card_group":"moneyline","pick_side":"HOME","pick_team":"Philadelphia Eagles","vegas_price":-180,"model_number":0.65,"has_play":false},
              {"id":4,"card_group":"team_total","pick_team":"Dallas Cowboys","pick_side":"UNDER","vegas_line":24.5,"model_line":22,"has_play":true,"conviction":"med"},
              {"id":5,"card_group":"h1_spread","pick_team":"Philadelphia Eagles","pick_side":"HOME","vegas_line":-1.5,"model_line":-3,"has_play":true,"conviction":"low"},
              {"id":6,"card_group":"h1_total","pick_side":"UNDER","vegas_line":24.5,"model_line":22.8,"has_play":true,"conviction":"med"},
              {"id":7,"card_group":"h1_ml","pick_team":"Philadelphia Eagles","pick_side":"HOME","vegas_price":-132,"model_number":0.64,"has_play":true,"conviction":"high"}
            ]
            """
            picks = projectionRows((try? JSONDecoder().decode([NFLSlatePickRow].self, from: Data(sample.utf8))) ?? [])
            return
        }
        #endif
        guard (game.runId ?? "").localizedCaseInsensitiveContains("slate") else {
            picks = projectionRows([])
            return
        }
        await NFLTeamsService.shared.ensureLoaded()
        await SportsbookCatalogService.shared.ensureLoaded()
        let cfb = await CFBSupabase.shared.client

        // Independent of the slate tables — a miss just means the cards keep
        // the pick row's own best-book row, so it's fired and forgotten.
        Task {
            let kickoff = game.kickoff.flatMap { raw -> Date? in
                let fractional = ISO8601DateFormatter()
                fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let plain = ISO8601DateFormatter()
                plain.formatOptions = [.withInternetDateTime]
                return fractional.date(from: raw) ?? plain.date(from: raw)
            }
            let odds = await SportsbookOddsService.shared.odds(
                gameId: game.gameId,
                awayTeam: game.awayTeam,
                homeTeam: game.homeTeam,
                kickoff: kickoff
            )
            await MainActor.run { bookOdds = odds }
        }

        struct Opening: Decodable { let ml_home: Double? }
        async let firstPrice: [Opening] = ((try? await cfb.from("nfl_line_movement")
            .select("ml_home").eq("game_id", value: game.gameId).not("ml_home", operator: .is, value: "null")
            .order("snap_ts", ascending: true).limit(1).execute().value) ?? [])

        async let picksTask: [NFLSlatePickRow] = ((try? await cfb
            .from("nfl_slate_picks")
            .select()
            .eq("game_id", value: game.gameId)
            .order("sort_order", ascending: true)
            .execute()
            .value) ?? [])

        async let mammothFlagsTask: [MammothPlayLabel.Flag] = ((try? await cfb
            .from("nfl_slate_flags")
            .select("market,side,bet_direction,bet_line,bet_team")
            .eq("game_id", value: game.gameId)
            .eq("mammoth", value: true)
            .execute()
            .value) ?? [])

        async let signalsTask: [NFLSignalDefinition] = ((try? await cfb
            .from("nfl_signal_defs")
            .select()
            .execute()
            .value) ?? [])

        // nfl_team_trends keeps ONE SNAPSHOT PER WEEK per team (through_week 0,1,2,3...), so an
        // unordered fetch returns four rows per team and whichever lands first wins the Dictionary
        // built below (uniquingKeysWith: { first, _ in first }). The through_week=0 preseason row
        // is 0-0-0 with a null pct — exactly what the card rendered ("Season ATS 0-0-0 —") while
        // the database held the correct 2-1. Order newest-first so "first" IS the current week.
        // The Outliers page never had this: OutliersTrendsService filters season + through_week.
        async let trendsTask: [NFLTeamTrendRow] = ((try? await cfb
            .from("nfl_team_trends")
            .select()
            .in("team_abbr", values: [awayAbbr, homeAbbr])
            .order("season", ascending: false)
            .order("through_week", ascending: false)
            .execute()
            .value) ?? [])

        async let historyTask: [NFLMatchupHistoryRow] = ((try? await cfb
            .from("nfl_matchup_history")
            .select()
            .eq("matchup_key", value: [awayAbbr, homeAbbr].sorted().joined(separator: "|"))
            .order("date", ascending: false)
            .limit(5)
            .execute()
            .value) ?? [])

        async let performanceTask = SignalPerformanceService.shared.performances(
            for: .nfl,
            season: game.season ?? 2025
        )

        let loadedPicks = await picksTask
        let loadedMammothFlags = await mammothFlagsTask
        let loadedSignals = await signalsTask
        let loadedTrends = await trendsTask
        let loadedHistory = await historyTask

        guard !Task.isCancelled else { return }

        mammothFlags = loadedMammothFlags
        picks = projectionRows(loadedPicks)
        signalsByKey = Dictionary(
            loadedSignals
                .filter { !$0.signalKey.isEmpty }
                .map { ($0.signalKey, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        signalPerformanceByKey = await performanceTask
        guard !Task.isCancelled else { return }
        teamTrendsByAbbr = Dictionary(
            loadedTrends
                .filter { !$0.teamAbbr.isEmpty }
                .map { ($0.teamAbbr.uppercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        matchupHistory = loadedHistory
        openingML = await firstPrice.first?.ml_home
    }

    private var groupedPicks: [NFLPickGroup] {
        let order = ["spread", "total", "moneyline", "team_total", "h1_spread", "h1_total", "h1_ml"]
        return order.compactMap { group in
            let rows = picks.filter { $0.cardGroup == group }.sorted {
                if group == "team_total" { return pickAbbrev(for: $0) == awayAbbr && pickAbbrev(for: $1) != awayAbbr }
                return ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0)
            }
            guard !rows.isEmpty else { return nil }
            return NFLPickGroup(cardGroup: group, picks: rows)
        }
    }

    // MARK: - Signal Definition

    @ViewBuilder
    private func signalDefinitionSheet(_ display: NFLSignalDisplay) -> some View {
        let signal = signalContextDefinition(display)
        let performance = signalPerformanceByKey[signal.signalKey]
        let team = signalTeam(display)
        let direction = signalDirectionLabel(display)
        NavigationStack {
            ScrollView {
                // Chart first, then the numbers, then the prose — same order as CFB.
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 11) {
                        signalHeaderGlyph
                        VStack(alignment: .leading, spacing: 4) {
                            Text(signal.displayName ?? signal.signalKey)
                                .font(.system(size: 20, weight: .black))
                                .foregroundStyle(Color.appTextPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(marketLabel(display.market))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.appTextMuted)
                        }
                    }

                    // Concrete pick — same job as CFB / web SignalDetail Direction row.
                    HStack(spacing: 8) {
                        Text("DIRECTION")
                            .font(.system(size: 10, weight: .black))
                            .tracking(0.6)
                            .foregroundStyle(Color.appTextMuted)
                        if let team {
                            GameCardTeamAvatar(
                                teamName: team,
                                sport: "nfl",
                                size: 18,
                                colors: NFLTeamColors.colorPair(for: team)
                            )
                        }
                        Text(direction)
                            .font(.system(size: 15, weight: .black))
                            .foregroundStyle(Color.appTextPrimary)
                    }

                    if let one = signal.oneLiner, !one.isEmpty {
                        Text(one)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.appTextPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    SignalBacktestChart(backtestRaw: signal.typicalHit, performance: performance)

                    VStack(alignment: .leading, spacing: 14) {
                        if let definition = signal.definition {
                            definitionLine("What it means", definition)
                        }
                        if let why = signal.whyItWorks {
                            definitionLine("Why it works", why)
                        }
                        // Skip generic "side indicated by the rule" — the Direction
                        // row above already names the concrete pick.
                        if let betDir = signal.betDirection, !isGenericBetDirection(betDir) {
                            definitionLine("Bet direction", betDir)
                        }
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

    /// Resolve a game-side club name for the Direction avatar, or nil for totals.
    private func signalTeam(_ display: NFLSignalDisplay) -> String? {
        if let abbr = signalTeamAbbr(display) {
            return abbr == homeAbbr ? game.homeTeam : game.awayTeam
        }
        let side = (display.action ?? display.label ?? display.pickSide ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if side.contains("HOME") { return game.homeTeam }
        if side.contains("AWAY") { return game.awayTeam }
        if let pickTeam = display.pickTeam?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pickTeam.isEmpty {
            if pickTeam == game.homeTeam || NFLTeamAssets.abbr(for: pickTeam) == homeAbbr {
                return game.homeTeam
            }
            if pickTeam == game.awayTeam || NFLTeamAssets.abbr(for: pickTeam) == awayAbbr {
                return game.awayTeam
            }
        }
        // Totals / Over-Under have no team disc.
        if side.contains("OVER") || side.contains("UNDER") { return nil }
        return nil
    }

    /// Concrete per-game pick copy — never raw HOME/AWAY.
    private func signalDirectionLabel(_ display: NFLSignalDisplay) -> String {
        let market = (display.market ?? "").lowercased()
        let side = (display.action ?? display.label ?? display.pickSide ?? display.pickLabel ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = side.uppercased()
        let half = market.hasPrefix("h1_") ? "1H " : ""
        let line = display.line

        if upper == "OVER" || upper == "UNDER"
            || upper.hasPrefix("OVER ") || upper.hasPrefix("UNDER ")
            || upper.contains(" OVER") || upper.contains(" UNDER")
            || (market.contains("total") && (upper.contains("OVER") || upper.contains("UNDER"))) {
            let isOver = upper.contains("OVER")
            let dir = isOver ? "Over" : "Under"
            if market.contains("team_total"), let team = signalTeam(display) {
                let abbr = NFLTeamAssets.abbr(for: team)
                if let line { return "\(abbr) \(dir) \(GameCardFormatting.roundToNearestHalf(line))" }
                return "\(abbr) \(dir)"
            }
            if let line { return "\(half)\(dir) \(GameCardFormatting.roundToNearestHalf(line))" }
            let rest = side.split(separator: " ").dropFirst().joined(separator: " ")
            return rest.isEmpty ? "\(half)\(dir)" : "\(half)\(dir) \(rest)"
        }

        if let team = signalTeam(display) {
            let abbr = NFLTeamAssets.abbr(for: team)
            if market.contains("moneyline") || market.hasSuffix("_ml") || market == "ml" {
                return market.hasPrefix("h1_") ? "\(abbr) 1H ML" : "\(abbr) ML"
            }
            if market.contains("team_total") {
                let dir = upper.contains("UNDER") ? "Under" : upper.contains("OVER") ? "Over" : nil
                if let dir, let line {
                    return "\(abbr) \(dir) \(GameCardFormatting.roundToNearestHalf(line))"
                }
                if let dir { return "\(abbr) \(dir)" }
            }
            let prefix = market.hasPrefix("h1_") ? "\(abbr) 1H" : abbr
            if let line, market.contains("spread") || market.isEmpty {
                return "\(prefix) \(GameCardFormatting.formatSpread(line))"
            }
            if let line {
                return "\(prefix) \(GameCardFormatting.roundToNearestHalf(line))"
            }
            return prefix
        }

        if let pickLabel = display.pickLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pickLabel.isEmpty {
            return pickLabel
        }
        if side.isEmpty { return display.displayName }
        if let line {
            return "\(side) \(GameCardFormatting.roundToNearestHalf(line))"
        }
        return side
    }

    private func isGenericBetDirection(_ value: String?) -> Bool {
        guard let value else { return true }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.isEmpty { return true }
        return text == "side indicated by the rule"
            || text == "follow the indicated side"
            || text.hasPrefix("side indicated")
    }

    private func marketLabel(_ raw: String?) -> String {
        let value = (raw ?? "").lowercased()
        switch value {
        case "spread": return "Spread"
        case "total": return "Total"
        case "team_total": return "Team Total"
        case "moneyline": return "Moneyline"
        case "h1_spread": return "1H Spread"
        case "h1_total": return "1H Total"
        case "h1_ml": return "1H ML"
        case "": return "Signal"
        default:
            return value.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    // MARK: - Formatting

    private func modelLabel(for pick: NFLSlatePickRow) -> String {
        switch pick.cardGroup {
        case "spread", "h1_spread": return "Model Line"
        case "moneyline", "h1_ml": return "Win Prob"
        case "team_total": return "Proj Pts"
        default: return "Model"
        }
    }

    private func lineLabel(for pick: NFLSlatePickRow) -> String {
        if preferredQuote(for: pick) != nil { return "Sportsbook line" }
        return pick.bestLine == nil ? "Vegas Line" : "Best Line"
    }

    private func modelMetricValue(for pick: NFLSlatePickRow) -> String {
        if pick.cardGroup == "spread" || pick.cardGroup == "h1_spread" {
            return formatPickLine(pick.modelLine ?? pick.modelNumber, pick: pick)
        }
        return formatMetric(pick.modelNumber, suffix: modelSuffix(for: pick))
    }

    private func displayPickLabel(_ pick: NFLSlatePickRow) -> String {
        if let mammothLabel = mammothPickLabel(pick) { return mammothLabel }
        guard pick.cardGroup == "spread" || pick.cardGroup == "h1_spread" else {
            if isTotalHeader(for: pick),
               let direction = overUnderDirection(for: pick),
               isConvictionTitle(pick.pickLabel) {
                let line = formatPickLine(preferredMarketLine(for: pick), pick: pick)
                let word = direction == "UNDER" ? "Under" : "Over"
                return line == "—" ? word : "\(word) \(line)"
            }
            return pick.pickLabel ?? pick.recommendation ?? "No Bet"
        }
        guard let team = pick.pickTeam else {
            return pick.pickLabel ?? pick.recommendation ?? "No Bet"
        }
        let prefix = pick.cardGroup == "h1_spread" ? "\(team) 1H" : team
        return "\(prefix) \(formatPickLine(preferredMarketLine(for: pick), pick: pick))"
    }

    private func shouldShowTeamHeader(for pick: NFLSlatePickRow) -> Bool {
        switch pick.cardGroup {
        case "spread", "h1_spread", "team_total", "moneyline", "h1_ml":
            return pick.pickTeam != nil
        default:
            return false
        }
    }

    private func isTotalHeader(for pick: NFLSlatePickRow) -> Bool {
        pick.cardGroup == "total" || pick.cardGroup == "h1_total"
    }

    private func overUnderDirection(for pick: NFLSlatePickRow) -> String? {
        let side = (pick.pickSide ?? pick.pickLabel ?? "").uppercased()
        if side.contains("UNDER") { return "UNDER" }
        if side.contains("OVER") { return "OVER" }
        return nil
    }

    private func teamNickname(for team: String) -> String {
        let abbr = NFLTeamAssets.abbr(for: team)
        if let nick = NFLTeamAssets.byAbbr[abbr]?.nick, !nick.isEmpty {
            return nick
        }
        return team.split(separator: " ").last.map(String.init) ?? team
    }

    private func modelSuffix(for pick: NFLSlatePickRow) -> String {
        if pick.cardGroup == "moneyline" || pick.cardGroup == "h1_ml" { return "%" }
        return ""
    }

    private func formatMetric(_ value: Double?, suffix: String = "") -> String {
        guard let value else { return "—" }
        if suffix == "%" {
            return "\(Int((value * 100).rounded()))%"
        }
        return rounded(value)
    }

    private func formatPickLine(_ value: Double?, pick: NFLSlatePickRow) -> String {
        guard let value else { return "—" }
        if pick.cardGroup == "spread" || pick.cardGroup == "h1_spread" {
            return GameCardFormatting.formatSpread(value)
        }
        return GameCardFormatting.roundToNearestHalf(value)
    }

    private func rounded(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func formatEdge(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(value >= 0 ? "+" : "")\(String(format: "%.1f", value))"
    }

    private func formatSigned(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(value >= 0 ? "+" : "")\(String(format: "%.1f", value))"
    }

    private func bestBookValue(_ pick: NFLSlatePickRow) -> String {
        if pick.cardGroup == "moneyline" || pick.cardGroup == "h1_ml" {
            return GameCardFormatting.formatMoneyline(pick.bestOdds.map { Int($0.rounded()) })
        }
        let line = formatPickLine(pick.bestLine, pick: pick)
        let odds = GameCardFormatting.formatMoneyline(pick.bestOdds.map { Int($0.rounded()) })
        return "\(line) \(odds)"
    }

    private func hasBestBook(_ pick: NFLSlatePickRow) -> Bool {
        pick.bestBook != nil || pick.bestBookName != nil || pick.bestBookLogo != nil || pick.bestLine != nil || pick.bestOdds != nil
    }

    /// A Mammoth total flag counts only when its side and number still match
    /// the current model. The Cowboys total was left as Over 52.5 after the
    /// market moved to 54.5 and the model went under.
    private func mammothPlay(for pick: NFLSlatePickRow) -> MammothPlayLabel.Flag? {
        guard let play = MammothPlayLabel.play(in: mammothFlags, cardGroup: pick.cardGroup, team: pick.pickTeam),
              MammothPlayLabel.isCurrent(play, game: game) else { return nil }
        return play
    }

    private func shownDirection(for pick: NFLSlatePickRow) -> String? {
        if let play = mammothPlay(for: pick), let direction = MammothPlayLabel.direction(of: play) {
            return direction
        }
        return overUnderDirection(for: pick)
    }

    private func mammothPickLabel(_ pick: NFLSlatePickRow) -> String? {
        guard let play = mammothPlay(for: pick),
              let direction = MammothPlayLabel.direction(of: play) else { return nil }
        let number = GameCardFormatting.roundToNearestHalf(play.betLine)
        let line = (number.isEmpty || number == "—") ? "" : " \(number)"
        let word = direction == "UNDER" ? "Under" : "Over"
        switch pick.cardGroup {
        case "h1_total":
            return "1H \(word)\(line)"
        case "team_total":
            let name = pick.pickTeam.map { teamNickname(for: $0) } ?? ""
            return name.isEmpty ? "\(word)\(line)" : "\(name) \(word)\(line)"
        default:
            return "\(word)\(line)"
        }
    }

    /// The stored recommendation stays "High Conviction" even when the row is
    /// the Mammoth play. The card has to say so, and name the side.
    private func isConvictionTitle(_ label: String?) -> Bool {
        let text = (label ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.isEmpty { return true }
        return text.contains("conviction") || text == "no bet"
    }

    private func isMammothPick(_ pick: NFLSlatePickRow) -> Bool {
        if mammothPlay(for: pick) != nil { return true }
        if pick.isMammoth == true { return true }
        if pick.conviction?.lowercased() == "mammoth" { return true }
        return pick.recommendation?.lowercased().contains("mammoth") == true
    }

    private func signalSupportsPick(_ signal: NFLSignalDefinition, pick: NFLSlatePickRow) -> Bool {
        let pickSide = (pick.pickSide ?? "").uppercased()
        let pickLabel = (pick.pickLabel ?? "").uppercased()
        let pickTeam = (pick.pickTeam ?? "").uppercased()
        let direction = (signal.betDirection ?? signal.oneLiner ?? signal.definition ?? "").uppercased()

        if direction.contains("FADE HOME") {
            return pickSide == "AWAY" || pickTeam == game.awayTeam.uppercased() || pickLabel.contains(awayAbbr)
        }
        if direction.contains("FADE AWAY") {
            return pickSide == "HOME" || pickTeam == game.homeTeam.uppercased() || pickLabel.contains(homeAbbr)
        }
        if direction.contains("OVER") || direction.contains("UNDER") {
            if pickSide == "OVER" || pickLabel.contains("OVER") { return direction.contains("OVER") }
            if pickSide == "UNDER" || pickLabel.contains("UNDER") { return direction.contains("UNDER") }
        }
        if direction.contains("HOME") || direction.contains("AWAY") {
            if pickSide == "HOME" { return direction.contains("HOME") && !direction.contains("FADE HOME") }
            if pickSide == "AWAY" { return direction.contains("AWAY") && !direction.contains("FADE AWAY") }
        }
        if !pickTeam.isEmpty {
            if direction.contains(game.homeTeam.uppercased()) || direction.contains(homeAbbr) {
                return pickTeam == game.homeTeam.uppercased()
            }
            if direction.contains(game.awayTeam.uppercased()) || direction.contains(awayAbbr) {
                return pickTeam == game.awayTeam.uppercased()
            }
        }

        // `signal_keys` live on the pick row, so unclassified signals are treated
        // as supporting unless their definition clearly points the other way.
        return true
    }

    private func signalDisplays(keys: [String], pick: NFLSlatePickRow) -> [NFLSignalDisplay] {
        // Chips from pick.signal_keys (blankets stripped). NFL `signals` jsonb
        // includes blanket sides_model on nearly every spread — do not prefer it.
        let displayKeys = FootballBlanketSignals.displayKeys(sport: "nfl", keys: keys)
        if !displayKeys.isEmpty {
            return displayKeys.compactMap { key in
                let embedded = pick.signals.first { $0.key == key }
                let definition = signalsByKey[key]
                let stance: String = {
                    if let raw = embedded?.stance?.lowercased(),
                       raw == "counter" || raw == "contradict" {
                        return "counter"
                    }
                    if embedded != nil { return "support" }
                    guard let definition else { return "support" }
                    return signalSupportsPick(definition, pick: pick) ? "support" : "counter"
                }()
                return NFLSignalDisplay(
                    key: key,
                    displayName: definition?.displayName ?? embedded?.label ?? key,
                    team: embedded?.team,
                    label: embedded?.label,
                    action: embedded?.action,
                    stance: stance,
                    tier: embedded?.tier,
                    definition: definition,
                    market: pick.cardGroup,
                    line: preferredMarketLine(for: pick),
                    pickSide: pick.pickSide,
                    pickTeam: pick.pickTeam,
                    pickLabel: pick.pickLabel
                )
            }
        }

        // Legacy fallback when signal_keys is empty but non-blanket rows exist in signals.
        return pick.signals.compactMap { row in
            guard !FootballBlanketSignals.isBlanket(sport: "nfl", key: row.key) else { return nil }
            let definition = signalsByKey[row.key]
            return NFLSignalDisplay(
                key: row.key,
                displayName: definition?.displayName ?? row.label ?? row.key,
                team: row.team,
                label: row.label,
                action: row.action,
                stance: row.stance?.lowercased() == "counter" ? "counter" : "support",
                tier: row.tier,
                definition: definition,
                market: pick.cardGroup,
                line: preferredMarketLine(for: pick),
                pickSide: pick.pickSide,
                pickTeam: pick.pickTeam,
                pickLabel: pick.pickLabel
            )
        }
    }

    private func edgeColor(_ value: Double?) -> Color {
        guard let value else { return Color.appTextSecondary }
        if value > 0 { return Color(hex: 0x22C55E) }
        if value < 0 { return Color.appAccentRed }
        return Color.appTextSecondary
    }

    private func marginColor(_ value: Double?) -> Color {
        edgeColor(value)
    }

    private func trendChipColor(_ value: String) -> Color {
        if ["W", "O", "COVER", "OVER"].contains(value) { return Color(hex: 0x22C55E) }
        if ["L", "U", "UNDER"].contains(value) { return Color.appAccentRed }
        return Color.appTextSecondary
    }

    private func ouColor(_ raw: String?) -> Color {
        switch (raw ?? "").uppercased() {
        case "OVER": return Color(hex: 0x22C55E)
        case "UNDER": return Color.appAccentRed
        default: return Color.appTextSecondary
        }
    }

    private func trendKind(for cardGroup: String) -> NFLTrendKind? {
        switch cardGroup {
        case "spread": return .spread
        case "total": return .total
        case "team_total": return .teamTotal
        case "h1_spread": return .h1Spread
        case "h1_total": return .h1Total
        default: return nil
        }
    }

    private func trendSeasonText(_ trend: NFLTeamTrendRow, kind: NFLTrendKind) -> String {
        switch kind {
        case .spread:
            return "Season ATS \(trend.atsW ?? 0)-\(trend.atsL ?? 0)-\(trend.atsP ?? 0) \(percent(trend.atsPct))"
        case .total:
            return "Season O/U \(trend.ouO ?? 0)-\(trend.ouU ?? 0) \(percent(trend.overPct))"
        case .teamTotal:
            return "Season TT Over \(trend.ttO ?? 0)-\(trend.ttU ?? 0) \(percent(trend.ttOverPct))"
        case .moneyline:
            return "Season SU \(trend.suRecord ?? "\(trend.suW ?? 0)-\(trend.suL ?? 0)")"
        case .h1Spread:
            return "Season 1H ATS \(trend.h1AtsW ?? 0)-\(trend.h1AtsL ?? 0)-\(trend.h1AtsP ?? 0) \(percent(trend.h1AtsPct))"
        case .h1Total:
            return "Season 1H O/U \(trend.h1OuO ?? 0)-\(trend.h1OuU ?? 0) \(percent(trend.h1OverPct))"
        }
    }

    private func lastChips(_ trend: NFLTeamTrendRow, kind: NFLTrendKind) -> [String] {
        switch kind {
        case .spread, .h1Spread: return Array((kind == .spread ? trend.last5Ats : trend.gameLog.compactMap(\.h1Ats)).prefix(5))
        case .total, .h1Total: return Array((kind == .total ? trend.last5Ou : trend.gameLog.compactMap(\.h1Ou)).prefix(5))
        case .teamTotal: return Array(trend.gameLog.compactMap(\.tt).prefix(5))
        case .moneyline: return Array(trend.last5Su.prefix(5))
        }
    }

    private func detailRows(_ selection: NFLTrendDetailSelection) -> [NFLTrendGameDetailRow] {
        selection.team.gameLog.compactMap { log in
            let result: String?
            let line: Double?
            let margin: Double?
            switch selection.kind {
            case .spread:
                result = log.ats
                line = log.spread
                margin = log.coverMargin
            case .total:
                result = log.ou
                line = log.total
                margin = log.ouMargin
            case .teamTotal:
                result = log.tt
                line = log.ttLine
                margin = log.ttMargin
            case .moneyline:
                result = log.su
                line = nil
                margin = nil
            case .h1Spread:
                result = log.h1Ats
                line = log.h1Spread
                margin = log.h1CoverMargin
            case .h1Total:
                result = log.h1Ou
                line = log.h1Total
                margin = log.h1OuMargin
            }
            guard let result, !result.isEmpty else { return nil }
            return NFLTrendGameDetailRow(
                date: log.date,
                opponent: log.opp ?? "",
                locationMarker: log.isHome == false ? "@" : "",
                lineText: line.map { GameCardFormatting.roundToNearestHalf($0) } ?? "—",
                result: result,
                margin: margin
            )
        }
    }

    private func teamAbbr(forTeamName team: String?) -> String? {
        guard let team else { return nil }
        if team == game.homeTeam { return homeAbbr }
        if team == game.awayTeam { return awayAbbr }
        return NFLTeamAssets.abbr(for: team)
    }

    private func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(Int((value * 100).rounded()))%"
    }

    private func trendDateText(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "—" }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "America/New_York")
        for pattern in ["yyyy-MM-dd", "yyyy-MM-dd HH:mm:ss"] {
            fmt.dateFormat = pattern
            if let date = fmt.date(from: raw) {
                let out = DateFormatter()
                out.locale = Locale(identifier: "en_US_POSIX")
                out.dateFormat = "MM/dd"
                return out.string(from: date)
            }
        }
        return shortDate(raw)
    }

    private func shortDate(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "—" }
        if raw.count >= 10 {
            let monthStart = raw.index(raw.startIndex, offsetBy: 5)
            let dayEnd = raw.index(raw.startIndex, offsetBy: 10)
            return raw[monthStart..<dayEnd].replacingOccurrences(of: "-", with: "/")
        }
        return raw
    }

    private func matchupHistoryDateLabel(_ row: NFLMatchupHistoryRow) -> String {
        let season = row.season.map(String.init) ?? seasonFromDate(row.date)
        guard let season else { return shortDate(row.date) }
        return "\(season) Season - \(shortDate(row.date))"
    }

    private func seasonFromDate(_ raw: String?) -> String? {
        guard let raw, raw.count >= 4 else { return nil }
        return String(raw.prefix(4))
    }
}

private struct NFLPickGroup: Identifiable {
    var id: String { cardGroup }
    let cardGroup: String
    let picks: [NFLSlatePickRow]

    var title: String {
        switch cardGroup {
        case "spread": return "Spread Prediction"
        case "total": return "Total Prediction"
        case "team_total": return "Team Total Prediction"
        case "moneyline": return "Moneyline Prediction"
        case "h1_spread": return "1H Spread Prediction"
        case "h1_total": return "1H Total Prediction"
        case "h1_ml": return "1H Moneyline Prediction"
        default: return cardGroup.capitalized
        }
    }

    var systemImage: String {
        switch cardGroup {
        case "spread", "h1_spread": return "target"
        case "total", "h1_total": return "arrow.up.arrow.down.circle.fill"
        case "team_total": return "chart.bar.fill"
        case "moneyline", "h1_ml": return "dollarsign.circle.fill"
        default: return "football.fill"
        }
    }

    var tint: Color {
        switch cardGroup {
        case "total", "h1_total": return Color.appAccentBlue
        case "moneyline", "h1_ml": return Color.appAccentAmber
        case "team_total": return Color.appPrimary
        default: return Color.appPrimary
        }
    }
}

private struct NFLSlatePickRow: Decodable, Identifiable, Sendable {
    let id: Int
    let gameId: String?
    let cardGroup: String?
    let betType: String?
    let sortOrder: Int?
    let pickSide: String?
    let pickTeam: String?
    let pickLabel: String?
    let modelNumber: Double?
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
    let recommendation: String?
    let isMammoth: Bool?
    let stakeUnits: Double?
    let hasPlay: Bool?
    let displayOnly: Bool?
    let signals: [NFLPickSignalRow]
    let signalKeys: [String]

    enum CodingKeys: String, CodingKey {
        case id
        case gameId = "game_id"
        case cardGroup = "card_group"
        case betType = "bet_type"
        case sortOrder = "sort_order"
        case pickSide = "pick_side"
        case pickTeam = "pick_team"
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
        case recommendation
        case isMammoth = "is_mammoth"
        case stakeUnits = "stake_units"
        case hasPlay = "has_play"
        case displayOnly = "display_only"
        case signals
        case signalKeys = "signal_keys"
    }

    init(projection id: Int, group: String, side: String?, team: String?, model: Double,
         line: Double?, price: Double?, original: Self?) {
        self.id = id
        cardGroup = group
        pickTeam = team
        pickSide = side
        modelNumber = model
        modelLine = nil
        vegasLine = line
        vegasPrice = price
        hasPlay = false
        displayOnly = true
        gameId = original?.gameId
        sortOrder = original?.sortOrder
        bestLine = original?.bestLine
        bestOdds = original?.bestOdds
        bestBook = original?.bestBook
        bestBookLogo = original?.bestBookLogo
        bestBookName = original?.bestBookName
        betType = nil
        pickLabel = nil
        conviction = nil
        recommendation = nil
        isMammoth = false
        edge = nil
        stakeUnits = nil
        signals = original?.signals ?? []
        signalKeys = original?.signalKeys ?? []
    }


    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(Int.self, forKey: .id)) ?? Int.random(in: 1...Int.max)
        gameId = try c.decodeIfPresent(String.self, forKey: .gameId)
        cardGroup = try c.decodeIfPresent(String.self, forKey: .cardGroup)
        betType = try c.decodeIfPresent(String.self, forKey: .betType)
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder)
        pickSide = try c.decodeIfPresent(String.self, forKey: .pickSide)
        pickTeam = try c.decodeIfPresent(String.self, forKey: .pickTeam)
        pickLabel = try c.decodeIfPresent(String.self, forKey: .pickLabel)
        modelNumber = try c.decodeIfPresent(Double.self, forKey: .modelNumber)
        modelLine = try c.decodeIfPresent(Double.self, forKey: .modelLine)
        vegasLine = try c.decodeIfPresent(Double.self, forKey: .vegasLine)
        vegasPrice = try c.decodeIfPresent(Double.self, forKey: .vegasPrice)
        edge = try c.decodeIfPresent(Double.self, forKey: .edge)
        bestBook = try c.decodeIfPresent(String.self, forKey: .bestBook)
        bestBookName = try c.decodeIfPresent(String.self, forKey: .bestBookName)
        bestBookLogo = try c.decodeIfPresent(String.self, forKey: .bestBookLogo)
        bestLine = try c.decodeIfPresent(Double.self, forKey: .bestLine)
        bestOdds = try c.decodeIfPresent(Double.self, forKey: .bestOdds)
        conviction = try c.decodeIfPresent(String.self, forKey: .conviction)
        recommendation = try c.decodeIfPresent(String.self, forKey: .recommendation)
        isMammoth = try c.decodeIfPresent(Bool.self, forKey: .isMammoth)
        stakeUnits = try c.decodeIfPresent(Double.self, forKey: .stakeUnits)
        hasPlay = try c.decodeIfPresent(Bool.self, forKey: .hasPlay)
        displayOnly = try c.decodeIfPresent(Bool.self, forKey: .displayOnly)
        signals = (try? c.decodeIfPresent([NFLPickSignalRow].self, forKey: .signals)) ?? []
        signalKeys = (try? c.decodeIfPresent(NFLFlexibleStringList.self, forKey: .signalKeys))?.values ?? []
    }
}

private struct NFLPickSignalRow: Decodable, Identifiable, Sendable {
    var id: String { "\(key)-\(stance ?? "")-\(team ?? "")" }
    let key: String
    let label: String?
    let team: String?
    let action: String?
    let stance: String?
    let tier: String?
}

private struct NFLSignalDisplay: Identifiable, Sendable {
    var id: String { "\(key)-\(stance)-\(team ?? "")" }
    let key: String
    let displayName: String
    let team: String?
    let label: String?
    let action: String?
    let stance: String
    let tier: String?
    let definition: NFLSignalDefinition?
    /// Pick context so the Direction row can name a concrete side + line.
    let market: String?
    let line: Double?
    let pickSide: String?
    let pickTeam: String?
    let pickLabel: String?
}

private struct NFLSignalDefinition: Decodable, Identifiable, Sendable {
    var id: String { signalKey }
    let signalKey: String
    let displayName: String?
    let oneLiner: String?
    let definition: String?
    let whyItWorks: String?
    let betDirection: String?
    let typicalHit: String?

    enum CodingKeys: String, CodingKey {
        case signalKey = "signal_key"
        case displayName = "display_name"
        case oneLiner = "one_liner"
        case definition
        case whyItWorks = "why_it_works"
        case betDirection = "bet_direction"
        case typicalHit = "typical_hit"
    }
}

private struct NFLTeamTrendRow: Decodable, Identifiable, Sendable {
    var id: String { teamAbbr }
    let teamAbbr: String
    let teamName: String?
    let suW: Int?
    let suL: Int?
    let suRecord: String?
    let atsW: Int?
    let atsL: Int?
    let atsP: Int?
    let atsPct: Double?
    let ouO: Int?
    let ouU: Int?
    let ouP: Int?
    let overPct: Double?
    let ttO: Int?
    let ttU: Int?
    let ttOverPct: Double?
    let h1AtsW: Int?
    let h1AtsL: Int?
    let h1AtsP: Int?
    let h1AtsPct: Double?
    let h1OuO: Int?
    let h1OuU: Int?
    let h1OverPct: Double?
    let last5Su: [String]
    let last5Ats: [String]
    let last5Ou: [String]
    let gameLog: [NFLTeamTrendGameLog]

    enum CodingKeys: String, CodingKey {
        case teamAbbr = "team_abbr"
        case teamName = "team_name"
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
        case ttOverPct = "tt_over_pct"
        case h1AtsW = "h1_ats_w"
        case h1AtsL = "h1_ats_l"
        case h1AtsP = "h1_ats_p"
        case h1AtsPct = "h1_ats_pct"
        case h1OuO = "h1_ou_o"
        case h1OuU = "h1_ou_u"
        case h1OverPct = "h1_over_pct"
        case last5Su = "last5_su"
        case last5Ats = "last5_ats"
        case last5Ou = "last5_ou"
        case gameLog = "game_log"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        teamAbbr = try c.decode(String.self, forKey: .teamAbbr)
        teamName = try c.decodeIfPresent(String.self, forKey: .teamName)
        suW = try c.decodeIfPresent(Int.self, forKey: .suW)
        suL = try c.decodeIfPresent(Int.self, forKey: .suL)
        suRecord = try c.decodeIfPresent(String.self, forKey: .suRecord)
        atsW = try c.decodeIfPresent(Int.self, forKey: .atsW)
        atsL = try c.decodeIfPresent(Int.self, forKey: .atsL)
        atsP = try c.decodeIfPresent(Int.self, forKey: .atsP)
        atsPct = try c.decodeIfPresent(Double.self, forKey: .atsPct)
        ouO = try c.decodeIfPresent(Int.self, forKey: .ouO)
        ouU = try c.decodeIfPresent(Int.self, forKey: .ouU)
        ouP = try c.decodeIfPresent(Int.self, forKey: .ouP)
        overPct = try c.decodeIfPresent(Double.self, forKey: .overPct)
        ttO = try c.decodeIfPresent(Int.self, forKey: .ttO)
        ttU = try c.decodeIfPresent(Int.self, forKey: .ttU)
        ttOverPct = try c.decodeIfPresent(Double.self, forKey: .ttOverPct)
        h1AtsW = try c.decodeIfPresent(Int.self, forKey: .h1AtsW)
        h1AtsL = try c.decodeIfPresent(Int.self, forKey: .h1AtsL)
        h1AtsP = try c.decodeIfPresent(Int.self, forKey: .h1AtsP)
        h1AtsPct = try c.decodeIfPresent(Double.self, forKey: .h1AtsPct)
        h1OuO = try c.decodeIfPresent(Int.self, forKey: .h1OuO)
        h1OuU = try c.decodeIfPresent(Int.self, forKey: .h1OuU)
        h1OverPct = try c.decodeIfPresent(Double.self, forKey: .h1OverPct)
        last5Su = (try? c.decodeIfPresent(NFLFlexibleStringList.self, forKey: .last5Su))?.values ?? []
        last5Ats = (try? c.decodeIfPresent(NFLFlexibleStringList.self, forKey: .last5Ats))?.values ?? []
        last5Ou = (try? c.decodeIfPresent(NFLFlexibleStringList.self, forKey: .last5Ou))?.values ?? []
        gameLog = (try? c.decodeIfPresent([NFLTeamTrendGameLog].self, forKey: .gameLog)) ?? []
    }
}

private struct NFLTeamTrendGameLog: Decodable, Identifiable, Sendable {
    var id: String { "\(date ?? "")-\(opp ?? UUID().uuidString)" }
    let week: Int?
    let opp: String?
    let date: String?
    let isHome: Bool?
    let spread: Double?
    let total: Double?
    let ttLine: Double?
    let h1Spread: Double?
    let h1Total: Double?
    let su: String?
    let ats: String?
    let ou: String?
    let tt: String?
    let h1Ats: String?
    let h1Ou: String?
    let coverMargin: Double?
    let ouMargin: Double?
    let ttMargin: Double?
    let h1CoverMargin: Double?
    let h1OuMargin: Double?

    enum CodingKeys: String, CodingKey {
        case week, opp, date
        case isHome = "is_home"
        case spread, total
        case ttLine = "tt_line"
        case h1Spread = "h1_spread"
        case h1Total = "h1_total"
        case su, ats, ou, tt
        case h1Ats = "h1_ats"
        case h1Ou = "h1_ou"
        case coverMargin = "cover_margin"
        case ouMargin = "ou_margin"
        case ttMargin = "tt_margin"
        case h1CoverMargin = "h1_cover_margin"
        case h1OuMargin = "h1_ou_margin"
    }
}

private struct NFLMatchupHistoryRow: Decodable, Identifiable, Sendable {
    var id: String { gameId ?? "\(awayTeam)-\(homeTeam)-\(date ?? "")" }
    let matchupKey: String?
    let gameId: String?
    let season: Int?
    let date: String?
    let awayTeam: String
    let homeTeam: String
    let neutralSite: Bool?
    let awayScore: Int?
    let homeScore: Int?
    let totalPoints: Int?
    let closingSpreadHome: Double?
    let closingTotal: Double?
    let closingMlHome: Int?
    let closingMlAway: Int?
    let winnerTeam: String?
    let coverTeam: String?
    let atsResult: String?
    let ouResult: String?

    enum CodingKeys: String, CodingKey {
        case matchupKey = "matchup_key"
        case gameId = "game_id"
        case season
        case date
        case awayTeam = "away_team"
        case homeTeam = "home_team"
        case neutralSite = "neutral_site"
        case awayScore = "away_score"
        case homeScore = "home_score"
        case totalPoints = "total_points"
        case closingSpreadHome = "closing_spread_home"
        case closingTotal = "closing_total"
        case closingMlHome = "closing_ml_home"
        case closingMlAway = "closing_ml_away"
        case winnerTeam = "winner_team"
        case coverTeam = "cover_team"
        case atsResult = "ats_result"
        case ouResult = "ou_result"
    }
}

private struct NFLTrendDetailSelection: Identifiable {
    var id: String { "\(team.teamAbbr)-\(kind.rawValue)" }
    let team: NFLTeamTrendRow
    let kind: NFLTrendKind
}

private struct NFLTrendGameDetailRow: Identifiable {
    var id: String { "\(date ?? "")-\(opponent)-\(result)-\(lineText)" }
    let date: String?
    let opponent: String
    let locationMarker: String
    let lineText: String
    let result: String
    let margin: Double?
}

private enum NFLTrendKind: String {
    case spread
    case total
    case teamTotal
    case moneyline
    case h1Spread
    case h1Total

    var title: String {
        switch self {
        case .spread: return "ATS Trend"
        case .total: return "O/U Trend"
        case .teamTotal: return "Team Total Trend"
        case .moneyline: return "Moneyline Trend"
        case .h1Spread: return "1H ATS Trend"
        case .h1Total: return "1H O/U Trend"
        }
    }

    var lineHeader: String {
        switch self {
        case .moneyline: return "Line"
        case .teamTotal: return "TT"
        case .h1Spread: return "1H Spr"
        case .h1Total: return "1H Tot"
        case .spread: return "Spread"
        case .total: return "Total"
        }
    }

    var resultHeader: String {
        switch self {
        case .total, .h1Total: return "O/U"
        case .teamTotal: return "TT"
        case .moneyline: return "SU"
        default: return "ATS"
        }
    }

    var marginHeader: String {
        switch self {
        case .spread, .h1Spread: return "Cover +/-"
        case .total, .h1Total: return "O/U +/-"
        case .teamTotal: return "TT +/-"
        case .moneyline: return "Margin"
        }
    }
}

private struct NFLFlexibleStringList: Decodable, Sendable {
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

private struct NFLFlowLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private extension NFLGameBottomSheet {
    var unlocked: Bool { !access.isLoading && access.hasAccess(to: .standard) }
    var consensus: GameAgentConsensus? {
        guard !access.isLoading, !access.isTierRestricted(.pro) else { return nil }
        return crowdStore?.consensus(for: .nfl, gameId: GameConsensusKey.nfl(game))
    }

    // Inactive cards still carry a forecast. Orient them to the model side
    // without turning them into recommended plays or reusing the other side's book.
    func projectionRows(_ source: [NFLSlatePickRow]) -> [NFLSlatePickRow] {
        var result = source
        let score = game.predictedScore
        func fill(_ id: Int, _ key: String, model: Double?, line: Double?, home: Bool? = nil) {
            let existing = result.firstIndex { p in
                guard p.cardGroup == key else { return false }
                guard let home else { return true }
                return pickAbbrev(for: p) == (home ? homeAbbr : awayAbbr)
            }
            let row = existing.map { result[$0] }
            if let row, tier(row) > 0, projectionValue(for: row) != nil { return }
            let half = key.hasPrefix("h1_")
            let ml = key == "moneyline" || key == "h1_ml"
            let spread = key == "spread" || key == "h1_spread"
            let originalHome = row.map { p in
                pickAbbrev(for: p).map { $0 == homeAbbr } ?? (p.pickSide?.uppercased() != "AWAY")
            } ?? true
            let reported = row.flatMap(projectionValue(for:))
            guard var value = reported ?? model, value.isFinite else { return }
            var market = line
            var team: String?
            var side: String?
            var price: Double?
            if spread || ml {
                if reported != nil && !originalHome { value = ml ? 1 - value : -value }
                var takeHome = true
                if ml {
                    guard (0...1).contains(value) else { return }
                    var h = (half ? game.h1MlHomeClose : game.fgMlHomeClose ?? game.homeMl).map(Double.init)
                    var a = (half ? game.h1MlAwayClose : game.fgMlAwayClose ?? game.awayMl).map(Double.init)
                    if let raw = row?.vegasPrice ?? row?.bestOdds, abs(raw) >= 100 {
                        if originalHome { h = raw } else { a = raw }
                    }
                    let homeEdge = h.flatMap(impliedChance).map { value - $0 }
                    let awayEdge = a.flatMap(impliedChance).map { 1 - value - $0 }
                    if let edge = homeEdge, edge > 0.0000001 { takeHome = true }
                    else if let edge = awayEdge, edge > 0.0000001 { takeHome = false }
                    else { takeHome = value >= 0.5 }
                    price = takeHome ? h : a
                    if !takeHome { value = 1 - value }
                } else {
                    if let raw = row?.vegasLine ?? (line == nil ? row?.bestLine : nil) { market = originalHome ? raw : -raw }
                    takeHome = value <= (market ?? 0)
                    if !takeHome { value = -value; market = market.map { -$0 } }
                }
                team = takeHome ? game.homeTeam : game.awayTeam
                side = takeHome ? "HOME" : "AWAY"
            } else {
                if let home { team = home ? game.homeTeam : game.awayTeam }
                market = market ?? row?.vegasLine ?? row?.bestLine
                if let market, abs(value - market) >= 0.0000001 { side = value > market ? "OVER" : "UNDER" }
            }
            let sameSide = row?.pickSide?.uppercased() == side || (row?.pickSide == nil && !spread && !ml && row?.pickLabel?.uppercased().contains(side ?? "NONE") == true)
            let projected = NFLSlatePickRow(projection: row?.id ?? id, group: key, side: side, team: team,
                model: value, line: market, price: price ?? (sameSide ? row?.vegasPrice : nil),
                original: sameSide ? row : nil)
            if let existing { result[existing] = projected } else { result.append(projected) }
        }
        fill(-1, "spread", model: game.fgPredMargin.map { -$0 } ?? game.fgPredSpread ?? score.map { $0.away - $0.home }, line: game.fgSpreadClose ?? game.homeSpread)
        fill(-2, "total", model: game.predTotal ?? score.map { $0.home + $0.away }, line: game.fgTotalClose ?? game.overLine)
        fill(-3, "moneyline", model: game.homeAwayMlProb, line: nil)
        fill(-4, "team_total", model: game.ttAwayPred ?? score?.away, line: game.ttAwayClose, home: false)
        fill(-5, "team_total", model: game.ttHomePred ?? score?.home, line: game.ttHomeClose, home: true)
        fill(-6, "h1_spread", model: game.h1PredMargin.map { -$0 }, line: game.h1SpreadClose)
        fill(-7, "h1_total", model: game.h1PredTotal, line: game.h1TotalClose)
        fill(-8, "h1_ml", model: game.h1HomeWinProb, line: nil)
        return result
    }

    func impliedChance(_ price: Double) -> Double? {
        guard price.isFinite, abs(price) >= 100 else { return nil }
        return price > 0 ? 100 / (100 + price) : -price / (100 - price)
    }

    func modelText(_ p: NFLSlatePickRow) -> String? {
        guard let v = projectionValue(for: p) else { return nil }
        if isMoneylineCard(p) { return rounded(100 * v) + "%" }
        if isSpreadCard(p) { return GameCardFormatting.formatSpread(v) }
        return rounded(v)
    }

    func leanLabel(_ p: NFLSlatePickRow) -> String? {
        guard let market = vegasValue(p), let model = projectionValue(for: p) else { return nil }
        if tier(p) > 0 { return ["", "Light lean", "Medium lean", "Heavy lean"][tier(p)] }
        if isMoneylineCard(p) {
            guard let implied = impliedChance(market) else { return nil }
            if abs(model - implied) < 0.0000001 { return "Even" }
            return model > implied ? "Slim lean" : "Win pick"
        }
        return abs(model - market) < 0.0000001 ? "Even" : "Slim lean"
    }


    func tier(_ p: NFLSlatePickRow) -> Int {
        guard p.displayOnly != true else { return 0 }
        if isMammothPick(p) { return 3 }
        guard p.hasPlay == true else { return 0 }
        switch p.conviction?.lowercased() {
        case "high": return 3
        case "med", "medium": return 2
        default: return 1
        }
    }

    func vegasValue(_ p: NFLSlatePickRow) -> Double? {
        if isMoneylineCard(p), let price = p.vegasPrice, price.isFinite, abs(price) >= 100 { return price }
        if isTeamTotalCard(p), let line = pickAbbrev(for: p) == homeAbbr ? game.ttHomeClose : game.ttAwayClose { return line }
        if !isMoneylineCard(p), let line = p.vegasLine, line.isFinite { return line }
        return marketValue(for: p)
    }

    @ViewBuilder func graph(_ p: NFLSlatePickRow) -> some View {
        if let m = vegasValue(p), let v = projectionValue(for: p) {
            let ml = isMoneylineCard(p)
            let spread = isSpreadCard(p)
            let home = pickAbbrev(for: p) == homeAbbr
            let sign = home ? -1.0 : 1.0
            let implied = m > 0 ? 10000 / (100 + m) : -100 * m / (100 - m)
            MatchupRail(market: ml ? implied : spread ? sign*m : m,
                        model: ml ? v*100 : spread ? sign*v : v, spread: spread, probability: ml,
                        away: game.awayTeam, home: game.homeTeam,
                        tint: spread && leanLabel(p) != "Even" ? (home ? homeColors.primary : awayColors.primary) : .mint)
        } else if projectionValue(for: p) == nil { edgeVisual(p) }
    }

    func marketLabel(_ p: NFLSlatePickRow) -> String {
        switch p.cardGroup {
        case "spread", "h1_spread": "Spread"
        case "moneyline", "h1_ml": "Moneyline"
        case "team_total": (pickAbbrev(for: p) ?? "Team") + " total"
        default: "Total"
        }
    }

    func pickName(_ p: NFLSlatePickRow, value: Double?, priceOnly: Bool = false, short: Bool = false) -> String {
        let name = short ? pickAbbrev(for: p) : p.pickTeam.map(teamNickname(for:))
        let number = formatPickLine(value, pick: p)
        if isMoneylineCard(p) {
            guard let value, !priceOnly else { return name ?? "Moneyline" }
            return (name ?? "") + " " + GameCardFormatting.formatMoneyline(Int(exactly: value))
        }
        if isSpreadCard(p) { return (name ?? "") + " " + number }
        let direction = shownDirection(for: p)?.capitalized ?? "Total"
        return direction + " " + number
    }

    func pickHelp(_ p: NFLSlatePickRow) -> MatchupInfo {
        let half = p.cardGroup?.hasPrefix("h1_") == true
        let title = (half ? "1st Half " : "") + marketLabel(p)
        let scope = half ? "at halftime" : "at the end of the game"
        let pick = pickName(p, value: vegasValue(p))
        let line = vegasValue(p)
        let model = projectionValue(for: p)
        let strength = "Reading the bars\nSlim, Light, Medium and Strong describe the distance from the market. Bars do not represent win probability."
        if isMoneylineCard(p) {
            let odds = line.flatMap(impliedChance).map { rounded($0 * 100) + "%" } ?? "unavailable"
            return MatchupInfo(title, "\(pick)\nThe chosen team must lead \(scope). The winning margin doesn’t matter.",
                "Reading the graph\nThe white marker is the break-even rate at the displayed price (\(odds)). WagerProof estimates \(modelText(p) ?? "—") for this side.", strength)
        }
        if isSpreadCard(p) {
            let side = p.pickTeam.map(teamNickname(for:)) ?? "The selected team"
            let condition: String
            if let line {
                condition = line > 0 ? "Add \(rounded(line)) points to the \(side) score." :
                    line < 0 ? "Subtract \(rounded(-line)) points from the \(side) score." : "Neither side receives points."
            } else { condition = "The spread is pending." }
            return MatchupInfo(title, "\(pick)\n\(condition) If the adjusted score leads \(scope), the pick covers. An adjusted tie is a push.",
                "Reading the graph\nThe center is a tie. Vegas and WagerProof show projected margins on the same scale. The colored segment connects their positions.", strength,
                "ATS record\nWins, losses and pushes against the spread. Cover % excludes pushes. W means a cover, L a miss and P a push. Tap either team for its games.")
        }
        let who = isTeamTotalCard(p) ? "Only \(p.pickTeam ?? "this team") points count" : "Add both teams’ scores"
        return MatchupInfo(title, "\(pick)\n\(who) \(scope). Over wins above the line, under wins below it and an exact match is a push.",
            "Reading the graph\nVegas sets the line at \(line.map(rounded) ?? "—"). WagerProof projects \(model.map(rounded) ?? "—") points.", strength,
            "Records and signals\nO means over, U under and P push. Over % excludes pushes. Supporting and opposing signals keep the line where they triggered. Tap one for the evidence.")
    }

    func leanStrength(_ p: NFLSlatePickRow) -> (String, Int)? {
        guard let market = vegasValue(p), let model = projectionValue(for: p) else { return nil }
        let gap: Double
        let levels: [Double]
        if isMoneylineCard(p) {
            guard let implied = impliedChance(market) else { return nil }
            gap = (model - implied) * 100
            if gap < -0.000001 { return ("Win pick", 0) }
            levels = [3, 5.5, 8]
        } else {
            gap = abs(market - model)
            levels = isSpreadCard(p) ? [1,3,5] : [3,5,7]
        }
        if gap < 0.000001 { return ("Even", 0) }
        let index = levels.filter { gap >= $0 }.count
        return (["Slim","Light","Medium","Strong"][index], index)
    }

    @ViewBuilder func strength(_ p: NFLSlatePickRow) -> some View {
        if let (label,n) = leanStrength(p) {
            HStack(spacing: 5) {
                if n > 0 || label == "Slim" {
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(1...3, id: \.self) { i in
                            Capsule().fill(i <= n ? mint : Color.secondary.opacity(0.32))
                                .frame(width: 3, height: CGFloat(3+i*4))
                                .overlay(alignment: .bottom) {
                                    if n == 0 && i == 1 { Capsule().fill(mint).frame(height: 4) }
                                }
                        }
                    }
                }
                Text(label).font(.system(size: 12, weight: .medium))
            }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel(label + " lean")
        }
    }

    func pickStrip(_ p: NFLSlatePickRow, compact: Bool) -> some View {
        let half = p.cardGroup?.hasPrefix("h1_") == true
        let price = vegasValue(p)
        return HStack(spacing: narrow ? 6 : 8) {
            if compact {
                Text(marketLabel(p)).font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(width: narrow ? 68 : 80, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    if half { Text("1st Half").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
                    Text(marketLabel(p)).matchupTitle()
                }.fixedSize()
            }
            if let team = p.pickTeam, shouldShowTeamHeader(for: p) {
                avatar(team, 28, checked: true)
            } else {
                Image(systemName: shownDirection(for: p) == nil ? "equal" : shownDirection(for: p) == "UNDER" ? "arrow.down" : "arrow.up")
                    .foregroundStyle(Color(hex: 0x91B6FC)).font(.system(size: 14, weight: .semibold))
                    .frame(width: 28, height: 28).background(.blue.opacity(0.16), in: Circle())
            }
            ViewThatFits(in: .horizontal) {
                Text(pickName(p, value: price)).fixedSize()
                Text(pickName(p, value: price, short: true)).lineLimit(1).minimumScaleFactor(0.71)
            }.matchupTitle()
            Spacer(minLength: 0)
            strength(p)
            if !compact { MatchupInfoButton(info: pickHelp(p)) }
        }.frame(minHeight: compact ? 48 : 49).contentShape(Rectangle())
    }

    @ViewBuilder func overview(_ proxy: ScrollViewProxy) -> some View {
        if unlocked && !full.isEmpty {
            VStack(spacing: 0) {
                widgetTitle(MatchupInfo("Recommended Plays",
                    "Reading a pick\nEach row shows the side favored by the model at the displayed line. Tap a row for the comparison. A check identifies the projected outright winner.",
                    "Reading the lean\nThe bars measure how far the projection is from the line. Slim means they are close. Even means they match. A win pick can be the most likely winner without a price advantage.",
                    "Market differences\nSpreads and totals compare points. Moneylines compare modeled win probability with the break-even rate.")).padding(.bottom, 9)
                ForEach(full.flatMap(\.picks)) { p in
                    pickStrip(p, compact: true).matchupSave(open: { jump(proxy, pickAnchor(p)) }) { savedPick(p) }
                }
            }.matchupWidget(top: shortScreen ? 34 : 42, bottom: shortScreen ? 24 : 32)
            publicScan(proxy)
            if let c = consensus, c.marketAgents > 0 { crowd(c).matchupAnchor("agreement", pinHeight) }
        }
    }

    func crowd(_ c: GameAgentConsensus) -> some View {
        let team = [game.awayTeam, game.homeTeam].first { name in
            [name, teamNickname(for: name), NFLTeamAssets.abbr(for: name)].contains { part in
                c.side.lowercased().hasPrefix(part.lowercased() + " ") || c.side.lowercased() == part.lowercased()
            }
        }
        let label = team.map { c.side.replacingOccurrences(of: $0, with: teamNickname(for: $0), options: .caseInsensitive) } ?? c.side
        return VStack(spacing: 15) {
            HStack(spacing: 10) {
                Text("Agents agree on").matchupTitle().fixedSize()
                if let team { avatar(team, 28, checked: true) }
                Text(label).matchupTitle().lineLimit(2).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                MatchupInfoButton(info: MatchupInfo("Agent Agreement",
                    "\(c.sideAgents) of \(c.marketAgents) chose \(label)\nOnly agents who picked this market count toward its percentage. \(c.agents) agents made a pick on the game across all markets.",
                    "Reading the stack\nThe additional count includes agreeing agents beyond the visible faces. Agreement measures how often they chose the same selection, not its chance of winning."))
            }
            Button { showAgents = true } label: {
                HStack(spacing: 10) {
                    MatchupAgentStack(avatars: Array(c.avatars.prefix(min(5,c.sideAgents))))
                    if c.sideAgents > min(5,c.avatars.count) {
                        Text("+\(c.sideAgents - min(5,c.avatars.count))").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if c.verdict != .tooFew {
                        Text("\(c.agreementPercent)%").font(.system(size: 21, weight: .bold))
                            .foregroundStyle(c.agreementPercent >= 70 ? mint : .orange)
                    }
                    Text("\(c.sideAgents)/\(c.marketAgents)").font(.system(size: 14)).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.matchupWidget(top: 42, bottom: 46)
    }

    private var teamInk: (away: Color, home: Color) {
        MatchupTeamInk.pair(away: awayColors, home: homeColors, dark: colorScheme == .dark)
    }
    var awayInk: Color { teamInk.away }
    var homeInk: Color { teamInk.home }

    func split(_ a: String?, _ b: String?) -> Double? {
        splitPercent(a) ?? splitPercent(b).map { 100 - $0 }
    }

    @ViewBuilder func publicScan(_ proxy: ScrollViewProxy) -> some View {
        let bets = split(game.awaySpreadBets, game.homeSpreadBets)
        let money = split(game.awaySpreadHandle, game.homeSpreadHandle)
        if let fraction = bets ?? money {
            let away = fraction > 50
            let team = away ? game.awayTeam : game.homeTeam
            let line = away ? game.awaySpread ?? game.fgSpreadClose.map { -$0 } : game.homeSpread ?? game.fgSpreadClose
            let value = line.map { " " + GameCardFormatting.formatSpread($0) } ?? ""
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("Public spread bets").matchupTitle().fixedSize()
                    if fraction != 50 {
                        avatar(team, 28, checked: true)
                        ViewThatFits(in: .horizontal) {
                            Text(teamNickname(for: team) + value).fixedSize()
                            Text((away ? awayAbbr : homeAbbr) + value).lineLimit(1).minimumScaleFactor(0.75)
                        }.matchupTitle()
                    }
                    Spacer(minLength: 0)
                    MatchupInfoButton(info: publicGuide)
                }
                Button { publicMarket = 0; jump(proxy, "public") } label: {
                    HStack(spacing: 0) {
                        if let bets { pie("Tickets", bets) }
                        if money != nil && bets != nil { Divider().frame(height: 46) }
                        if let money { pie("Money", money) }
                    }.padding(.vertical, 16)
                }.buttonStyle(.plain)
                Button { jump(proxy, "movement") } label: { movement(0, mini: true) }.buttonStyle(.plain)
            }.matchupWidget(top: shortScreen ? 32 : 42, bottom: shortScreen ? 30 : 38)
        }
    }

    func pie(_ title: String, _ fraction: Double) -> some View {
        let share = Int(fraction.rounded())
        let size: CGFloat = narrow ? 44 : 49
        let angle = (fraction + (fraction < 50 ? 100 : 0)) * Double.pi / 100
        return HStack(spacing: 10) {
            Circle().fill(homeInk).overlay {
                Circle().trim(from: 0, to: fraction/100).stroke(awayInk, lineWidth: size/2).padding(size/4).rotationEffect(.degrees(-90))
                if share != 50 {
                    avatar(share > 50 ? game.awayTeam : game.homeTeam, size * 0.48)
                        .offset(x: sin(angle) * size * 0.24, y: -cos(angle) * size * 0.24)
                }
            }.frame(width: size, height: size)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) { Text("\(share)%").foregroundStyle(awayInk); Text("\(100-share)%").foregroundStyle(homeInk) }
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }.frame(maxWidth: .infinity).accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(awayAbbr) \(share) percent, \(homeAbbr) \(100-share) percent")
    }
}

private extension View {
    func matchupWidget(top: CGFloat = 38, bottom: CGFloat = 44) -> some View {
        matchupSurface(top: top, bottom: bottom)
    }

    func matchupAnchor(_ key: String, _ height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: height).allowsHitTesting(false).id("detail-" + key)
            self
        }.padding(.top, -height)
    }
}
