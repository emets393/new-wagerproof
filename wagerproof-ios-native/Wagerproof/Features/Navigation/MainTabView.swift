import WagerproofServices
import SwiftUI
import WagerproofDesign
import WagerproofStores
import WagerproofModels

/// The signed-in app's tab shell. Three visible content tabs plus a detached
/// Search role (iOS 18+ — renders as a separate pill outside the bar on
/// iOS 26, as another tab cell on iOS 18.x):
///
///     Home · Agents · Outliers       🔍 (detached)
///
/// Home mixes game picks and player props in one feed and holds the matchup
/// list. Generic props links open the filtered feed. Specific picks open the
/// corresponding player and market.
/// The live Scoreboard tab was removed (the code stays in `Features/Scoreboard/`
/// for a possible future return).
///
/// Settings was removed from the bar; it now opens as a PUSHED PAGE on the
/// active tab's own `NavigationStack` (tap the WagerProof wordmark in the
/// top-leading slot), driven by `MainTabStore.isSettingsPresented` and the
/// per-tab `.wagerProofSettingsDestination`. Picks, Roast, Feature Requests,
/// and the Learn walkthrough still present as sheets from this same shell —
/// chained sheets inside a child view orphan presentations on iOS, so the
/// shell is the single source of truth for those modals.
///
/// Why the new `Tab(...)` builder API (iOS 18+) instead of `.tabItem`:
///   The detached-search-icon pattern the user asked for requires
///   `Tab(role: .search)`. That role isn't expressible on `.tabItem`. The
///   project's deployment target was bumped to iOS 18.0 in `project.yml` /
///   `Package.swift` to unlock it.
struct MainTabView: View {
    @Environment(ProAccessStore.self) private var access
    @State private var showAccessPreview = false
    @Environment(AchievementsStore.self) private var achievements
    @State private var celebratedAchievement: Achievement?
    @State private var celebratingId: String?
    @Environment(RootRouter.self) private var rootRouter
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var scenePhase
    // B21 — the Learn WagerProof walkthrough is presented globally from this
    // shell so any screen can call `learnStore.openSheet(...)` and the sheet
    // mounts in one well-known place.
    @Environment(LearnWagerProofStore.self) private var learnStore
    @Environment(AdminModeStore.self) private var adminMode
    #if DEBUG
    @Environment(DebugDataModeStore.self) private var debugDataMode
    @State private var didApplyHarness = false
    #endif
    @State private var tabStore: MainTabStore
    // Per-sport game-detail stores live at the tab shell so every surface
    // (GamesView grid, OutliersView matchup cards, SearchView results) can
    // open the same detail page via the same store. GamesView's
    // NavigationStack observes these and pushes the detail screen when
    // `selectedGame` flips non-nil.
    @State private var nflSheetStore = NFLGameSheetStore()
    @State private var cfbSheetStore = CFBGameSheetStore()
    @State private var nbaSheetStore = NBAGameSheetStore()
    @State private var ncaabSheetStore = NCAABGameSheetStore()
    @State private var mlbSheetStore = MLBGameSheetStore()
    // GamesStore also lives at the tab shell so OutliersView / SearchView
    // can look up the actual typed game model from an alert's gameId
    // before asking the corresponding sport sheet store to open it.
    @State private var gamesStore = GamesStore()
    // Search state belongs to the tab shell so iOS 26+ can morph the detached
    // search tab itself into the active field. Keeping this inside SearchView
    // forced SwiftUI to render a second field in that page's navigation bar.
    @State private var searchStore = SearchStore()
    // PropsStore is hoisted to the shell so Home, Search and the MLB
    // game-detail "Player Props" widget read the same player-prop slate (one
    // fetch, shared 5-min cache) and link to the same detail pages.
    @State private var propsStore = PropsStore()
    @State private var nflPropBoardStore = NflPropBoardStore()
    @State private var nbaPropBoardStore = NbaPropBoardStore()
    // Home's filters and built feed. At the shell so a deep link or a tab switch
    // never resets what the user was looking at.
    @State private var homeFeedStore = HomeFeedStore()
    /// Which of the user's agents are working. Shared because agent pages report
    /// the runs they follow into it.
    private let agentActivity = AgentActivityStore.shared
    // MLB trends + F5 slates live at the shell so the game-detail widgets and
    // SearchView's insight chips share one fetch. NOT eagerly hydrated —
    // sheets/carousel/search hydrate lazily via TTL-guarded calls.
    @State private var mlbTrendsStore = MLBBettingTrendsStore()
    @State private var mlbF5Store = MLBF5SplitsStore()
    // Outliers trend slate is shell-hoisted so the Outliers tab AND SearchView's
    // "Outliers" results section read the same fetch. Lazily hydrated by whichever
    // surface is used first (the tab's `.task` or search's first query).
    @State private var outliersTrendsStore = OutliersTrendsStore()
    // Agents data is lightweight compared with the SpriteKit/Canvas UI. Keep the
    // store alive at the shell and prefetch it independently so the first Agents
    // tap only mounts presentation work, and Search can reuse the same owned-agent
    // results without constructing AgentsView first.
    @State private var rankings = LeaderboardStore()
    @State private var agentsStore = AgentsStore()
    // Parlay God tickets feed four surfaces (Outliers rail, Search rail,
    // Props Cheats, matchup widgets) — one fetch + one leg pool at the shell.
    @State private var parlayGodStore = ParlayGodStore()
    // Agent consensus is shell-hoisted so the games feed strip and the
    // game-detail "Agent Consensus" widget share ONE slate fetch. The flag
    // threshold is computed over the whole day's pick volume, so a per-sheet
    // store would re-run the same RPC for every game the user opens.
    @State private var agentConsensusStore = AgentConsensusStore()

