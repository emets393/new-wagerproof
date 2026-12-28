import SwiftUI
import WagerproofDesign
import WagerproofModels


struct MatchupRail: View {
    let market: Double
    let model: Double
    let spread: Bool
    let probability: Bool
    let away: String
    let home: String
    let tint: Color

    private func caption(_ value: Double) -> String {
        if probability { return value.formatted(.number.precision(.fractionLength(0...1))) + "%" }
        if !spread { return value.formatted(.number.precision(.fractionLength(0...1))) }
        if value == 0 { return "Tie" }
        return NFLTeamAssets.abbr(for: value > 0 ? home : away) + " by " + abs(value).formatted(.number.precision(.fractionLength(0...1)))
    }

    private func marker(_ value: Double, wp: Bool) -> some View {
        VStack(spacing: 4) {
            MatchupMarkerLabel(model: wp).font(.caption.weight(.medium))
            HStack(spacing: 4) {
                if spread && value != 0 {
                    let team = value > 0 ? home : away
                    GameCardTeamAvatar(teamName: team, sport: "nfl", size: 20, colors: NFLTeamColors.colorPair(for: team))
                }
                Text(caption(value)).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
        }.foregroundStyle(wp ? Color(hex: 0x6CE5AC) : Color.primary)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let mid = spread ? 0.0 : probability ? 50.0 : ((market + model) / 10).rounded() * 5
            let distance = max(abs(market-mid), abs(model-mid))
            let radius = spread ? max(6, ceil(distance + 2)) : probability ? (distance > 30 ? 50.0 : 30.0) : max(10, ceil((distance + 1)/5)*5)
            let x = width * (0.5 + (market-mid)/(2*radius))
            let y = width * (0.5 + (model-mid)/(2*radius))
            let half = min(75.0, width * 0.24)
            let center = min(width - 2*half, max(2*half, (x+y)/2))
            let left = max(half, min(min(x,y), center-half))
            let right = min(width-half, max(max(x,y), center+half))
            ZStack(alignment: .topLeading) {
                marker(market, wp: false).frame(width: half * 2).position(x: x <= y ? left : right, y: 22)
                marker(model, wp: true).frame(width: half * 2).position(x: x <= y ? right : left, y: 22)
                Path { p in
                    p.move(to: CGPoint(x: left, y: 46))
                    p.addLine(to: CGPoint(x: min(x,y), y: 61))
                    p.move(to: CGPoint(x: right, y: 46))
                    p.addLine(to: CGPoint(x: max(x,y), y: 61))
                }.stroke(.secondary.opacity(0.6))
                Capsule().fill(.secondary.opacity(0.25)).frame(height: 6).offset(y: 60)
                Capsule().fill(LinearGradient(colors: spread ? [.orange, tint] : [.mint, .mint], startPoint: x <= y ? .leading : .trailing, endPoint: x <= y ? .trailing : .leading))
                    .frame(width: abs(x-y), height: 7).offset(x: min(x,y), y: 59.5)
                Rectangle().fill(.secondary).frame(width: 1, height: 12).position(x: width / 2, y: 63)
                // A close call keeps both exact x positions. Stagger the dots
                // vertically so a fractional difference never hides a marker.
                let offset: CGFloat = abs(x-y) < 14 ? 6 : 0
                Circle().fill(Color.appSurface).stroke(.primary, lineWidth: 2).frame(width: 11, height: 11).position(x: x,y: 63 + offset)
                Circle().fill(Color(hex: 0x6CE5AC)).stroke(Color.appSurface, lineWidth: 1).frame(width: 11, height: 11).position(x: y,y: 63 - offset)
                Group {
                    HStack {
                        Text(caption(mid-radius))
                        Spacer()
                        Text(caption(mid+radius))
                    }.overlay { Text(caption(mid)) }
                        .font(.caption2).foregroundStyle(.secondary).offset(y: offset > 0 ? 80 : 76)
                }
            }
        }.frame(height: 94).padding(.top, spread ? 0 : -5).padding(.bottom, spread ? 0 : -6)
    }
}

