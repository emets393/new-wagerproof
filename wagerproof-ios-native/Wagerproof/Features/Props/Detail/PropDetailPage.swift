import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// Football and baseball stack the markets, while the live boards replace
/// their content on selection. Both keep the active market in the compact row.
struct PropMarketOption: Identifiable {
    let id: String
    let label: String
    var enabled = true
}

struct PropDetailPage<Portrait: View, Content: View>: View {
    let name: String
    let subtitle: String
    let team: Color
    let opponent: Color
    let markets: [PropMarketOption]
    @Binding var selected: String
    var stacked = false
    var bottom: CGFloat = 44
    var onScroll: () -> Void = {}
    @ViewBuilder var portrait: (CGFloat) -> Portrait
    @ViewBuilder var content: (String) -> Content

    @State private var collapse = MatchupCollapse()
    @State private var jumping = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var viewport

    private var active: PropMarketOption? { markets.first { $0.id == selected } ?? markets.first }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 580 && geo.size.width < 760 && geo.size.height > geo.size.width
            let layout = MatchupBarLayout(height: wide ? 74 : max(64, geo.safeAreaInsets.top + 54),
                                          leading: 72, trailing: wide ? 212 : 16, goBack: { dismiss() })
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        header(reader)
                            .padding(.top, layout.height + 2)
                            .expandedMatchup(collapse, height: layout.height)
                            .id("prop-top")
                        if stacked {
                            ForEach(markets) { market in
                                content(market.id)
                                    .onGeometryChange(for: Bool.self) { proxy in
                                        let rect = proxy.frame(in: .named(viewport))
                                        let y = layout.height + 28
                                        return rect.minY <= y && rect.maxY > y
                                    } action: { visible in
                                        if visible && !jumping { selected = market.id }
                                    }
                                    .padding(.top, layout.height)
                                    .id(market.id)
                                    .padding(.top, -layout.height)
                            }
                        } else {
                            content(selected)
                        }
                    }
                    .padding(.horizontal, 20)
                    .frame(maxWidth: 570)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, bottom + geo.safeAreaInsets.bottom)
                }
                #if DEBUG
                .task {
                    if ScreenshotHarness.isActive, UserDefaults.standard.bool(forKey: "propJumpQA"), let last = markets.last {
                        try? await Task.sleep(for: .seconds(1.8))
                        select(last.id, reader)
                    }
                }
                #endif
                .coordinateSpace(name: viewport)
                .scrollIndicators(.hidden)
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { jumping = false; onScroll() }
                    if phase == .idle { jumping = false }
                }
                .compactMatchup(collapse, height: layout.height) { compact(reader) }
                .environment(\.matchupBar, layout)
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
        .toolbar(.hidden, for: .navigationBar, .tabBar)
    }

    private func select(_ id: String, _ reader: ScrollViewProxy) {
        selected = id
        jumping = true
        withAnimation(reduced ? nil : .smooth(duration: 0.3)) {
            reader.scrollTo(stacked ? id : "prop-top", anchor: .top)
        } completion: { jumping = false }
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
                                .buttonStyle(.plain).disabled(!option.enabled)
                                .accessibilityAddTraits(current ? .isSelected : [])
                                .id(option.id)
                            }
                        }
                    }.onChange(of: selected, initial: true) { _, key in chips.scrollTo(key, anchor: .center) }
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
            if let active {
                Menu {
                    ForEach(markets) { option in
                        Button(option.label) { select(option.id, reader) }.disabled(!option.enabled)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(active.label).lineLimit(1).minimumScaleFactor(0.75)
                        if markets.count > 1 { Image(systemName: "chevron.down") }
                    }.font(.caption.bold()).frame(minHeight: 44)
                }.tint(.primary).disabled(markets.count < 2)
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
    let line: Double?
    let over: Int?
    let under: Int?
    var lean: WatchlistPick.Side? = nil
    var overBook: String? = nil
    var underBook: String? = nil
    @Environment(HomeFeedStore.self) private var feed: HomeFeedStore?

    private var touchdown: Bool { market == "player_anytime_td" }

    private var game: HomePick? {
        let day = HomeFeedFormat.instant(time).map(HomeFeedFormat.dateKey) ?? String(date.prefix(10))
        return feed?.picks.first { row in
            guard row.sport == sport else { return false }
            if row.gameId == gameID { return true }
            guard sport != .mlb, row.dateKey == day else { return false }
            return Set([row.away.abbr, row.home.abbr]) == Set([team, opponent])
        }
    }

    var body: some View {
        let match = game
        let row = match.flatMap { game in
            feed?.picks.first { pick in
                pick.gameKey == game.gameKey && pick.prop?.playerId == playerID && pick.prop?.marketKey == market
                    && (touchdown || pick.line == line)
            }
        }
        let side = lean ?? row.flatMap { WatchlistPick.Side(rawValue: $0.side.rawValue) }
        let direction = side == .over || side == .under ? side : nil
        let value = touchdown ? "" : line.map(HomeFeedFormat.number) ?? ""
        let pick = direction.map { title($0) } ?? ""
        let heading = [label, pick, value].filter { !$0.isEmpty }.joined(separator: " ")
        PropSection(title: heading, help: "The line is the threshold for this player’s stat. Double-tap a price to save that side and line to your wishlist. A dash means no price is available. Check the current number at your book.") {
            if line != nil || (touchdown && (over != nil || under != nil)) {
                HStack(spacing: 10) {
                    price(.over, over, match, direction)
                    if !touchdown || under != nil { price(.under, under, match, direction) }
                }
            } else {
                Text("No line posted").font(.subheadline).foregroundStyle(.secondary)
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

    private func price(_ side: WatchlistPick.Side, _ odds: Int?, _ game: HomePick?, _ direction: WatchlistPick.Side?) -> some View {
        HStack(spacing: 6) {
            if let book = side == .over ? overBook : underBook {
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
        .matchupSave {
            .playerProp(sport: sport, gameID: gameID, matchup: "\(team) vs \(opponent)", date: date, time: time,
                        player: player, market: market, label: label, side: side, line: line, odds: odds, game: game)
        }
    }
}