    /// Production callers use the default initializer. The screenshot harness
    /// can pass a starting tab + an optional pre-opened side menu so reviewer
    /// parity grids cover all five slots plus the hamburger sheet.
    init(initialTab: MainTabStore.Tab = .games, openSideMenu: Bool = false) {
        let store = MainTabStore()
        store.select(initialTab)
        if openSideMenu { store.isSideMenuPresented = true }
        _tabStore = State(initialValue: store)
        #if DEBUG
        // Harness hook: `-gamesSport nfl` lands Home's matchups on one league.
        // `-propsSport nfl` is applied with the other Home arguments below.
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-gamesSport"), idx + 1 < args.count,
           let sport = GamesStore.Sport(rawValue: args[idx + 1].lowercased()) {
            gamesStore.selectedSport = sport
        }
        #endif
    }

    private func openDeepLink(_ route: DeepLinkRoute) {
        // A story opens over the shell; every other route picks a tab.
        if case .story(let id) = route {
            Task { await StoryPresenter.shared.open(id: id) }
            return
        }
        tabStore.apply(deepLink: route)
        AnalyticsService.shared.reached(tabStore.selected == .games ? "feed" : tabStore.selected.rawValue)
    }

    /// The feed already holds a photo for every player on today's prop boards.
    private func storyHeadshot(_ pick: StoryPick) -> URL? {
        guard let player = pick.player else { return nil }
        return homeFeedStore.picks
            .first { $0.prop?.playerName.caseInsensitiveCompare(player) == .orderedSame }?
            .prop?.headshotURL.flatMap { URL(string: $0) }
    }

    /// A story's Open game button: the player's prop page for a prop, the game
    /// card for everything else. The story has already closed.
    private func openStoryGame(_ pick: StoryPick) {
        guard let sport = StoryPickActions.sport(pick) else { return }
        if pick.market == "prop", let player = pick.player {
            tabStore.openProps(HomePropsLink(sport: sport.rawValue, player: player, market: pick.propMarket))
            return
        }
        // `select` on the tab already showing means "scroll to top", so only switch.
        if tabStore.selected != .games { tabStore.select(.games) }
        guard let key = pick.gameKey?.lowercased() else { return }
        func hit(_ id: String) -> Bool { HomeFeedStore.gameKey(sport, id) == key }
        switch sport {
        case .nfl:
            if let game = gamesStore.games.nfl.first(where: { hit(GameConsensusKey.nfl($0)) }) { return nflSheetStore.openGameSheet(game) }
        case .cfb:
            if let game = gamesStore.games.cfb.first(where: { hit(GameConsensusKey.cfb($0)) }) { return cfbSheetStore.openGameSheet(game) }
        case .nba:
            if let game = gamesStore.games.nba.first(where: { hit(GameConsensusKey.nba($0)) }) { return nbaSheetStore.openGameSheet(game) }
        case .ncaab:
            if let game = gamesStore.games.ncaab.first(where: { hit(GameConsensusKey.ncaab($0)) }) { return ncaabSheetStore.openGameSheet(game) }
        case .mlb:
            if let game = gamesStore.games.mlb.first(where: { hit(GameConsensusKey.mlb($0)) }) { return mlbSheetStore.openGameSheet(game) }
        }
        // Not on the loaded slate (it finished, or that league has not loaded):
        // land them on its feed rather than nowhere.
        if access.hasSubscription { homeFeedStore.filter.sport = sport }
    }