struct MatchupPropChart: View {
    let items: [NFLPropFeedItem]
    let namespace: Namespace.ID
    let onSelect: (NFLPlayerPropSelection) -> Void
    @State private var selectedID: String?
    private var featured: [NFLPropFeedItem] {
        Array(items.sorted { ($0.displayMarket.recentGames.count >= 5 ? 0 : 1) < ($1.displayMarket.recentGames.count >= 5 ? 0 : 1) }.prefix(3))
    }

    var body: some View {
        let choices = featured
        let item = choices.first { $0.id == selectedID } ?? choices.first
        VStack(spacing: 22) {
            HStack(spacing: 4) {
                ForEach(choices) { option in
                    let selected = option.id == item?.id
                    Button { selectedID = option.id } label: {
                        HStack(spacing: 5) {
                            if let name = option.player.team {
                                GameCardTeamAvatar(teamName: name, sport: "nfl", size: 22, colors: NFLTeamColors.colorPair(for: name))
                            }
                            Text(option.player.playerName.split(separator: " ").last.map(String.init) ?? option.player.playerName)
                                .font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.68)
                        }.padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 38)
                            .background(selected ? Color.primary : .clear, in: Capsule())
                    }.buttonStyle(.plain).foregroundStyle(selected ? Color.appSurface : Color.secondary)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(3).background(.secondary.opacity(0.12), in: Capsule())
            if let item {
                Button { onSelect(item.selection) } label: {
                    detail(item)
                }.buttonStyle(.plain).matchedTransitionSource(id: item.selection.transitionID, in: namespace)
            }
        }
    }

    private func detail(_ item: NFLPropFeedItem) -> some View {
        let market = item.displayMarket
        let games = Array(market.recentGames.filter { $0.actual != nil }.suffix(5))
        let line = market.clearThreshold
        let hits = games.filter { ($0.actual ?? 0) > line }.count
        let canCompare = market.closeLine != nil || market.isYesNo
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.player.playerName).font(.headline)
                Text(item.player.position ?? "").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !games.isEmpty && canCompare {
                    Text("\(hits)/\(games.count) " + (market.isYesNo ? "TD" : "over")).font(.subheadline.weight(.medium))
                }
            }
            Text(market.label + (market.isYesNo ? "" : " " + NFLPlayerProps.formatLine(market.closeLine)))
                .font(.subheadline).foregroundStyle(.secondary)
            if !games.isEmpty { chart(games, line: line, canCompare: canCompare, isTD: market.isYesNo) }
            HStack {
                Spacer()
                Text((market.isYesNo ? "Yes  " : "Over  ") + NFLPlayerProps.formatOdds(market.overPrice))
                Spacer()
                if market.underPrice != nil {
                    Text((market.isYesNo ? "No  " : "Under  ") + NFLPlayerProps.formatOdds(market.underPrice))
                    Spacer()
                }
            }.font(.subheadline.weight(.medium)).padding(.top, 14)
        }.contentShape(Rectangle())
    }

    private func chart(_ games: [NFLPropRecentGame], line: Double, canCompare: Bool, isTD: Bool) -> some View {
        let maxValue = max(1, line, games.compactMap(\.actual).max() ?? 0)
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(games.enumerated()), id: \.offset) { _, game in
                let value = game.actual ?? 0
                VStack(spacing: 5) {
                    Text(NFLPlayerProps.formatLine(value)).font(.caption.weight(.semibold))
                    let color = canCompare && value > line ? Color.appWin : Color.secondary
                    UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5)
                        .fill(color.gradient).frame(width: 27, height: max(1, value/maxValue*90))
                    Text(game.opp ?? "—").font(.caption2).foregroundStyle(.secondary).frame(height: 14)
                }.frame(maxWidth: .infinity)
            }
        }.padding(.trailing, 32).frame(height: 147, alignment: .bottom)
        .overlay(alignment: .bottom) {
            if canCompare {
                HStack(spacing: 5) {
                    Path { path in path.move(to: .zero); path.addLine(to: CGPoint(x: 600, y: 0)) }
                        .stroke(Color.orange, style: StrokeStyle(lineWidth: 1, dash: [4,3])).frame(height: 1).clipped()
                    Text(isTD ? "TD" : NFLPlayerProps.formatLine(line)).foregroundStyle(.orange).font(.caption2)
                }.frame(height: 14).offset(y: -12 - 90 * line / maxValue)
            }
        }
    }
}
