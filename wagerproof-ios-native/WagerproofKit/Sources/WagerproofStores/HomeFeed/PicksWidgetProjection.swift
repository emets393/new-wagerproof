import Foundation
import WagerproofModels

/// Turns the Home feed into the Picks widget's rows. It uses the feed's own
/// "For you" order over every pick, not the list on screen, so a filter or a
/// search left on Home never changes what the widget shows.
public enum PicksWidgetProjection {
    /// More than the largest widget draws. Rows drop off as games start, and the
    /// next ones have to be there without the app running.
    static let maxItems = 30
    static let maxAgents = 3

    public static func items(from picks: [HomePick], now: Date) -> [PicksWidgetItem] {
        HomeFeedRanking.sorted(picks.filter { $0.side != .undecided }, by: .forYou, now: now)
            .compactMap(item)
            .filter { $0.isUpcoming(at: now) }
            .prefix(maxItems)
            .map { $0 }
    }

    private static func item(_ pick: HomePick) -> PicksWidgetItem? {
        let mark: PicksWidgetItem.Mark
        switch pick.side {
        case .over: mark = .over
        case .under: mark = .under
        case .home, .away: mark = pick.market == .moneyline ? .moneyline : .spread
        case .undecided: return nil
        }
        let reason = pick.reasons.first
        return PicksWidgetItem(
            id: pick.id,
            sport: pick.sport.label,
            matchup: pick.matchup,
            title: pick.title,
            mark: mark,
            price: pick.price.map(HomeFeedFormat.price),
            startsAt: pick.startsAt,
            dateKey: pick.dateKey,
            reasonHighlight: reason?.highlight,
            reasonDetail: reason?.detail,
            agents: pick.agents.prefix(maxAgents).map {
                PicksWidgetAgent(color: $0.color, spriteIndex: $0.spriteIndex ?? AgentSpriteIndex.forSeed($0.id))
            },
            url: route(for: pick).url.absoluteString
        )
    }

    /// There is no route to a single matchup, so a game pick opens Home. A prop
    /// can say which player and market to narrow Home to.
    private static func route(for pick: HomePick) -> DeepLinkRoute {
        guard let prop = pick.prop else { return .feed }
        return .props(HomePropsLink(sport: pick.sport.rawValue, player: prop.playerName, market: prop.marketKey))
    }
}