    var body: some View {
        @Bindable var binding = tabStore
        TabView(selection: $binding.selected) {
            Tab("Home", systemImage: "trophy.fill", value: MainTabStore.Tab.games) {
                gamesTab
            }

            Tab("Agents", systemImage: "brain.head.profile", value: MainTabStore.Tab.agents) {
                agentsTab
            }

            Tab("Outliers", systemImage: "chart.line.uptrend.xyaxis", value: MainTabStore.Tab.outliers) {
                outliersTab
            }

            // Detached search role (iOS 18+). On iOS 26 this renders as a
            // standalone pill outside the bar; on 18.x it falls back to a
            // fifth tab cell. Don't use `role: .prominent` here: it drops the
            // search semantics (no field-morph transition).
            // Needs a `value:` because `TabView(selection:)` requires every
            // `Tab` to share a value type. SearchView owns its own
            // NavigationStack and calls back into the tab shell via the
            // env-injected `MainTabStore` to switch tabs / open detail
            // sheets on result tap.
            Tab(value: MainTabStore.Tab.search, role: .search) {
                SearchView(store: searchStore)
            }
        }
        // SearchView owns the searchable modifier so it cannot leak an extra
        // navigation-bar field into every content tab.
        //
        // Deliberately NOT `.tabViewSearchActivation(.searchTabSelection)`:
        // that focuses the field and throws the keyboard up the instant the
        // search tab is tapped, burying the Explore rail. Default
        // (`.automatic`) lands on the search page with the field idle — the
        // user taps it when they actually want to type. The cost is that on
        // iOS 27 the search tab is no longer prominent-by-default (that
        // appearance is tied to selection auto-activating search; see
        // UITabBarController.prominentTabIdentifier).
        // Brand green tint replaces the system blue accent. Matches RN's
        // hardcoded `#00E676` active tab color in the FloatingTabBar.
        .tint(Color(hex: 0x00E676))
        .padding(.top, access.isPreviewing ? 44 : 0)
        .overlay(alignment: .top) {
            if access.isPreviewing {
                HStack(spacing: 12) {
                    Button { showAccessPreview = true } label: {
                        Label("Preview: \(access.planTitle)", systemImage: "viewfinder")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Spacer(minLength: 4)
                    Button("Reset") { access.previewMode = .actual }
                        .font(.system(size: 12, weight: .bold))
                        .accessibilityIdentifier("entitlementPreview.bannerReset")
                }
                .foregroundStyle(Color.appTextPrimary)
                .padding(.horizontal, 20).frame(minHeight: 44)
                .background(Color.appPrimary.opacity(0.12))
                .accessibilityIdentifier("entitlementPreview.banner")
            }
        }
        .sheet(isPresented: $showAccessPreview) { SecretSettingsView() }
        // Collapse the tab bar into a compact pill as the user scrolls down
        // a tab's content, expanding again on scroll up (iOS 26 Liquid Glass
        // behavior). No-op on earlier OSes.
        .tabBarMinimizeOnScroll()
        .overlay { AgentThinkingBubble(isActive: agentActivity.isActive) }
        // Connectivity is app-shell state, not tab state. One persistent
        // monitor avoids starting/canceling four NWPathMonitor instances while
        // the user hops among retained tabs.
        .overlay(alignment: .top) {
            OfflineBanner()
        }
        // Draw outside the navigation bar so its glass doesn't clip the save effect.
        .overlay {
            WatchlistSaveFeedback(user: WatchlistStore.user(auth)).id(tabStore.selected)
        }
        .watchlistSheet(auth: auth, feed: homeFeedStore, games: gamesStore)
        .environment(tabStore)
        .environment(gamesStore)
        .environment(propsStore)
        .environment(nflPropBoardStore)
        .environment(nbaPropBoardStore)
        .modifier(PicksWidgetSync(feed: homeFeedStore, games: gamesStore, agents: agentsStore))
        .environment(homeFeedStore)
        .environment(mlbTrendsStore)
        .environment(mlbF5Store)
        .environment(outliersTrendsStore)
        .environment(agentsStore)
        .environment(rankings)
        .task(id: access.isPro || access.isAdmin ? currentUserId : nil) {
            guard currentUserId != nil, access.isPro || access.isAdmin else { return }
            #if DEBUG
            if ScreenshotHarness.isActive && !ScreenshotHarness.liveAgentRoster { return }
            #endif
            await rankings.refreshCrowns()
        }
        .environment(parlayGodStore)
        .environment(agentConsensusStore)
        .environment(nflSheetStore)
        .environment(cfbSheetStore)
        .environment(nbaSheetStore)
        .environment(ncaabSheetStore)
        .environment(mlbSheetStore)
        // Settings is NOT presented from the shell anymore — each tab pushes it
        // onto its own NavigationStack via `.wagerProofSettingsDestination`
        // (tapping the WagerProof wordmark). That makes it a real page (slides
        // in from the right, keeps the app's nav feel) instead of a modal cover
        // that read as a bottom sheet. `MainTabStore.isSettingsPresented` is
        // still the single flag the wordmark, side menu, and WagerBot upsell
        // flip; the per-tab destination consumes it for the on-screen tab.
        //
        // WagerBot chat is now a real PAGE pushed onto each tab's own
        // NavigationStack via `.wagerProofChatDestination` (same treatment as
        // Settings), not a bottom sheet. The sparkles toolbar icon flips
        // `isChatPresented`; the active tab's destination consumes it. The tab
        // shell's `.environment(...)` values (below) propagate into the pushed
        // page automatically, so no re-injection is needed.
        .sheet(isPresented: $binding.isSideMenuPresented) {
            SideMenuSheet()
                .environment(tabStore)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        // Feature Requests (B09) lives outside the visible tab bar. We
        // present it from the tab shell as a sheet so the side menu can
        // dismiss itself first and then flip the flag — sheets can't be
        // chained inside another sheet without flicker.
        .sheet(isPresented: $binding.isStoriesPresented) {
            // The reader is a full-screen cover on this same shell, and iOS
            // will not put one over an open sheet: close the list, then open.
            StoryListView { id in
                tabStore.isStoriesPresented = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    Task { await StoryPresenter.shared.open(id: id) }
                }
            }
        }
        .sheet(isPresented: $binding.isFeatureRequestsPresented) {
            FeatureRequestsView()
                .environment(tabStore)
        }
        // Roast (B19) — same side-menu-then-cover pattern as Feature
        // Requests, but presented as a full-screen cover so the immersive
        // gradient + bottom mic CTA fill the screen.
        .fullScreenCover(isPresented: $binding.isRoastPresented) {
            RoastView()
                .environment(tabStore)
        }
        // Edge Stories: the intro and story page sit over the whole shell, and
        // their Open game button hands back to it. See .claude/docs/36_edge_stories.md.
        .modifier(StoryCover(user: WatchlistStore.user(auth), headshot: storyHeadshot, onOpen: openStoryGame))
        .sheet(item: $celebratedAchievement, onDismiss: {
            if let id = celebratingId { achievements.acknowledgeCelebration(id) }
            celebratingId = nil
        }) { item in
            AchievementUnlockedSheet(item: item) { celebratedAchievement = nil }
        }
        .task(id: achievements.pendingCelebrations) {
            guard let id = achievements.pendingCelebrations.first else { return }
            // Wait for existing sheets and transitions; never clobber a paywall or another modal.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows).first { $0.isKeyWindow }
                if UIApplication.shared.applicationState == .active,
                   window?.rootViewController?.presentedViewController == nil,
                   celebratedAchievement == nil, celebratingId == nil {
                    celebratingId = id
                    celebratedAchievement = achievements.achievement(id: id)
                    return
                }
            }
        }
        .onChange(of: achievements.userId) { _, _ in
            celebratingId = nil
            celebratedAchievement = nil
        }
        .onChange(of: tabStore.selected) { _, _ in
            Task { await achievements.refresh() }
        }
        // Newly settled picks since the last visit. Waits its turn behind medals.
        .agentResultsRecap(userId: currentUserId, agents: agentsStore, tabs: tabStore)
        // B21 — global Learn WagerProof walkthrough sheet.
        .sheet(item: Bindable(learnStore).activeTopic) { _ in
            LearnWagerProofBottomSheet(store: learnStore)
        }
        // Consume any deep link that arrived before `.ready` (or while we
        // were already there). RootRouter buffers the route into
        // pendingDeepLinkRoute on `handle(deepLink:)`; we read+clear here.
        .onChange(of: rootRouter.phase, initial: true) { _, newPhase in
            guard newPhase == .ready else { return }
            if let route = rootRouter.consumePendingDeepLink() {
                openDeepLink(route)
            }
        }
        .onChange(of: rootRouter.pendingDeepLinkRoute) { _, route in
            guard rootRouter.phase == .ready, route != nil else { return }
            if let consumed = rootRouter.consumePendingDeepLink() {
                openDeepLink(consumed)
            }
        }
        .onChange(of: tabStore.selected, initial: true) { _, tab in
            AnalyticsService.shared.track("Section Viewed", properties: ["section": tab == .games ? "feed" : tab.rawValue])
        }
        .sensoryFeedback(.selection, trigger: tabStore.selected)
        #if DEBUG
        // Not in `init`: that runs inside the parent's body, where writing to a
        // store the body just read would invalidate it forever.
        .onAppear {
            guard !didApplyHarness else { return }
            didApplyHarness = true
            if ProcessInfo.processInfo.arguments.contains("-gamesSport") {
                homeFeedStore.filter.sport = gamesStore.selectedSport
                homeFeedStore.mode = .matchups
            }
            if HomeFeedFixtures.isRequested {
                HomeFeedFixtures.seed(games: gamesStore, props: propsStore, agents: agentsStore, feed: homeFeedStore)
            }
            if let link = HomeFeedFixtures.propsLink { tabStore.openProps(link) }
        }
        #endif
        .task {
            syncSlatePreviewEnabled()
            #if DEBUG
            if HomeFeedFixtures.isRequested { return }
            #endif
            // Eagerly hydrate GamesStore at the shell so cross-tab surfaces
            // (Outliers matchup taps, SearchView results) can resolve a
            // gameId to a typed game on first interaction — not only after
            // the user has visited the Games tab.
            await gamesStore.loadAtLaunch()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !HomeFeedEnvironment.isFixture else { return }
            Task { await gamesStore.refresh(sport: gamesStore.selectedSport) }
        }
        .task(id: currentUserId) {
            agentsStore.bind(userId: currentUserId)
            guard currentUserId != nil, case .idle = agentsStore.loadState else { return }
            // Let the initial Games frame commit before starting the background
            // agents request. This prewarms data only; SpriteKit remains lazy.
            await Task.yield()
            await agentsStore.refresh()
        }
        // Tells the server the app was opened, then follows the jobs it reports.
        // Backgrounding cancels the polling; coming back only reads status.
        .task(id: appOpenKey) {
            guard appOpenKey.isForeground else { return }
            await agentActivity.appOpened(userId: checkingUserId)
        }
        .task(id: AgentPicksKey(userId: currentUserId, agentIds: access.isPro ? ownedAgentIds : [], finishedRuns: agentActivity.finishedRuns, foreground: scenePhase == .active)) {
            #if DEBUG
            // A live roster preview can read existing picks. The separate
            // checkingUserId guard still prevents automatic generation.
            if HomeFeedEnvironment.isFixture && !ScreenshotHarness.liveAgentRoster { return }
            #endif
            guard scenePhase == .active || currentUserId == nil else { return }
            guard access.isPro else {
                await homeFeedStore.refreshAgentPicks(userId: nil, agentIds: [])
                return
            }
            // The roster has to be known first: an empty list would read as "no picks".
            guard currentUserId == nil || !ownedAgentIds.isEmpty || agentsStore.loadState == .loaded else { return }
            await homeFeedStore.refreshAgentPicks(userId: currentUserId, agentIds: ownedAgentIds)
        }
        .onChange(of: agentActivity.finishedRuns) { _, _ in
            Task { await agentsStore.refresh() }
        }
        .onChange(of: adminMode.adminModeEnabled) { _, _ in
            syncSlatePreviewEnabled()
            Task { await gamesStore.refreshAll(force: true) }
        }
        .onChange(of: adminMode.isAdmin) { _, _ in
            syncSlatePreviewEnabled()
            Task {
                await gamesStore.refreshAll(force: true)
                await propsStore.refreshNFL(force: true)
            }
        }
        #if DEBUG
        // Flipping Dummy Data Mode (Secret Settings) force-reloads the slate so
        // the Games tab swaps between live + fixtures without a relaunch.
        .onChange(of: debugDataMode.enabled) { _, _ in
            Task { await gamesStore.refreshAll(force: true) }
        }
        #endif
    }

