import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

extension EnvironmentValues {
    @Entry var propDetailBack: (@MainActor () -> Void)?
}

/// Stable target identity for the feed, compact menu and Duo index.
struct PropMarketOption: Identifiable {
    let id: String
    let label: String
}

struct PropDetailPage<Portrait: View, Content: View>: View {
    let name: String
    let subtitle: String
    let team: Color
    let opponent: Color
    let markets: [PropMarketOption]
    @Binding var selected: String
    var bottom: CGFloat = 44
    @ViewBuilder var portrait: (CGFloat) -> Portrait
    @ViewBuilder var content: (String) -> Content

    @State private var collapse = MatchupCollapse()
    @State private var jumping = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.propDetailBack) private var backAction
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isFeatureGatePreview) private var lockedPreview
    @Namespace private var viewport

    private var active: PropMarketOption? { markets.first { $0.id == selected } ?? markets.first }

    private var goBack: (@MainActor () -> Void)? {
        if lockedPreview { return nil }
        return backAction ?? { dismiss() }
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 580 && geo.size.width < 760 && geo.size.height > geo.size.width
            let layout = MatchupBarLayout(height: wide ? 74 : max(64, geo.safeAreaInsets.top + 54),
                                          leading: 72, trailing: wide ? 212 : 16, goBack: goBack)
            ScrollViewReader { reader in
                ScrollView {
                    // Measure just the summary cards for accurate jump targets.
                    // Detailed research is built on demand in each sheet.
                    VStack(alignment: .leading, spacing: 0) {
                        header(reader)
                            .padding(.top, layout.height + 2)
                            .expandedMatchup(collapse, height: layout.height)
                            .padding(.top, -layout.height)
                            .id("prop-top")
                        ForEach(Array(markets.enumerated()), id: \.element.id) { i, market in
                            let available = geo.size.height + geo.safeAreaInsets.bottom - layout.height
                            let entry = focus(i, available)
                            let exit = focus(i + 1, available)
                            let tail = max(0, available - entry + 16)
                            content(market.id)
                                .frame(minHeight: markets.count > 1 && i == markets.count - 1 ? tail : nil, alignment: .top)
                                .onGeometryChange(for: Bool.self) { proxy in
                                    let rect = proxy.frame(in: .named(viewport))
                                    return rect.minY <= layout.height + entry && rect.maxY > layout.height + exit
                                } action: { visible in
                                    if visible && !jumping { selected = market.id }
                                }
                                .id(market.id)
                        }
                    }
                    .padding(.horizontal, 20)
                    .frame(maxWidth: 570)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, bottom + geo.safeAreaInsets.bottom)
                }
                #if DEBUG
                .task(id: markets.map(\.id)) {
                    guard ScreenshotHarness.isActive, UserDefaults.standard.bool(forKey: "propJumpQA"),
                          let target = markets.last else { return }
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    if UserDefaults.standard.bool(forKey: "propScrollQA") {
                        // Exercise the viewport observer independently of index selection.
                        withAnimation(.linear(duration: 0.8)) { reader.scrollTo(target.id, anchor: .top) }
                    } else {
                        select(target.id, reader)
                    }
                }
                #endif
                .contentMargins(.top, layout.height, for: .scrollContent)
                .coordinateSpace(name: viewport)
                .scrollIndicators(.hidden)
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { jumping = false }
                }
                .compactMatchup(collapse, height: layout.height) { compact(reader) }
                .environment(\.matchupBar, layout)
                .marketToolbar(MarketIndex(markets: lockedPreview ? [] : markets, selected: selected) { select($0, reader) },
                               wide: wide, width: geo.size.width)
                .ignoresSafeArea(edges: .vertical)
            }
        }
        .background {
            ZStack {
                Color.appSurface
                TeamAuraBackground(awayColor: team, homeColor: opponent, progress: 0, showBase: false)
                    .opacity(0.66)
                    .mask(alignment: .top) {
                        LinearGradient(colors: [.black, .black.opacity(0.85), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 390)
                    }
            }.ignoresSafeArea()
        }
        // The locked preview blocks touches and accessibility inside the page.
        // Leave navigation (including a sheet's Close item) outside that overlay.
        .toolbar(lockedPreview ? .visible : .hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
    }

    // Use shared boundaries between adjacent cards. Let the reading point
    // move down the screen near the end, so the last market can be selected
    // without scrolling a screenful of blank space underneath it.
    private func focus(_ boundary: Int, _ available: CGFloat) -> CGFloat {
        let start = min(180, available * 0.32)
        let step = CGFloat(max(0, min(markets.count - 2, boundary - 1)))
        return min(available * 0.66, start + step * 100)
    }

    private func select(_ id: String, _ reader: ScrollViewProxy) {
        selected = id
        jumping = true
        withAnimation(reduced ? nil : .smooth(duration: 0.3)) {
            let position = CGFloat(markets.firstIndex { $0.id == id } ?? 0) / CGFloat(max(1, markets.count - 1))
            reader.scrollTo(id, anchor: UnitPoint(x: 0.5, y: position * 0.42))
        } completion: {
            if selected == id { jumping = false }
        }
    }

    private func header(_ reader: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                portrait(58).padding(3).teamGlassDisc(primary: team, secondary: opponent)
                VStack(alignment: .leading, spacing: 5) {
                    Text(name).font(.system(size: 26, weight: .bold)).tracking(-0.7)
                        .lineLimit(2).minimumScaleFactor(0.8)
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if markets.count > 1 {
                MarketChips {
                    ScrollViewReader { chips in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(markets) { option in
                                    let current = option.id == selected
                                    Button { select(option.id, reader) } label: {
                                        Text(option.label).font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 14).frame(minHeight: 36)
                                            .foregroundStyle(current ? Color.appSurface : Color.primary)
                                            .background(current ? Color.primary : Color.primary.opacity(0.09), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(current ? .isSelected : [])
                                    .id("chip-\(option.id)")
                                }
                            }
                        }.onChange(of: selected, initial: true) { _, key in chips.scrollTo("chip-\(key)", anchor: .center) }
                    }
                }
            }
        }.padding(.bottom, 6)
    }

    private func compact(_ reader: ScrollViewProxy) -> some View {
        HStack(spacing: 8) {
            Button { withAnimation(reduced ? nil : .smooth) { reader.scrollTo("prop-top", anchor: .top) } } label: {
                HStack(spacing: 8) {
                    portrait(32)
                    Text(name).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                }
            }.buttonStyle(.plain).accessibilityHint("Back to top")
            Spacer(minLength: 0)
            if let active, markets.count == 1 {
                Text(active.label).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
            } else if let active {
                Menu {
                    ForEach(markets) { option in
                        Button(option.label) { select(option.id, reader) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(active.label).lineLimit(1).minimumScaleFactor(0.75)
                        if markets.count > 1 { Image(systemName: "chevron.down") }
                    }.font(.caption.bold()).frame(minHeight: 44)
                }.tint(.primary)
            }
        }
    }
}

