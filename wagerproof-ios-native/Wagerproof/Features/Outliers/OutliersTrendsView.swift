import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

private enum OutliersSortMode: String, CaseIterable {
    case strongest
    case sampleSize

    var label: String {
        switch self {
        case .strongest: return "Strongest Trend"
        case .sampleSize: return "Largest Sample"
        }
    }

    var icon: String {
        switch self {
        case .strongest: return "flame"
        case .sampleSize: return "person.3"
        }
    }
}

private struct OutliersPresentationKey: Equatable {
    let revision: Int
    let sport: OutliersTrendsSport
    let matchup: OutliersTrendsMatchupFilter
    let subject: OutliersTrendsSubject
    let query: String
    let sortMode: String
}

@MainActor
private final class OutliersPresentationCache {
    private var displaySections: (
        key: OutliersPresentationKey,
        sections: [OutliersTrendsMarketSection]
    )?
    private var gameIndex: (
        revision: Int,
        gamesByID: [String: OutliersTrendsGame]
    )?

    func sections(
        key: OutliersPresentationKey,
        build: () -> [OutliersTrendsMarketSection]
    ) -> [OutliersTrendsMarketSection] {
        if let displaySections, displaySections.key == key {
            return displaySections.sections
        }
        let sections = build()
        displaySections = (key, sections)
        return sections
    }

    func gamesByID(
        revision: Int,
        games: [OutliersTrendsGame]
    ) -> [String: OutliersTrendsGame] {
        if let gameIndex, gameIndex.revision == revision {
            return gameIndex.gamesByID
        }
        let index = Dictionary(uniqueKeysWithValues: games.map { ($0.id, $0) })
        gameIndex = (revision, index)
        return index
    }
}

/// Matchup-specific trends hub. Filters live in a horizontal pill row (sport / subject / matchup);
/// each bet type renders as a section header over a horizontally-scrolling card carousel.
struct OutliersTrendsView: View {
    @Bindable var store: OutliersTrendsStore
    // Shell-hoisted so the Search + Props rails and the matchup widgets share
    // this fetch. The rail hides itself when no perfect streaks qualify today.
    @Environment(ProAccessStore.self) private var access
    @Environment(ParlayGodStore.self) private var parlayGodStore

    @State private var showMatchupPicker = false
    @State private var showSortSheet = false
    @State private var market: String?
    @State private var sortMode: OutliersSortMode = .strongest
    @State private var quickFilterText = ""
    @State private var filteredQuery = ""
    @State private var presentationCache = OutliersPresentationCache()
    @FocusState private var quickFilterFocused: Bool
    /// Tapped trend card → presented full in a bottom sheet (no longer grows the
    /// card vertically in the rail).
    @State private var selectedTrend: OutliersTrendSelection?

    private let cardWidth: CGFloat = 300

    var body: some View {
        tierContent
    }

