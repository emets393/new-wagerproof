import Foundation
import Observation
import WagerproofModels
import WagerproofServices

/// State behind the Home tab: the view mode, the filters, the user's own agent
/// picks and the built feed. Slates stay in the stores that already own them;
/// the view hands them over through `rebuild`.
@Observable
@MainActor
public final class HomeFeedStore {
    public enum Mode: String, CaseIterable, Sendable {
        case picks, matchups
        public var label: String { self == .picks ? "Picks" : "Matchups" }
    }

    public var mode: Mode = .picks
    public var filter = HomeFeedFilter() {
        didSet { if filter != oldValue { refilter() } }
    }

    /// Every pick on the board, unfiltered.
    public private(set) var picks: [HomePick] = []
    /// `picks` after the filters, in the chosen order.
    public private(set) var visible: [HomePick] = []

    /// Independent of search, sort, and any filter left behind by a subscription.
    public static let freePickLimit = 5
    public private(set) var freeSlate: [HomePick] = []
    /// While browsing props: every other posted prop that fits the filters, each
    /// with its line and record but no side. Empty the rest of the time.
    public private(set) var otherProps: [HomePick] = []
    public private(set) var propSlate = HomeFeedBuilder.PropSlate()
    /// Lower-cased `sport|gameId` keys that have at least one listed row.
    public private(set) var visibleGameKeys: Set<String> = []
    /// Bumps when `visible` changes, so list caches can key off a number.
    public private(set) var revision = 0
    public private(set) var hasBuilt = false

    public private(set) var agentPicks: [AgentPick] = []
    public private(set) var agentPicksRevision = 0

    @ObservationIgnored private var now = Date()
    @ObservationIgnored private var builder: HomeFeedBuilder?
    private struct BoardKey: Hashable { let market: String?; let signalsOnly: Bool }
    /// Prop boards already built from the current slate. Reading every player's
    /// log is too slow to repeat on each keystroke.
    @ObservationIgnored private var boards: [BoardKey: [HomePick]] = [:]
    /// Widget and WagerBot links can arrive before the game or player slate.
    @ObservationIgnored private var pendingProp: (id: String?, filter: HomeFeedFilter)?
    @ObservationIgnored private var agentPicksOwner: String?
    @ObservationIgnored private let fetchAgentPicks: @Sendable ([String]) async throws -> [AgentPick]

    public init(
        fetchAgentPicks: @escaping @Sendable ([String]) async throws -> [AgentPick] = {
            try await AgentPicksService.fetchUpcomingFeed(agentIds: $0, limit: 200)
        }
    ) {
        self.fetchAgentPicks = fetchAgentPicks
    }

    /// Loads today's picks for the user's own agents. A failed read keeps what
    /// is on screen, unless the account changed.
    public func refreshAgentPicks(userId: String?, agentIds: [String]) async {
        if agentPicksOwner != userId {
            agentPicksOwner = userId
            setAgentPicks([])
        }
        guard userId != nil else { return }
        guard !agentIds.isEmpty else { return setAgentPicks([]) }
        guard let loaded = try? await fetchAgentPicks(agentIds), !Task.isCancelled, agentPicksOwner == userId else { return }
        setAgentPicks(loaded)
    }

    private func setAgentPicks(_ picks: [AgentPick]) {
        guard picks != agentPicks else { return }
        agentPicks = picks
        agentPicksRevision += 1
    }

    public func rebuild(_ input: HomeFeedBuilder.Input) {
        var input = input
        input.agentPicks = input.includesAgentPicks ? agentPicks : []
        now = input.now
        let builder = HomeFeedBuilder(input)
        self.builder = builder
        boards = [:]
        picks = builder.build()
        freeSlate = input.includesAgentPicks ? [] : HomeFeedRanking.sorted(
            picks.filter { $0.kind == .game && $0.side != .undecided }, by: .forYou, now: now
        )
        propSlate = builder.propSlate()
        hasBuilt = true
        dropDeadFilters()
        refilter()
        resolvePendingProp()
    }

    private func refilter() {
        let filter = self.filter
        let needle = filter.normalizedQuery
        let accepted = picks.filter { filter.accepts($0, needle: needle) }
        var featured = accepted
        var rest: [HomePick] = []
        if filter.browsesProps {
            // A player with a pick is not repeated below it.
            let isDefaultBoard = filter.propMarketKey == nil && !filter.signalsOnly
            func key(_ pick: HomePick) -> String {
                guard let prop = pick.prop else { return pick.id }
                let role = prop.marketKey.hasPrefix("pitcher_") ? "pitcher" : ""
                return "\(pick.gameKey)|\(prop.playerId)|\(isDefaultBoard ? role : prop.marketKey)"
            }
            let listed = Set((isDefaultBoard ? picks : accepted).filter { $0.kind == .prop }.map(key))
            for pick in board() where !listed.contains(key(pick)) && filter.accepts(pick, needle: needle) {
                if pick.side == .undecided { rest.append(pick) } else { featured.append(pick) }
            }
        }
        let next = HomeFeedRanking.sorted(featured, by: filter.sort, now: now)
        let others = rest.sorted { a, b in
            let left = a.startsAt ?? .distantFuture, right = b.startsAt ?? .distantFuture
            return left == right ? (a.prop?.playerName ?? "") < (b.prop?.playerName ?? "") : left < right
        }
        guard next != visible || others != otherProps || revision == 0 else { return }
        visible = next
        otherProps = others
        visibleGameKeys = Set((next + others).map(\.gameKey))
        revision += 1
    }