struct PropSection<Content: View>: View {
    let title: String
    let help: String
    var headline: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(title).matchupTitle()
                Spacer(minLength: 0)
                MatchupInfoButton(info: MatchupInfo(title, help))
            }
            if let headline, !headline.isEmpty {
                Text(headline).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }.matchupSurface(top: 30, bottom: 22)
    }
}

/// The two targets are deliberately separate. Research and prices can be
/// available even when there is no directional call on a market.
struct PropPrices: View {
    let sport: GamesStore.Sport
    let player: String
    let playerID: String
    let gameID: String
    let team: String
    let opponent: String
    let date: String
    let time: String?
    let market: String
    let label: String
    let postedLine: Double?
    let adjustment: PropLineAdjustment?
    let scrubber: PropLineScrubber
    private var line: Double? { adjustment?.line ?? postedLine }
    let over: Int?
    let under: Int?
    var lean: WatchlistPick.Side? = nil
    var overBook: String? = nil
    var underBook: String? = nil
    @Environment(HomeFeedStore.self) private var feed: HomeFeedStore?

    private var touchdown: Bool { market == "player_anytime_td" }

    var body: some View {
        let match = feed?.propGame(sport, id: gameID, team: team, opponent: opponent, date: date, time: time)
        let row = adjustment?.isPreview == true ? nil : match.flatMap { game in
            feed?.picks.first { pick in
                pick.gameKey == game.gameKey && pick.prop?.playerId == playerID && pick.prop?.marketKey == market
                    && (touchdown || pick.line == line)
            }
        }
        let side = (adjustment == nil ? lean : nil) ?? row.flatMap { WatchlistPick.Side(rawValue: $0.side.rawValue) }
        let direction = side == .over || side == .under ? side : nil
        let value = touchdown ? "" : line.map(HomeFeedFormat.number) ?? ""
        let pick = direction.map { title($0) } ?? ""
        let heading = [label, pick, value].filter { !$0.isEmpty }.joined(separator: " ")
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(heading).matchupTitle()
                Spacer(minLength: 0)
                MatchupInfoButton(info: MatchupInfo(heading, "Double-tap a price to save that side and line to your wishlist. The bars run from oldest to newest against this line. Green is above, red is below, and ties are excluded from the over rate. A dash means no price is available." + (touchdown ? "" : " Adjust the line to test recent results. What-if lines have no available odds and can’t be saved. Tap the reset arrow to return to the original line.")))
            }
            if adjustment?.isPreview == true {
                HStack {
                    Label("What if", systemImage: "slider.horizontal.3").font(.subheadline.bold())
                    Spacer()
                    Text("No odds available").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).frame(minHeight: 48)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
            } else if line != nil || (touchdown && (over != nil || under != nil)) {
                HStack(spacing: 10) {
                    price(.over, over, match, direction)
                    if !touchdown || under != nil { price(.under, under, match, direction) }
                }
            } else {
                Text("No line posted").font(.subheadline).foregroundStyle(.secondary)
            }
            // Keep the slider under the finger when attribution changes.
            if scrubber.scale.lines.count > 1 {
                scrubber.padding(.vertical, -5)
            }
            if let row, !row.agents.isEmpty, row.side == .over || row.side == .under {
                HStack {
                    Text("Agents on \(title(row.side == .over ? .over : .under))").font(.subheadline.bold())
                    Spacer()
                    MatchupAgentStack(avatars: row.agents.prefix(5).map {
                        ConsensusAvatar(avatarId: $0.id, name: $0.name, spriteIndexOverride: $0.spriteIndex, color: $0.color)
                    })
                    if row.agents.count > 5 { Text("+\(row.agents.count - 5)").foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func title(_ side: WatchlistPick.Side) -> String {
        if touchdown { return side == .over ? "Yes" : "No" }
        return side == .over ? "Over" : "Under"
    }

    @ViewBuilder
    private func price(_ side: WatchlistPick.Side, _ postedOdds: Int?, _ game: HomeFeedBuilder.PropGame?, _ direction: WatchlistPick.Side?) -> some View {
        let price = side == .over ? adjustment?.over : adjustment?.under
        let odds = adjustment == nil ? postedOdds : price?.odds
        let book = adjustment == nil ? (side == .over ? overBook : underBook) : price?.book
        let tile = HStack(spacing: 6) {
            if let book {
                SportsbookLogoView(logoURL: nil, bookKey: book, bookName: book, style: .compact)
                    .frame(width: 18, height: 18)
            }
            Text(title(side))
            Spacer(minLength: 0)
            Text(WatchlistPick.valid(odds).map { $0 > 0 ? "+\($0)" : String($0) } ?? "—").monospacedDigit()
        }
        .font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.72)
        .foregroundStyle(side == direction ? Color.appWin : Color.primary)
        .padding(.horizontal, 14).frame(minHeight: 48)
        .background((side == direction ? Color.appWin : Color.primary).opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
        if adjustment != nil && odds == nil {
            tile.opacity(0.6)
        } else {
            tile.matchupSave {
                .playerProp(sport: sport, gameID: gameID, matchup: "\(team) vs \(opponent)", date: date, time: time,
                            player: player, market: market, label: label, side: side, line: line, odds: odds, game: game)
            }
        }
    }
}

private struct MarketIndex: View {
    let markets: [PropMarketOption]
    let selected: String
    let select: (String) -> Void

    private var current: Int { markets.firstIndex { $0.id == selected } ?? 0 }

    var body: some View {
        VStack(spacing: 3) {
            Text("\(current + 1)/\(markets.count)")
                .font(.caption2.monospacedDigit().bold()).foregroundStyle(.secondary)
                .padding(.vertical, 6)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(markets) { option in
                            let active = option.id == selected
                            Button { select(option.id) } label: {
                                Text(option.shortLabel)
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .lineLimit(1).minimumScaleFactor(0.72)
                                    .foregroundStyle(active ? Color.black : Color.primary)
                                    .frame(width: 40, height: 34)
                                    .background(active ? Color.appWin : .clear, in: Capsule())
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.label)
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .id(option.id)
                        }
                    }
                }
                .frame(width: 44, height: CGFloat(min(5, markets.count)) * 44)
                .onChange(of: selected, initial: true) { _, id in
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }.padding(.bottom, 4)
    }
}

private extension PropMarketOption {
    var shortLabel: String {
        let key = id.split(separator: "|").last.map(String.init) ?? id
        switch key {
        case "player_points": return "PTS"
        case "player_rebounds": return "REB"
        case "player_assists": return "AST"
        case "player_threes": return "3PM"
        case "player_steals": return "STL"
        case "player_blocks": return "BLK"
        case "player_turnovers": return "TOV"
        case "player_points_rebounds_assists": return "PRA"
        case "player_points_rebounds": return "P+R"
        case "player_points_assists": return "P+A"
        case "player_rebounds_assists": return "R+A"
        default:
            let code = key.hasPrefix("player_") ? NFLPlayerProps.marketAbbr(key) : MLBPlayerProps.marketAbbr(key)
            if !code.isEmpty && code.count <= 4 { return code }
            let words = label.split(separator: " ").filter { $0 != "+" }
            return (words.count == 1 ? String(label.prefix(4)) : String(words.compactMap(\.first).prefix(4))).uppercased()
        }
    }
}

private extension EnvironmentValues {
    @Entry var hasMarketIndex = false
}

private struct MarketChips<Content: View>: View {
    @Environment(\.hasMarketIndex) private var indexed
    @ViewBuilder var content: () -> Content
    var body: some View {
        if !indexed { content() }
    }
}

@available(iOS 27.1, *)
private struct VerticalMarketToolbar: ViewModifier {
    // iOS 26.4 SDK has no toolbarVerticalEdge; runtime already skips this
    // modifier below iOS 27.1, so treat the vertical rail as inactive.
    private var edge: VerticalEdge? { nil }
    let index: MarketIndex
    let wide: Bool
    let width: CGFloat

    func body(content: Content) -> some View {
        let multiple = index.markets.count > 1
        let vertical = edge != nil && multiple
        let side = wide && multiple && !vertical && UIDevice.current.userInterfaceIdiom == .phone
        content
            .environment(\.hasMarketIndex, vertical || side)
            .padding(.horizontal, side ? max(0, 64 - (width - 570) / 2) : 0)
            .overlay(alignment: .trailing) {
                if side {
                    index.glassEffect(.regular, in: Capsule()).padding(.trailing, 10)
                }
            }
            .toolbar {
                if vertical {
                    ToolbarItem(placement: .bottomBar) { index }
                }
            }
    }
}

private extension View {
    @ViewBuilder func marketToolbar(_ index: MarketIndex, wide: Bool, width: CGFloat) -> some View {
        if #available(iOS 27.1, *) {
            modifier(VerticalMarketToolbar(index: index, wide: wide, width: width))
        } else {
            self
        }
    }
}

/// Keep the market, price targets and last ten in the feed. Build the full
/// analysis on demand. Source signals stay anchored to their published line
/// unless a market can recompute its full research for an alternate offer.
struct PropMarketWidget<Offer: View, Analysis: View>: View {
    let label: String
    let values: [Double] // oldest first
    let threshold: Double?
    var projection: NFLPropProjection?
    var signals = 0
    var isTouchdown = false
    var canAdjust = true
    var overs: [PropLinePrice] = []
    var unders: [PropLinePrice] = []
    var analyzesAlternates = false
    @ViewBuilder var offer: (PropLineAdjustment?, PropLineScrubber) -> Offer
    @ViewBuilder var analysis: (Double?) -> Analysis
    @State private var showingAnalysis = false
    @State private var selectedLine: Double?

