import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

enum AgentSortOption: String, CaseIterable {
    case winRate, units, streak, name, newest

    var label: String {
        switch self {
        case .winRate: return "Win %"
        case .units: return "Units"
        case .streak: return "Streak"
        case .name: return "Name"
        case .newest: return "Newest"
        }
    }

    var icon: String {
        switch self {
        case .winRate: return "percent"
        case .units: return "dollarsign.circle"
        case .streak: return "flame"
        case .name: return "textformat"
        case .newest: return "clock"
        }
    }
}

private struct AgentsPresentationKey: Equatable {
    let version: Int
    let sort: String
    let pinnedIDs: String
}

@MainActor
private final class AgentsPresentationCache {
    private var sorted: (
        key: AgentsPresentationKey,
        agents: [AgentWithPerformance]
    )?

    func agents(
        key: AgentsPresentationKey,
        build: () -> [AgentWithPerformance]
    ) -> [AgentWithPerformance] {
        if let sorted, sorted.key == key { return sorted.agents }
        let agents = build()
        sorted = (key, agents)
        return agents
    }
}

private enum AgentsTab: String, CaseIterable {
    case myAgents, leaderboard, topPicks

    var label: String {
        switch self {
        case .myAgents: return "My Agents"
        case .leaderboard: return "Leaderboard"
        case .topPicks: return "Top Picks"
        }
    }
}

private enum RosterFilter: String, CaseIterable {
    case all = "All", active = "Active", paused = "Paused", following = "Following"
}

/// My Agents is the overview. The two discovery previews and their full feeds
/// share data, so opening a section keeps its ranking and its selected filters.
struct AgentsView: View {
    @Environment(AchievementsStore.self) private var achievements
    @Environment(AuthStore.self) private var auth
    @Environment(ProAccessStore.self) private var proAccess
    @Environment(MainTabStore.self) private var tabStore
    // Re-injected explicitly into the Settings navigationDestination so iOS 18+
    // configurePreferredTransition can resolve them before the nav environment
    // chain is established. See MainTabToolbar.wagerProofSettingsDestination.
    @Environment(SettingsStore.self) private var settingsStore
    @Environment(RevenueCatStore.self) private var revenueCat
    @Environment(AdminModeStore.self) private var adminMode
    // Shared with PublicAgentDetailView so its Follow toggle updates the roster.
    @Environment(FollowedAgentsStore.self) private var followedAgentsStore
    @State private var store: AgentsStore
    @State private var leaderboardStore: LeaderboardStore
    @State private var rosterFilter: RosterFilter = .all
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var topPicksStore: TopAgentPicksFeedStore
    @State private var topPicksFavorites = FavoriteAgentsStore()
    @State private var presentationCache = AgentsPresentationCache()
    @Environment(HomeFeedStore.self) private var feed: HomeFeedStore?
    @State private var arrivals = AgentArrivals()
    /// Active inner tab (My Agents / Leaderboard / Top Picks).
    @State private var rosterTicket: RosterTicket?
    @State private var rosterParlays: [AgentParlay] = []
    @State private var selectedTab: AgentsTab = .myAgents
    @State private var pendingDeleteId: String?
    @State private var leaderboardLimit = 30
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var mineExpanded = true
    @State private var followingExpanded = true
    @State private var creationLimit = false
    @State private var pinLimit = false
    @State private var managedRow: String?
    @State private var reordering = false
    @State private var editingBounds = CGRect.zero
    @GestureState private var dragging: (id: String, translation: CGSize)?
    @AppStorage("agents-list-only") private var listOnly = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var navPath = NavigationPath()
    @State private var sources = AgentAvatarSources()
    @State private var departure: AgentDeparture?
    @State private var copySourceAgent: Agent?
    /// From-scratch creation is an immersive flow presented above the entire
    /// tab shell. The created agent is held until dismissal so its detail push
    /// never competes with the full-screen cover transition.
    @State private var showCreateAgent = false
    @State private var createdAgentForNavigation: Agent?
    @State private var followingActionError: String?
    private var followingActionErrorPresented: Binding<Bool> {
        Binding(
            get: { followingActionError != nil },
            set: { if !$0 { followingActionError = nil } }
        )
    }
    /// Sort order for the agent list (driven by the bar's filter menu).
    @State private var sortOption: AgentSortOption = .winRate
    /// Bumped on appear (incl. pop-back from a detail page) so the unread-picks
    /// dots re-read the device-local seen ledger and clear after viewing.
    @State private var unreadRefreshToken = 0
    /// Locally-pinned agent ids (comma-joined UUIDs) — pinned agents sort to the
    /// top of the list regardless of the chosen sort. Local-only preference.
    @State private var savedPins: String?
    private var pinKey: String { "agents-pinned-ids." + (currentUserId ?? "guest") }
    private var pinnedIdsRaw: String {
        get {
            if let savedPins { return savedPins }
            // Preserve the original featured three until the first explicit edit.
            return store.agents.sorted { listWinPct($0) > listWinPct($1) }
                .prefix(3).map(\.id).joined(separator: ",")
        }
        nonmutating set {
            savedPins = newValue
            if !isDemo { UserDefaults.standard.set(newValue, forKey: pinKey) }
        }
    }
    /// Shown when the user tries to activate a 9th agent (8-active cap).
    @State private var activeCapAlert = false

    init() {
        self.init(store: AgentsStore())
    }