    @ViewBuilder
    private var tierContent: some View {
        // Pinned section header keeps the filter row stuck below the nav bar while the
        // trend sections scroll under it — so a user can drill down by re-filtering
        // mid-scroll without jumping back to the top.
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
            Section {
                // Parlay God is the page's top category — perfect-streak parlays
                // above the per-market trend carousels.
                if !access.hasAccess(to: .premium) || (activeQuickFilter.isEmpty && !hasPill) {
                    ParlayGodRail(
                        title: "Parlay God",
                        icon: "bolt.fill",
                        tickets: parlayGodStore.slateTickets,
                        isLoading: parlayGodStore.isLoading,
                        sports: parlayGodStore.slateSports,
                        freeOnOutliers: true,
                        emptyNote: "No parlays are available yet. Check back when more lines post."
                    )
                    .padding(.horizontal, Spacing.lg)
                    .padding(.top, 4)
                    .padding(.bottom, Spacing.lg)
                }
                ProContentSection(title: "Outlier trends", minimumTier: .premium) {
                    if access.hasAccess(to: .premium) {
                        content
                    } else {
                        VStack { ForEach(0..<3, id: \.self) { _ in HomePickSkeleton() } }
                    }
                }
                    .padding(.horizontal, Spacing.lg)
                    .padding(.top, 4)
                    .padding(.bottom, Spacing.md)
            } header: {
                if access.hasAccess(to: .premium) { outliersHeader }
            }
        }
        // Attached to the always-rendered container (not the rail, which is
        // EmptyView until tickets exist) so the first appearance kicks the fetch.
        #if DEBUG
        .onAppear {
            if ScreenshotHarness.target == .outliersLoaded,
               let market = UserDefaults.standard.string(forKey: "outlierDetailPreview"),
               let card = store.precomputedCards.first(where: { $0.marketKey == market }) {
                selectedTrend = OutliersTrendSelection(card: card, game: store.games.first { $0.id == card.gameId })
            }
        }
        #endif
        .task { await parlayGodStore.refreshIfNeeded() }
        .onChange(of: store.sport) { _, _ in
            store.onSportChanged()
            resetPills()
            Task { await store.refresh() }
        }
        .sheet(isPresented: $showSortSheet) { sortSheet }
        .sheet(isPresented: $showMatchupPicker) {
            OutliersMatchupPickerSheet(
                sport: store.sport,
                games: store.games,
                selection: $store.matchupFilter
            )
        }
        .sheet(
            item: $selectedTrend,
            onDismiss: { ReviewPromptCoordinator.shared.recordResearchDetailViewed() }
        ) { selection in
            OutliersTrendDetailSheet(
                card: selection.card,
                sport: store.sport,
                game: selection.game
            )
        }
    }

    // MARK: - Filter pills

    private var defaultSubject: OutliersTrendsSubject { store.sport.allowedSubjects.first ?? .all }

    private var hasPill: Bool {
        store.subject != defaultSubject || store.matchupFilter != .allGames || market != nil
    }

    private func resetPills() {
        store.subject = defaultSubject
        store.matchupFilter = .allGames
        market = nil
    }

    private func resetAll() {
        resetPills()
        quickFilterText = ""
        sortMode = .strongest
    }

    private var outliersHeader: some View {
        FeedControls(namespace: "outliers", placeholder: "Search teams, players…",
                     searchLabel: "Search outliers", query: $quickFilterText,
                     searchFocused: $quickFilterFocused, modeTitle: store.sport.label) {
            Button { quickFilterFocused = false; showSortSheet = true } label: {
                FeedSortIcon(active: sortMode != .strongest || market != nil)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sort and filter")
            .accessibilityIdentifier("outliers.sort")
        } modes: {
            Picker("Sport", selection: $store.sport) {
                ForEach(OutliersTrendsSport.allCases) { sport in
                    Label(sport.label, systemImage: sportIcon(sport)).tag(sport)
                }
            }
        } pills: {
            FeedFilterPill(identifier: "outliers.all", title: "All", isOn: !hasPill, isAll: true) {
                resetPills()
            }
            if let market, let selected = store.marketSections.first(where: { $0.id == market }) {
                marketPill(selected)
            }
            if store.matchupFilter != .allGames { matchupPill }
            let subjects = store.sport.allowedSubjects.filter { $0 != defaultSubject }
            ForEach(subjects.filter { $0 == store.subject } + subjects.filter { $0 != store.subject }) { subject in
                FeedFilterPill(identifier: "outliers.\(subject.id)", title: subject.label, isOn: subject == store.subject) {
                    store.subject = subject == store.subject ? defaultSubject : subject
                }
            }
            if store.matchupFilter == .allGames { matchupPill }
            ForEach(store.marketSections.filter { $0.id != market }) { marketPill($0) }
        }
        .clipped()
        .task(id: quickFilterText) {
            if !quickFilterText.isEmpty { try? await Task.sleep(for: .milliseconds(160)) }
            guard !Task.isCancelled else { return }
            filteredQuery = HomeFeedFormat.fold(quickFilterText)
        }
        .onSubmit { quickFilterFocused = false }
        .onChange(of: store.marketSections.map(\.id)) { _, ids in
            if !store.isLoading, let market, !ids.contains(market) { self.market = nil }
        }
        .sensoryFeedback(.selection, trigger: store.subject)
        .sensoryFeedback(.selection, trigger: store.sport)
        .sensoryFeedback(.selection, trigger: market)
        .sensoryFeedback(.selection, trigger: store.matchupFilter)
    }

    private func marketPill(_ section: OutliersTrendsMarketSection) -> some View {
        FeedFilterPill(identifier: "outliers.market.\(section.id)", title: section.title, isOn: section.id == market) {
            market = market == section.id ? nil : section.id
        }
    }

    private var sortSheet: some View {
        NavigationStack {
            List {
                Section("Sort") {
                    ForEach(OutliersSortMode.allCases, id: \.rawValue) { mode in
                        option(mode.label, selected: mode == sortMode) { sortMode = mode }
                    }
                }
                if !store.marketSections.isEmpty {
                    Section("Pick types") {
                        ForEach(store.marketSections) { section in
                            option(section.title, selected: market == section.id) {
                                market = market == section.id ? nil : section.id
                            }
                            .accessibilityIdentifier("outliers.sort.\(section.id)")
                        }
                    }
                }
                if hasPill || !activeQuickFilter.isEmpty || sortMode != .strongest {
                    Section { Button("Reset filters", role: .destructive) { resetAll() } }
                }
            }
            .navigationTitle("Sort and filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showSortSheet = false }.tint(Color.appPrimary)
                }
            }
        }.presentationDetents([.medium, .large])
    }

    private func option(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).foregroundStyle(Color.appTextPrimary)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.appPrimary) }
            }
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Always opens the searchable picker sheet (every sport) — the sheet rows
    /// render the diagonal Liquid Glass team logos used across the app, which a
    /// native menu can't show. The pill itself mirrors that: the selected game's
    /// diagonal logo pair, or a grid glyph for "All games".
    private var matchupPill: some View {
        Button { quickFilterFocused = false; showMatchupPicker = true } label: {
            matchupPillLabel
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var matchupPillLabel: some View {
        if case .game(let id) = store.matchupFilter,
           let game = store.games.first(where: { $0.id == id }) {
            pillContainer {
                OutliersDiagonalMatchupLogos(
                    sport: store.sport,
                    awayTeam: matchupLogoIdentifier(game, away: true),
                    homeTeam: matchupLogoIdentifier(game, away: false),
                    size: 21
                )
                Text(matchupPillText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appSurface)
                    .lineLimit(1)
                pillChevron
            }
        } else {
            pillLabel(icon: "square.grid.2x2.fill", text: "All games")
        }
    }

    /// CFB logos resolve off the full team name; NFL/MLB off the abbreviation —
    /// matching how `OutliersTrendCard` and the Games row cards resolve them.
    private func matchupLogoIdentifier(_ game: OutliersTrendsGame, away: Bool) -> String {
        switch store.sport {
        case .ncaaf, .ncaab: return away ? game.awayTeam : game.homeTeam
        default: return away ? game.awayAb : game.homeAb
        }
    }

    private func pillLabel(icon: String, text: String) -> some View {
        pillContainer {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.appTextPrimary)
            Text(text)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.appTextPrimary)
                .lineLimit(1)
            pillChevron
        }
    }

    /// Shared Liquid Glass capsule chrome for every filter pill (iOS 26 glass,
    /// `.ultraThinMaterial` fallback pre-26 via `liquidGlassBackground`).
    private func pillContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .liquidGlassBackground(in: Capsule(), tint: store.matchupFilter == .allGames ? .clear : Color.appPrimary)
            .frame(minHeight: 44).contentShape(Rectangle())
    }

    private var pillChevron: some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(store.matchupFilter == .allGames ? Color.appTextMuted : Color.appSurface)
    }

    private func sportIcon(_ sport: OutliersTrendsSport) -> String {
        switch sport {
        case .nfl, .ncaaf: return "football.fill"
        case .mlb: return "figure.baseball"
        case .nba, .ncaab: return "basketball.fill"
        }
    }

    /// Abbreviated "AWAY @ HOME" shown beside the diagonal logos on the matchup pill.
    private var matchupPillText: String {
        switch store.matchupFilter {
        case .allGames:
            return "All games"
        case .game(let id):
            guard let game = store.games.first(where: { $0.id == id }) else { return "All games" }
            let away = store.sport == .ncaaf ? CFBTeamAssets.abbr(for: game.awayTeam) : game.awayAb
            let home = store.sport == .ncaaf ? CFBTeamAssets.abbr(for: game.homeTeam) : game.homeAb
            return "\(away) @ \(home)"
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if !store.sport.hasTrendsData {
            comingSoonState
        } else if case .failed(let message) = store.loadState, store.slateGames.isEmpty {
            errorState(message)
        } else {
            loadedContent(displaySections)
        }
    }

    private var activeQuickFilter: String {
        quickFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var displaySections: [OutliersTrendsMarketSection] {
        let query = filteredQuery
        let key = OutliersPresentationKey(
            revision: store.presentationRevision,
            sport: store.sport,
            matchup: store.matchupFilter,
            subject: store.subject,
            query: query,
            sortMode: sortMode.rawValue
        )

        let results = presentationCache.sections(key: key) {
            let games = presentationCache.gamesByID(revision: store.presentationRevision, games: store.games)
            return store.marketSections.compactMap { section in
                let matchingCards = query.isEmpty
                    ? section.cards
                    : section.cards.filter { cardMatches($0, game: games[$0.gameId], query: query) }

                let sortedCards = matchingCards.sorted { lhs, rhs in
                    switch sortMode {
                    case .strongest:
                        if lhs.trendValue != rhs.trendValue {
                            return lhs.trendValue > rhs.trendValue
                        }
                        return lhs.trendSampleN > rhs.trendSampleN
                    case .sampleSize:
                        if lhs.trendSampleN != rhs.trendSampleN {
                            return lhs.trendSampleN > rhs.trendSampleN
                        }
                        return lhs.trendValue > rhs.trendValue
                    }
                }

                guard !sortedCards.isEmpty else { return nil }
                return OutliersTrendsMarketSection(
                    marketKey: section.marketKey,
                    title: section.title,
                    cards: Array(sortedCards.prefix(OutliersTrendsStore.sectionCardCap))
                )
            }
        }
        return results.filter { market == nil || market == $0.id }
    }

    private func cardMatches(_ card: OutliersTrendsCard, game: OutliersTrendsGame?, query: String) -> Bool {
        let searchableText = [
            card.subjectName,
            card.subjectDetail ?? "",
            card.teamAbbr ?? "",
            card.matchupLabel,
            card.betTypeLabel,
            card.lineContext ?? "",
            card.rows.map(\.text).joined(separator: " "),
            card.rows.compactMap(\.coverageNote).joined(separator: " "),
            card.bettingLines.flatMap {
                [$0.label, $0.lineText, $0.oddsText ?? "", $0.bookName ?? "", $0.teamAbbr ?? ""]
            }.joined(separator: " "),
        ]
        .joined(separator: " ")

        let teams = game.map { [$0.awayTeam, $0.homeTeam, $0.awayAb, $0.homeAb].joined(separator: " ") } ?? ""
        let folded = HomeFeedFormat.fold(searchableText + " " + teams)
        return query.split(whereSeparator: { $0.isWhitespace }).allSatisfy { folded.contains($0) }
    }

    @ViewBuilder
    private func loadedContent(_ sections: [OutliersTrendsMarketSection]) -> some View {
        if store.isLoadingTrends && sections.isEmpty {
            loadingState
        } else if let message = store.lastError, sections.isEmpty {
            errorState(message)
        } else if sections.isEmpty {
            emptyState
        } else {
            let gamesByID = presentationCache.gamesByID(
                revision: store.presentationRevision,
                games: store.games
            )
            VStack(alignment: .leading, spacing: 16) {
                sectionsList(sections, gamesByID: gamesByID)
                if store.isLoadingTrends {
                    updatingIndicator
                }
            }
        }
    }

    private func sectionsList(
        _ sections: [OutliersTrendsMarketSection],
        gamesByID: [String: OutliersTrendsGame]
    ) -> some View {
        LazyVStack(alignment: .leading, spacing: 22) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(section)
                    carousel(section, gamesByID: gamesByID)
                }
            }
        }
    }

    /// Market section header — matches the Search page's section headers: a small
    /// bold leading icon + an uppercased, secondary-color title (footnote weight).
    private func sectionHeader(_ section: OutliersTrendsMarketSection) -> some View {
        HStack(spacing: 6) {
            Image(systemName: marketIcon(section.marketKey))
                .font(.system(size: 11, weight: .bold))
            Text(section.title)
                .font(.footnote.weight(.semibold))
                .textCase(.uppercase)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary)
    }

    /// SF Symbol per bet-type, shared across the game/run-line/total + player-prop markets.
    private func marketIcon(_ marketKey: String) -> String {
        switch marketKey {
        case "spread", "rl", "f5_rl": return "arrow.left.and.right"
        case "moneyline", "ml", "f5_ml": return "dollarsign.circle.fill"
        case "total", "ou", "f5_ou": return "sum"
        case "team_total": return "person.2.fill"
        case "h1_spread": return "clock.arrow.trianglehead.counterclockwise.rotate.90"
        case "h1_total": return "clock.badge.checkmark"
        case "player_anytime_td": return "figure.run.circle.fill"
        case "player_rush_yds": return "figure.run"
        case "player_reception_yds": return "arrow.down.right.circle.fill"
        case "player_receptions": return "hand.raised.fill"
        case "player_pass_yds": return "paperplane.fill"
        case "player_pass_tds": return "trophy.fill"
        default: return "chart.line.uptrend.xyaxis"
        }
    }

    /// Bleeds past the page padding so cards scroll edge-to-edge while headers stay inset,
    /// then snaps each card back onto that same gutter — the inset lives in
    /// `snappingCardCarousel`, not in padding on the stack.
    private func carousel(
        _ section: OutliersTrendsMarketSection,
        gamesByID: [String: OutliersTrendsGame]
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(section.cards) { card in
                    Button {
                        selectedTrend = OutliersTrendSelection(card: card, game: gamesByID[card.gameId])
                    } label: {
                        OutliersTrendCard(card: card, sport: store.sport, game: gamesByID[card.gameId])
                            .frame(width: cardWidth)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 2)
        }
        .snappingCardCarousel(inset: Spacing.lg)
        .padding(.horizontal, -Spacing.lg)
        .clipped()
    }

    private var updatingIndicator: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Updating trends…")
                .font(.system(size: 12))
                .foregroundStyle(Color.appTextSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var comingSoonState: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.appTextMuted)
            Text("Trends coming soon")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.appTextPrimary)
            Text("\(store.sport.label) situational betting trends aren't live yet.")
                .font(.system(size: 13))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.appTextSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    /// Mirrors `sectionsList`'s shape (header + horizontal card carousel) with
    /// `OutliersTrendCardShimmer` placeholders, so the initial fetch reads as
    /// "trends are coming" instead of a bare spinner — same scaffolding
    /// approach as `GamesView.loadingSkeleton`.
    private var loadingState: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeaderSkeleton
                    shimmerCarousel
                }
            }
        }
        .transition(.opacity)
    }

    private var sectionHeaderSkeleton: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(.white.opacity(0.35))
                .frame(width: 14, height: 14)
            SkeletonBlock(width: 110, height: 12)
            Spacer(minLength: 0)
        }
    }

    private var shimmerCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(0..<3, id: \.self) { _ in
                    OutliersTrendCardShimmer()
                        .frame(width: cardWidth)
                }
            }
            .padding(.vertical, 2)
        }
        // safeAreaPadding (not stack padding) so the placeholder sits on the exact gutter
        // the snapping carousel rests at — otherwise cards jump sideways when data lands.
        .safeAreaPadding(.horizontal, Spacing.lg)
        .padding(.horizontal, -Spacing.lg)
        .scrollDisabled(true)
    }

    private func errorState(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Couldn't load trends", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Retry") { Task { await store.refresh() } }
                .buttonStyle(.borderedProminent)
                .tint(Color.appPrimary)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.appTextMuted)
            Text("No trends match")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.appTextPrimary)
            Text(
                activeQuickFilter.isEmpty
                    ? "Try a different matchup or subject — or check back when the slate fills in."
                    : "Try another team, player, matchup, or market."
            )
                .font(.system(size: 13))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.appTextSecondary)
            if hasPill || !activeQuickFilter.isEmpty {
                Button("Clear filters") { resetAll() }.tint(Color.appPrimary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

// MARK: - Trend detail selection

/// Identifies the trend card a user tapped so it can be presented in the detail
/// bottom sheet. Keyed off the card id (stable within a slate refresh).
struct OutliersTrendSelection: Identifiable {
    let card: OutliersTrendsCard
    let game: OutliersTrendsGame?

    var id: String { card.id }
}

// MARK: - Matchup picker

/// Searchable matchup picker used by EVERY sport's matchup filter pill. Rows
/// render the diagonal Liquid Glass team logos used across the app — which a
/// native `Menu`/`Picker` can't show — so all sports route through this sheet,
/// not just NCAAF.
private struct OutliersMatchupPickerSheet: View {
    let sport: OutliersTrendsSport
    let games: [OutliersTrendsGame]
    @Binding var selection: OutliersTrendsMatchupFilter
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""

    private var filteredGames: [OutliersTrendsGame] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return games }
        return games.filter { game in
            [game.awayTeam, game.homeTeam, game.awayAb, game.homeAb]
                .contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        selection = .allGames
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "square.grid.2x2.fill")
                                .foregroundStyle(Color.appPrimary)
                            Text("All games")
                                .foregroundStyle(Color.appTextPrimary)
                            Spacer()
                            if case .allGames = selection {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.appPrimary)
                            }
                        }
                    }
                }

                // Football lists the week. MLB and basketball are today's ET slate.
                Section(sport == .nfl || sport == .ncaaf ? "This week" : "Today") {
                    ForEach(filteredGames) { game in
                        Button {
                            selection = .game(id: game.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                OutliersMatchupPickerRow(sport: sport, game: game)
                                if case .game(let id) = selection, id == game.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.appPrimary)
                                }
                            }
                            .foregroundStyle(Color.appTextPrimary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Search teams")
            .navigationTitle("Select matchup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Matchup picker row

private struct OutliersMatchupPickerRow: View {
    let sport: OutliersTrendsSport
    let game: OutliersTrendsGame

    var body: some View {
        HStack(spacing: 12) {
            OutliersDiagonalMatchupLogos(
                sport: sport,
                awayTeam: logoIdentifier(away: true),
                homeTeam: logoIdentifier(away: false),
                size: 30
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(teamName(away: true))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text("@ \(teamName(away: false))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.appTextSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
    }

    private func logoIdentifier(away: Bool) -> String {
        switch sport {
        case .ncaaf, .ncaab: return away ? game.awayTeam : game.homeTeam
        default: return away ? game.awayAb : game.homeAb
        }
    }

    private func teamName(away: Bool) -> String {
        let full = away ? game.awayTeam : game.homeTeam
        switch sport {
        case .ncaaf: return CFBTeamAssets.displayName(for: full)
        case .mlb: return MLBTeams.nickname(for: full)
        case .nba, .ncaab: return full
        case .nfl: return NFLTeamAssets.nickname(for: full)
        }
    }
}

// MARK: - Diagonal Liquid Glass matchup logos

/// Two team logos on a diagonal (away upper-left, home lower-right) that
/// liquid-merge into one glass blob on iOS 26 — the matchup motif from the
/// Games row cards (`GameRowCard.diagonalLogos`), reused for the Outliers
/// matchup filter pill and picker rows.
private struct OutliersDiagonalMatchupLogos: View {
    let sport: OutliersTrendsSport
    let awayTeam: String
    let homeTeam: String
    var size: CGFloat = 24

    var body: some View {
        let off = size * 0.48
        LiquidGlassMergeContainer(spacing: 14) {
            ZStack {
                OutliersGlassTeamAvatar(sport: sport, team: awayTeam, size: size)
                    .offset(x: -off / 2, y: -off / 2)
                    .zIndex(0)
                OutliersGlassTeamAvatar(sport: sport, team: homeTeam, size: size)
                    .offset(x: off / 2, y: off / 2)
                    .zIndex(1)
            }
        }
        .frame(width: size + off, height: size + off)
    }
}

/// A single Liquid Glass team disc (logo, initials fallback) tinted with the
/// team color via the shared `teamGlassDisc` treatment — the same one the
/// Games row-card avatars use. Resolves logo + colors per sport the way
/// `OutliersTrendCard` does (CFB off full name, NFL/MLB off abbreviation).
private struct OutliersGlassTeamAvatar: View {
    let sport: OutliersTrendsSport
    let team: String
    var size: CGFloat = 28

    var body: some View {
        let pair = colors
        ZStack {
            if let logo = logoURL, let url = URL(string: logo) {
                AsyncImage(url: url) { phase in
                    if case .success(let img) = phase {
                        img.resizable().scaledToFit().padding(size * 0.16)
                    } else {
                        initials
                    }
                }
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .teamGlassDisc(primary: pair.primary, secondary: pair.secondary, tint: 0.5)
        .shadow(color: pair.primary.opacity(0.22), radius: 4, x: 0, y: 1)
    }

    private var initials: some View {
        Text(TeamInitials.from(team))
            .font(.system(size: size * 0.34, weight: .bold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 1, x: 0, y: 1)
    }

    private var colors: TeamColorPair {
        switch sport {
        case .ncaaf: return CFBTeamColors.colorPair(for: team)
        case .ncaab: return NCAABTeamColors.colorPair(for: team)
        case .mlb: return MLBTeamColors.colorPair(for: team)
        case .nba: return NBATeams.colorPair(for: team)
        case .nfl: return NFLTeamColors.colorPair(for: team)
        }
    }

    private var logoURL: String? {
        switch sport {
        case .ncaaf: return CFBTeamAssets.logo(for: team)
        case .ncaab: return NCAABTeamAssets.logo(for: team) ?? CFBTeamAssets.logo(for: team)
        case .mlb: return MLBTeams.logoUrl(for: team)
        case .nba: return NBATeams.logoURL(for: team)
        case .nfl: return NFLTeamAssets.logo(for: team)
        }
    }
}

#if DEBUG
#Preview {
    ScrollView {
        OutliersTrendsView(store: OutliersTrendsStore())
    }
    .background(Color.appSurface)
}
#endif
