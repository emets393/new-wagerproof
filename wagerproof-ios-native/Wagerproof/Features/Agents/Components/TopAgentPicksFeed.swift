import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// Ranked agents with a horizontal strip of picks apiece.
/// The last visible section drives cursor-based pagination.
struct TopAgentPicksFeed<Header: View>: View {
    @Environment(ProAccessStore.self) private var access
    @Bindable var store: TopAgentPicksFeedStore
    @Environment(FavoriteAgentsStore.self) private var favorites
    /// Hide the inline picker when the parent provides a filter menu.
    var showsFilters: Bool = true
    let header: () -> Header
    var onAgentTap: (String) -> Void
    var onPickTap: (TopAgentPickFeedRow) -> Void

    init(store: TopAgentPicksFeedStore, showsFilters: Bool = true,
         @ViewBuilder header: @escaping () -> Header = { EmptyView() },
         onAgentTap: @escaping (String) -> Void, onPickTap: @escaping (TopAgentPickFeedRow) -> Void) {
        self.store = store
        self.showsFilters = showsFilters
        self.header = header
        self.onAgentTap = onAgentTap
        self.onPickTap = onPickTap
    }

    @State private var loadingPickId: String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    if access.isPro { content } else { AgentPicksUpgrade() }
                } header: {
                    if showsFilters {
                        filterRow
                            .padding(.horizontal, Spacing.lg)
                            .padding(.top, Spacing.sm)
                    } else {
                        header()
                    }
                }
            }
            .padding(.bottom, Spacing.xxl)
        }
        .scrollDismissesKeyboard(.immediately)
        .task(id: store.searchText) {
            guard access.isPro else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            await store.applySearchText(store.searchText)
        }
        // Push local favorites onto the store so the .favorites filter mode
        // can union them with the server-side set.
        .onChange(of: favorites.favoriteIds) { _, ids in
            store.localFavoriteIds = ids
        }
        .onAppear {
            store.localFavoriteIds = favorites.favoriteIds
        }
        .refreshable {
            await store.refresh()
        }
    }

    // MARK: - Filter row

    private var filterRow: some View {
        // Native segmented picker — the iOS equivalent of the RN
        // horizontally-scrolling pill row.
        Picker("Filter", selection: $store.filterMode) {
            ForEach(TopAgentPicksFeedStore.FilterMode.allCases, id: \.self) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .sensoryFeedback(.selection, trigger: store.filterMode)
    }

    // MARK: - Content branches

    @ViewBuilder
    private var content: some View {
        switch store.loadState {
        case .idle where store.items.isEmpty, .loading where store.items.isEmpty:
            skeletonRows
        case .failed(let msg):
            errorState(msg)
        default:
            if store.items.isEmpty {
                emptyState
            } else {
                feedSections
            }
        }
    }

    // MARK: - Feed

    private var feedSections: some View {
        LazyVStack(alignment: .leading, spacing: Spacing.md) {
            ForEach(Array(store.sections.enumerated()), id: \.element.id) { index, section in
                AgentSectionView(
                    section: section,
                    loadingPickId: loadingPickId,
                    isFavorite: favorites.isFavorite(section.agentId),
                    onAgentTap: { onAgentTap(section.agentId) },
                    onFavoriteToggle: {
                        _ = favorites.toggle(section.agentId)
                    },
                    onPickTap: { row in
                        loadingPickId = row.id
                        onPickTap(row)
                        // Clear loading spinner after a short delay so taps
                        // give visible feedback even if the parent's sheet
                        // present is instant.
                        Task {
                            try? await Task.sleep(nanoseconds: 500_000_000)
                            if loadingPickId == row.id {
                                loadingPickId = nil
                            }
                        }
                    }
                )
                // Trigger pagination when the last section is rendered.
                // `task(id:)` re-runs only when the section identity changes
                // so we don't hammer loadMore on every scroll tick.
                .task(id: section.id) {
                    if index == store.sections.count - 1 {
                        await store.loadMore()
                    }
                }
            }

            if case .loading = store.loadMoreState {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .padding(.vertical, Spacing.lg)
            }
        }
    }

    // MARK: - Skeleton

    private var skeletonRows: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        SkeletonCircle(52)
                        VStack(alignment: .leading, spacing: 5) {
                            SkeletonBlock(width: 140, height: 14)
                            SkeletonBlock(width: 90, height: 11)
                        }
                    }
                    .shimmering()
                    .padding(.horizontal, 18)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Spacing.md) {
                            ForEach(0..<3, id: \.self) { _ in
                                SkeletonBlock(width: 270, height: 130)
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                }
                .padding(.vertical, 14)
            }
        }
    }

    // MARK: - Empty / Error

    private var emptyState: some View {
        ContentUnavailableView {
            Label(emptyTitle, systemImage: emptyIcon)
        } description: {
            Text(emptyMessage)
                .multilineTextAlignment(.center)
        }
        .padding(.top, Spacing.xl)
    }

    private var emptyTitle: String {
        if !store.appliedSearchText.isEmpty { return "No matches" }
        switch store.filterMode {
        case .top10: return "No top picks yet"
        case .following: return "No followed agents"
        case .favorites: return "No favorites yet"
        }
    }

    private var emptyIcon: String {
        if !store.appliedSearchText.isEmpty { return "magnifyingglass" }
        switch store.filterMode {
        case .top10: return "sparkles"
        case .following: return "person.crop.circle.badge.plus"
        case .favorites: return "star"
        }
    }

    private var emptyMessage: String {
        if !store.appliedSearchText.isEmpty {
            return "Nothing matched “\(store.appliedSearchText)”. Try a different agent, team, or pick."
        }
        return store.filterMode.emptyMessage
    }

    private func errorState(_ msg: String) -> some View {
        ContentUnavailableView {
            Label("Couldn't load feed", systemImage: "exclamationmark.triangle")
        } description: {
            Text(msg)
        } actions: {
            Button {
                Task { await store.refresh() }
            } label: {
                Label("Retry", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(hex: 0x00E676))
        }
        .padding(.top, Spacing.xl)
    }
}