    /// DEBUG-only forced inner tab (`-agentsTab myAgents|leaderboard|topPicks`),
    /// so the screenshot harness can land directly on each branch. Defaults to
    /// `.myAgents` in release.
    private static var initialTab: AgentsTab {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-agentsTab"), i + 1 < args.count {
            switch args[i + 1].lowercased() {
            case "leaderboard": return .leaderboard
            case "toppicks", "top-picks", "picks": return .topPicks
            default: return .myAgents
            }
        }
        #endif
        return .myAgents
    }

    init(store: AgentsStore, leaderboard: LeaderboardStore? = nil, topPicks: TopAgentPicksFeedStore? = nil) {
        _store = State(initialValue: store)
        _leaderboardStore = State(initialValue: leaderboard ?? LeaderboardStore())
        _topPicksStore = State(initialValue: topPicks ?? TopAgentPicksFeedStore())
        _selectedTab = State(initialValue: Self.initialTab)
    }

    /// `AgentEntitlementsStore` is a thin facade over `ProAccessStore` from
    /// the environment. We rebuild it per-render so entitlement changes
    /// propagate without needing a separate store lifecycle. SwiftUI's
    /// observation tracking still fires correctly because the underlying
    /// `proAccess.isPro` / `isAdmin` are observed via the env.
    private var entitlements: AgentEntitlementsStore {
        AgentEntitlementsStore(proAccess: proAccess)
    }

    var body: some View {
        tierContent
            .onChange(of: currentUserId) { _, _ in resetAccountState() }
    }

    // Scope list pausing to the roster. A pushed profile or builder has
    // its own visible agent and must keep animating while the list is hidden.
    private var rosterVisible: Bool {
        tabStore.selected == .agents && navPath.isEmpty
            && !showCreateAgent && copySourceAgent == nil
    }

    @ViewBuilder
    private var tierContent: some View {
        NavigationStack(path: $navPath) {
            rosterRoot
        }
        .environment(entitlements)
        .environment(\.avatarSources, sources)
        .environment(\.agentArrivals, arrivals)
        .modifier(rosterTrends)
        .task(id: currentUserId) {
            guard !isDemo, currentUserId != nil else { return }
            savedPins = UserDefaults.standard.string(forKey: pinKey)
                ?? UserDefaults.standard.string(forKey: "agents-pinned-ids").flatMap { $0.isEmpty ? nil : $0 }
            store.bind(userId: currentUserId)
            followedAgentsStore.bind(userId: currentUserId)
            topPicksStore.bind(viewerUserId: currentUserId)
            async let discovery: Void = refreshDiscovery(initial: true)
            await refreshRoster(initial: true)
            await discovery
        }
        .onChange(of: navPath.count) { _, count in
            guard count == 0 else { return }
            departure = nil
            // Edit, generate and public Copy all use separate detail stores.
            unreadRefreshToken &+= 1
            Task {
                await refreshRoster()
                // A manual run or a deletion can change tickets without
                // changing the IDs observed by MainTabView.
                await reloadOwnedPicks()
            }
        }
    }

    private var rosterRoot: some View {
        rosterChrome
            .navigationDestination(for: AgentsRoute.self) { route in
                routeDestination(route)
                    .environment(\.agentDeparture, departure)
                    .environment(\.rosterMotionEnabled, tabStore.selected == .agents)
            }
            // Settings pushes onto this stack (tapping the trailing gear) instead
            // of covering the screen as a modal — see MainTabToolbar.swift.
            .wagerProofSettingsDestination(tabStore: tabStore, tab: .agents, auth: auth, settingsStore: settingsStore, revenueCat: revenueCat, adminMode: adminMode, proAccess: proAccess)
            .wagerProofChatDestination(tabStore: tabStore, tab: .agents)
            .onChange(of: store.agentsVersion) { _, _ in Task { await achievements.refresh() } }
            // Consume a Search-originated deep link into an agent's detail.
            // `initial: true` covers the cold-mount case (the user tapped a
            // search result before ever visiting this tab, so the route was
            // set before this view existed); the nil guard makes the extra
            // fires on inner-tab switches harmless.
            .onChange(of: tabStore.pendingAgentRoute, initial: true) {
                consumePendingAgentRoute()
            }
            // Swipe / long-press "Delete" → confirm before removing.
            .alert("Delete agent?", isPresented: deleteAlertBinding, presenting: pendingDeleteName) { _ in
                Button("Delete", role: .destructive) {
                    if let id = pendingDeleteId { performDelete(id) }
                }
                Button("Cancel", role: .cancel) { pendingDeleteId = nil }
            } message: { name in
                Text("“\(name)” and its picks will be permanently removed. This can't be undone.")
            }
            .fullScreenCover(
                isPresented: $showCreateAgent,
                onDismiss: finishCreateAgentFlow
            ) {
                AgentBuilderView(onCreated: { [viewer = currentUserId] created in
                    guard !isDemo, viewer == currentUserId else { return }
                    ReviewPromptCoordinator.shared.recordAgentCreated(
                        agentID: created.id,
                        totalAgentCount: store.agents.count + 1
                    )
                    createdAgentForNavigation = created
                    showCreateAgent = false
                })
                .toolbar(.hidden, for: .tabBar)
            }
            .fullScreenCover(item: $copySourceAgent) { source in
                AgentBuilderView(
                    initialDraft: .copying(fromPublicAgent: source),
                    copySourceAgent: source,
                    startAtStartingPoint: true,
                    onCreated: { [viewer = currentUserId] created in
                        guard !isDemo, viewer == currentUserId else { return }
                        ReviewPromptCoordinator.shared.recordAgentCreated(
                            agentID: created.id,
                            totalAgentCount: store.agents.count + 1
                        )
                        copySourceAgent = nil
                        Task { await store.refresh() }
                        navPath.append(AgentsRoute.agentDetail(agentId: created.id))
                    }
                )
            }
            .alert(
                "Couldn't complete action",
                isPresented: followingActionErrorPresented
            ) {
                Button("OK", role: .cancel) { followingActionError = nil }
            } message: {
                Text(followingActionError ?? "")
            }
            // 8-active cap reached when trying to activate another agent.
            .alert("Active limit reached", isPresented: $activeCapAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("You can have up to \(AgentEntitlementsStore.maxConcurrentActiveAgents) agents active at once. Pause one to activate another.")
            }
    }

    private var rosterChrome: some View {
        tabbedContent
            .environment(\.rosterMotionEnabled, rosterVisible)
            .overlay {
                if reordering { reorderOverlay(pinOrder) }
            }
            .onChange(of: rosterVisible) { if !rosterVisible { reordering = false } }
            .onChange(of: selectedTab, initial: true) { _, tab in
                AnalyticsService.shared.track("Agents Section Viewed", properties: ["section": String(describing: tab).lowercased()])
            }
            .onChange(of: selectedTab) { old, _ in
                reordering = false
                searchFocused = false
                query = ""
                rosterFilter = .all
                if old == .topPicks {
                    topPicksStore.searchText = ""
                    Task { await topPicksStore.applySearchText("") }
                }
            }
            .onChange(of: pinOrder.count) { if pinOrder.count < 2 { reordering = false } }
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle("Agents")
            .alert("Agent limit reached", isPresented: $creationLimit) {
                Button("OK", role: .cancel) {}
            } message: { Text("Your current plan has no open agent slots.") }
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                WagerProofLeadingToolbarItem(isActive: tabStore.selected == .agents)
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if reordering {
                        Button("Done") { reordering = false }.fontWeight(.semibold)
                    } else {
                        WatchlistToolbarButton(auth: auth)
                        SettingsToolbarButton(tabStore: tabStore)
                        createAgentToolbarButton
                    }
                }
            }
    }

    private func reloadOwnedPicks() async {
        guard entitlements.canViewAgentPicks, !isDemo, let viewer = currentUserId, store.userId == viewer,
              !Task.isCancelled, !store.agents.isEmpty else { return }
        await feed?.refreshAgentPicks(userId: viewer, agentIds: store.agents.map(\.id))
    }

    private var isDemo: Bool {
        #if DEBUG
        return ScreenshotHarness.isActive && !ScreenshotHarness.liveAgentRoster
        #else
        return false
        #endif
    }

    private func refreshRoster(initial: Bool = false) async {
        guard !isDemo, let viewer = currentUserId, store.userId == viewer else { return }
        if !store.isLoading && (!initial || store.loadState == .idle) {
            await store.refresh()
        }
        guard !Task.isCancelled, viewer == currentUserId, followedAgentsStore.userId == viewer else { return }
        if followedAgentsStore.loadState != .loading && (!initial || followedAgentsStore.loadState == .idle) {
            await followedAgentsStore.refresh()
        }
    }

    private func refreshDiscovery(initial: Bool = false) async {
        guard !isDemo else { return }
        async let board: Void = refreshLeaderboard(initial: initial)
        if proAccess.isPro && !topPicksStore.isLoading && (!initial || topPicksStore.loadState == .idle) {
            await topPicksStore.refresh()
        }
        await board
    }

    private func refreshLeaderboard(initial: Bool) async {
        if !leaderboardStore.isLoading && (!initial || leaderboardStore.loadState == .idle) {
            await leaderboardStore.refresh()
        }
    }

    private func resetAccountState() {
        guard !isDemo else { return }
        navPath = NavigationPath()
        tabStore.pendingAgentRoute = nil
        selectedTab = .myAgents
        query = ""
        rosterFilter = .all
        reordering = false
        managedRow = nil
        savedPins = nil
        copySourceAgent = nil
        createdAgentForNavigation = nil
        showCreateAgent = false
        followingActionError = nil
        activeCapAlert = false
        pendingDeleteId = nil
        rosterTicket = nil
        rosterParlays = []
        arrivals = AgentArrivals()
        presentationCache = AgentsPresentationCache()
        topPicksStore = TopAgentPicksFeedStore()
    }

    private var rosterTrends: RosterTrends {
        let ids: [String]
        let refreshed: Date?
        switch selectedTab {
        case .myAgents:
            ids = store.agents.map(\.id) + followedAgentsStore.follows.map(\.avatarId)
                + leaderboardStore.entries.prefix(3).map(\.avatarId)
                + topPicksStore.sections.prefix(5).map(\.agentId)
            refreshed = store.lastRefreshedAt
        case .leaderboard:
            ids = Array(leaderboardStore.entries.prefix(leaderboardLimit).map(\.avatarId))
            refreshed = leaderboardStore.lastRefreshedAt
        case .topPicks:
            ids = topPicksStore.sections.map(\.agentId)
            refreshed = topPicksStore.lastRefreshedAt
        }
        return RosterTrends(ids: ids, viewer: currentUserId, refreshed: refreshed,
                            active: tabStore.selected == .agents && entitlements.canViewAgentPicks)
    }

    // MARK: - Shared feed controls

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var feedHeader: some View {
        let picks = selectedTab == .topPicks
        let sorting = selectedTab == .myAgents ? sortOption != .winRate || listOnly : leaderboardStore.sortMode != .overall
        return FeedControls(
            namespace: "agents", placeholder: picks ? "Search agents, teams, picks…" : "Search agents, sports…",
            searchLabel: picks ? "Search top picks" : "Search agents",
            query: picks ? Bindable(topPicksStore).searchText : $query,
            searchFocused: $searchFocused, modeTitle: selectedTab.label, showsSort: !picks
        ) {
            Menu { filterMenuContent } label: { FeedSortIcon(active: sorting) }
                .accessibilityLabel(selectedTab == .myAgents ? "Sort and layout" : "Sort leaderboard")
        } modes: {
            Picker("View", selection: $selectedTab) {
                ForEach(AgentsTab.allCases, id: \.self) { tab in Text(tab.label).tag(tab) }
            }
        } pills: {
            filterPills
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
        .sensoryFeedback(.selection, trigger: rosterFilter)
    }

    @ViewBuilder
    private var filterPills: some View {
        switch selectedTab {
        case .myAgents:
            ForEach(RosterFilter.allCases, id: \.self) { filter in
                FeedFilterPill(identifier: "agents.roster.\(filter.rawValue)", title: filter.rawValue,
                               isOn: filter == rosterFilter, isAll: filter == .all) {
                    rosterFilter = rosterFilter == filter ? .all : filter
                }
            }
        case .leaderboard:
            ForEach(LeaderboardStore.Timeframe.allCases, id: \.self) { period in
                FeedFilterPill(identifier: "agents.board.\(period.rawValue)", title: period.label,
                               isOn: leaderboardStore.timeframe == period, isAll: period == .allTime) {
                    leaderboardStore.timeframe = period
                }
            }
            FeedFilterPill(identifier: "agents.board.minimum", title: "10+ picks",
                           isOn: leaderboardStore.excludeUnder10Picks) {
                leaderboardStore.excludeUnder10Picks.toggle()
            }
        case .topPicks:
            ForEach(TopAgentPicksFeedStore.FilterMode.allCases, id: \.self) { mode in
                FeedFilterPill(identifier: "agents.picks.\(mode.rawValue)", title: mode.label,
                               isOn: topPicksStore.filterMode == mode, isAll: mode == .top10) {
                    topPicksStore.filterMode = mode
                }
            }
        }
    }

    @ViewBuilder
    private var filterMenuContent: some View {
        switch selectedTab {
        case .myAgents:
            Picker("Sort by", selection: $sortOption) {
                ForEach(AgentSortOption.allCases, id: \.self) { opt in
                    Label(opt.label, systemImage: opt.icon).tag(opt)
                }
            }
            Divider()
            Toggle("List only", isOn: $listOnly)
        case .leaderboard:
            Picker("Sort", selection: Bindable(leaderboardStore).sortMode) {
                ForEach(LeaderboardStore.SortMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
        case .topPicks:
            EmptyView()
        }
    }

    @ViewBuilder
    private var tabbedContent: some View {
        switch selectedTab {
        case .myAgents:
            myAgentsContent
                .refreshable {
                    async let discovery: Void = refreshDiscovery()
                    await refreshRoster()
                    await reloadOwnedPicks()
                    await discovery
                }
        case .leaderboard:
            AgentLeaderboardView(
                store: leaderboardStore,
                query: searchTerm,
                header: { feedHeader },
                onApproachRow: { index in
                    if index >= leaderboardLimit - 6 {
                        leaderboardLimit = 30 * ((index + 6) / 30 + 1)
                    }
                }
            ) { entry in
                openProfile(entry.avatarId, from: .board)
            }
        case .topPicks:
            TopAgentPicksFeed(
                store: topPicksStore,
                showsFilters: false,
                header: { feedHeader },
                onAgentTap: { id in
                    openProfile(id, from: .picks)
                },
                onPickTap: { row in
                    // No public pick-detail sheet yet — open the picking agent.
                    openProfile(row.avatarId, from: .picks)
                }
            )
            .environment(topPicksFavorites)
        }
    }

    // MARK: - My Agents

    @ViewBuilder
    private var myAgentsContent: some View {
        switch store.loadState {
        #if DEBUG
        case .idle where ScreenshotHarness.liveAgentRoster && auth.phase == .unauthenticated:
            ContentUnavailableView("Sign in to see your agents", systemImage: "person.crop.circle")
        #endif
        case .idle where store.agents.isEmpty, .loading where store.agents.isEmpty:
            ScrollView { myAgentsSkeleton }
        case .failed(let msg) where store.agents.isEmpty:
            ScrollView {
                ContentUnavailableView {
                    VStack(spacing: 12) {
                        AgentMascot(index: 0, color: .appAccentAmber, size: 76, activity: .blocked)
                        Text("Couldn't load agents")
                    }
                } description: {
                    Text(msg)
                } actions: {
                    Button("Retry") { Task { await store.refresh() } }
                }
            }
        default:
            ScrollViewReader { scroll in
                agentsList
                    .onChange(of: reordering) { _, editing in
                        if editing { scroll.scrollTo("pin-grid", anchor: .center) }
                    }
                    .onChange(of: store.agentsVersion, initial: true) {
                        if !isDemo && savedPins == nil && !store.agents.isEmpty && store.userId == currentUserId {
                            let initial = UserDefaults.standard.string(forKey: pinKey) ?? UserDefaults.standard.string(forKey: "agents-pinned-ids").flatMap { $0.isEmpty ? nil : $0 } ?? pinnedIdsRaw
                            pinnedIdsRaw = initial
                        }
                    }
            }
        }
    }

    private var showsFeatured: Bool {
        !listOnly && typeSize < .xxxLarge
    }

    private var agentsList: some View {
        let overview = rosterFilter == .all && searchTerm.isEmpty
        // A narrowed roster is a flat result list, including matches inside the
        // pin grid and collapsed groups. Clearing restores their previous state.
        // Share one pin list and one pass over the feed across the lazy rows.
        let pins = pinOrder
        let featured = overview && showsFeatured ? pins : []
        let upcoming = RosterSelections(picks: proAccess.isPro ? feed?.agentPicks ?? [] : [], parlays: proAccess.isPro ? rosterParlays : [])
        let latest = upcoming.latest
        let pinnedOwners = featured.compactMap { id in store.agents.first { $0.id == id } }
        let mine = sortedAgents.filter { entry in
            !featured.contains(entry.id) && rosterFilter != .following
                && (rosterFilter != .active || entry.agent.isActive)
                && (rosterFilter != .paused || !entry.agent.isActive)
                && matches(entry.agent.name, sports: entry.agent.preferredSports)
        }
        let others = followedAgentsStore.follows.filter { item in
            !featured.contains(item.avatarId) && (rosterFilter == .all || rosterFilter == .following)
                && matches(item.name, sports: item.preferredSports)
        }
        return List {
            Section {
                if !featured.isEmpty { pinnedStrip(featured, latest: latest).rosterRow(inset: 8).id("pin-grid") }
                if !reordering {
                    ForEach(pinnedOwners) { entry in
                        inlinePicks(entry, upcoming: upcoming, pinned: true)
                    }
                }
                if overview {
                    rosterHeader("My Agents", count: mine.count, expanded: $mineExpanded)
                }
                if !overview || mineExpanded {
                    if overview && store.agents.isEmpty { emptyState.rosterRow() }
                    ForEach(mine) { entry in
                        ownedItem(entry, featured: false, pins: pins, latest: latest)
                            .rosterRow()
                            .swipeActions(edge: .leading, allowsFullSwipe: false) { leadingActions(for: entry, pinned: pins.contains(entry.id)) }
                            .swipeActions(edge: .trailing) { deleteAction(for: entry) }
                        inlinePicks(entry, upcoming: upcoming, pinned: false)
                    }
                }
                if overview {
                    rosterHeader("Following", count: others.count, expanded: $followingExpanded)
                }
                if !overview || followingExpanded {
                    if overview && followedAgentsStore.follows.isEmpty && followedAgentsStore.loadState == .loaded {
                        Text("Follow agents on the leaderboard to see them here.")
                            .font(.subheadline).foregroundStyle(Color.appTextSecondary).rosterRow()
                    }
                    ForEach(others) { item in
                        followedItem(item, layout: .row).rosterRow()
                            .swipeActions(edge: .leading, allowsFullSwipe: false) { pinAction(item.avatarId) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("Unfollow", role: .destructive) { unfollowAgent(item.avatarId) }
                            }
                    }
                }

                if overview {
                    discoveryRows
                } else if mine.isEmpty && others.isEmpty {
                    if !searchTerm.isEmpty {
                        ContentUnavailableView.search(text: searchTerm).rosterRow()
                    } else {
                        Text(rosterFilter == .following ? "You aren’t following any agents yet." :
                             rosterFilter == .active ? "No active agents." : "No paused agents.")
                            .foregroundStyle(Color.appTextSecondary).padding(.vertical).rosterRow()
                    }
                }
            } header: {
                feedHeader.textCase(nil)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .listStyle(.plain)
        .listRowSpacing(0)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .animation(reduceMotion ? nil : .snappy, value: sortOption)
        .animation(reduceMotion ? nil : .snappy, value: pinnedIdsRaw)
        .animation(reduceMotion ? nil : .snappy, value: listOnly)
        .onAppear { unreadRefreshToken &+= 1 }
        .task(id: parlayRequest) { await loadRosterParlays() }
        .sheet(item: $rosterTicket) { RosterTicketDrawer(selection: $0) }
        .confirmationDialog(managedRowTitle, isPresented: Binding(
            get: { managedRow != nil }, set: { if !$0 { managedRow = nil } }
        ), titleVisibility: .visible, presenting: managedRow) { id in
            if let entry = store.agents.first(where: { $0.id == id }) {
                ownedActions(entry)
            } else if let follow = followedAgentsStore.follows.first(where: { $0.avatarId == id }) {
                followedActions(follow)
            }
            Button("Cancel", role: .cancel) {}
        }
        .scrollDisabled(reordering)
        .onChange(of: showsFeatured) { if !showsFeatured { reordering = false } }
        .onChange(of: reordering) { _, editing in
            if editing { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        }
        .alert("Six agents pinned", isPresented: $pinLimit) {
            Button("OK", role: .cancel) {}
        } message: { Text("Unpin an agent to make room for another.") }
    }

    @ViewBuilder
    private func inlinePicks(_ entry: AgentWithPerformance, upcoming: RosterSelections, pinned: Bool) -> some View {
        if let items = upcoming.byAgent[entry.id.lowercased()] {
            RosterPicks(agent: entry.agent, items: items, pinned: pinned,
                        ticket: $rosterTicket)
                .rosterRow(inset: 0)
        }
    }

    /// Home already loads singles. Only fetch the separate ticket table for
    /// parlay-enabled owners, in one request while the roster is visible.
    private struct ParlayRequest: Equatable {
        let viewer: String
        let ids: [String]
        let refreshed: Date?
    }

    private var parlayRequest: ParlayRequest? {
        guard entitlements.canViewAgentPicks, !isDemo, rosterVisible, let viewer = currentUserId, viewer == store.userId else { return nil }
        let ids = store.agents.filter {
            let p = $0.agent.personalityParams
            return p.parlayAppetite > 1 || p.parlaysOnly || p.weeklyParlayEnabled == true
        }.map(\.id).sorted()
        return ParlayRequest(viewer: viewer, ids: ids, refreshed: store.lastRefreshedAt)
    }

    private func loadRosterParlays() async {
        guard let request = parlayRequest else { return }
        guard !request.ids.isEmpty else { rosterParlays = []; return }
        guard let tickets = try? await AgentPicksService.fetchUpcomingParlaysFeed(agentIds: request.ids, limit: 200),
              !Task.isCancelled, request == parlayRequest else { return }
        rosterParlays = tickets
    }

    private func matches(_ name: String, sports: [AgentSport]) -> Bool {
        searchTerm.isEmpty || name.localizedCaseInsensitiveContains(searchTerm)
            || sports.contains { $0.label.localizedCaseInsensitiveContains(searchTerm) }
    }

    // MARK: - Discovery previews

    @ViewBuilder
    private var discoveryRows: some View {
        discoveryHeader(.leaderboard, detail: boardDetail)
        if leaderboardStore.entries.isEmpty {
            discoveryStatus(loading: leaderboardStore.isLoading || leaderboardStore.loadState == .idle,
                            failed: leaderboardStore.lastError != nil, empty: "No agents in this ranking yet.") {
                await leaderboardStore.refresh()
            }
        } else {
            ForEach(Array(leaderboardStore.entries.prefix(3).enumerated()), id: \.element.id) { index, entry in
                LeaderboardRow(entry: entry, rank: index + 1, lockStats: !entitlements.canViewAgentPicks,
                               isEntitlementsLoading: entitlements.isLoading, isBottomMode: leaderboardStore.isBottomMode) {
                    openProfile(entry.avatarId, from: .board)
                }.rosterRow()
            }
        }

        discoveryHeader(.topPicks, detail: topPicksStore.filterMode.label)
        if !proAccess.isPro {
            AgentPicksUpgrade().rosterRow()
        } else if topPicksStore.items.isEmpty {
            discoveryStatus(loading: topPicksStore.isLoading || topPicksStore.loadState == .idle,
                            failed: topPicksStore.lastError != nil, empty: "No picks in this group yet.") {
                await topPicksStore.refresh()
            }
        } else {
            // The preview uses the full ticket rails without attaching the pagination trigger.
            ForEach(topPicksStore.sections.prefix(5)) { section in
                AgentSectionView(
                    section: section, loadingPickId: nil,
                    isFavorite: topPicksFavorites.isFavorite(section.agentId),
                    onAgentTap: { openProfile(section.agentId, from: .picks) },
                    onFavoriteToggle: { _ = topPicksFavorites.toggle(section.agentId) },
                    onPickTap: { row in openProfile(row.avatarId, from: .picks) }
                ).rosterRow(inset: 0)
            }
        }
    }

    private var boardDetail: String {
        var parts = [leaderboardStore.sortMode.label, leaderboardStore.timeframe.label]
        if leaderboardStore.excludeUnder10Picks { parts.append("10+ picks") }
        return parts.joined(separator: " · ")
    }

    private func discoveryHeader(_ tab: AgentsTab, detail: String) -> some View {
        Button { selectedTab = tab } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tab.label).font(.headline).foregroundStyle(Color.appTextPrimary)
                    Text(detail).font(.caption).foregroundStyle(Color.appTextSecondary)
                }
                Spacer()
                HStack(spacing: 5) {
                    Text("View all").font(.subheadline.weight(.medium))
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }.foregroundStyle(Color.appTextSecondary)
            }
            .padding(.top, 18).padding(.bottom, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View all \(tab.label)")
        .accessibilityIdentifier("agents.viewAll.\(tab.rawValue)")
        .rosterRow()
    }

    private func discoveryStatus(loading: Bool, failed: Bool, empty: String,
                                 retry: @escaping () async -> Void) -> some View {
        HStack {
            if loading {
                ProgressView().frame(maxWidth: .infinity)
            } else if failed {
                Text("Couldn’t load this section.")
                Spacer()
                Button("Retry") { Task { await retry() } }.tint(Color.appPrimary)
            } else {
                Text(empty)
            }
        }.font(.subheadline).foregroundStyle(Color.appTextSecondary)
            .frame(minHeight: 52).rosterRow()
    }

    private var managedRowTitle: String {
        store.agents.first { $0.id == managedRow }?.agent.name
            ?? followedAgentsStore.follows.first { $0.avatarId == managedRow }?.name ?? "Agent"
    }

    private var dismissReorder: some View {
        Color.black.opacity(0.12).contentShape(Rectangle())
            .onTapGesture { reordering = false }
            .accessibilityLabel("Finish reordering")
    }

    private func pinHost(_ item: AgentRosterItem, title: String,
                         actions: @escaping () -> [UIAction]) -> some View {
        PinHost(content: item.environment(leaderboardStore)
            .environment(\.avatarSources, sources)
            .environment(\.rosterMotionEnabled, rosterVisible)
            .environment(\.agentArrivals, arrivals)) {
                var items = actions()
                if pinOrder.count > 1 {
                    items.insert(UIAction(title: "Reorder", image: UIImage(systemName: "arrow.up.arrow.down")) { _ in
                        reordering = true
                    }, at: 0)
                }
                return UIMenu(title: title, children: items)
            }
            .accessibilityAction(named: "Reorder") { if pinOrder.count > 1 { reordering = true } }
    }

    @ViewBuilder
    private func ownedItem(_ entry: AgentWithPerformance, featured: Bool, pins: [String], latest: [String: String]) -> some View {
        let item = AgentRosterItem(
            entry: entry,
            layout: featured ? .featured : .row,
            sort: sortOption,
            pinned: pins.contains(entry.id), compactPins: horizontalSizeClass != .regular || pins.count > 3,
            unread: hasUnreadPicks(entry),
            latestPick: latest[entry.id.lowercased()],
            onTap: {
                guard !reordering else { reordering = false; return }
                guard managedRow == nil else { return }
                openProfile(entry.id, from: .roster, owner: true)
            }
        )
        if featured && !reordering {
            pinHost(item, title: entry.agent.name) {
                var actions = leadingSwipeActions(for: entry, isPinned: true).map { action in
                    UIAction(title: action.title, image: UIImage(systemName: action.systemImage)) { _ in action.action() }
                }
                actions.append(UIAction(title: entry.agent.autoGenerate ? "Turn Autopilot Off" : "Turn Autopilot On",
                                        image: UIImage(systemName: "airplane")) { _ in
                    Task { await store.setAutoGenerate(agentId: entry.id, autoGenerate: !entry.agent.autoGenerate) }
                })
                actions.append(UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                    pendingDeleteId = entry.id
                })
                return actions
            }
        } else if featured {
            item.allowsHitTesting(false)
        } else {
            item.simultaneousGesture(LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in managedRow = entry.id })
        }
    }

    @ViewBuilder
    private func ownedActions(_ entry: AgentWithPerformance) -> some View {
        leadingActions(for: entry, pinned: pinnedIds.contains(entry.id))
        Button(entry.agent.autoGenerate ? "Turn Autopilot Off" : "Turn Autopilot On") {
            Task { await store.setAutoGenerate(agentId: entry.id, autoGenerate: !entry.agent.autoGenerate) }
        }
        deleteAction(for: entry)
    }

    private func rosterHeader(_ title: String, count: Int, expanded: Binding<Bool>) -> some View {
        Button {
            guard !reordering else { reordering = false; return }
            withAnimation(reduceMotion ? nil : .snappy) { expanded.wrappedValue.toggle() }
        } label: {
            HStack {
                Text(title).font(.headline)
                Text("\(count)").foregroundStyle(Color.appTextSecondary)
                Spacer()
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.footnote.weight(.semibold))
            }.frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed").rosterRow()
    }

    // Keep the original slots stable for the lifetime of a drag. Translating from
    // a moving origin would cause the tile to skip or oscillate between slots.
    private func destination(from index: Int, translation: CGSize, width: CGFloat,
                             pitch: CGFloat, columns: Int, count: Int) -> Int {
        let column = min(columns - 1, max(0, index % columns + Int((translation.width / max(1, width)).rounded())))
        let row = min((count - 1) / columns, max(0, index / columns + Int((translation.height / pitch).rounded())))
        return min(count - 1, row * columns + column)
    }

    // Keep the gesture above List. A moving cell can lose its drag recognizer
    // when its context menu host is replaced or another tile slides beneath it.
    private func reorderOverlay(_ ids: [String]) -> some View {
        GeometryReader { container in
            let origin = container.frame(in: .global).origin
            let grid = editingBounds.offsetBy(dx: -origin.x, dy: -origin.y)
            let columns = horizontalSizeClass == .regular ? 6 : 3
            let width = max(1, grid.width / CGFloat(columns))
            let pitch = pinPitch
            let sourceIndex: (CGPoint) -> Int = { location in
                Int(location.y / pitch) * columns + Int(location.x / width)
            }
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    dismissReorder.frame(height: max(0, grid.minY))
                    Spacer().frame(height: grid.height)
                    dismissReorder
                }
                Color.clear.contentShape(Rectangle())
                    .frame(width: grid.width, height: grid.height)
                    .gesture(DragGesture(minimumDistance: 5)
                        .updating($dragging) { value, state, _ in
                            let index = sourceIndex(value.startLocation)
                            guard ids.indices.contains(index) else { return }
                            state = (ids[index], value.translation)
                        }
                        .onEnded { value in
                            let index = sourceIndex(value.startLocation)
                            guard ids.indices.contains(index) else { return }
                            let to = destination(from: index, translation: value.translation, width: width,
                                                 pitch: pitch, columns: columns, count: ids.count)
                            if to != index { movePin(ids[index], by: to - index) }
                        })
                    .offset(x: grid.minX, y: grid.minY)
                    .accessibilityHidden(true)
            }
        }
    }

    // Fixed phone geometry keeps the list from jumping as pin four is
    // added or removed. Both the preview and the hit overlay use this pitch.
    private var pinPitch: CGFloat { horizontalSizeClass == .regular && pinOrder.count <= 3 ? 150 : 132 }

    @ViewBuilder private func addPinMenu(_ ids: [String]) -> some View {
        let mine = store.agents.filter { !ids.contains($0.id) }
        let others = followedAgentsStore.follows.filter { !ids.contains($0.avatarId) }
        if !mine.isEmpty || !others.isEmpty {
            Menu {
                if !mine.isEmpty {
                    Section("My Agents") {
                        ForEach(mine) { entry in
                            pinChoice(entry.agent) { togglePin(entry.id) }
                        }
                    }
                }
                if !others.isEmpty {
                    Section("Following") {
                        ForEach(others) { entry in
                            pinChoice(entry.agentWithPerformance.agent) { togglePin(entry.avatarId) }
                        }
                    }
                }
            } label: {
                VStack(spacing: 9) {
                    Image(systemName: "plus").font(.title3.weight(.medium))
                        .frame(width: 50, height: 50)
                        .background(Color.appSurfaceMuted, in: Circle())
                    Text("Pin agent").font(.footnote.weight(.medium))
                }
                .foregroundStyle(Color.appTextSecondary)
                .frame(width: 92, height: 108)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("agents.addPin")
        }
    }

    private func pinChoice(_ agent: Agent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label {
                Text(agent.name)
            } icon: {
                Image(uiImage: AgentMenuPortrait.image(index: agent.spriteIndex, color: agent.avatarColor))
                    .renderingMode(.original)
            }
        }
    }

    private func pinnedStrip(_ ids: [String], latest: [String: String]) -> some View {
        let pitch = pinPitch
        return GeometryReader { proxy in
            let columns = horizontalSizeClass == .regular ? 6 : 3
            let width = proxy.size.width / CGFloat(columns)
            let slots: [String] = {
                guard let dragging, let from = ids.firstIndex(of: dragging.id) else { return ids }
                let to = destination(from: from, translation: dragging.translation, width: width,
                                     pitch: pitch, columns: columns, count: ids.count)
                var preview = ids
                preview.remove(at: from)
                preview.insert(dragging.id, at: to)
                return preview
            }()
            ZStack(alignment: .topLeading) {
                if columns == 3 && ids.count < 6 && !reordering {
                    // A single action in the open row also lets the user pin
                    // from a collapsed group without expanding the list.
                    addPinMenu(ids)
                        .frame(width: width, height: pitch)
                        .offset(x: CGFloat(max(0, ids.count - columns)) * width, y: pitch)
                }
                ForEach(ids, id: \.self) { id in
                    let index = ids.firstIndex(of: id) ?? 0
                    let held = dragging?.id == id
                    let slot = held ? index : slots.firstIndex(of: id) ?? index
                    let offset = held ? dragging?.translation ?? .zero : .zero
                    Group {
                        if let entry = store.agents.first(where: { $0.id == id }) {
                            ownedItem(entry, featured: true, pins: ids, latest: latest)
                        } else if let item = followedAgentsStore.follows.first(where: { $0.avatarId == id }) {
                            followedItem(item, layout: .featured)
                        }
                    }
                    .padding(.horizontal, 4)
                    .frame(width: width, height: pitch)
                    .contentShape(Rectangle())
                    .modifier(PinWiggle(active: reordering && !reduceMotion && dragging?.id != id, index: index))
                    .scaleEffect(dragging?.id == id && !reduceMotion ? 1.08 : 1)
                    .offset(x: CGFloat(slot % columns) * width + offset.width,
                            y: CGFloat(slot / columns) * pitch + offset.height)
                    .animation(held || reduceMotion ? nil : .snappy(duration: 0.2), value: slot)
                    .zIndex(dragging?.id == id ? 1 : 0)
                    .accessibilityAction(named: "Move left") { movePin(id, by: -1) }
                    .accessibilityAction(named: "Move right") { movePin(id, by: 1) }
                    .accessibilityAction(named: "Unpin") { togglePin(id) }
                }
            }
        }
        .frame(height: pitch * (horizontalSizeClass == .regular ? 1 : 2))
        .background {
            if reordering {
                Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    editingBounds = $0
                }
            }
        }
        .padding(.top, 8)
        .animation(reduceMotion ? nil : .snappy, value: ids)
    }

    private func pinAction(_ id: String) -> some View {
        let pinned = pinnedIds.contains(id)
        return Button { togglePin(id) } label: {
            Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin")
        }
    }

    @ViewBuilder
    private func followedItem(_ followed: FollowedAgentsStore.FollowedAgent, layout: AgentRosterItem.Layout) -> some View {
        let item = AgentRosterItem(
            entry: followed.agentWithPerformance,
            layout: layout,
            pinned: pinnedIds.contains(followed.avatarId), compactPins: horizontalSizeClass != .regular || pinOrder.count > 3, followed: true,
            unread: hasUnreadPicks(followed)
        ) {
            guard !reordering else { reordering = false; return }
            guard managedRow == nil else { return }
            openFollowedAgent(followed.avatarId)
        }
        if layout == .featured && !reordering {
            pinHost(item, title: followed.name) {
                let id = followed.avatarId
                return [
                    UIAction(title: "Unpin", image: UIImage(systemName: "pin.slash")) { _ in togglePin(id) },
                    UIAction(title: "Details", image: UIImage(systemName: "info.circle")) { _ in openFollowedAgent(id) },
                    UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in copyFollowedAgent(id) },
                    UIAction(title: "Unfollow", image: UIImage(systemName: "person.badge.minus"), attributes: .destructive) { _ in unfollowAgent(id) }
                ]
            }
        } else if layout == .featured {
            item.allowsHitTesting(false)
        } else {
            item.simultaneousGesture(LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in managedRow = followed.avatarId })
        }
    }

    @ViewBuilder
    private func followedActions(_ followed: FollowedAgentsStore.FollowedAgent) -> some View {
        pinAction(followed.avatarId)
        Button("Details") { openFollowedAgent(followed.avatarId) }
        Button("Copy") { copyFollowedAgent(followed.avatarId) }
        Button("Unfollow", role: .destructive) { unfollowAgent(followed.avatarId) }
    }

    private func openFollowedAgent(_ agentId: String) {
        openProfile(agentId, from: .roster)
    }

    private func unfollowAgent(_ agentId: String) {
        guard let userId = currentUserId else {
            followingActionError = "Sign in to unfollow agents."
            return
        }
        Task {
            do {
                try await AgentChatService.setFollow(
                    userId: userId,
                    agentId: agentId,
                    follow: false
                )
                guard userId == currentUserId else { return }
                await followedAgentsStore.refresh()
                guard userId == currentUserId else { return }
            } catch {
                guard userId == currentUserId else { return }
                followingActionError = (error as NSError).localizedDescription
            }
        }
    }

    private func copyFollowedAgent(_ agentId: String) {
        Task { [viewer = currentUserId] in
            let detail = AgentDetailStore(agentId: agentId)
            await detail.refreshSnapshot()
            guard viewer == currentUserId else { return }
            guard let source = detail.snapshot?.agent else {
                followingActionError = "That agent's build couldn't be loaded."
                return
            }
            copySourceAgent = source
        }
    }

    /// Unread-picks dot state for a row. References `unreadRefreshToken` so
    /// SwiftUI recomputes rows after a detail visit marks picks seen
    /// (UserDefaults itself isn't observable).
    private func hasUnreadPicks(_ agent: AgentWithPerformance) -> Bool {
        _ = unreadRefreshToken
        return AgentPicksSeenStore.hasUnread(
            agentId: agent.id,
            latestActivity: agent.agent.lastGeneratedAt
        )
    }

    private func hasUnreadPicks(_ followed: FollowedAgentsStore.FollowedAgent) -> Bool {
        _ = unreadRefreshToken
        return AgentPicksSeenStore.hasUnread(
            agentId: followed.avatarId,
            latestActivity: followed.lastGeneratedAt
        )
    }

    /// `store.agents` ordered by the selected sort, with pinned agents floated to
    /// the top (preserving the chosen order within each group). Agents with no
    /// settled record sort last on the performance-based orders.
    private var sortedAgents: [AgentWithPerformance] {
        presentationCache.agents(
            key: AgentsPresentationKey(
                version: store.agentsVersion,
                sort: sortOption.rawValue,
                pinnedIDs: pinnedIdsRaw
            )
        ) {
            let base: [AgentWithPerformance]
            switch sortOption {
            case .winRate:
                base = store.agents.sorted { listWinPct($0) > listWinPct($1) }
            case .units:
                base = store.agents.sorted { ($0.performance?.netUnits ?? 0) > ($1.performance?.netUnits ?? 0) }
            case .streak:
                base = store.agents.sorted { ($0.performance?.currentStreak ?? 0) > ($1.performance?.currentStreak ?? 0) }
            case .name:
                base = store.agents.sorted {
                    $0.agent.name.localizedCaseInsensitiveCompare($1.agent.name) == .orderedAscending
                }
            case .newest:
                base = store.agents.sorted { $0.agent.createdAt > $1.agent.createdAt }
            }
            let pins = pinnedIds
            guard !pins.isEmpty else { return base }
            // Stable partition (filter preserves order) → pinned first.
            return base.filter { pins.contains($0.agent.id) } +
                base.filter { !pins.contains($0.agent.id) }
        }
    }

    private func listWinPct(_ x: AgentWithPerformance) -> Double {
        guard let p = x.performance else { return -1 }
        let settled = p.wins + p.losses
        guard settled > 0 else { return -1 }
        return Double(p.wins) / Double(settled)
    }

    // MARK: - Pinning

    private var pinOrder: [String] {
        let available = Set(store.agents.map(\.id) + followedAgentsStore.follows.map(\.avatarId))
        return Array(pinnedIdsRaw.split(separator: ",").map(String.init).filter(available.contains).prefix(6))
    }

    private var pinnedIds: Set<String> { Set(pinOrder) }

    // Keep unresolved follow IDs while the second roster request is in flight.
    private var editablePins: [String] {
        if followedAgentsStore.loadState == .loaded && store.loadState == .loaded { return pinOrder }
        return Array(pinnedIdsRaw.split(separator: ",").prefix(6).map(String.init))
    }

    private func togglePin(_ id: String) {
        var ids = editablePins
        if ids.contains(id) { ids.removeAll { $0 == id } }
        else if ids.count < 6 { ids.append(id) }
        else { pinLimit = true; return }
        pinnedIdsRaw = ids.joined(separator: ",")
    }

    private func movePin(_ id: String, by delta: Int) {
        var ids = editablePins
        guard let index = ids.firstIndex(of: id) else { return }
        ids.remove(at: index)
        ids.insert(id, at: min(ids.count, max(0, index + delta)))
        pinnedIdsRaw = ids.joined(separator: ",")
    }

    // MARK: - Swipe actions

    /// Left→right swipe actions: toggle active, pin, edit, view details.
    private func leadingSwipeActions(for row: AgentWithPerformance, isPinned: Bool) -> [RowSwipeAction] {
        let a = row.agent
        return [
            RowSwipeAction(
                id: "active",
                title: a.isActive ? "Pause" : "Activate",
                systemImage: a.isActive ? "pause.circle.fill" : "play.circle.fill",
                tint: a.isActive ? Color(hex: 0xF97316) : Color.appWin
            ) { toggleActive(row) },
            RowSwipeAction(
                id: "pin",
                title: isPinned ? "Unpin" : "Pin",
                systemImage: isPinned ? "pin.slash.fill" : "pin.fill",
                tint: Color(hex: 0xEAB308)
            ) { togglePin(a.id) },
            RowSwipeAction(
                id: "edit",
                title: "Edit",
                systemImage: "slider.horizontal.3",
                tint: Color.appAccentBlue
            ) { navPath.append(AgentsRoute.editAgent(agentId: a.id)) },
            RowSwipeAction(
                id: "details",
                title: "Details",
                systemImage: "info.circle.fill",
                tint: Color(hex: 0x6366F1)
            ) { navPath.append(AgentsRoute.agentDetail(agentId: a.id)) },
        ]
    }

    private func leadingActions(for entry: AgentWithPerformance, pinned: Bool) -> some View {
        ForEach(leadingSwipeActions(for: entry, isPinned: pinned)) { action in
            Button(action: action.action) {
                Label(action.title, systemImage: action.systemImage)
            }
            .tint(action.tint)
        }
    }

    private func deleteAction(for entry: AgentWithPerformance) -> some View {
        Button(role: .destructive) { pendingDeleteId = entry.id } label: {
            Label("Delete", systemImage: "trash.fill")
        }
    }

    /// Enforce the 8-active cap on activation; deactivation is always allowed.
    private func toggleActive(_ row: AgentWithPerformance) {
        let willActivate = !row.agent.isActive
        if willActivate && store.activeCount >= AgentEntitlementsStore.maxConcurrentActiveAgents {
            activeCapAlert = true
            return
        }
        Task { _ = await store.setActive(agentId: row.id, isActive: willActivate) }
    }

    private func performDelete(_ id: String) {
        pendingDeleteId = nil
        Task { _ = await store.delete(agentId: id) }
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(get: { pendingDeleteId != nil }, set: { if !$0 { pendingDeleteId = nil } })
    }

    private var pendingDeleteName: String? {
        guard let id = pendingDeleteId else { return nil }
        return store.agents.first { $0.id == id }?.agent.name
    }

    private var myAgentsSkeleton: some View {
        VStack(spacing: 0) {
            if showsFeatured && !pinOrder.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 0) {
                    ForEach(0..<min(6, pinOrder.count), id: \.self) { _ in
                        VStack(spacing: 8) {
                            Circle().fill(Color.appSkeleton).frame(width: 68, height: 68)
                            SkeletonCapsule(width: 72, height: 12)
                            SkeletonCapsule(width: 48, height: 9)
                        }
                        .frame(height: pinPitch)
                    }
                }
            }
            SkeletonCapsule(width: 92, height: 14)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
            ForEach(0..<5, id: \.self) { index in
                HStack(spacing: 14) {
                    Circle().fill(Color.appSkeleton).frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 9) {
                        SkeletonCapsule(height: 14).frame(maxWidth: index.isMultiple(of: 2) ? 116 : 92)
                        SkeletonCapsule(height: 11).frame(maxWidth: 142)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 7) {
                        SkeletonCapsule(width: 48, height: 10)
                        SkeletonCapsule(width: 64, height: 16)
                    }
                }
                .frame(height: 82)
            }
        }
        .padding(.horizontal, 18)
        .shimmering()
        .accessibilityElement()
        .accessibilityLabel("Loading agents")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            HStack(alignment: .bottom, spacing: 12) {
                AgentMascot(index: 1, color: .appAccentBlue, size: 56, mode: .featured)
                AgentMascot(index: 0, color: .appPrimary, size: 84, mode: .intro)
                    .offset(y: -16)
                AgentMascot(index: 4, color: .appAccentAmber, size: 56, mode: .featured)
            }
            .padding(.bottom, 16)
            Text("Create your first agent")
                .font(.title2.bold())
            Text("Pick your sports and strategy to get daily picks.")
                .font(.body)
                .foregroundStyle(Color.appTextSecondary)
                .frame(maxWidth: 285)
            Button {
                showCreateAgent = true
            } label: {
                Label("New agent", systemImage: "plus")
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 22)
                    .frame(minHeight: 48)
                    .foregroundStyle(Color.appSurface)
                    .background(Color.appTextPrimary, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 96)
        .padding(.bottom, 36)
    }

    private var createAgentToolbarButton: some View {
        Button {
            if entitlements.canCreateAnotherAgent(activeCount: store.activeCount, totalCount: store.totalCount) {
                showCreateAgent = true
            } else {
                creationLimit = true
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 17, weight: .semibold))
        }
        .tint(Color.appTextPrimary)
        .accessibilityLabel("Create new agent")
        .sensoryFeedback(.impact(weight: .medium), trigger: showCreateAgent)
    }

    // MARK: - Route destinations

    private func openProfile(_ id: String, from surface: AgentAvatarSources.Surface, owner: Bool = false) {
        let route = owner ? AgentsRoute.agentDetail(agentId: id) : .publicAgentDetail(agentId: id)
        guard !reduceMotion, let frame = sources.frame(id: id, surface: surface) else {
            departure = nil
            navPath.append(route)
            return
        }
        let crown: Int?
        switch surface {
        case .roster: crown = leaderboardStore.crownRanks[id.lowercased()]
        case .board:
            let index = leaderboardStore.entries.firstIndex { $0.avatarId == id }
            crown = leaderboardStore.isBottomMode ? nil : index.flatMap { $0 < 3 ? $0 + 1 : nil }
        case .picks: crown = topPicksStore.items.first { $0.avatarId == id }?.agentRank
        }
        // The avatar supplies the forward motion. A simultaneous horizontal
        // navigation slide would move the destination out from under it.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            departure = AgentDeparture(id: id, frame: frame, crown: crown)
            navPath.append(route)
        }
    }

    private func publicPreview(_ id: String) -> AgentWithPerformance? {
        if let followed = followedAgentsStore.follows.first(where: { $0.avatarId == id }) {
            return followed.agentWithPerformance
        }
        if let entry = leaderboardStore.entries.first(where: { $0.avatarId == id }) {
            return AgentWithPerformance(leaderboard: entry)
        }
        return topPicksStore.sections.first { $0.agentId == id }?.profilePreview
    }


    @ViewBuilder
    private func routeDestination(_ route: AgentsRoute) -> some View {
        switch route {
        case .agentDetail(let id):
            // Prefetch the row from `AgentsStore` if
            // we already have it so the header paints before the snapshot
            // resolves (matches RN's instant-paint behavior).
            AgentsRouterB15.ownerDetail(
                agentId: id,
                prefetched: store.agents.first { $0.id == id }
            )
        case .createAgent:
            // Compatibility route for any stale/deep-linked navigation path.
            // Current creation entry points use the immersive full-screen cover.
            AgentBuilderView(onCreated: { [viewer = currentUserId] agent in
                guard !isDemo, viewer == currentUserId else { return }
                ReviewPromptCoordinator.shared.recordAgentCreated(
                    agentID: agent.id,
                    totalAgentCount: store.agents.count + 1
                )
                Task { await store.refresh() }
                navPath.removeLast()
                navPath.append(AgentsRoute.agentDetail(agentId: agent.id))
            })
            .toolbar(.hidden, for: .tabBar)
        case .publicAgentDetail(let id):
            // B15 — real public read-only detail w/ follow CTA.
            PublicAgentDetailView(agentId: id, initialAgent: publicPreview(id))
        case .editAgent(let id):
            // Swipe "Edit" → straight into the agent's editor. It owns its own
            // AgentDetailStore and reads ProAccessStore from the env (already
            // present), so no extra injection is needed.
            AgentSettingsView(
                agentId: id,
                initialAgent: store.agents.first { $0.id == id }?.agent
            )
        }
    }

    // MARK: - Helpers

    private var currentUserId: String? {
        if case .authenticated(let userId) = auth.phase {
            return userId.uuidString.lowercased()
        }
        return nil
    }

    /// Push the agent detail requested from the global Search tab, then clear
    /// the flag so it fires exactly once. Public/leaderboard agents open the
    /// read-only detail; the user's own agents open the owner detail — matching
    /// how this view routes its own list rows. See `SearchView.openAgent`.
    private func consumePendingAgentRoute() {
        guard let route = tabStore.pendingAgentRoute else { return }
        tabStore.pendingAgentRoute = nil
        navPath.append(
            route.isPublic
                ? AgentsRoute.publicAgentDetail(agentId: route.agentId)
                : AgentsRoute.agentDetail(agentId: route.agentId)
        )
    }

    private func finishCreateAgentFlow() {
        guard let created = createdAgentForNavigation else { return }
        createdAgentForNavigation = nil
        Task { [viewer = currentUserId] in
            await store.refresh()
            guard viewer == currentUserId else { return }
            navPath.append(AgentsRoute.agentDetail(agentId: created.id))
        }
    }
}

