import WagerproofServices
import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

private struct GamesPresentationKey: Equatable {
    let revision: Int
    /// The Home filters and the built feed both decide which games are listed.
    let filter: HomeFeedFilter
    let feedRevision: Int
    let sortMode: GamesStore.SortMode
}

/// Retains final date-section arrays across unrelated SwiftUI body
/// reevaluations. GamesStore caches filtering/sorting; this layer also avoids
/// reparsing dates and rebuilding buckets while the feed inputs are unchanged.
@MainActor
private final class GamesPresentationCache {
    private var nfl: (key: GamesPresentationKey, sections: [GameDateGrouping.Section<NFLPrediction>])?
    private var cfb: (key: GamesPresentationKey, sections: [GameDateGrouping.Section<CFBPrediction>])?
    private var nba: (key: GamesPresentationKey, sections: [GameDateGrouping.Section<NBAGame>])?
    private var ncaab: (key: GamesPresentationKey, sections: [GameDateGrouping.Section<NCAABGame>])?
    private var mlb: (key: GamesPresentationKey, sections: [GameDateGrouping.Section<MLBGame>])?

    func nflSections(key: GamesPresentationKey, build: () -> [GameDateGrouping.Section<NFLPrediction>])
        -> [GameDateGrouping.Section<NFLPrediction>] {
        if let nfl, nfl.key == key { return nfl.sections }
        let sections = build()
        nfl = (key, sections)
        return sections
    }

    func cfbSections(key: GamesPresentationKey, build: () -> [GameDateGrouping.Section<CFBPrediction>])
        -> [GameDateGrouping.Section<CFBPrediction>] {
        if let cfb, cfb.key == key { return cfb.sections }
        let sections = build()
        cfb = (key, sections)
        return sections
    }

    func nbaSections(key: GamesPresentationKey, build: () -> [GameDateGrouping.Section<NBAGame>])
        -> [GameDateGrouping.Section<NBAGame>] {
        if let nba, nba.key == key { return nba.sections }
        let sections = build()
        nba = (key, sections)
        return sections
    }

    func ncaabSections(key: GamesPresentationKey, build: () -> [GameDateGrouping.Section<NCAABGame>])
        -> [GameDateGrouping.Section<NCAABGame>] {
        if let ncaab, ncaab.key == key { return ncaab.sections }
        let sections = build()
        ncaab = (key, sections)
        return sections
    }

    func mlbSections(key: GamesPresentationKey, build: () -> [GameDateGrouping.Section<MLBGame>])
        -> [GameDateGrouping.Section<MLBGame>] {
        if let mlb, mlb.key == key { return mlb.sections }
        let sections = build()
        mlb = (key, sections)
        return sections
    }
}

/// The Home tab: one feed of the picks worth looking at, with matchup browsing
/// a tap away in the same screen.
///
/// **Picks** (default) mixes game picks and player props from the slates the app
/// already loads, ranked by `HomeFeedRanking`. **Matchups** is the full game
/// list with its cards, tools and sorts. One search field and one row of pills
/// drive both. Props open their player and market directly.
///
/// This view still owns the stack all game details push onto, so Search, Chat
/// and Outliers keep opening matchups by setting the sport sheet stores.
struct GamesView: View {
    @Environment(MainTabStore.self) private var tabStore
    // All stores hoisted to MainTabView so cross-tab surfaces (Outliers
    // matchups, SearchView results) drive game detail pushes via the same
    // shared instances.
    @Environment(GamesStore.self) private var store
    // Re-injected explicitly into the Settings navigationDestination so iOS 18+
    // configurePreferredTransition can resolve them before the nav environment
    // chain is established. See MainTabToolbar.wagerProofSettingsDestination.
    @Environment(AuthStore.self) private var auth
    @Environment(SettingsStore.self) private var settingsStore
    @Environment(RevenueCatStore.self) private var revenueCat
    @Environment(AdminModeStore.self) private var adminMode
    @Environment(\.scenePhase) private var scenePhase
    @Environment(ProAccessStore.self) private var proAccess
    @Environment(NFLGameSheetStore.self) private var nflSheetStore
    @Environment(CFBGameSheetStore.self) private var cfbSheetStore
    @Environment(NBAGameSheetStore.self) private var nbaSheetStore
    @Environment(NCAABGameSheetStore.self) private var ncaabSheetStore
    @Environment(MLBGameSheetStore.self) private var mlbSheetStore
    // Shell-hoisted MLB insight slates — handed to the MLB carousel so every
    // detail page (and SearchView) shares one trends/F5 fetch. Optional so
    // preview/harness mounts without the shell still render (the carousel
    // falls back to its own local stores).
    @Environment(MLBBettingTrendsStore.self) private var mlbTrendsStore: MLBBettingTrendsStore?
    @Environment(MLBF5SplitsStore.self) private var mlbF5Store: MLBF5SplitsStore?
    @Environment(PropsStore.self) private var injectedPropsStore: PropsStore?
    @Environment(AgentsStore.self) private var agentsStore: AgentsStore?
    @Environment(NflPropBoardStore.self) private var injectedNflBoard: NflPropBoardStore?
    @Environment(NbaPropBoardStore.self) private var injectedNbaBoard: NbaPropBoardStore?
    @Environment(HomeFeedStore.self) private var injectedFeed: HomeFeedStore?
    @Environment(ParlayGodStore.self) private var parlayGodStore: ParlayGodStore?
    // Public-agent consensus for the visible slates. Hoisted to MainTabView so
    // this feed and the game-detail Agent Consensus widget share one fetch.
    // See .claude/docs/18_agent_consensus.md.
    @Environment(AgentConsensusStore.self) private var injectedConsensusStore: AgentConsensusStore?

    // Fallbacks for the screenshot harness, which can render this view without
    // the tab shell.
    @State private var localConsensusStore = AgentConsensusStore()
    @State private var localPropsStore = PropsStore()
    @State private var localNflBoard = NflPropBoardStore()
    @State private var localNbaBoard = NbaPropBoardStore()
    @State private var localFeed = HomeFeedStore()
    @State private var matchArrivals = HomeMatchArrivals()
    private var consensusStore: AgentConsensusStore { injectedConsensusStore ?? localConsensusStore }
    private var propsStore: PropsStore { injectedPropsStore ?? localPropsStore }
    private var nflBoard: NflPropBoardStore { injectedNflBoard ?? localNflBoard }
    private var nbaBoard: NbaPropBoardStore { injectedNbaBoard ?? localNbaBoard }
    private var feed: HomeFeedStore { injectedFeed ?? localFeed }

    private let activity = AgentActivityStore.shared

