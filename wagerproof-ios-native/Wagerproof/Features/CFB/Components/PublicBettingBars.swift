import SwiftUI
import WagerproofDesign
import WagerproofModels

/// Ticket and money shares from the public board, turned to this page's
/// away/home order.
@MainActor struct CFBPublicSplit {
    let ticketsAway: Double
    let ticketsHome: Double
    let moneyAway: Double
    let moneyHome: Double

    /// The board can list a neutral-site game the other way round. Its short
    /// names don't always resolve, so either side landing crossed is enough.
    static func isFlipped(_ board: PublicBettingGame, away: String, home: String) -> Bool {
        CFBTeamAssets.abbr(for: board.away) == CFBTeamAssets.abbr(for: home)
            || CFBTeamAssets.abbr(for: board.home) == CFBTeamAssets.abbr(for: away)
    }

    init?(_ board: PublicBettingGame?, market: PublicMarket, away: String, home: String) {
        guard let board, let read = board.reads[market],
              read.betsAway + read.betsHome > 0 else { return nil }
        // Over/Under never flips; only team markets follow the matchup order.
        let flip = market != .total && Self.isFlipped(board, away: away, home: home)
        ticketsAway = flip ? read.betsHome : read.betsAway
        ticketsHome = flip ? read.betsAway : read.betsHome
        moneyAway = flip ? read.moneyHome : read.moneyAway
        moneyHome = flip ? read.moneyAway : read.moneyHome
    }
}

struct CFBPublicPie: View {
    let title: String
    let away: Double
    let home: Double
    let awayTeam: String
    let homeTeam: String
    let awayInk: Color
    let homeInk: Color

    private var awayShare: Double { away + home > 0 ? away / (away + home) : 0.5 }

    var body: some View {
        let share = Int((awayShare * 100).rounded())
        HStack(spacing: 11) {
            pie
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
                HStack(spacing: 8) {
                    Text("\(share)%").foregroundStyle(awayInk)
                    Text("\(100 - share)%").foregroundStyle(homeInk)
                }
                .font(.system(size: 16, weight: .semibold))
            }
            .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(CFBTeamAssets.displayName(for: awayTeam)) \(share) percent, \(CFBTeamAssets.displayName(for: homeTeam)) \(100 - share) percent")
    }

    private var pie: some View {
        let size: CGFloat = 48
        let awayLeads = awayShare >= 0.5
        // Middle of the larger slice, clockwise from the top.
        let turn = awayLeads ? awayShare / 2 : awayShare + (1 - awayShare) / 2
        let angle = turn * 2 * Double.pi - Double.pi / 2
        return Circle().fill(homeInk)
            .overlay {
                Circle().trim(from: 0, to: awayShare)
                    .stroke(awayInk, lineWidth: size / 2)
                    .padding(size / 4)
                    .rotationEffect(.degrees(-90))
            }
            .clipShape(Circle())
            .overlay {
                CachedAsyncImage(url: CFBTeamAssets.logo(for: awayLeads ? awayTeam : homeTeam).flatMap(URL.init(string:))) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFit() }
                }
                .frame(width: size * 0.5, height: size * 0.5)
                .shadow(color: .black.opacity(0.6), radius: 1)
                .offset(x: size * 0.24 * cos(angle), y: size * 0.24 * sin(angle))
            }
            .frame(width: size, height: size)
    }
}

/// Spread, moneyline and total splits with one market shown at a time.
struct CFBPublicBettingBars: View {
    let board: PublicBettingGame?
    let isLoading: Bool
    let away: String
    let home: String
    let awayInk: Color
    let homeInk: Color
    @State private var market: PublicMarket = .spread

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 4) {
                ForEach([PublicMarket.spread, .ml, .total], id: \.self) { item in
                    Button { market = item } label: {
                        Text(item.label)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(market == item ? Color.appSurface : Color.appTextSecondary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(market == item ? Color.appTextPrimary : Color.clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(market == item ? .isSelected : [])
                }
            }
            .padding(3)
            .background(.primary.opacity(0.07), in: Capsule())

            if isLoading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 92)
            } else if let split = CFBPublicSplit(board, market: market, away: away, home: home) {
                VStack(spacing: 18) {
                    HStack {
                        side(away, total: "Over")
                        Spacer()
                        side(home, total: "Under")
                    }
                    .font(.system(size: 16, weight: .semibold))
                    bar("Tickets", split.ticketsAway, split.ticketsHome)
                    bar("Money", split.moneyAway, split.moneyHome)
                }
            } else {
                Text("No \(market.noun) splits for this game yet.")
                    .font(.system(size: 15)).foregroundStyle(Color.appTextSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var inks: (Color, Color) {
        market == .total ? (CFBMatchupStyle.mint, CFBMatchupStyle.coral) : (awayInk, homeInk)
    }

    @ViewBuilder private func side(_ team: String, total: String) -> some View {
        if market == .total {
            Text(total)
        } else {
            HStack(spacing: 8) {
                CFBTeamMark(team: team, size: 24)
                Text(CFBTeamAssets.abbr(for: team))
            }
        }
    }

    @ViewBuilder private func bar(_ label: String, _ first: Double, _ second: Double) -> some View {
        if first + second > 0 {
            let fraction = first / (first + second)
            let share = Int((fraction * 100).rounded())
            VStack(spacing: 7) {
                HStack {
                    Text("\(share)%").foregroundStyle(inks.0)
                    Spacer()
                    Text(label).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary)
                    Spacer()
                    Text("\(100 - share)%").foregroundStyle(inks.1)
                }
                .font(.system(size: 16, weight: .semibold))
                GeometryReader { geo in
                    HStack(spacing: 3) {
                        Rectangle().fill(inks.0).frame(width: max(0, (geo.size.width - 3) * fraction))
                        Rectangle().fill(inks.1)
                    }
                }
                .frame(height: 6).clipShape(Capsule())
            }
            .accessibilityElement(children: .combine)
        }
    }
}