private extension View {
    func rosterRow(inset: CGFloat = 18) -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

// MARK: - My Agents row shimmer

#Preview("AgentsView") {
    AgentsView()
        .environment(AuthStore())
        .environment(ProAccessStore(revenueCat: RevenueCatStore(), adminMode: AdminModeStore()))
}

/// System menus only accept images, and tint them by default. Draw the roster's
/// resting pose once per appearance and keep its own colors.
@MainActor
private enum AgentMenuPortrait {
    private static let cache = NSCache<NSString, UIImage>()
    private static let side: CGFloat = 28

    static func image(index: Int, color: String) -> UIImage {
        let shape = AgentProjection.safeIndex(index)
        let key = "\(shape)|\(color)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let pose = AgentFrame()
        let tint = UIColor(AgentSilhouette.contrasting(AgentColorPalette.primary(for: color)))
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { renderer in
            let context = renderer.cgContext
            // The projection is centered on zero in a 100-point space. Leave a
            // small margin, since the arch's corners reach just past it.
            context.translateBy(x: side / 2, y: side / 2)
            context.scaleBy(x: side / 106, y: side / 106)
            context.setFillColor(tint.cgColor)
            context.addPath(AgentProjection.body(index: shape, frame: pose).cgPath)
            context.fillPath()
            context.setFillColor(UIColor.white.cgColor)
            context.addPath(AgentProjection.eyes(index: shape, frame: pose).cgPath)
            context.fillPath()
        }.withRenderingMode(.alwaysOriginal)
        cache.setObject(image, forKey: key)
        return image
    }
}