    /// Keep slate preview flags in sync with Secret Settings admin mode.
    private func syncSlatePreviewEnabled() {
        let enabled = adminMode.slatePreviewEnabled
        gamesStore.slatePreviewEnabled = enabled
        propsStore.slatePreviewEnabled = enabled
    }

    private var currentUserId: String? {
        if case .authenticated(let userId) = auth.phase {
            return userId.uuidString.lowercased()
        }
        return nil
    }

    // MARK: - Tab content

    /// Real Games tab content (B04). `GamesView` owns its own
    /// `NavigationStack`.
    @ViewBuilder
    private var gamesTab: some View {
        GamesView()
    }

    /// Real Agents tab content (B13). `AgentsView` owns its own
    /// `NavigationStack`.
    @ViewBuilder
    private var agentsTab: some View {
        AgentsView(store: agentsStore, leaderboard: rankings)
    }

    /// Real Outliers tab content (B06). `OutliersView` owns its own
    /// `NavigationStack`.
    @ViewBuilder
    private var outliersTab: some View {
        OutliersView()
    }

    // MARK: - Agent checks on app open

    /// Changes whenever the app may owe the server an "opened" call: account,
    /// access, foreground or the Eastern date.
    private struct AppOpenKey: Equatable {
        let userId: String?
        let isForeground: Bool
        let day: String
    }

