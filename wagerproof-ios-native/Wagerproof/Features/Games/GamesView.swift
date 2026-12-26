import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

private struct GamesPresentationKey: Equatable {
    let revision: Int
    let query: String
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

/// Home Games tab. Ports `wagerproof-mobile/app/(drawer)/(tabs)/index.tsx`.
///
/// Layout (per spec §8):
///   - Sport pills under the navigation header
///   - 2-column `LazyVGrid` of per-sport game cards
///   - Pull-to-refresh
///   - Searchable + sortable per sport
///   - Sheet presentations for per-sport game detail (NFL/CFB/NBA/NCAAB/MLB)
struct GamesView: View {
    @Environment(\.scenePhase) private var scenePhase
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
    @FocusState private var quickFilterFocused: Bool
    /// Drives the push to a per-sport analytics tool page (banner tap). New
    /// payload type, so it doesn't collide with the game-detail `item:`
    /// destinations on this stack.
    @State private var selectedTool: SportTool?
    /// Current page of the swipeable tool-banner carousel (reset when the
    /// selected sport changes so we never land on an out-of-range index).
    @State private var toolPage: Int = 0
    // Model-accuracy reports back the NBA/NCAAB tool banners. Owned locally
    // (not hoisted — the detail views own their own) purely so the banner can
    // hide when the report has zero rows (offseason / no slate). Loaded lazily
    // and only while their sport is selected. See `visibleTools`.
    @State private var ncaabAccuracy = NCAABModelAccuracyStore()
    // Public-agent consensus for the visible slate ("N agents on <side>" + the
    // green BET flag). Hoisted to MainTabView so this feed and the game-detail
    // Agent Consensus widget share one slate fetch. Search reuses the same cards
    // but passes no consensus, so their strips stay hidden.
    // See .claude/docs/18_agent_consensus.md.
    @Environment(AgentConsensusStore.self) private var injectedConsensusStore: AgentConsensusStore?
    /// Fallback for the screenshot harness, which renders GamesView without the
    /// tab shell.
    @State private var localConsensusStore = AgentConsensusStore()
    @State private var presentationCache = GamesPresentationCache()
    private var consensusStore: AgentConsensusStore { injectedConsensusStore ?? localConsensusStore }

    // Shared namespace for the card→detail zoom transition. The source card
    // (`matchedTransitionSource`) and the pushed detail view
    // (`navigationTransition(.zoom)`) must reference the SAME namespace +
    // sourceID for the expand/collapse morph to fire; otherwise SwiftUI
    // falls back to a plain push. Source IDs are sport-prefixed so IDs can't
    // collide across leagues. iOS 18+ (deployment target is 18.0).
    @Namespace private var cardTransition

    init() {}