    var body: some View {
        let recent = Array(values.suffix(10))
        let scale = PropLineScale(base: canAdjust && !isTouchdown ? threshold : nil,
                                  recent: recent, overs: overs, unders: unders)
        let adjustment = scale.adjustment(at: selectedLine)
        let alternate = analyzesAlternates && adjustment?.isPreview == false ? adjustment?.line : nil
        let reference = adjustment == nil ? nil : (alternate ?? threshold).map(HomeFeedFormat.number)
        VStack(alignment: .leading, spacing: 14) {
            offer(adjustment, PropLineScrubber(label: label, scale: scale, selection: $selectedLine))
            if !recent.isEmpty {
                MarketFormChart(values: recent, line: adjustment?.line ?? threshold, isTouchdown: isTouchdown)
            }
            Divider()
            HStack(spacing: 8) {
                if let projection, projection.isModel, adjustment == nil {
                    HStack(spacing: 5) {
                        MatchupMarkerLabel(model: true)
                        switch projection {
                        case .point(let value, _, _): Text(HomeFeedFormat.number(value))
                        case .rate(let rate, _, _): Text(rate.formatted(.percent.precision(.fractionLength(0))))
                        }
                    }.font(.caption.bold())
                } else if signals > 0 && adjustment == nil {
                    Label(signals == 1 ? "1 signal" : "\(signals) signals", systemImage: "waveform.path.ecg")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                } else if !recent.isEmpty && !isTouchdown {
                    Text("Avg \(HomeFeedFormat.number(recent.reduce(0, +) / Double(recent.count)))")
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button { showingAnalysis = true } label: {
                    HStack(spacing: 5) {
                        Text(reference.map { "Analysis · \($0)" } ?? "Analysis").font(.subheadline.bold())
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View \(label) analysis")
            }
            .padding(.vertical, -10)
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 15)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.primary.opacity(0.035))
                .padding(.horizontal, -9).padding(.top, -19)
        }
        .matchupSurface(top: 32, bottom: 5)
        .onChange(of: scale.lines) { _, _ in
            if adjustment == nil { selectedLine = nil }
        }
        .onChange(of: threshold) { _, _ in selectedLine = nil }
        .sheet(isPresented: $showingAnalysis) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { analysis(alternate) }
                        .padding(.horizontal, 20).frame(maxWidth: 570)
                        .frame(maxWidth: .infinity)
                }
                .background(Color.appSurface)
                .navigationTitle(reference.map { "\(label) · \($0)" } ?? label)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showingAnalysis = false }
                    }
                }
            }
            .presentationDragIndicator(.visible)
        }
    }
}