    private var appOpenKey: AppOpenKey {
        AppOpenKey(userId: checkingUserId, isForeground: scenePhase == .active, day: HomeFeedFormat.dateKey(Date()))
    }

    /// The account whose agents may be checked, or nil. Fixtures, entitlement
    /// previews, signed-out sessions, plans without agent picks and accounts
    /// with no active agent never reach the server.
    private var checkingUserId: String? {
        guard rootRouter.phase == .ready, !access.isLoading, !access.isPreviewing, access.isPro || access.isAdmin,
              agentsStore.userId == currentUserId, agentsStore.agents.contains(where: \.agent.isActive) else { return nil }
        #if DEBUG
        if HomeFeedEnvironment.isFixture || debugDataMode.enabled
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.arguments.contains("-disableHomeOpen") { return nil }
        #endif
        return currentUserId
    }

    private var ownedAgentIds: [String] { agentsStore.agents.map(\.id).sorted() }
}

private struct AgentPicksKey: Equatable {
    let userId: String?
    let agentIds: [String]
    let finishedRuns: Int
    let foreground: Bool
}

private extension View {
    /// Apply iOS 26's `tabBarMinimizeBehavior(.onScrollDown)` when the SDK
    /// supports it; otherwise leave the view untouched so we stay buildable
    /// against the iOS 18 deployment floor.
    @ViewBuilder
    func tabBarMinimizeOnScroll() -> some View {
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}
