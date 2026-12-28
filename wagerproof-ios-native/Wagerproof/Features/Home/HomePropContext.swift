import SwiftUI
import WagerproofModels
import WagerproofStores

/// A tapped prop carries enough context to retry against a refreshed board.
/// Never substitute another game when the original event leaves the slate.
struct PlayerPropRoute: Hashable {
    let sport: GamesStore.Sport
    let gameID: String
    let date: String
    let playerID: String?
    let player: String
    let market: String
    let line: Double?
    let title: String
    var rowID: String?

    init?(_ pick: HomePick) {
        guard let prop = pick.prop else { return nil }
        sport = pick.sport
        gameID = pick.gameId
        date = pick.dateKey
        playerID = prop.playerId
        player = prop.playerName
        market = prop.marketKey
        line = pick.line
        title = pick.title
        rowID = prop.sourceRowId
    }

    init?(_ pick: AgentPick) {
        self.init(sport: pick.sport, game: pick.gameId, date: pick.gameDate, name: pick.propPlayer,
                  market: pick.propMarket, line: pick.propLine, title: pick.pickSelection)
    }

    init?(_ leg: ParlayLeg) {
        guard leg.kind == .prop, let id = leg.propPlayerID else { return nil }
        sport = leg.sport == .mlb ? .mlb : .nfl
        gameID = leg.gameKey
        date = HomeFeedFormat.instant(leg.gameTimeEt).map(HomeFeedFormat.dateKey) ?? String((leg.gameTimeEt ?? "").prefix(10))
        playerID = id
        player = leg.subject
        market = leg.marketKey
        line = leg.propLine
        title = "\(leg.subject) · \(leg.betText)"
    }

    init?(_ pick: WatchlistPick) {
        guard let parts = pick.propKey?.split(separator: "|", maxSplits: 1), parts.count == 2,
              let league = GamesStore.Sport(rawValue: pick.sport) else { return nil }
        sport = league
        gameID = String(pick.gameKey.dropFirst(pick.sport.count + 1))
        date = pick.dateKey
        playerID = nil
        player = String(parts[0])
        market = String(parts[1])
        line = pick.line
        title = pick.title
    }

    init?(sport league: AgentSport, game: String, date: String, name: String?, market: String?, line: Double?, title: String) {
        guard let name, let market, let sport = GamesStore.Sport(rawValue: league.rawValue) else { return nil }
        self.sport = sport
        gameID = game
        self.date = String(date.prefix(10))
        playerID = nil
        player = name
        self.market = market
        self.line = line
        self.title = title
    }

    private func matches(_ id: String?, _ name: String?) -> Bool {
        if let playerID { return playerID == (id ?? name) }
        return name.map(HomeFeedFormat.fold) == HomeFeedFormat.fold(player)
    }

    private func sameDay(_ key: String?, _ kickoff: String?) -> Bool {
        let localDate = HomeFeedFormat.instant(kickoff).map(HomeFeedFormat.dateKey)
        return localDate.map { $0 == date } ?? (key.map { String($0.prefix(10)) == date } ?? false)
    }

    @MainActor
    func resolve(_ props: PropsStore, _ football: NflPropBoardStore, _ basketball: NbaPropBoardStore) -> Destination? {
        switch sport {
        case .mlb:
            guard let id = Int(gameID), let matchup = props.matchup(for: id) else { return nil }
            let items = PlayerPropFeed.items(from: [matchup], filters: MLBPropFeedFilters(market: market))
            guard let item = items.first(where: { matches(String($0.selection.playerId), $0.selection.playerName) }) else { return nil }
            return .mlb(item.selection)
        case .nfl:
            if let row = props.nflPlayers.first(where: {
                matches($0.playerId, $0.playerName) && ($0.gameId.lowercased() == gameID.lowercased() || sameDay($0.gameDate, $0.kickoff))
                    && $0.markets.contains { $0.market == market }
            }) {
                return .nfl(NFLPlayerPropSelection(player: row, preferredMarket: market, transitionID: "prop-\(row.id)-\(market)"))
            }
            guard let page = football.pages.first(where: {
                matches($0.playerId, $0.playerName) && sameDay(nil, $0.kickoff) && $0.markets.contains { $0.key == market }
            }) else { return nil }
            return .board(NflBoardSelection(playerId: page.playerId, market: market))
        case .nba:
            guard let row = basketball.rows.first(where: {
                $0.market == market && matches($0.athleteId, $0.playerName) &&
                    (rowID == $0.id || (rowID == nil && sameDay($0.gameDate, $0.commenceTime)))
            }) else { return nil }
            return .nba(row)
        case .cfb, .ncaab: return nil
        }
    }

    enum Destination {
        case mlb(PlayerPropSelection)
        case nfl(NFLPlayerPropSelection)
        case board(NflBoardSelection)
        case nba(NbaSlateProp)
    }
}

struct RoutedPlayerProp: View {
    let route: PlayerPropRoute
    @Environment(PropsStore.self) private var props
    @Environment(NflPropBoardStore.self) private var football
    @Environment(NbaPropBoardStore.self) private var basketball
    @State private var destination: PlayerPropRoute.Destination?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        TieredAccessGate(minimum: .premium, title: "Player Props") {
            Group {
                switch destination {
                case .mlb(let selection): PlayerPropDetailView(selection: selection, initialLine: route.line)
                case .nfl(let selection): NFLPropDetailView(selection: selection)
                case .board(let selection): NflPropLiveCardView(selection: selection, board: football)
                case .nba(let row): NbaPropDetailPage(row: row, store: basketball)
                case nil:
                    if failed {
                        ContentUnavailableView {
                            Label(route.title, systemImage: "person.crop.circle")
                        } description: {
                            Text("This player’s market is no longer on the loaded slate.")
                        } actions: {
                            Button("Try Again") { retry += 1 }
                        }
                    } else {
                        ProgressView(route.title)
                    }
                }
            }
            .task(id: retry) {
                guard destination == nil else { return }
                failed = false
                if let cached = route.resolve(props, football, basketball) {
                    destination = cached
                    return
                }
                switch route.sport {
                case .mlb: await props.refreshMLB(force: true)
                case .nfl:
                    async let feed: Void = props.refreshNFL(force: true)
                    async let board: Void = football.refresh(force: true)
                    _ = await (feed, board)
                case .nba: await basketball.refresh()
                case .cfb, .ncaab: break
                }
                guard !Task.isCancelled else { return }
                destination = route.resolve(props, football, basketball)
                failed = destination == nil
            }
        }
        .onDisappear { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
    }
}