private struct MarketFormChart: View {
    let values: [Double]
    let line: Double?
    let isTouchdown: Bool

    private func color(_ value: Double) -> Color {
        guard let line, line != value else { return .secondary }
        return value > line ? Color.appWin : Color.appLoss
    }

    var body: some View {
        let peak = max(1, values.max() ?? 0, line ?? 0)
        VStack(spacing: 8) {
            HStack {
                Text("Last \(values.count)").foregroundStyle(.secondary)
                Spacer()
                if let line {
                    let over = values.filter { $0 > line }.count
                    let graded = values.filter { $0 != line }.count
                    if graded > 0 {
                        Text("\(over)/\(graded) " + (isTouchdown ? "scored" : "over")).monospacedDigit()
                    }
                }
            }.font(.caption.weight(.semibold))
            VStack(spacing: 4) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(values.indices, id: \.self) { i in
                        let value = values[i]
                        RoundedRectangle(cornerRadius: 3)
                            .fill(color(value).opacity(0.86))
                            .frame(maxWidth: 20).frame(height: max(2, 48 * value / peak))
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 48, alignment: .bottom)
                .overlay(alignment: .bottom) {
                    if let line, line > 0 {
                        GeometryReader { proxy in
                            let y = proxy.size.height * (1 - line / peak)
                            Path { path in
                                path.move(to: CGPoint(x: 0, y: y))
                                path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                            }
                            .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        }
                    }
                }
                HStack(spacing: 3) {
                    ForEach(values.indices, id: \.self) { i in
                        Text(HomeFeedFormat.number(values[i]))
                            .font(.caption2.weight(.semibold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Oldest to newest")
            .accessibilityValue(values.map(HomeFeedFormat.number).joined(separator: ", "))
        }
    }
}
