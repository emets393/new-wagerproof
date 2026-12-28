import SwiftUI
import WagerproofDesign
import WagerproofModels

/// Direction of one market from its opener to the latest number.
struct CFBLineMove: Identifiable {
    let market: String
    let words: String
    let detail: String
    /// nil = the line has not moved.
    let isRise: Bool?
    var id: String { market }

    /// Spread and total come from the slate row the page quotes. The public
    /// board supplies the moneyline, which the slate has no opener for.
    @MainActor static func all(game: CFBPrediction, board: PublicBettingGame? = nil) -> [CFBLineMove] {
        var result: [CFBLineMove] = []
        if let open = game.fgSpreadOpen ?? game.openingSpread, let now = game.fgSpreadClose ?? game.homeSpread {
            let abbr = CFBTeamAssets.abbr(for: game.homeTeam)
            result.append(team("Spread", toward: now == open ? nil : (now < open ? game.homeTeam : game.awayTeam),
                               detail: "\(abbr) \(GameCardFormatting.formatSpread(open)) to \(GameCardFormatting.formatSpread(now))"))
        }
        if let board, let read = board.reads[.ml],
           let open = read.homeOpen, let now = read.homeCurrent, read.open != nil, read.current != nil {
            let flipped = CFBPublicSplit.isFlipped(board, away: game.awayTeam, home: game.homeTeam)
            let boardHome = flipped ? game.awayTeam : game.homeTeam
            let boardAway = flipped ? game.homeTeam : game.awayTeam
            result.append(team("Moneyline", toward: read.movedToward.map { $0 == .home ? boardHome : boardAway },
                               detail: "\(CFBTeamAssets.abbr(for: boardHome)) \(PublicBetting.formatLine(.ml, open)) to \(PublicBetting.formatLine(.ml, now))"))
        }
        if let open = game.fgTotalOpen ?? game.openingTotal, let now = game.fgTotalClose ?? game.overLine {
            result.append(CFBLineMove(
                market: "Total",
                words: now == open ? "No change" : (now > open ? "Moved up" : "Moved down"),
                detail: "\(PublicBetting.formatLine(.total, open)) to \(PublicBetting.formatLine(.total, now))",
                isRise: now == open ? nil : now > open
            ))
        }
        return result
    }

    @MainActor private static func team(_ market: String, toward team: String?, detail: String) -> CFBLineMove {
        CFBLineMove(market: market,
                    words: team.map { "Moved toward " + CFBTeamAssets.abbr(for: $0) } ?? "No change",
                    detail: detail, isRise: team == nil ? nil : true)
    }
}

struct CFBLineMoveLabel: View {
    let move: CFBLineMove

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: move.isRise.map { $0 ? "arrow.up" : "arrow.down" } ?? "minus")
            Text(move.words)
        }
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(move.isRise.map { $0 ? CFBMatchupStyle.mint : CFBMatchupStyle.coral } ?? Color.appTextSecondary)
        .fixedSize()
    }
}

struct CFBLineMovementSection: View {
    let game: CFBPrediction
    var board: PublicBettingGame?

    var body: some View {
        let moves = CFBLineMove.all(game: game, board: board)
        VStack(spacing: 14) {
            ForEach(moves) { move in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(move.market).font(.system(size: 17)).foregroundStyle(Color.appTextPrimary)
                        Text(move.detail).font(.system(size: 13)).foregroundStyle(Color.appTextSecondary)
                    }
                    Spacer(minLength: 8)
                    CFBLineMoveLabel(move: move)
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
            }
            if moves.isEmpty {
                Text("Opening lines aren’t available for this game.")
                    .font(.system(size: 15)).foregroundStyle(Color.appTextSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