// MARK: - Per-agent section

struct AgentSectionView: View {
    let section: TopAgentPicksFeedStore.AgentSection
    let loadingPickId: String?
    let isFavorite: Bool
    let onAgentTap: () -> Void
    let onFavoriteToggle: () -> Void
    let onPickTap: (TopAgentPickFeedRow) -> Void

    /// First row carries the agent's identity (same for every row in the
    /// section — pulled from the RPC join).
    private var header: TopAgentPickFeedRow? { section.rows.first }
    @Environment(\.rosterTrends) private var trends
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            agentHeader
                .padding(.horizontal, 18)
                .padding(.top, 14)
            picksRow
                .padding(.bottom, 12)
        }
        .contextMenu {
            if header != nil {
                Button(action: onAgentTap) {
                    Label("View Agent", systemImage: "person.crop.circle")
                }
                Button(action: onFavoriteToggle) {
                    Label(
                        isFavorite ? "Remove from Favorites" : "Add to Favorites",
                        systemImage: isFavorite ? "star.slash" : "star"
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var agentHeader: some View {
        if let row = header, let preview = section.profilePreview, let performance = preview.performance {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 14))
            Button(action: onAgentTap) {
                layout {
                    AgentMascot(
                        index: trends[row.avatarId]?.spriteIndex ?? AgentSpriteIndex.forSeed(row.avatarId),
                        color: AgentColorPalette.primary(for: row.agentAvatarColor),
                        size: 52, identity: row.avatarId,
                        crownRank: row.agentRank
                    )
                    .background(AgentAvatarAnchor(id: row.avatarId, surface: .picks))
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            if let rank = row.agentRank {
                                AgentRankLabel(rank: rank)
                            }
                            Text(row.agentName)
                                .font(.body.weight(.medium))
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        }
                        let sports = Set(section.rows.map { $0.sport.label }).sorted().joined(separator: " · ")
                        let n = section.rows.count
                        Text("\(sports) · \(n) \(n == 1 ? "pick" : "picks")")
                            .font(.subheadline)
                            .foregroundStyle(Color.appTextSecondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 5) {
                        Text(performance.currentStreak == 0 ? performance.recordLabel
                            : "\(performance.recordLabel) · \(performance.currentStreakLabel)")
                            .font(.subheadline.weight(.medium))
                        HStack(spacing: 6) {
                            RosterSparkline(trend: trends[row.avatarId])
                            Text(performance.netUnitsLabel)
                                .font(.subheadline)
                                .foregroundStyle(performance.netUnits >= 0 ? Color.appWin : Color.appLoss)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var picksRow: some View {
        let accent = AgentColorPalette.primary(for: header?.agentAvatarColor ?? "#6366f1")
        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(section.rows) { row in
                    Button { onPickTap(row) } label: {
                        AgentSlateCard(pick: row.asAgentPick, accent: accent)
                            .overlay {
                                if loadingPickId == row.id {
                                    RoundedRectangle(cornerRadius: 19)
                                        .fill(Color.black.opacity(0.4))
                                        .overlay { ProgressView().tint(.white) }
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Open the pick and reasoning")
                    .containerRelativeFrame(.horizontal) { width, _ in
                        typeSize >= .xxLarge ? min(380, width - 18) : min(278, width * 0.78)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 18, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollIndicators(.hidden)
    }
}

/// Compact pick used both on the roster and under ranked agents. Keep the
/// actual selection legible even when the market contains a long player name.
struct AgentSlateCard: View {
    let pick: AgentPick
    let accent: Color
    var timeLabel: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    private var ink: Color {
        scheme == .dark ? accent.mix(with: .white, by: 0.40) : accent.mix(with: .black, by: 0.36)
    }

    var body: some View {
        let teams = PickTicketFormat.splitMatchup(pick.matchup)
        let flexible = typeSize.isAccessibilitySize
        let line = flexible ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                if teams.count == 2 {
                    HStack(spacing: -4) {
                        ForEach(teams.indices, id: \.self) { index in
                            PickTeamAvatar(visual: PickTicketFormat.teamVisual(teams[index], sport: pick.sport), size: 24)
                                .background(Circle().fill(Color.appSurfaceMuted).padding(-1))
                        }
                    }.accessibilityHidden(true)
                    Text(teams.map { PickTicketFormat.teamCode($0, sport: pick.sport) }.joined(separator: " @ "))
                        .font(.subheadline.weight(.semibold))
                } else {
                    Text(pick.matchup.isEmpty ? pick.sport.label : pick.matchup).font(.subheadline.weight(.semibold))
                }
                Spacer(minLength: 0)
                Text(timeLabel ?? AgentDay.slate.label(pick.gameDate))
                    .font(.caption).foregroundStyle(Color.appTextSecondary)
            }
            .foregroundStyle(Color.appTextPrimary.opacity(0.86))
            .fixedSize(horizontal: false, vertical: true)
            line {
                Text(pick.pickSelection)
                    .font(.title3.weight(.bold)).tracking(-0.45)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let odds = pick.odds, !odds.isEmpty {
                    Text(odds.replacingOccurrences(of: "-", with: "−"))
                        .font(.headline.monospacedDigit()).fixedSize()
                }
            }
            .foregroundStyle(Color.appTextPrimary)
            Rectangle().fill(Color.appTextSecondary.opacity(0.16)).frame(height: 1)
            line {
                Text("\(PickTicketFormat.market(pick)) · \(PickTicketFormat.units(pick.units))")
                    .foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if pick.result != .pending {
                    Text(pick.ticketStatus.text).foregroundStyle(pick.ticketStatus.color)
                } else if (1...5).contains(pick.confidence) {
                    HStack(spacing: 6) {
                        HStack(spacing: 3) {
                            ForEach(1...5, id: \.self) { n in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(n <= pick.confidence ? ink : Color.appTextSecondary.opacity(0.32))
                                    .frame(width: 5, height: 11)
                            }
                        }
                        Text("\(pick.confidence)/5").fontWeight(.semibold).monospacedDigit()
                    }
                    .fixedSize()
                    .foregroundStyle(ink)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Confidence \(pick.confidence) of 5")
                }
            }
            .font(.subheadline)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 15).padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 130, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(Color.appSurfaceMuted)
                .overlay {
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .fill(LinearGradient(colors: [accent.opacity(0.15), accent.opacity(0.015)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .strokeBorder(Color.appTextSecondary.opacity(0.16))
                }
        }
        .contentShape(RoundedRectangle(cornerRadius: 19))
        .accessibilityElement(children: .combine)
    }
}

extension TopAgentPicksFeedStore.AgentSection {
    var profilePreview: AgentWithPerformance? {
        guard let agentSnapshot else { return nil }
        return AgentWithPerformance(agent: agentSnapshot, performance: agentPerformance)
    }

    /// Rebuild a lightweight `Agent` from the feed row so we can reuse the real
    /// strategy-tag logic. The RPC returns the agent's archived
    /// personality and identity; archetype/sports aren't in the feed,
    /// so they default (archetype nil, sports derived from this agent's picks).
    private var agentSnapshot: Agent? {
        guard let row = rows.first else { return nil }
        let sports = AgentSport.allCases.filter { sport in rows.contains { $0.sport == sport } }
        return Agent(
            id: row.avatarId, userId: "", name: row.agentName,
            avatarEmoji: row.agentAvatarEmoji, avatarColor: row.agentAvatarColor,
            preferredSports: sports, archetype: nil,
            personalityParams: row.archivedPersonality ?? .default,
            isPublic: true, isActive: true, createdAt: "", updatedAt: ""
        )
    }

    private var agentPerformance: AgentPerformance? {
        guard let row = rows.first else { return nil }
        return AgentPerformance(
            avatarId: row.avatarId,
            totalPicks: row.agentWins + row.agentLosses + row.agentPushes,
            wins: row.agentWins, losses: row.agentLosses, pushes: row.agentPushes,
            netUnits: row.agentNetUnits, currentStreak: row.agentCurrentStreak
        )
    }
}

struct AgentPicksUpgrade: View {
    @State private var presenting = false

    var body: some View {
        TierUpgradeCard(minimum: .pro, title: "Agent picks", action: { presenting = true })
            .frame(maxWidth: 360).padding()
            .sheet(isPresented: $presenting) {
                RevenueCatPaywallView(placementId: "tier_upgrade_pro", minimumTier: .pro)
            }
    }
}