    @FocusState private var searchFocused: Bool
    @State private var showSortSheet = false
    /// Drives the push to a per-sport analytics tool page (banner tap). New
    /// payload type, so it doesn't collide with the game-detail `item:`
    /// destinations on this stack.
    @State private var selectedTool: SportTool?
    /// Current page of the swipeable tool-banner carousel (reset when the
    /// league filter changes so we never land on an out-of-range index).
    @State private var toolPage: Int = 0
    // Model-accuracy reports back the NCAAB tool banner. Owned locally purely
    // so the banner can hide when the report has zero rows (offseason / no
    // slate). Loaded lazily, only while its league is shown.
    @State private var ncaabAccuracy = NCAABModelAccuracyStore()
    @State private var presentationCache = GamesPresentationCache()

    /// The pick whose row opened the matchup on screen. Nil for any other route.
    @State private var openedPick: HomePick?
    @State private var pushedProp: PlayerPropRoute?
    @State private var bestPicksStore = MLBPlayerPropPicksStore()
    @State private var showBestPicks = false
    /// Moves once a minute so a game leaves Picks when it starts.
    @State private var minute = 0

    // Shared namespace for the card→detail zoom transition. The source card
    // (`matchedTransitionSource`) and the pushed detail view
    // (`navigationTransition(.zoom)`) must reference the SAME namespace +
    // sourceID for the expand/collapse morph to fire; otherwise SwiftUI
    // falls back to a plain push. Source IDs are sport-prefixed so IDs can't
    // collide across leagues; pick rows add their own prefix because several
    // rows can lead to one game.
    @Namespace private var cardTransition
    private var zoomSource: String? { openedPick.map { "pick-\($0.id)" } }

    init() {}

    private var isOnScreen: Bool { tabStore.selected == .games }

