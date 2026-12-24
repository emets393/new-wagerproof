import Foundation
import WagerproofModels

// MARK: - NFL feed filters

/// Narrows NFL prop items by game, market or published signal.
struct NFLPropFeedFilters: Hashable {
    var gameId: String?
    var market: String?
    /// When true, only players with a P-flag on the displayed market are shown.
    var signalsOnly: Bool = false

    var isDefault: Bool { gameId == nil && market == nil && !signalsOnly }
}

/// Navigation payload pushed when an NFL prop card is tapped.
struct NFLPlayerPropSelection: Identifiable, Hashable {
    let player: NFLPropPlayer
    /// When set, the detail page opens on this market (feed market filter).
    let preferredMarket: String?
    let transitionID: String

    var id: String { transitionID }
}

/// One player card in the NFL props feed.
struct NFLPropFeedItem: Identifiable {
    let player: NFLPropPlayer
    let displayMarket: NFLPropMarket
    let metricLabel: String
    let selection: NFLPlayerPropSelection

    var id: String { selection.transitionID }

    var sortDate: String { player.gameDate }
    var sortTime: String { player.sortKey }
    var hitRate: Double { displayMarket.l10HitRate ?? -1 }
}

enum NFLPropFeed {
    /// One card per player. Players without a headline market for the active
    /// filter are dropped.
    static func items(
        from players: [NFLPropPlayer],
        filters: NFLPropFeedFilters = NFLPropFeedFilters()
    ) -> [NFLPropFeedItem] {
        let scoped = filters.gameId.map { gid in players.filter { $0.gameId == gid } } ?? players

        return scoped.compactMap { player in
            guard let market = player.headlineMarket(
                filter: filters.market,
                signalsOnly: filters.signalsOnly
            ) else { return nil }
            let metricLabel: String = {
                if filters.signalsOnly { return "SIGNAL" }
                if filters.market == nil { return "BEST" }
                return NFLPlayerProps.marketLabel(filters.market!).uppercased()
            }()
            let selection = NFLPlayerPropSelection(
                player: player,
                preferredMarket: market.market,
                transitionID: "nflprop-\(player.id)"
            )
            return NFLPropFeedItem(
                player: player,
                displayMarket: market,
                metricLabel: metricLabel,
                selection: selection
            )
        }
    }
}

private extension NFLPropPlayer {
    func headlineMarket(filter: String?, signalsOnly: Bool = false) -> NFLPropMarket? {
        if signalsOnly {
            if let filter {
                guard let market = markets.first(where: { $0.market == filter }),
                      !market.flags.isEmpty else { return nil }
                return market
            }
            return markets.first { !$0.flags.isEmpty }
        }
        if let filter {
            return markets.first { $0.market == filter }
        }
        return bestMarket
    }
}
