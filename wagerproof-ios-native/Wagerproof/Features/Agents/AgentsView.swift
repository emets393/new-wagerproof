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

/// The roster, public leaderboard, and top picks share a compact tab bar.
/// Owned and followed agents keep their distinct routes and permissions.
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
    /// Owns the public leaderboard fetch. It needs no user binding (the
    /// leaderboard is public), so we just hand it to `AgentLeaderboardView`,
    /// which kicks off the first refresh via its own `.task`.
    @State private var leaderboardStore: LeaderboardStore
    /// Top Picks feed store + favorites, lifted here (instead of being owned by
    /// `TopAgentPicksFeedContainer`) so the bar's contextual filter menu can
    /// drive `filterMode` — the feed renders with `showsFilters: false`.
    @State private var topPicksStore: TopAgentPicksFeedStore
    @State private var topPicksFavorites = FavoriteAgentsStore()
    @State private var presentationCache = AgentsPresentationCache()
    @State private var arrivals = AgentArrivals()
    /// Active inner tab (My Agents / Leaderboard / Top Picks).
    @State private var selectedTab: AgentsTab = .myAgents
    @State private var pendingDeleteId: String?
    @State private var leaderboardLimit = 30
    @State private var managedAgent: AgentWithPerformance?
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var showingOffice = false
    @AppStorage("agents-list-only") private var listOnly = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var navPath = NavigationPath()
    @State private var showFollowingSheet = false
    @State private var copySourceAgent: Agent?
    /// From-scratch creation is an immersive flow presented above the entire
    /// tab shell. The created agent is held until dismissal so its detail push
    /// never competes with the full-screen cover transition.
    @State private var showCreateAgent = false
    @State private var createdAgentForNavigation: Agent?
    @State private var followingActionError: String?
    /// Sort order for the agent list (driven by the bar's filter menu).
    @State private var sortOption: AgentSortOption = .winRate
    /// Bumped on appear (incl. pop-back from a detail page) so the unread-picks
    /// dots re-read the device-local seen ledger and clear after viewing.
    @State private var unreadRefreshToken = 0
    /// Mirror the office's day/night toggle in its status pill.
    @AppStorage("pixel-office-time-mode") private var officeTimeMode: String = "auto"
    /// Locally-pinned agent ids (comma-joined UUIDs) — pinned agents sort to the
    /// top of the list regardless of the chosen sort. Local-only preference.
    @AppStorage("agents-pinned-ids") private var pinnedIdsRaw: String = ""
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
        TieredAccessGate(minimum: .pro, title: "Your AI Agents") { tierContent }
            .onChange(of: currentUserId) { _, _ in resetAccountState() }
    }

    // Scope list pausing to the roster. A pushed profile or builder has
    // its own visible agent and must keep animating while the list is hidden.
    private var rosterVisible: Bool {
        tabStore.selected == .agents && navPath.isEmpty && !showFollowingSheet
            && !showCreateAgent && copySourceAgent == nil
    }

    @ViewBuilder
    private var tierContent: some View {
        NavigationStack(path: $navPath) {
            VStack(spacing: 0) {
                tabPicker
                if searching && selectedTab == .myAgents {
                    searchField
                }
                tabbedContent
                    .environment(\.rosterMotionEnabled, rosterVisible)
            }
            .background(Color.appSurface.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SettingsToolbarButton(tabStore: tabStore)
                }
                if selectedTab == .myAgents {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            setSearch(!searching)
                        } label: {
                            Image(systemName: searching ? "xmark" : "magnifyingglass")
                        }
                        .tint(Color.appTextPrimary)
                        .accessibilityLabel(searching ? "Close search" : "Search agents")
                    }
                    if #available(iOS 26.0, *) {
                        ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    createAgentToolbarButton
                }
            }
            .onChange(of: selectedTab) { _, _ in setSearch(false) }
            .navigationDestination(for: AgentsRoute.self) { route in
                routeDestination(route)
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
            .confirmationDialog(
                managedAgent?.agent.name ?? "Agent",
                isPresented: Binding(
                    get: { managedAgent != nil },
                    set: { if !$0 { managedAgent = nil } }
                ),
                titleVisibility: .visible,
                presenting: managedAgent
            ) { entry in
                leadingActions(for: entry)
                Button(entry.agent.autoGenerate ? "Turn Autopilot Off" : "Turn Autopilot On") {
                    Task { await store.setAutoGenerate(agentId: entry.id, autoGenerate: !entry.agent.autoGenerate) }
                }
                deleteAction(for: entry)
                Button("Cancel", role: .cancel) {}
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
            .sheet(isPresented: $showFollowingSheet) {
                followingListSheet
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
                isPresented: Binding(
                    get: { followingActionError != nil },
                    set: { if !$0 { followingActionError = nil } }
                )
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
        .environment(entitlements)
        .environment(\.agentArrivals, arrivals)
        .modifier(rosterTrends)
        .task(id: currentUserId) {
            guard !isDemo else { return }
            store.bind(userId: currentUserId)
            followedAgentsStore.bind(userId: currentUserId)
            await refreshRoster(initial: true)
        }
        .onChange(of: navPath.count) { _, count in
            guard count == 0 else { return }
            // Edit, generate and public Copy all use separate detail stores.
            unreadRefreshToken &+= 1
            Task { await refreshRoster() }
        }
    }

    private var isDemo: Bool {
        #if DEBUG
        return ScreenshotHarness.isActive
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

    private func resetAccountState() {
        guard !isDemo else { return }
        navPath = NavigationPath()
        tabStore.pendingAgentRoute = nil
        selectedTab = .myAgents
        setSearch(false)
        showingOffice = false
        showFollowingSheet = false
        copySourceAgent = nil
        createdAgentForNavigation = nil
        showCreateAgent = false
        followingActionError = nil
        activeCapAlert = false
        managedAgent = nil
        pendingDeleteId = nil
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

    // MARK: - Inner-tab switcher

    private var tabPicker: some View {
        HStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                tabLabels
                ScrollView(.horizontal, showsIndicators: false) { tabLabels }
            }
            filterMenu
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .sensoryFeedback(.selection, trigger: selectedTab)
    }

    private var tabLabels: some View {
        HStack(spacing: 12) {
            ForEach(AgentsTab.allCases, id: \.self) { tab in
                let selected = selectedTab == tab
                Button {
                    selectedTab = tab
                } label: {
                    Text(tab.label)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .fixedSize()
                        .foregroundStyle(selected ? Color.appTextPrimary : Color.appTextSecondary)
                        .frame(minHeight: 44)
                        .overlay(alignment: .bottom) {
                            Capsule().frame(width: 24, height: 2).opacity(selected ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                if tab != .topPicks { Spacer(minLength: 0) }
            }
        }
        .padding(.trailing, 10)
    }

    private func setSearch(_ enabled: Bool) {
        searchFocused = enabled
        searching = enabled
        if !enabled { query = "" }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.appTextSecondary)
            TextField("Search by name or sport", text: $query)
                .focused($searchFocused)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onAppear { searchFocused = true }
            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.appTextSecondary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16)
        .frame(minHeight: 44)
        .background(Color.appSurfaceMuted, in: Capsule())
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    /// Filter/sort menu for the selected tab.
    ///   - My Agents → sort the agent list (Win % / Units / Streak / Name / …)
    ///   - Leaderboard → sort mode + timeframe + 10+ picks toggle
    ///   - Top Picks → Top 10 / Following / Favorites
    private var filterMenu: some View {
        Menu {
            filterMenuContent
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.appTextPrimary)
                .frame(width: 44, height: 44)
        }
        .tint(Color.appTextPrimary)
        .accessibilityLabel(selectedTab == .myAgents ? "Sort and layout" : "Filter")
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
            Picker("Timeframe", selection: Bindable(leaderboardStore).timeframe) {
                ForEach(LeaderboardStore.Timeframe.allCases, id: \.self) { tf in
                    Text(tf.label).tag(tf)
                }
            }
            Toggle("10+ picks only", isOn: Bindable(leaderboardStore).excludeUnder10Picks)
        case .topPicks:
            Picker("Show", selection: Bindable(topPicksStore).filterMode) {
                ForEach(TopAgentPicksFeedStore.FilterMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
        }
    }

    @ViewBuilder
    private var tabbedContent: some View {
        switch selectedTab {
        case .myAgents:
            myAgentsContent
                .refreshable { await refreshRoster() }
        case .leaderboard:
            AgentLeaderboardView(
                store: leaderboardStore,
                showsFilters: false,
                onApproachRow: { index in
                    if index >= leaderboardLimit - 6 {
                        leaderboardLimit = 30 * ((index + 6) / 30 + 1)
                    }
                }
            ) { entry in
                navPath.append(AgentsRoute.publicAgentDetail(agentId: entry.avatarId))
            }
        case .topPicks:
            TopAgentPicksFeed(
                store: topPicksStore,
                showsFilters: false,
                onAgentTap: { id in
                    navPath.append(AgentsRoute.publicAgentDetail(agentId: id))
                },
                onPickTap: { row in
                    // No public pick-detail sheet yet — open the picking agent.
                    navPath.append(AgentsRoute.publicAgentDetail(agentId: row.avatarId))
                }
            )
            .environment(topPicksFavorites)
            .task {
                guard !isDemo else { return }
                topPicksStore.bind(viewerUserId: currentUserId)
                if case .idle = topPicksStore.loadState {
                    await topPicksStore.refresh()
                }
            }
        }
    }

    // MARK: - My Agents

    @ViewBuilder
    private var myAgentsContent: some View {
        switch store.loadState {
        case .idle where store.agents.isEmpty, .loading where store.agents.isEmpty:
            ScrollView { myAgentsSkeleton }
        case .failed(let msg):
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
                    .onChange(of: showingOffice) { _, expanded in
                        guard expanded else { return }
                        withAnimation(reduceMotion ? nil : .snappy) {
                            scroll.scrollTo("agent-hq", anchor: .bottom)
                        }
                    }
            }
        }
    }

    private var officeRow: some View {
        PixelOffice(agents: store.agents, isActive: rosterVisible)
            .overlay(alignment: .topLeading) {
                agentHQStatusPill.padding(10)
            }
            .overlay(alignment: .topTrailing) {
                AgencyStatsPill(agents: store.agents).padding(10)
            }
    }

    private func matches(_ name: String, sports: [AgentSport], query: String) -> Bool {
        query.isEmpty || name.localizedStandardContains(query) ||
            sports.contains { $0.label.localizedStandardContains(query) }
    }

    private var showsFeatured: Bool {
        !searching && !listOnly && typeSize < .xxxLarge
    }

    private var agentsList: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let owned = sortedAgents.filter { matches($0.agent.name, sports: $0.agent.preferredSports, query: term) }
        let followed = followedAgentsStore.follows.filter { matches($0.name, sports: $0.preferredSports, query: term) }
        let featured = owned.prefix(showsFeatured ? 3 : 0)
        return List {
            if searching && owned.isEmpty && followed.isEmpty {
                ContentUnavailableView.search(text: term)
                    .rosterRow()
            } else if !searching && owned.isEmpty {
                emptyState.rosterRow()
            }

            if !featured.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(featured) { entry in
                        ownedItem(entry, featured: true)
                    }
                }
                .padding(.top, 22)
                .padding(.bottom, 24)
                .rosterRow(inset: 12)
            }
            ForEach(owned.dropFirst(featured.count)) { entry in
                ownedItem(entry, featured: false)
                    .rosterRow()
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        leadingActions(for: entry)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        deleteAction(for: entry)
                    }
            }

            if !followed.isEmpty {
                followingHeader.rosterRow()
                if searching || typeSize.isAccessibilitySize {
                    ForEach(followed) { item in
                        followedItem(item, layout: .row).rosterRow()
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(followed) { item in
                                followedItem(item, layout: .following)
                                    .frame(width: 88)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                    .rosterRow(inset: 0)
                }
            }

            if !searching && !owned.isEmpty {
                officeToggle.rosterRow()
                if showingOffice {
                    officeRow.rosterRow(inset: 12).id("agent-hq")
                }
            }
        }
        .listStyle(.plain)
        .listRowSpacing(0)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .environment(\.defaultMinListRowHeight, 1)
        .animation(reduceMotion ? nil : .snappy, value: sortOption)
        .animation(reduceMotion ? nil : .snappy, value: pinnedIdsRaw)
        .animation(reduceMotion ? nil : .snappy, value: listOnly)
        .onAppear { unreadRefreshToken &+= 1 }
    }

    private func ownedItem(_ entry: AgentWithPerformance, featured: Bool) -> some View {
        AgentRosterItem(
            entry: entry,
            layout: featured ? .featured : .row,
            sort: sortOption,
            pinned: pinnedIds.contains(entry.id),
            unread: hasUnreadPicks(entry),
            refreshing: store.loadState == .loading,
            onTap: {
                guard managedAgent == nil else { return }
                navPath.append(AgentsRoute.agentDetail(agentId: entry.id))
            }
        )
        // A List cell coalesces its child context menus. Bind the press
        // directly to each button so it always manages the touched agent.
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in
            managedAgent = entry
        })
        .accessibilityAction(named: "Manage agent") { managedAgent = entry }
    }

    private var officeToggle: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { showingOffice.toggle() }
        } label: {
            HStack(spacing: 10) {
                Label("Agent HQ", systemImage: "building.2")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text("\(store.activeCount) active").font(.subheadline)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .rotationEffect(.degrees(showingOffice ? 180 : 0))
            }
            .foregroundStyle(Color.appTextSecondary)
            .padding(.vertical, 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showingOffice ? "Expanded" : "Collapsed")
    }

    private var followingHeader: some View {
        HStack {
            Text("Following").font(.headline)
            Spacer()
            Button("See All") { showFollowingSheet = true }
                .font(.subheadline)
                .foregroundStyle(Color.appTextSecondary)
                .frame(minHeight: 44)
                .buttonStyle(.plain)
                .accessibilityLabel("See all followed agents")
        }
        .padding(.top, 12)
    }

    private func followedItem(_ followed: FollowedAgentsStore.FollowedAgent, layout: AgentRosterItem.Layout) -> some View {
        AgentRosterItem(
            entry: followed.agentWithPerformance,
            layout: layout,
            unread: hasUnreadPicks(followed),
            refreshing: followedAgentsStore.loadState == .loading
        ) {
            if showFollowingSheet {
                openFollowedAgent(followed.avatarId)
            } else {
                navPath.append(AgentsRoute.publicAgentDetail(agentId: followed.avatarId))
            }
        }
    }

    private var followingListSheet: some View {
        NavigationStack {
            List {
                ForEach(followedAgentsStore.follows) { followed in
                    followedItem(followed, layout: .row)
                    .rosterRow()
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button {
                            copyFollowedAgent(followed.avatarId)
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                        .tint(Color(hex: 0x6366F1))

                        Button {
                            openFollowedAgent(followed.avatarId)
                        } label: {
                            Label("Details", systemImage: "info.circle")
                        }
                        .tint(Color(hex: 0x0EA5E9))
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            unfollowAgent(followed.avatarId)
                        } label: {
                            Label("Unfollow", systemImage: "person.badge.minus")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .listRowSpacing(0)
            .scrollContentBackground(.hidden)
            .background(Color.appSurface)
            .navigationTitle("Following")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showFollowingSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    private func openFollowedAgent(_ agentId: String) {
        showFollowingSheet = false
        Task { [viewer = currentUserId] in
            try? await Task.sleep(for: .milliseconds(250))
            guard viewer == currentUserId else { return }
            navPath.append(AgentsRoute.publicAgentDetail(agentId: agentId))
        }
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
                if followedAgentsStore.follows.isEmpty {
                    showFollowingSheet = false
                }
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
            showFollowingSheet = false
            try? await Task.sleep(for: .milliseconds(250))
            guard viewer == currentUserId else { return }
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

    /// Day/night resolution mirroring `PixelOffice` so the pill matches the
    /// office's "Live / Night Shift" state.
    private var officeIsNight: Bool {
        switch officeTimeMode {
        case "day": return false
        case "night": return true
        default:
            let hour = Calendar.current.component(.hour, from: Date())
            return hour >= 19 || hour < 6
        }
    }

    private var agentHQStatusPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(Color(hex: 0x22C55E))
                .frame(width: 6, height: 6)
            Text("Agent HQ — \(officeIsNight ? "Night Shift" : "Live")")
                .font(.system(size: 11, weight: .bold))
                .tracking(0.3)
                // White text — the pill sits over the colorful pixel office.
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        // Liquid glass to match the office's Auto/Future control pills.
        .liquidGlassBackground(in: Capsule())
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

    private var pinnedIds: Set<String> {
        Set(pinnedIdsRaw.split(separator: ",").map(String.init))
    }

    private func togglePin(_ id: String) {
        var s = pinnedIds
        if s.contains(id) { s.remove(id) } else { s.insert(id) }
        pinnedIdsRaw = s.sorted().joined(separator: ",")
    }

    // MARK: - Swipe actions

    /// Left→right swipe actions: toggle active, pin, edit, view details.
    private func leadingSwipeActions(for row: AgentWithPerformance) -> [RowSwipeAction] {
        let a = row.agent
        let isPinned = pinnedIds.contains(a.id)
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

    private func leadingActions(for entry: AgentWithPerformance) -> some View {
        ForEach(leadingSwipeActions(for: entry)) { action in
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
            AgentMascot(index: 0, color: .appTextPrimary, size: 68, activity: .thinking)
                .frame(height: 44)
            if showsFeatured {
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in
                        VStack(spacing: 10) {
                            Circle().fill(Color.appSkeleton).frame(width: 84, height: 84)
                            SkeletonCapsule(width: 76, height: 13)
                            SkeletonCapsule(width: 60, height: 10)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 24)
            }
            ForEach(0..<4, id: \.self) { _ in
                HStack(spacing: 14) {
                    Circle().fill(Color.appSkeleton).frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 9) {
                        SkeletonCapsule(width: 136, height: 14)
                        SkeletonCapsule(width: 180, height: 11)
                    }
                    Spacer()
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

    // MARK: - Create-agent toolbar button

    /// Top-bar "+" that replaces the old floating action button. Navigates to
    /// the creation wizard when the user can still add an agent; otherwise it
    /// renders a disabled lock glyph (the entitlement limit was hit) — the
    /// toolbar equivalent of the old FAB's "Agent limit reached" chip.
    @ViewBuilder
    private var createAgentToolbarButton: some View {
        let canCreate = entitlements.canCreateAnotherAgent(activeCount: store.activeCount, totalCount: store.totalCount)
        if canCreate {
            Button {
                showCreateAgent = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
            }
            .tint(Color.appTextPrimary)
            .accessibilityLabel("Create new agent")
            .sensoryFeedback(.impact(weight: .medium), trigger: showCreateAgent)
        } else {
            Button {} label: {
                Image(systemName: "lock.fill")
                    .font(.system(size: 15, weight: .semibold))
            }
            .tint(Color.appTextSecondary)
            .disabled(true)
            .accessibilityLabel("Agent limit reached")
        }
    }

    // MARK: - Route destinations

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
            AgentsRouterB15.publicDetail(agentId: id)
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
