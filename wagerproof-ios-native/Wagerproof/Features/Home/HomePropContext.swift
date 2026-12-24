import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// The existing prop page a Home prop row leads to.
enum HomePropDestination: Identifiable, Hashable {
    case mlb(PlayerPropSelection)
    case nfl(NFLPlayerPropSelection)
    case nflBoard(NflBoardSelection)
    case nba(NbaSlateProp)

    var id: String {
        switch self {
        case .mlb(let selection): return selection.id
        case .nfl(let selection): return selection.id
        case .nflBoard(let selection): return selection.transitionID
        case .nba(let row): return row.id
        }
    }

    /// Finds the loaded board entry behind a pick, opened on the same market.
    /// Nil means the slate changed since the row was drawn.
    @MainActor
    static func resolve(
        _ pick: HomePick, props: PropsStore, nflBoard: NflPropBoardStore, nbaBoard: NbaPropBoardStore
    ) -> HomePropDestination? {
        guard let prop = pick.prop else { return nil }
        switch pick.sport {
        case .mlb:
            guard let playerId = Int(prop.playerId) else { return nil }
            let matchups = Int(pick.gameId).flatMap(props.matchup(for:)).map { [$0] } ?? props.matchups
            return PlayerPropFeed.items(from: matchups, filters: MLBPropFeedFilters(market: prop.marketKey))
                .first { $0.selection.playerId == playerId }
                .map { .mlb($0.selection) }
        case .nfl:
            if let player = props.nflPlayers.first(where: { ($0.playerId ?? $0.playerName) == prop.playerId }),
               player.markets.contains(where: { $0.market == prop.marketKey }) {
                return .nfl(NFLPlayerPropSelection(player: player, preferredMarket: prop.marketKey, transitionID: "home-\(player.id)"))
            }
            guard nflBoard.page(id: prop.playerId) != nil else { return nil }
            return .nflBoard(NflBoardSelection(playerId: prop.playerId, market: prop.marketKey))
        case .nba:
            return nbaBoard.rows.first { $0.id == prop.sourceRowId }.map { .nba($0) }
        case .cfb, .ncaab:
            return nil
        }
    }
}

struct HomePropPage: View {
    let destination: HomePropDestination
    let nflBoard: NflPropBoardStore
    let nbaBoard: NbaPropBoardStore

    var body: some View {
        Group {
            switch destination {
            case .mlb(let selection): PlayerPropDetailView(selection: selection)
            case .nfl(let selection): NFLPropDetailView(selection: selection)
            case .nflBoard(let selection): NflPropLiveCardView(selection: selection, board: nflBoard)
            case .nba(let row): NbaPropDetailPage(row: row, store: nbaBoard)
            }
        }
        .onDisappear { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
    }
}

/// Something pinned above the matchup strip on the game that was tapped.
struct MatchupAccessory {
    static let height: CGFloat = 56
    let content: AnyView
}

private struct MatchupAccessoryKey: EnvironmentKey {
    static let defaultValue: MatchupAccessory? = nil
}

extension EnvironmentValues {
    /// Read by `GameDetailCarousel`, which reserves room for it and hides it as
    /// soon as the user swipes to a different game.
    var matchupAccessory: MatchupAccessory? {
        get { self[MatchupAccessoryKey.self] }
        set { self[MatchupAccessoryKey.self] = newValue }
    }
}

extension View {
    /// Carries the tapped prop into the matchup page: the page opens on its game
    /// with the prop pinned at the bottom, one tap from its full history.
    func matchupPropContext(_ pick: HomePick?, destination: HomePropDestination?, onOpen: @escaping (HomePropDestination) -> Void) -> some View {
        let accessory = pick.flatMap { pick in
            destination.map { target in
                MatchupAccessory(content: AnyView(HomePropContextBar(pick: pick) { onOpen(target) }))
            }
        }
        return environment(\.matchupAccessory, accessory)
    }
}

private struct HomePropContextBar: View {
    let pick: HomePick
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                HomeMarketMark(market: pick.market, side: pick.side, isTouchdown: pick.prop?.marketKey == "player_anytime_td")
                VStack(alignment: .leading, spacing: 2) {
                    Text(pick.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let reason = pick.reasons.first {
                        Text("\(reason.highlight) · \(reason.detail)")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.appTextSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let price = pick.price {
                    Text(HomeFeedFormat.price(price))
                        .font(.system(size: 13, weight: .medium)).monospacedDigit()
                        .foregroundStyle(Color.appTextPrimary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.appTextMuted)
            }
            .padding(.horizontal, 16)
            .frame(height: MatchupAccessory.height - 8)
            .contentShape(Capsule())
            // Opaque: page text scrolls right behind this bar.
            .background(Color.appSurfaceElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.appBorder, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(pick.accessibilityText)
        .accessibilityHint("Opens the player's prop history")
        .accessibilityIdentifier("home.propContext")
    }
}