    private func board() -> [HomePick] {
        let key = BoardKey(market: filter.propMarketKey, signalsOnly: filter.signalsOnly)
        if let cached = boards[key] { return cached }
        let built = builder?.propBoard(market: key.market, signalsOnly: key.signalsOnly) ?? []
        boards[key] = built
        return built
    }

    /// A refresh can remove the last pick a market pill stood for. The pill
    /// disappears with it, so its filter must not stay on unseen. While no props
    /// are loaded at all the filter waits, because a link may have set it.
    private func dropDeadFilters() {
        guard let key = filter.propMarketKey, !propSlate.markets.isEmpty else { return }
        // A second league can arrive before this link's games or its props.
        // Its list of markets tells us nothing about the requested league.
        if let sport = filter.sport, !propSlate.sports.contains(sport) { return }
        if !propSlate.markets.contains(where: { $0.key == key }) { filter.market = nil }
    }

    // MARK: - Links to player props

    public func propGame(_ sport: GamesStore.Sport, id: String, team: String, opponent: String,
                         date: String, time: String?) -> HomeFeedBuilder.PropGame? {
        _ = revision // observe rebuilds of the non-observable slate index
        return builder?.propGame(sport, id: id, team: team, opponent: opponent, date: date, time: time)
    }

    public private(set) var linkedProp: HomePick?

    public func clearPropLink() {
        pendingProp = nil
        linkedProp = nil
    }

    /// Every former route to the props page: Home, Picks, Props selected, and
    /// narrowed to whatever the link names. The league in view is kept when the
    /// link names none and that league has props.
    public func open(_ link: HomePropsLink) {
        let leagues: [GamesStore.Sport] = [.nfl, .nba, .mlb]
        var next = HomeFeedFilter()
        next.kind = .prop
        next.sport = link.sport.flatMap(GamesStore.Sport.init(rawValue:)).flatMap { leagues.contains($0) ? $0 : nil }
            ?? (link.sport == nil && link.player == nil && link.propId == nil ? filter.sport.flatMap { leagues.contains($0) ? $0 : nil } : nil)
        if let market = link.market { next.market = .prop(market) }
        next.query = link.player ?? ""
        mode = .picks
        filter = next
        linkedProp = nil
        let specific = link.propId != nil || (link.player != nil && link.market != nil)
        pendingProp = specific ? (link.propId, next) : nil
        resolvePendingProp()
    }

    private func resolvePendingProp() {
        guard let pending = pendingProp else { return }
        // The user has moved on; do not pull the feed away from them.
        guard mode == .picks, filter == pending.filter else { return clearPropLink() }
        var next = pending.filter
        if let id = pending.id {
            guard let match = builder?.player(propId: id) else { return }
            next.query = match.name
            next.sport = match.sport
            if let market = match.market { next.market = .prop(market) }
            filter = next
            pendingProp = (nil, next)
        }
        // Exact links open one market. Leave partial searches and ambiguous
        // doubleheaders on the filtered list for disambiguation.
        guard let market = next.propMarketKey else { return clearPropLink() }
        let exact = (visible + otherProps).filter {
            guard let prop = $0.prop, prop.marketKey == market else { return false }
            return HomeFeedFormat.fold(prop.playerName) == HomeFeedFormat.fold(next.query)
        }
        guard let first = exact.first else { return }
        pendingProp = nil
        if exact.allSatisfy({ $0.gameKey == first.gameKey && $0.prop?.playerId == first.prop?.playerId }) {
            linkedProp = first
        }
    }

    // MARK: - Pills. Only values that exist on the board are offered.

    public var sports: [GamesStore.Sport] {
        let present = Set(picks.map(\.sport)).union(propSlate.sports)
        return GamesStore.Sport.displayOrder(on: now).filter(present.contains)
    }

    public var gameMarkets: [HomePick.Market] {
        let present = Set(picks.filter { $0.kind == .game }.map(\.market))
        return [HomePick.Market.spread, .total, .moneyline].filter(present.contains)
    }

    public var hasProps: Bool { !propSlate.markets.isEmpty }

    public nonisolated static func gameKey(_ sport: GamesStore.Sport, _ gameId: String) -> String { "\(sport.rawValue)|\(gameId.lowercased())" }

    #if DEBUG
    public func debugSet(agentPicks: [AgentPick]) { setAgentPicks(agentPicks) }
    #endif
}