private struct PinWiggle: ViewModifier {
    let active: Bool
    let index: Int
    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { tick in
            let phase = tick.date.timeIntervalSinceReferenceDate * (26 + Double(index % 3)) + Double(index) * 2.1
            content.rotationEffect(.degrees(active ? sin(phase) * 2.2 : 0))
        }
    }
}

// SwiftUI List merges sibling menus into a single cell menu. Give each tile
// its own hosting boundary so the preview and actions belong to that pin.
private struct PinHost<Content: View>: UIViewControllerRepresentable {
    let content: Content
    var menu: () -> UIMenu

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var menu: () -> UIMenu
        init(menu: @escaping () -> UIMenu) { self.menu = menu }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [menu] _ in menu() }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
            guard let view = interaction.view else { return nil }
            let params = UIPreviewParameters()
            params.backgroundColor = .clear
            return UITargetedPreview(view: view, parameters: params)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(menu: menu) }
    func makeUIViewController(context: Context) -> UIHostingController<Content> {
        let controller = UIHostingController(rootView: content)
        controller.view.backgroundColor = .clear
        controller.safeAreaRegions = []
        controller.view.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
        return controller
    }
    func updateUIViewController(_ controller: UIHostingController<Content>, context: Context) {
        context.coordinator.menu = menu
        controller.rootView = content
    }
}