    var body: some View {
        @Bindable var binding = store
        @Bindable var nflSheet = nflSheetStore
        @Bindable var cfbSheet = cfbSheetStore
        @Bindable var nbaSheet = nbaSheetStore
        @Bindable var ncaabSheet = ncaabSheetStore
        @Bindable var mlbSheet = mlbSheetStore
        NavigationStack {
            // ScrollView at the root so the system can attach large-title
            // scroll-shrink. The sport picker is the FIRST row of scroll
            // content (it scrolls away with the content, mirroring Honeydew
            // MainMealPlanView where category controls scroll naturally
            // rather than being pinned). The user gets the iconic large-title
            // transition (big title at top → shrinks inline as you scroll)
            // and a native `.searchable` drawer that pins inside the nav bar.
            ScrollView {
                // The sport picker is the pinned header of an outer Section
                // (stays fixed under the nav bar). The inner LazyVStack does
                // NOT pin, so per-date headers scroll away inline with the
                // cards. Keeping the picker as scroll content (rather than a
                // safe-area inset) preserves the system's scroll-under glass
                // behavior for the large title and bars.
                LazyVStack(spacing: 8, pinnedViews: [.sectionHeaders]) {
                    Section {
                        LazyVStack(spacing: 8) {
                            if activeQuickFilter.isEmpty {
                                toolBanners
                            }
                            bodyContent
                        }
                    } header: {
                        pickerBar
                    }
                }
            }
            .background(Color.appSurface.ignoresSafeArea())
                .navigationTitle("Games")
                .navigationBarTitleDisplayMode(.large)
                // Per-tab `.searchable()` was dropped — search now lives in
                // the dedicated `Tab(role: .search)` slot (SearchView) which
                // queries across games/agents/outliers/scores.
                // Pattern §7 — single `await`, no nested Task. The store's
                // `refresh(sport:force:)` is the canonical refresh entry point;
                // we pass `force: true` here so pull-to-refresh always bypasses
                // the 5-minute cache TTL.
                .refreshable {
                    await store.refresh(sport: store.selectedSport, force: true)
                    // Consensus has its own (shorter) TTL, so pull-to-refresh
                    // has to force it too or the strip would stay stale for up
                    // to 90s after the user explicitly asked for fresh data.
                    let request = consensusRequest
                    if request.active {
                        await consensusStore.load(sport: request.sport, dates: request.dates, force: true)
                    }
                }
                // Consensus is fetched ONCE PER SLATE, never per card: the flag
                // threshold scales with the whole day's pick volume, so it can
                // only be computed from the full set of dates on the board.
                .task(id: consensusRequest) {
                    let request = consensusRequest
                    guard request.active, !request.dates.isEmpty else { return }
                    while !Task.isCancelled {
                        await consensusStore.load(sport: request.sport, dates: request.dates)
                        let delay = consensusStore.refreshDelay(sport: request.sport, dates: request.dates)
                        do { try await Task.sleep(for: .seconds(delay)) }
                        catch { return }
                    }
                }
                // Load the model-accuracy report for whichever of NBA/NCAAB is
                // showing so `visibleTools` can drop the banner when it's empty.
                // Only the two accuracy sports fetch; guarded to load once.
                .task(id: store.selectedSport) {
                    switch store.selectedSport {
                    case .ncaab:
                        if case .idle = ncaabAccuracy.loadState { await ncaabAccuracy.refresh() }
                    default:
                        break
                    }
                }
                .toolbar { mainToolbar }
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
                .navigationTransition(.zoom(sourceID: "nfl-\(game.id)", in: cardTransition))
                .onDisappear { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
            }
            .navigationDestination(item: $cfbSheet.selectedGame) { game in
                CFBGameCarousel(games: store.sortedCFB(), initialGame: game) {
                    cfbSheetStore.closeGameSheet()
                }
                .navigationTransition(.zoom(sourceID: "cfb-\(game.id)", in: cardTransition))
                .onDisappear { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
            }
            .navigationDestination(item: $nbaSheet.selectedGame) { game in
                NBAGameCarousel(games: store.sortedNBA(), initialGame: game) {
                    nbaSheetStore.closeGameSheet()
                }
                .navigationTransition(.zoom(sourceID: "nba-\(game.id)", in: cardTransition))
                .onDisappear { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
            }
            .navigationDestination(item: $ncaabSheet.selectedGame) { game in
                NCAABGameCarousel(games: store.sortedNCAAB(), initialGame: game) {
                    ncaabSheetStore.closeGameSheet()
                }
                .navigationTransition(.zoom(sourceID: "ncaab-\(game.id)", in: cardTransition))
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
                .navigationTransition(.zoom(sourceID: "mlb-\(game.id)", in: cardTransition))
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
            .animation(.appQuick, value: store.selectedSport)
            // Reset the tool carousel to the first page when the sport changes
            // so a stale page index can't carry into a sport with fewer tools.
            .onChange(of: store.selectedSport) { _, _ in toolPage = 0 }
            // Tab contents remain alive while the detached Search tab owns the
            // keyboard. Clear only the first-responder state (not the filter
            // text) so closing Search cannot hand focus back to Quick Filter.
            .onChange(of: tabStore.selected) { _, _ in
                quickFilterFocused = false
            }
        }
    }

    // MARK: - Tool banners

    /// Per-sport analytics tool banners (HoneydewOptionCard promo cards) shown
    /// above the game list for the selected sport — a swipeable paged carousel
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

    /// Tool banners for the selected sport, minus any NBA/NCAAB model-accuracy
    /// tool whose report currently has no rows. We key off "report has rows"
    /// (rather than a loaded-empty flag) so the banner simply appears once the
    /// slate populates and never flashes in during the offseason fetch.
    private var visibleTools: [SportTool] {
        SportTool.tools(for: store.selectedSport).filter { tool in
            switch tool.category {
            case .ncaabAccuracy: return !ncaabAccuracy.games.isEmpty
            default:             return true
            }
        }
    }

    // MARK: - Toolbar

    /// Native large-title toolbar. Top-leading is the WagerProof wordmark
    /// (tap to open Settings); the trailing group hosts the Settings gear. The
    /// per-sport sort menu lives in the pinned section header, not the toolbar.
    /// WagerBot launcher hidden app-wide — see MainTabToolbar.swift's
    /// WagerBotToolbarButton.
    @ToolbarContentBuilder
    private var mainToolbar: some ToolbarContent {
        WagerProofLeadingToolbarItem(isActive: tabStore.selected == .games)
        ToolbarItemGroup(placement: .topBarTrailing) {
            SettingsToolbarButton(tabStore: tabStore)
        }
    }

    /// Per-sport sort menu. A Picker gives the current choice the native menu
    /// checkmark and preserves the store's independently remembered sort for
    /// each league.
    @ViewBuilder
    private var sortMenu: some View {
        Menu {
            Picker("Sort Games", selection: sortModeBinding) {
                ForEach(sortChoices, id: \.mode) { choice in
                    Label(choice.label, systemImage: choice.symbol)
                        .tag(choice.mode)
                }
            }
        } label: {
            menuIconLabel(
                "arrow.up.arrow.down",
                isActive: (store.sortModes[store.selectedSport] ?? .time) != .time
            )
        }
        .tint(Color.appTextPrimary)
        .sensoryFeedback(.selection, trigger: store.sortModes[store.selectedSport])
        .accessibilityLabel("Sort games")
    }

    // MARK: - Quick filters

    /// Inline Quick Filter + sport + sort controls, rendered as the pinned
    /// header of the outer scroll Section. Search is intentionally local to
    /// this game list; the app-wide search tab remains unchanged.
    @ViewBuilder
    private var pickerBar: some View {
        HStack(spacing: 8) {
            quickFilterField
                .layoutPriority(1)
            sportMenu
            sortMenu
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    /// Native pull-down selection menu. It replaces the wide segmented picker
    /// so the sport and sort filters can sit beside the inline search field.
    private var sportMenu: some View {
        @Bindable var binding = store
        return Menu {
            Picker("Sport", selection: $binding.selectedSport) {
                ForEach(GamesStore.Sport.displayOrder()) { sport in
                    Label(sport.label, systemImage: sportSymbol(sport))
                        .tag(sport)
                }
            }
        } label: {
            menuIconLabel(sportSymbol(store.selectedSport))
        }
        .sensoryFeedback(.selection, trigger: store.selectedSport)
        .accessibilityLabel("Choose sport shown")
    }

    private var quickFilterField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(quickFilterFocused ? Color.appPrimary : Color.appTextMuted)

            TextField("Quick Filter", text: quickFilterBinding)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.appTextPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($quickFilterFocused)
                .onSubmit { quickFilterFocused = false }
                .accessibilityLabel("Quick filter games")

            if !activeQuickFilter.isEmpty {
                Button {
                    quickFilterBinding.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.appTextMuted)
                        .frame(width: 26, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear quick filter")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassBackground(in: Capsule(), interactive: true)
    }

    private func menuIconLabel(_ systemName: String, isActive: Bool = false) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isActive ? Color.appPrimary : Color.appTextPrimary)
            .frame(width: 44, height: 44)
            .liquidGlassBackground(in: Circle(), interactive: true)
            .contentShape(Rectangle())
    }

    private var quickFilterBinding: Binding<String> {
        Binding(
            get: { store.searchTexts[store.selectedSport] ?? "" },
            set: { store.searchTexts[store.selectedSport] = $0 }
        )
    }

    /// Time, then the edges this sport actually publishes, then signals.
    /// Baseball has no spread model, so that item stays off its menu.
    private var sortChoices: [(mode: GamesStore.SortMode, label: String, symbol: String)] {
        var choices: [(mode: GamesStore.SortMode, label: String, symbol: String)] = [
            (.time, "Time", "clock"),
            (.ml, "Moneyline", "dollarsign.circle"),
        ]
        if store.selectedSport != .mlb {
            choices.append((.spread, "Spread Value", "chart.line.uptrend.xyaxis"))
        }
        choices.append((.ou, "O/U Value", "number"))
        choices.append((.signals, "Signals", "waveform.path.ecg"))
        return choices
    }

    private var sortModeBinding: Binding<GamesStore.SortMode> {
        Binding(
            get: {
                let mode = store.sortModes[store.selectedSport] ?? .time
                if store.selectedSport == .mlb, mode == .spread { return .ml }
                return mode
            },
            set: { store.sortModes[store.selectedSport] = $0 }
        )
    }

    private var activeQuickFilter: String {
        (store.searchTexts[store.selectedSport] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func sportSymbol(_ sport: GamesStore.Sport) -> String {
        switch sport {
        case .mlb: return "baseball.fill"
        case .nba, .ncaab: return "basketball.fill"
        case .nfl: return "football.fill"
        case .cfb: return "graduationcap.fill"
        }
    }

    // MARK: - Content

    /// Body content rendered as direct children of the top-level
    /// LazyVStack so that per-date Section headers can pin alongside
    /// the sport-picker header.
    @ViewBuilder
    private var bodyContent: some View {
        if let saved = store.restoredAt[store.selectedSport], !noCachedGames {
            Text("Saved at \(saved, style: .time) · \(store.isLoading(sport: store.selectedSport) ? "Updating…" : "Refresh failed")")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if (store.loadState[store.selectedSport] == .idle || store.isLoading(sport: store.selectedSport)) && noCachedGames {
            loadingSkeleton
        } else if let msg = store.errorMessage(sport: store.selectedSport), noCachedGames {
            errorState(msg)
        } else if !activeQuickFilter.isEmpty && filteredGamesAreEmpty {
            quickFilterEmptyState
        } else {
            sportDateSections
        }
    }

    private var noCachedGames: Bool {
        switch store.selectedSport {
        case .nfl: return store.games.nfl.isEmpty
        case .cfb: return store.games.cfb.isEmpty
        case .nba: return store.games.nba.isEmpty
        case .ncaab: return store.games.ncaab.isEmpty
        case .mlb: return store.games.mlb.isEmpty
        }
    }

    private var filteredGamesAreEmpty: Bool {
        switch store.selectedSport {
        case .nfl: return store.sortedNFL().isEmpty
        case .cfb: return store.sortedCFB().isEmpty
        case .nba: return store.sortedNBA().isEmpty
        case .ncaab: return store.sortedNCAAB().isEmpty
        case .mlb: return store.sortedMLB().isEmpty
        }
    }

    private var quickFilterEmptyState: some View {
        ContentUnavailableView {
            Label("No Matching Games", systemImage: "magnifyingglass")
        } description: {
            Text("No \(store.selectedSport.label) teams match “\(activeQuickFilter)”.")
        } actions: {
            Button("Clear Quick Filter") {
                quickFilterBinding.wrappedValue = ""
            }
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

    @ViewBuilder
    private func errorState(_ message: String) -> some View {
        VStack {
            Spacer().frame(height: 40)
            ContentUnavailableView {
                Label("Failed to load games", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button {
                    Task { await store.refresh(sport: store.selectedSport, force: true) }
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.appPrimary)
            }
            Spacer()
        }
    }

    // MARK: - Agent consensus

    /// The selected sport plus EVERY distinct game date currently on the board.
    /// Used as the `.task(id:)` key so the fetch re-runs when the user switches
    /// sports or the slate gains a day — MLB's feed spans today AND tomorrow,
    /// and a single-date call would leave tomorrow's cards permanently
    /// unflagged. Dates come from the unfiltered slate (not `sorted*()`) because
    /// the server-side threshold is computed over the whole day regardless of
    /// what the user has searched for.
    private struct ConsensusRequest: Equatable {
        let active: Bool
        let sport: GamesStore.Sport
        let dates: [String]
    }

    private var consensusRequest: ConsensusRequest {
        let sport = store.selectedSport
        let raw: [String]
        switch sport {
        case .nfl:   raw = store.games.nfl.map(\.gameDate)
        case .cfb:   raw = store.games.cfb.map(\.gameDate)
        case .nba:   raw = store.games.nba.map(\.gameDate)
        case .ncaab: raw = store.games.ncaab.map(\.gameDate)
        case .mlb:   raw = store.games.mlb.map(\.officialDate)
        }
        return ConsensusRequest(
            active: scenePhase == .active && tabStore.selected == .games && !proAccess.isTierRestricted(.pro),
            sport: sport, dates: GameConsensusKey.dates(raw)
        )
    }

    private func presentationKey(for sport: GamesStore.Sport) -> GamesPresentationKey {
        GamesPresentationKey(
            revision: store.presentationRevision(for: sport),
            query: (store.searchTexts[sport] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(),
            sortMode: store.sortModes[sport] ?? .time
        )
    }

    // MARK: - Per-sport date Sections

    @ViewBuilder
    private var sportDateSections: some View {
        switch store.selectedSport {
        case .nfl: nflDateSections
        case .cfb: cfbDateSections
        case .ncaab: ncaabDateSections
        case .mlb: mlbDateSections
        case .nba: nbaDateSections
        }
    }

    @ViewBuilder
    private var nflDateSections: some View {
        let games = store.sortedNFL()
        if games.isEmpty {
            emptyTile(for: .nfl, systemImage: "football")
        } else {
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
                            nflSheetStore.openGameSheet(game)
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
        let games = store.sortedCFB()
        if games.isEmpty {
            emptyTile(for: .cfb, systemImage: "graduationcap")
        } else {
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
                            cfbSheetStore.openGameSheet(game)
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
        let games = store.sortedNCAAB()
        if games.isEmpty {
            emptyTile(for: .ncaab, systemImage: "basketball")
        } else {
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
                            ncaabSheetStore.openGameSheet(game)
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
        let games = store.sortedMLB()
        if games.isEmpty {
            emptyTile(for: .mlb, systemImage: "baseball")
        } else {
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
                            mlbSheetStore.openGameSheet(game)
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
        let games = store.sortedNBA()
        if games.isEmpty {
            emptyTile(for: .nba, systemImage: "basketball")
        } else {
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
                            nbaSheetStore.openGameSheet(game)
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