    var body: some View {
        @Bindable var nflSheet = nflSheetStore
        @Bindable var cfbSheet = cfbSheetStore
        @Bindable var nbaSheet = nbaSheetStore
        @Bindable var ncaabSheet = ncaabSheetStore
        @Bindable var mlbSheet = mlbSheetStore
        NavigationStack {
            ScrollViewReader { proxy in
                Group {
                    if lockedFeed || feed.mode == .picks {
                        List {
                            Section {
                                picksContent
                                    .pickListRow(inset: 16)
                            } header: {
                                feedHeader.textCase(nil)
                                    .listRowInsets(EdgeInsets())
                                    .listRowBackground(Color.clear)
                            }
                        }
                        .pickListStyle()
                        .modifier(HomeMatchSequence(arrivals: matchArrivals, picks: proAccess.isPro ? feed.visible + feed.otherProps : [],
                                                    owner: agentsStore?.userId,
                                                    active: isOnScreen && pushedProp == nil && openMatchupId == nil && !showSortSheet && !showBestPicks))
                        .onScrollPhaseChange { _, phase in matchArrivals.scrolling = phase.isScrolling }
                        .onDisappear { matchArrivals.scrolling = false }
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 8, pinnedViews: [.sectionHeaders]) {
                                Section {
                                    if !feed.filter.isNarrowed || feed.filter.sport != nil && !feed.filter.needsMatchingPick && feed.filter.normalizedQuery.isEmpty {
                                        toolBanners
                                    }
                                    matchupsContent
                                } header: { feedHeader }
                            }
                            .id("home.top")
                        }
                    }
                }
                .scrollDismissesKeyboard(.immediately)
                .onChange(of: tabStore.scrollToTopTrigger) { _, _ in
                    guard isOnScreen else { return }
                    withAnimation(.appQuick) { proxy.scrollTo("home.top", anchor: .top) }
                }
                .onChange(of: feed.mode) { _, _ in proxy.scrollTo("home.top", anchor: .top) }
            }
            .background(Color.appSurface.ignoresSafeArea())
            .environment(\.matchArrivals, matchArrivals)
            .navigationTitle("Picks")
            .navigationBarTitleDisplayMode(.large)
            .toolbar { mainToolbar }
            .refreshable { await refreshEverything() }
            // Consensus is fetched ONCE PER SLATE, never per card: the flag
            // threshold scales with the whole day's pick volume, so it can
            // only be computed from the full set of dates on the board.
            .task(id: activeConsensusRequests) {
                let requests = activeConsensusRequests
                guard !requests.isEmpty else { return }
                while !Task.isCancelled {
                    await withTaskGroup(of: Void.self) { group in
                        for request in requests {
                            group.addTask { @MainActor in
                                await consensusStore.load(sport: request.sport, dates: request.dates)
                            }
                        }
                    }
                    let delay = requests.map { consensusStore.refreshDelay(sport: $0.sport, dates: $0.dates) }.min() ?? 90
                    do { try await Task.sleep(for: .seconds(delay)) }
                    catch { return }
                }
            }
            .task(id: propLoadKey) { await loadProps(force: false) }
            .task(id: rebuildKey) {
                // Several slates land close together on launch. Waiting a beat
                // turns those into one rebuild.
                if feed.hasBuilt { try? await Task.sleep(for: .milliseconds(150)) }
                guard !Task.isCancelled else { return }
                feed.rebuild(feedInput)
            }
            .task(id: isOnScreen) {
                guard isOnScreen else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    if !Task.isCancelled { minute += 1 }
                }
            }
            .task(id: matchupSports) {
                if feed.mode == .matchups, matchupSports.contains(.ncaab), case .idle = ncaabAccuracy.loadState {
                    await ncaabAccuracy.refresh()
                }
            }
            .sheet(isPresented: $showSortSheet) {
                HomeSortSheet(feed: feed, games: store)
            }
            // Game details are full-page pushes now (was bottom sheets).
            // `navigationDestination(item:)` watches the store's
            // `selectedGame` binding — flipping it non-nil pushes the
            // detail view; the system clears it on back-nav. Same store is
            // shared via env so OutliersView / SearchView can drive the
            // push from other tabs.
            .navigationDestination(item: $nflSheet.selectedGame) { game in
                NFLGameCarousel(games: store.sortedNFL(), initialGame: game) {
                    nflSheetStore.closeGameSheet()
                }
                .navigationTransition(.zoom(sourceID: zoomSource ?? "nfl-\(game.id)", in: cardTransition))
                .onDisappear { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
            }
            .navigationDestination(item: $cfbSheet.selectedGame) { game in
                CFBGameCarousel(games: store.sortedCFB(), initialGame: game) {
                    cfbSheetStore.closeGameSheet()
                }
                .navigationTransition(.zoom(sourceID: zoomSource ?? "cfb-\(game.id)", in: cardTransition))
                .onDisappear { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
            }
            .navigationDestination(item: $nbaSheet.selectedGame) { game in
                NBAGameCarousel(games: store.sortedNBA(), initialGame: game) {
                    nbaSheetStore.closeGameSheet()
                }
                .navigationTransition(.zoom(sourceID: zoomSource ?? "nba-\(game.id)", in: cardTransition))
                .onDisappear { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
            }
            .navigationDestination(item: $ncaabSheet.selectedGame) { game in
                NCAABGameCarousel(games: store.sortedNCAAB(), initialGame: game) {
                    ncaabSheetStore.closeGameSheet()
                }
                .navigationTransition(.zoom(sourceID: zoomSource ?? "ncaab-\(game.id)", in: cardTransition))
                .onDisappear { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
            }
            .navigationDestination(item: $mlbSheet.selectedGame) { game in
                // MLB detail is a swipeable carousel of the sport's sorted slate,
                // starting at the tapped game.
                MLBGameCarousel(
                    games: store.sortedMLB(),
                    initialGame: game,
                    trendsStore: mlbTrendsStore,
                    f5Store: mlbF5Store
                ) {
                    mlbSheetStore.closeGameSheet()
                }
                .navigationTransition(.zoom(sourceID: zoomSource ?? "mlb-\(game.id)", in: cardTransition))
                .onDisappear { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
            }
            // Settings pushes onto this stack (tapping the trailing gear) instead
            // of covering the screen as a modal — see MainTabToolbar.swift.
            .wagerProofSettingsDestination(tabStore: tabStore, tab: .games, auth: auth, settingsStore: settingsStore, revenueCat: revenueCat, adminMode: adminMode, proAccess: proAccess)
            // WagerBot chat pushes onto this stack (sparkles toolbar icon) as a
            // real page instead of a bottom sheet — see MainTabToolbar.swift.
            .wagerProofChatDestination(tabStore: tabStore, tab: .games)
            // Per-sport analytics tools push onto this stack (banner tap). The
            // shared ToolRouter resolves the same leaf views the Outliers hub
            // opens, so both entry points stay in sync.
            .navigationDestination(item: $selectedTool) { tool in
                ToolRouter.leafView(for: tool.category)
            }
            .navigationDestination(isPresented: $showBestPicks) { MLBBestPicksView(store: bestPicksStore) }
            // Prop and matchup pushes are mutually exclusive.
            .navigationDestination(item: $pushedProp) { destination in
                RoutedPlayerProp(route: destination)
                    .environment(propsStore).environment(nflBoard).environment(nbaBoard).environment(feed)
            }
            .onChange(of: feed.filter.sport) { _, sport in
                AnalyticsService.shared.track("Games Sport Viewed", properties: ["sport": sport?.rawValue ?? "all"])
                toolPage = 0
                // Tools and chat open on the league last looked at.
                if let sport {
                    store.selectedSport = sport
                    if !HomeFeedEnvironment.isFixture { Task { await store.refresh(sport: sport) } }
                }
            }
            .onChange(of: openMatchupId) { _, id in
                if id != nil { AnalyticsService.shared.track("Game Detail Viewed", properties: ["source": "feed"]) }
                if id == nil {
                    // Back on the feed: the next matchup may come from another tab.
                    openedPick = nil
                }
            }
            .onChange(of: tabStore.pendingPropsLink, initial: true) { _, link in
                guard let link else { return }
                // A link replaces whatever is open over the feed.
                closeMatchups()
                pushedProp = nil
                selectedTool = nil
                showBestPicks = false
                tabStore.isSettingsPresented = false
                tabStore.isChatPresented = false
                if lockedFeed { showFeedUpgrade = true } else { feed.open(link) }
                tabStore.pendingPropsLink = nil
            }
            .onChange(of: showFeedUpgrade) { _, shown in
                if shown { AnalyticsService.shared.track("Feature Gate Hit", properties: ["feature": "home_filters"]) }
            }
            .sheet(isPresented: $showFeedUpgrade) {
                RevenueCatPaywallView(placementId: "home_filters", minimumTier: .standard)
            }
            .onChange(of: lockedFeed, initial: true) { _, locked in
                guard locked else { return }
                feed.filter = HomeFeedFilter()
                feed.mode = .picks
                feed.clearPropLink()
                showSortSheet = false
                searchFocused = false
            }
            .onChange(of: feed.linkedProp, initial: true) { _, pick in
                if pick != nil { AnalyticsService.shared.track("Prop Opened") }
                guard let pick else { return }
                openPick(pick)
            }
            // Tab contents remain alive while the detached Search tab owns the
            // keyboard. Clear only the first-responder state (not the filter
            // text) so closing Search cannot hand focus back here.
            .onChange(of: tabStore.selected) { _, _ in searchFocused = false }
        }
    }

    // MARK: - Opening rows

    private var openMatchupId: String? {
        nflSheetStore.selectedGame?.id ?? cfbSheetStore.selectedGame?.id ?? nbaSheetStore.selectedGame?.id
            ?? ncaabSheetStore.selectedGame?.id ?? mlbSheetStore.selectedGame?.id
    }

    private func closeMatchups() {
        nflSheetStore.closeGameSheet()
        cfbSheetStore.closeGameSheet()
        nbaSheetStore.closeGameSheet()
        ncaabSheetStore.closeGameSheet()
        mlbSheetStore.closeGameSheet()
    }

    private func open(_ pick: HomePick?, _ push: () -> Void) {
        searchFocused = false
        openedPick = pick
        push()
    }

    /// Opens the existing matchup page for a pick. Rows are only built for loaded
    /// games, so a miss means the slate changed under this tap; the rebuild takes
    /// the row away.
    private func openPick(_ pick: HomePick) {
        feed.clearPropLink()
        if let prop = PlayerPropRoute(pick) {
            searchFocused = false
            pushedProp = prop
            return
        }
        let id = pick.gameId.lowercased()
        func matches(_ key: String) -> Bool { key.lowercased() == id }
        switch pick.sport {
        case .nfl:
            if let game = store.games.nfl.first(where: { matches(GameConsensusKey.nfl($0)) }) { return open(pick) { nflSheetStore.openGameSheet(game) } }
        case .cfb:
            if let game = store.games.cfb.first(where: { matches(GameConsensusKey.cfb($0)) }) { return open(pick) { cfbSheetStore.openGameSheet(game) } }
        case .nba:
            if let game = store.games.nba.first(where: { matches(GameConsensusKey.nba($0)) }) { return open(pick) { nbaSheetStore.openGameSheet(game) } }
        case .ncaab:
            if let game = store.games.ncaab.first(where: { matches(GameConsensusKey.ncaab($0)) }) { return open(pick) { ncaabSheetStore.openGameSheet(game) } }
        case .mlb:
            if let game = store.games.mlb.first(where: { matches(GameConsensusKey.mlb($0)) }) { return open(pick) { mlbSheetStore.openGameSheet(game) } }
        }
        feed.rebuild(feedInput)
    }

    // MARK: - Data

    @State private var showFeedUpgrade = false
    private var lockedFeed: Bool { !proAccess.hasSubscription }
    private var canSeeProps: Bool { !proAccess.isLoading && proAccess.hasAccess(to: .premium) }

    private struct PropLoadKey: Equatable { let isVisible: Bool; let canSee: Bool; let sports: [GamesStore.Sport]; let browses: Bool }
    private var propLoadKey: PropLoadKey {
        PropLoadKey(isVisible: isOnScreen, canSee: canSeeProps, sports: propSports, browses: feed.filter.kind == .prop)
    }

    /// Leagues whose props are loaded: those in season, plus one the user picked.
    private var propSports: [GamesStore.Sport] {
        [.nfl, .nba, .mlb].filter { SportSeason.isInSeason($0) || (feed.filter.kind == .prop && feed.filter.sport == $0) }
    }

    /// Each store keeps its own 5-minute cache, so returning to Home is free.
    private func loadProps(force: Bool) async {
        guard isOnScreen, canSeeProps else { return }
        #if DEBUG
        // The main-tabs preview can load the real slate without starting personal
        // agent checks. Seeded screenshots must keep their offline props.
        if HomeFeedEnvironment.isFixture && !(ScreenshotHarness.target == .mainTabs &&
            ProcessInfo.processInfo.arguments.contains("-liveHomeProps") &&
            !ProcessInfo.processInfo.arguments.contains("-offlineBackend")) { return }
        #endif
        let sports = propSports
        async let mlb: () = sports.contains(.mlb) ? propsStore.refreshMLB(force: force) : ()
        async let nfl: () = sports.contains(.nfl) ? propsStore.refreshNFL(force: force) : ()
        async let board: () = sports.contains(.nfl) ? nflBoard.refresh(force: force) : ()
        async let nba: () = sports.contains(.nba) ? refreshNBAProps(force: force) : ()
        // The tools above the list, only once someone is looking at props.
        async let tools: () = feed.filter.kind == .prop ? loadPropTools(sports, force: force) : ()
        _ = await (mlb, nfl, board, nba, tools)
    }

    private func refreshNBAProps(force: Bool) async {
        if force { await nbaBoard.refresh() } else { await nbaBoard.refreshIfNeeded() }
    }

    private func loadPropTools(_ sports: [GamesStore.Sport], force: Bool) async {
        async let best: () = sports.contains(.mlb) ? bestPicksStore.refreshSummaryOnly() : ()
        async let parlays: () = parlayGodStore?.refreshIfNeeded(force: force) ?? ()
        _ = await (best, parlays)
    }

    private func refreshEverything() async {
        async let games: () = store.refreshAll(force: true)
        async let props: () = loadProps(force: true)
        async let agents: () = agentsStore?.refresh() ?? ()
        _ = await (games, props, agents)
        if proAccess.isPro { await feed.refreshAgentPicks(userId: agentsStore?.userId, agentIds: agentsStore?.agents.map(\.id) ?? []) }
        for request in consensusRequests {
            await consensusStore.load(sport: request.sport, dates: request.dates, force: true)
        }
    }

    /// Everything the feed is built from, reduced to numbers.
    private struct RebuildKey: Equatable {
        let games: [Int]
        let props: [Int]
        let agents: [Int]
        let agentAccess: Bool
        let insights: Bool
        let canSeeProps: Bool
        let minute: Int
    }

    private var rebuildKey: RebuildKey {
        // Load states are read so a finished fetch re-evaluates this body; the
        // revisions themselves are not observed.
        _ = store.loadState
        return RebuildKey(
            games: GamesStore.Sport.allCases.map(store.presentationRevision(for:)),
            props: [
                propsStore.matchups.count, propsStore.matchupsVersion, propsStore.nflPlayers.count, propsStore.nflPlayersVersion,
                nflBoard.revision, nbaBoard.revision,
            ],
            agents: [agentsStore?.agentsVersion ?? 0, feed.agentPicksRevision, consensusStore.revision],
            agentAccess: proAccess.isPro, insights: proAccess.hasAccess(to: .standard), canSeeProps: canSeeProps, minute: minute
        )
    }

    private var feedInput: HomeFeedBuilder.Input {
        var input = HomeFeedBuilder.Input()
        input.games = store.games
        input.nbaSignals = { [store] game in
            store.nbaSignals(gameId: game.gameId, date: game.gameDate, home: game.homeAbbr, away: game.awayAbbr)
        }
        if proAccess.isPro {
            input.consensus = { [consensusStore] sport, id in consensusStore.consensus(for: sport, gameId: id) }
        }
        input.agents = proAccess.isPro ? agentsStore?.agents ?? [] : []
        input.includesAgentPicks = proAccess.isPro
        input.includesInsights = proAccess.hasAccess(to: .standard)
        input.includesProps = canSeeProps
        if canSeeProps {
            input.mlbProps = propsStore.matchups
            input.nflPropPlayers = propsStore.nflPlayers
            input.nflSpotlight = nflBoard.spotlight
            input.nflBoard = nflBoard.homeRows
            input.nbaProps = nbaBoard.rows
            input.nbaPropDefs = nbaBoard.defs
        }
        return input
    }

    // MARK: - Picks

    private var feedHeader: some View {
        HomeFeedHeader(
            feed: feed,
            agentCount: agentsStore?.agents.count ?? 0,
            gameSports: sportsWithGames,
            onSort: { showSortSheet = true },
            searchFocused: $searchFocused
        )
        .disabled(lockedFeed)
        .accessibilityHidden(lockedFeed)
        .overlay {
            if lockedFeed {
                Button { showFeedUpgrade = true } label: {
                    Color.clear.contentShape(Rectangle())
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "lock.fill").font(.caption).padding(8)
                                .background(.regularMaterial, in: Circle()).padding(.trailing, 10)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Unlock feed filters, search and sorting")
            }
        }
    }

    // Never mount a protected row. Its background button exposes the full
    // selection to VoiceOver even when the visible label is blurred.
    private var lockedPicks: some View {
        Button { showFeedUpgrade = true } label: {
            ZStack {
                VStack(spacing: 0) {
                    HomePickSkeleton()
                    HomePickSkeleton()
                }.blur(radius: 4)
                Label("Unlock all picks", systemImage: "lock.fill")
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Unlock all picks")
    }

    private func pickRow(_ pick: HomePick) -> some View {
        HomePickRow(pick: pick, isActive: isOnScreen && pushedProp == nil && openMatchupId == nil) { openPick(pick) }
            .matchedTransitionSource(id: "pick-\(pick.id)", in: cardTransition)
            .modifier(WatchlistSwipe(pick: pick))
    }

    @ViewBuilder
    private var picksContent: some View {
        introRow.padding(.top, 8).id("home.top")
        if let staleNote {
            Label(staleNote, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                .font(.system(size: 12))
                .foregroundStyle(Color.appTextSecondary)
                .padding(.vertical, 6)
        }
        if lockedFeed, !feed.freeSlate.isEmpty {
            ForEach(feed.freeSlate.prefix(HomeFeedStore.freePickLimit)) { pickRow($0) }
            if feed.freeSlate.count > HomeFeedStore.freePickLimit { lockedPicks }
        } else if lockedFeed && isLoadingPicks {
            ForEach(0..<5, id: \.self) { _ in HomePickSkeleton() }
        } else if lockedFeed {
            Text("No picks available yet. Check back when more lines post.")
                .foregroundStyle(Color.appTextSecondary).padding(.vertical)
        } else if feed.filter.kind == .prop, !canSeeProps, !proAccess.isLoading {
            propsGate
        } else if !feed.visible.isEmpty || !feed.otherProps.isEmpty {
            if showsPropTools {
                HomePropTools(
                    sports: propToolSports, nflBoard: nflBoard, bestPicks: bestPicksStore, parlays: parlayGodStore,
                    onOpenBestPicks: { showBestPicks = true }
                )
            }
            ForEach(feed.visible) { pickRow($0) }
            if !feed.otherProps.isEmpty {
                otherPropsHeader
                ForEach(feed.otherProps) { pickRow($0) }
            }
            if feed.filter.kind == .prop, let note = propsError ?? unmatchedNote {
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(.vertical, 14)
            }
        } else if isLoadingPicks {
            ForEach(0..<6, id: \.self) { _ in HomePickSkeleton() }
        } else {
            emptyPicks
        }
        Color.clear.frame(height: 24)
    }

    private var introRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(feed.visible.isEmpty && feed.filter.kind == .prop ? "Player props" : feed.filter.isNarrowed && !feed.visible.isEmpty
                 ? "\(feed.visible.count) \(feed.visible.count == 1 ? "pick" : "picks")" : "For you")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(Color.appTextPrimary)
                .contentTransition(.numericText())
            Spacer()
            if let agentStatus {
                Button { tabStore.select(.agents) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: activity.isActive ? "waveform.path.ecg" : "checkmark").font(.system(size: 11, weight: .bold))
                        Text(agentStatus).lineLimit(1).truncationMode(.tail)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.appPrimary)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens your agents")
                .accessibilityIdentifier("home.agentStatus")
            }
        }
        .padding(.top, 2)
    }

    /// Real progress only: jobs running now, or agents that generated today.
    private var agentStatus: String? {
        let agents = (agentsStore?.agents ?? []).map(\.agent)
        guard !agents.isEmpty else { return nil }
        let working = agents.filter { activity.activeIds.contains($0.id.lowercased()) }
        if let first = working.first {
            return working.count == 1 ? "Checking · \(first.name)" : "\(working.count) agents checking"
        }
        let today = HomeFeedFormat.dateKey(Date())
        let active = agents.filter(\.isActive)
        let checked = active.filter { HomeFeedFormat.checked($0, day: today) }.count
        guard checked > 0 else { return nil }
        return checked == active.count ? (checked == 1 ? "Agent checked" : "All \(checked) checked") : "\(checked) of \(active.count) checked"
    }

    /// The Premium gate player props have always had, with a real way to unlock.
    private var propsGate: some View {
        TieredAccessGate(minimum: .premium, title: "Player props") {
            VStack(spacing: 0) { ForEach(0..<3, id: \.self) { _ in HomePickSkeleton() } }
        }
        .padding(.top, 12)
    }

    /// Tools are shortcuts, not results. Any further filter drops them.
    private var showsPropTools: Bool {
        feed.filter.kind == .prop && feed.filter.market == nil && !feed.filter.signalsOnly && feed.filter.minimumAgents == 0
            && feed.filter.normalizedQuery.isEmpty
    }

    private var propToolSports: [GamesStore.Sport] { feed.filter.sport.map { [$0] } ?? feed.sports.filter(feed.propSlate.sports.contains) }

    private var otherPropsHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(feed.visible.isEmpty ? "Posted props" : "More posted props") (\(feed.otherProps.count))")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color.appTextPrimary)
            Text("Recent games lean neither way")
                .font(.system(size: 12))
                .foregroundStyle(Color.appTextSecondary)
        }
        .padding(.top, 20)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("home.otherProps")
    }

    /// Set only when a league in view failed and nothing was loaded for it.
    private var propsError: String? {
        let failed = propSports.filter { sport in
            guard feed.filter.sport == nil || feed.filter.sport == sport else { return false }
            switch sport {
            case .mlb: return propsStore.errorMessage(.mlb) != nil
            case .nfl: return propsStore.errorMessage(.nfl) != nil
            case .nba: return nbaBoard.errorMessage != nil && nbaBoard.rows.isEmpty
            default: return false
            }
        }
        guard !failed.isEmpty else { return nil }
        return "\(failed.map(\.label).joined(separator: " and ")) player props couldn't load. Check your connection and try again."
    }

    /// Players whose game is not on the board yet. They have no matchup to open,
    /// so they are counted here instead of listed.
    private var unmatchedNote: String? {
        let unmatched = feed.propSlate.unmatched.filter { feed.filter.sport == nil || feed.filter.sport == $0.key }.values.reduce(0, +)
        // Under a further filter the count would claim more than is known.
        guard unmatched > 0, showsPropTools else { return nil }
        return "\(unmatched) more \(unmatched == 1 ? "player has props" : "players have props") posted. They appear here once their matchup loads."
    }

    private var isLoadingProps: Bool {
        guard canSeeProps else { return false }
        return (propsStore.isLoadingMLB && !propsStore.hasLoadedMLB) || (propsStore.isLoadingNFL && !propsStore.hasLoadedNFL)
            || (nflBoard.isLoading && nflBoard.pages.isEmpty) || (nbaBoard.isLoading && nbaBoard.rows.isEmpty)
    }

    private var isLoadingPicks: Bool {
        if !feed.hasBuilt || proAccess.isLoading { return true }
        let gamesPending = GamesStore.Sport.allCases.contains { (store.loadState[$0] == .idle || store.isLoading(sport: $0)) && gameCount($0) == 0 }
        // A prop needs its game too: until both slates are in, it cannot be listed.
        if feed.filter.kind == .prop { return isLoadingProps || gamesPending }
        return feed.filter.kind == .game ? gamesPending : gamesPending || isLoadingProps
    }

    /// Named when a league failed to refresh and its older numbers are showing.
    private var staleNote: String? {
        let stale = GamesStore.Sport.displayOrder().filter { store.errorMessage(sport: $0) != nil && gameCount($0) > 0 }
        guard !stale.isEmpty else {
            guard let saved = store.restoredAt.filter({ gameCount($0.key) > 0 }).values.min() else { return nil }
            return "Saved at \(saved.formatted(date: .omitted, time: .shortened)) · Updating…"
        }
        let oldest = stale.compactMap { store.lastFetched[$0] ?? store.restoredAt[$0] }.min()
        let since = oldest.map { " Showing lines from \($0.formatted(date: .omitted, time: .shortened))." } ?? ""
        return "Couldn't refresh \(stale.map(\.label).joined(separator: ", "))." + since
    }

    @ViewBuilder
    private var emptyPicks: some View {
        let failed = GamesStore.Sport.allCases.filter { store.errorMessage(sport: $0) != nil }
        VStack(alignment: .leading, spacing: 14) {
            if feed.filter.kind == .prop, let propsError {
                Text(propsError)
                emptyButton("Try again") { Task { await refreshEverything() } }
            } else if feed.filter.kind == .prop, let unmatchedNote {
                Text(unmatchedNote)
                emptyButton("Try again") { Task { await refreshEverything() } }
            } else if feed.filter.minimumAgents > 0 && !feed.picks.contains(where: { !$0.agents.isEmpty }) {
                Text(activity.isActive ? "Your agents are still checking games." : "Your agents have no picks on the upcoming slate yet.")
                emptyButton("View agents") { tabStore.select(.agents) }
                emptyButton("Clear filters") { feed.filter.clear() }
            } else if feed.filter.isNarrowed {
                Text(feed.filter.kind == .prop && !feed.hasProps ? "No player props are posted right now." : "No picks match these filters.")
                emptyButton("Clear filters") { feed.filter.clear() }
            } else if failed.count == GamesStore.Sport.allCases.count {
                Text("Picks couldn't load. Check your connection and try again.")
                emptyButton("Try again") { Task { await refreshEverything() } }
            } else {
                Text("Nothing on the board stands out from the market right now.")
                emptyButton("Browse matchups") { feed.mode = .matchups }
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(Color.appTextSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 20)
    }

    private func emptyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.appSurface)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(Color.appTextPrimary, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.empty.action")
    }

    // MARK: - Tool banners

    /// Per-sport analytics tool banners (HoneydewOptionCard promo cards) shown
    /// above the matchup list for the leagues shown — a swipeable paged carousel
    /// (one banner per page) with dot indicators, instead of a tall stack.
    @ViewBuilder
    private var toolBanners: some View {
        let tools = visibleTools
        if !tools.isEmpty {
            VStack(spacing: 8) {
                // Paged TabView for native horizontal swipe. Fixed height —
                // `.page` TabViews don't size to content — set to the
                // HoneydewOptionCard's own 64pt min height so this matches
                // the Props page's "Best MLB Props" banner exactly.
                TabView(selection: $toolPage) {
                    ForEach(Array(tools.enumerated()), id: \.element.id) { index, tool in
                        ToolBannerCard(tool: tool) { selectedTool = tool }
                            .padding(.horizontal, 12)
                            .tag(index)
                    }
                }
                .frame(height: 64)
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.appQuick, value: toolPage)

                if tools.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(tools.indices, id: \.self) { i in
                            Circle()
                                .fill(i == toolPage ? Color.appPrimary : Color.appBorder)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .animation(.appQuick, value: toolPage)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 6)
        }
    }

    /// Tool banners for the leagues shown, minus any NBA/NCAAB model-accuracy
    /// tool whose report currently has no rows. We key off "report has rows"
    /// (rather than a loaded-empty flag) so the banner simply appears once the
    /// slate populates and never flashes in during the offseason fetch.
    private var visibleTools: [SportTool] {
        matchupSports.flatMap(SportTool.tools(for:)).filter { tool in
            switch tool.category {
            case .ncaabAccuracy: return !ncaabAccuracy.games.isEmpty
            default:             return true
            }
        }
    }

    // MARK: - Toolbar

    /// Wordmark leading, Settings gear trailing. Sorting lives beside the search
    /// field. WagerBot launcher hidden app-wide — see MainTabToolbar.swift's
    /// WagerBotToolbarButton.
    @ToolbarContentBuilder
    private var mainToolbar: some ToolbarContent {
        WagerProofLeadingToolbarItem(isActive: tabStore.selected == .games)
        ToolbarItemGroup(placement: .topBarTrailing) {
            WatchlistToolbarButton(auth: auth, anchorsLightning: true)
            SettingsToolbarButton(tabStore: tabStore)
        }
    }

    // MARK: - Matchups

    private func gameCount(_ sport: GamesStore.Sport) -> Int {
        switch sport {
        case .nfl: return store.games.nfl.count
        case .cfb: return store.games.cfb.count
        case .nba: return store.games.nba.count
        case .ncaab: return store.games.ncaab.count
        case .mlb: return store.games.mlb.count
        }
    }

    private var sportsWithGames: [GamesStore.Sport] { GamesStore.Sport.displayOrder().filter { gameCount($0) > 0 } }

    private var matchupSports: [GamesStore.Sport] { feed.filter.sport.map { [$0] } ?? sportsWithGames }

    /// A game stays listed when it fits the search text, and when any other pill
    /// is on, only when it has a pick that fits every pill.
    private func isListed(_ sport: GamesStore.Sport, id: String, names: [String?]) -> Bool {
        let hasPick = feed.visibleGameKeys.contains(HomeFeedStore.gameKey(sport, id))
        if feed.filter.needsMatchingPick { return hasPick }
        let query = feed.filter.normalizedQuery
        return query.isEmpty || hasPick || names.contains { HomeFeedFormat.fold($0 ?? "").contains(query) }
    }

    private func hasListedGame(_ sport: GamesStore.Sport) -> Bool {
        switch sport {
        case .nfl: return store.games.nfl.contains { isListed(.nfl, id: GameConsensusKey.nfl($0), names: [$0.awayTeam, $0.homeTeam, $0.awayAb, $0.homeAb]) }
        case .cfb: return store.games.cfb.contains { isListed(.cfb, id: GameConsensusKey.cfb($0), names: [$0.awayTeam, $0.homeTeam]) }
        case .nba: return store.games.nba.contains { isListed(.nba, id: GameConsensusKey.nba($0), names: [$0.awayTeam, $0.homeTeam, $0.awayAbbr, $0.homeAbbr]) }
        case .ncaab: return store.games.ncaab.contains { isListed(.ncaab, id: GameConsensusKey.ncaab($0), names: [$0.awayTeam, $0.homeTeam, $0.awayTeamAbbrev, $0.homeTeamAbbrev]) }
        case .mlb: return store.games.mlb.contains { isListed(.mlb, id: GameConsensusKey.mlb($0), names: [$0.awayTeamName, $0.homeTeamName, $0.awayAbbr, $0.homeAbbr]) }
        }
    }

    /// Rendered as direct children of the LazyVStack so off-screen cards stay
    /// unbuilt.
    @ViewBuilder
    private var matchupsContent: some View {
        let sports = matchupSports
        if feed.filter.kind == .prop, !canSeeProps, !proAccess.isLoading {
            propsGate.padding(.horizontal, 16)
        } else if let sport = feed.filter.sport, gameCount(sport) == 0 {
            if store.loadState[sport] == .idle || store.isLoading(sport: sport) {
                loadingSkeleton
            } else if let message = store.errorMessage(sport: sport) {
                errorState(message)
            } else {
                emptyTile(for: sport, systemImage: sportSymbol(sport))
            }
        } else if sports.isEmpty {
            if GamesStore.Sport.allCases.contains(where: { store.isLoading(sport: $0) || store.loadState[$0] == .idle }) {
                loadingSkeleton
            } else if let message = GamesStore.Sport.allCases.lazy.compactMap({ store.errorMessage(sport: $0) }).first {
                errorState(message)
            } else {
                emptyTile(for: store.selectedSport, systemImage: sportSymbol(store.selectedSport))
            }
        } else if !sports.contains(where: hasListedGame) {
            noMatchupsState
        } else {
            if let staleNote {
                Label(staleNote, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appTextSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
            }
            let listed = sports.filter(hasListedGame)
            ForEach(listed) { sport in
                if listed.count > 1 { leagueHeader(sport) }
                switch sport {
                case .nfl: nflDateSections
                case .cfb: cfbDateSections
                case .ncaab: ncaabDateSections
                case .mlb: mlbDateSections
                case .nba: nbaDateSections
                }
            }
        }
    }

    private func leagueHeader(_ sport: GamesStore.Sport) -> some View {
        Text(sport.label)
            .font(.system(size: 19, weight: .bold))
            .foregroundStyle(Color.appTextPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .accessibilityAddTraits(.isHeader)
    }

    private func sportSymbol(_ sport: GamesStore.Sport) -> String {
        switch sport {
        case .mlb: return "baseball"
        case .nba, .ncaab: return "basketball"
        case .nfl: return "football"
        case .cfb: return "graduationcap"
        }
    }

    private var noMatchupsState: some View {
        ContentUnavailableView {
            Label("No matching matchups", systemImage: "magnifyingglass")
        } description: {
            Text("No games fit your search and filters.")
        } actions: {
            Button("Clear filters") { feed.filter.clear() }
                .buttonStyle(.borderedProminent)
                .tint(Color.appPrimary)
        }
        .frame(minHeight: 220)
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private var loadingSkeleton: some View {
        VStack(spacing: 8) {
            // No forced height — the skeleton sizes to GameRowCard's natural
            // footprint so the crossfade to loaded cards doesn't shift layout.
            ForEach(0..<5, id: \.self) { _ in
                GameCardShimmer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 16)
        .transition(.opacity)
    }

    private func errorState(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Failed to load games", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button { Task { await store.refreshAll(force: true) } } label: {
                Label("Retry", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.appPrimary)
        }
        .padding(.top, 40)
    }

    // MARK: - Agent consensus

    /// One league plus EVERY distinct game date currently on its board. The
    /// array is the `.task(id:)` key, so the fetch re-runs when a slate lands or
    /// gains a day — MLB's feed spans today AND tomorrow, and a single-date call
    /// would leave tomorrow's cards permanently unflagged. Dates come from the
    /// unfiltered slate because the server-side threshold is computed over the
    /// whole day regardless of what the user has searched for.
    private struct ConsensusRequest: Equatable {
        let sport: GamesStore.Sport
        let dates: [String]
    }

    private var activeConsensusRequests: [ConsensusRequest] {
        guard scenePhase == .active, tabStore.selected == .games, !HomeFeedEnvironment.isFixture else { return [] }
        return consensusRequests
    }

    private var consensusRequests: [ConsensusRequest] {
        sportsWithGames.map { sport in
            let raw: [String]
            switch sport {
            case .nfl: raw = store.games.nfl.map(\.gameDate)
            case .cfb: raw = store.games.cfb.map(\.gameDate)
            case .nba: raw = store.games.nba.map(\.gameDate)
            case .ncaab: raw = store.games.ncaab.map(\.gameDate)
            case .mlb: raw = store.games.mlb.map(\.officialDate)
            }
            return ConsensusRequest(sport: sport, dates: GameConsensusKey.dates(raw))
        }
    }

    private func presentationKey(for sport: GamesStore.Sport) -> GamesPresentationKey {
        GamesPresentationKey(
            revision: store.presentationRevision(for: sport),
            filter: feed.filter,
            feedRevision: feed.revision,
            sortMode: store.sortModes[sport] ?? .time
        )
    }

    // MARK: - Per-sport date Sections

    @ViewBuilder
    private var nflDateSections: some View {
        let games = store.sortedNFL().filter { isListed(.nfl, id: GameConsensusKey.nfl($0), names: [$0.awayTeam, $0.homeTeam, $0.awayAb, $0.homeAb]) }
        if !games.isEmpty {
            let sections = presentationCache.nflSections(key: presentationKey(for: .nfl)) {
                GameDateGrouping.group(
                    games,
                    key: { GameDateGrouping.dateKey(from: $0.gameDate) },
                    label: { GameCardFormatting.formatCompactDate($0.gameDate) }
                )
            }
            ForEach(sections, id: \.key) { section in
                Section {
                    ForEach(section.items) { game in
                        NFLGameCard(
                            game: game,
                            consensus: consensusStore.consensus(for: .nfl, gameId: GameConsensusKey.nfl(game)),
                            deferPicks: store.restoredAt[.nfl] != nil && store.isLoading(sport: .nfl)
                        ) {
                            open(nil) { nflSheetStore.openGameSheet(game) }
                        }
                        .environment(\.feedConsensusPhase, consensusStore.phase(for: .nfl, date: section.key))
                        .matchedTransitionSource(id: "nfl-\(game.id)", in: cardTransition)
                        .padding(.horizontal, 12)
                    }
                } header: {
                    sectionHeader(section.label)
                }
            }
        }
    }

    @ViewBuilder
    private var cfbDateSections: some View {
        let games = store.sortedCFB().filter { isListed(.cfb, id: GameConsensusKey.cfb($0), names: [$0.awayTeam, $0.homeTeam]) }
        if !games.isEmpty {
            let sections = presentationCache.cfbSections(key: presentationKey(for: .cfb)) {
                GameDateGrouping.group(
                    games,
                    key: { GameDateGrouping.dateKey(from: $0.gameDate) },
                    label: { GameCardFormatting.formatCompactDate($0.gameDate) }
                )
            }
            ForEach(sections, id: \.key) { section in
                Section {
                    ForEach(section.items) { game in
                        CFBGameCard(
                            game: game,
                            consensus: consensusStore.consensus(for: .cfb, gameId: GameConsensusKey.cfb(game)),
                            deferPicks: store.restoredAt[.cfb] != nil && store.isLoading(sport: .cfb)
                        ) {
                            open(nil) { cfbSheetStore.openGameSheet(game) }
                        }
                        .environment(\.feedConsensusPhase, consensusStore.phase(for: .cfb, date: section.key))
                        .matchedTransitionSource(id: "cfb-\(game.id)", in: cardTransition)
                        .padding(.horizontal, 12)
                    }
                } header: {
                    sectionHeader(section.label)
                }
            }
        }
    }

    @ViewBuilder
    private var ncaabDateSections: some View {
        let games = store.sortedNCAAB().filter { isListed(.ncaab, id: GameConsensusKey.ncaab($0), names: [$0.awayTeam, $0.homeTeam, $0.awayTeamAbbrev, $0.homeTeamAbbrev]) }
        if !games.isEmpty {
            let sections = presentationCache.ncaabSections(key: presentationKey(for: .ncaab)) {
                GameDateGrouping.group(
                    games,
                    key: { GameDateGrouping.dateKey(from: $0.gameDate) },
                    label: { GameCardFormatting.formatCompactDate($0.gameDate) }
                )
            }
            ForEach(sections, id: \.key) { section in
                Section {
                    ForEach(section.items) { game in
                        NCAABGameCard(
                            game: game,
                            consensus: consensusStore.consensus(for: .ncaab, gameId: GameConsensusKey.ncaab(game)),
                            signalCount: store.ncaabSignalCount(gameId: game.gameId)
                        ) {
                            open(nil) { ncaabSheetStore.openGameSheet(game) }
                        }
                        .environment(\.feedConsensusPhase, consensusStore.phase(for: .ncaab, date: section.key))
                        .matchedTransitionSource(id: "ncaab-\(game.id)", in: cardTransition)
                        .padding(.horizontal, 12)
                    }
                } header: {
                    sectionHeader(section.label)
                }
            }
        }
    }

    @ViewBuilder
    private var mlbDateSections: some View {
        let games = store.sortedMLB().filter { isListed(.mlb, id: GameConsensusKey.mlb($0), names: [$0.awayTeamName, $0.homeTeamName, $0.awayAbbr, $0.homeAbbr]) }
        if !games.isEmpty {
            let sections = presentationCache.mlbSections(key: presentationKey(for: .mlb)) {
                GameDateGrouping.group(
                    games,
                    key: { GameDateGrouping.dateKey(from: $0.officialDate) },
                    label: { MLBFormatting.dateLabel($0.officialDate) }
                )
            }
            ForEach(sections, id: \.key) { section in
                Section {
                    ForEach(section.items) { game in
                        MLBGameCard(
                            game: game,
                            consensus: consensusStore.consensus(for: .mlb, gameId: GameConsensusKey.mlb(game))
                        ) {
                            open(nil) { mlbSheetStore.openGameSheet(game) }
                        }
                        .environment(\.feedConsensusPhase, consensusStore.phase(for: .mlb, date: section.key))
                        .matchedTransitionSource(id: "mlb-\(game.id)", in: cardTransition)
                        .padding(.horizontal, 12)
                    }
                } header: {
                    sectionHeader(section.label)
                }
            }
        }
    }

    @ViewBuilder
    private var nbaDateSections: some View {
        let games = store.sortedNBA().filter { isListed(.nba, id: GameConsensusKey.nba($0), names: [$0.awayTeam, $0.homeTeam, $0.awayAbbr, $0.homeAbbr]) }
        if !games.isEmpty {
            let sections = presentationCache.nbaSections(key: presentationKey(for: .nba)) {
                GameDateGrouping.group(
                    games,
                    key: { GameDateGrouping.dateKey(from: $0.gameDate) },
                    label: { GameCardFormatting.formatCompactDate($0.gameDate) }
                )
            }
            ForEach(sections, id: \.key) { section in
                Section {
                    ForEach(section.items) { game in
                        NBAGameCard(
                            game: game,
                            consensus: consensusStore.consensus(for: .nba, gameId: GameConsensusKey.nba(game)),
                            signalCount: store.nbaSignals(gameId: game.gameId, date: game.gameDate, home: game.homeAbbr, away: game.awayAbbr).count
                        ) {
                            open(nil) { nbaSheetStore.openGameSheet(game) }
                        }
                        .environment(\.feedConsensusPhase, consensusStore.phase(for: .nba, date: section.key))
                        .matchedTransitionSource(id: "nba-\(game.id)", in: cardTransition)
                        .padding(.horizontal, 12)
                    }
                } header: {
                    sectionHeader(section.label)
                }
            }
        }
    }

    /// Section header rendered above each per-date group of cards. Scrolls
    /// inline with the content (not pinned).
    @ViewBuilder
    private func sectionHeader(_ label: String) -> some View {
        HStack {
            Text(label.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Color.appTextSecondary)
                // Align the date label's leading edge with the card content
                // (card sits 12 from the screen + ~7 content inset) so the date
                // lines up with the matchup rather than floating to its left.
                .padding(.leading, 20)
                .padding(.trailing, 16)
                .padding(.vertical, 6)
            Spacer(minLength: 0)
        }
    }

    /// Empty state for a sport with no games on the board. Copy is season-aware
    /// (see `SportSeason`): out of season we point the user at the season start
    /// date; in season an empty board means the slate is mid-refresh.
    @ViewBuilder
    private func emptyTile(for sport: GamesStore.Sport, systemImage: String) -> some View {
        let copy = SportSeason.emptyCopy(for: sport)
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Color.appTextMuted)
            VStack(spacing: 6) {
                Text(copy.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                Text(copy.message)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 220)
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
    }
}

#Preview {
    GamesView()
}
