import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// Native port of `components/agents/AgentLeaderboard.tsx`. Renders:
///   - The filter pill rows (sort mode + timeframe).
///   - A list of `LeaderboardRow`s — ranked identities and records.
///   - `EmptyState` when zero public agents.
///   - Skeletons during the initial fetch.
///
/// Owns no state of its own; the parent injects a `LeaderboardStore` and the
/// view binds directly to its `sortMode` / `timeframe` properties (their
/// didSet triggers a refresh).
struct AgentLeaderboardView: View {
    @Bindable var store: LeaderboardStore
    @Environment(AgentEntitlementsStore.self) private var entitlements
    /// The Agents hub already presents the sort and timeframe menu.
    var showsFilters: Bool = true
    var onApproachRow: (Int) -> Void = { _ in }
    var onRowTap: (AgentLeaderboardEntry) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if showsFilters { LeaderboardFilterBar(store: store) }
                content
            }
            .padding(.horizontal, 18)
            .padding(.bottom, Spacing.xl)
        }
        .refreshable {
            await store.refresh()
        }
        .task {
            if case .idle = store.loadState {
                await store.refresh()
            }
        }
    }

    // MARK: - Content branches

    @ViewBuilder
    private var content: some View {
        switch store.loadState {
        case .idle, .loading:
            if store.entries.isEmpty {
                ForEach(0..<6, id: \.self) { _ in skeletonRow }
            } else {
                rows
            }
        case .loaded:
            if store.entries.isEmpty {
                emptyState
            } else {
                rows
            }
        case .failed(let msg):
            ContentUnavailableView {
                Label("Couldn't load leaderboard", systemImage: "exclamationmark.triangle")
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

    private var rows: some View {
        ForEach(Array(store.entries.enumerated()), id: \.element.id) { idx, entry in
            let rank = idx + 1
            LeaderboardRow(
                entry: entry,
                rank: rank,
                lockStats: !entitlements.canViewAgentPicks,
                isEntitlementsLoading: entitlements.isLoading,
                isBottomMode: store.isBottomMode,
                onTap: { onRowTap(entry) }
            )
            // Cascade each row in when it replaces the loading shimmer.
            .onAppear { onApproachRow(idx) }
            .staggeredAppear(index: idx)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "trophy")
                .font(.system(size: 48))
                .foregroundStyle(Color.appTextSecondary)
            Text("No public agents yet")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
            Text("Be the first to make your agent public!")
                .font(.system(size: 13))
                .foregroundStyle(Color.appTextSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.xxl)
    }

    private var skeletonRow: some View {
        HStack(spacing: 12) {
            SkeletonCircle(52)
            VStack(alignment: .leading, spacing: 8) {
                SkeletonCapsule(width: 114, height: 14)
                SkeletonCapsule(width: 150, height: 11)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                SkeletonCapsule(width: 44, height: 12)
                SkeletonCapsule(width: 52, height: 14)
            }
        }
        .frame(minHeight: 82)
        .shimmering()
    }
}

// MARK: - LeaderboardFilterBar

/// The leaderboard's sort-mode + timeframe pill rows (and the 10+ picks
/// toggle), extracted so it can render either inline in `AgentLeaderboardView`
/// or lifted into the Outliers tab's pinned glass header. Binds directly to the
/// shared `LeaderboardStore` — each pill tap flips a property whose didSet
/// re-runs the fetch.
struct LeaderboardFilterBar: View {
    @Bindable var store: LeaderboardStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LeaderboardStore.SortMode.allCases, id: \.self) { mode in
                        filterPill(label: mode.label, isActive: store.sortMode == mode) {
                            store.sortMode = mode
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LeaderboardStore.Timeframe.allCases, id: \.self) { tf in
                        filterPill(label: tf.label, isActive: store.timeframe == tf, isSubtle: true) {
                            store.timeframe = tf
                        }
                    }
                    Toggle("10+ picks", isOn: $store.excludeUnder10Picks)
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .tint(Color(hex: 0x00E676))
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func filterPill(label: String, isActive: Bool, isSubtle: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(
                        isActive
                            ? Color(hex: 0x00E676).opacity(0.15)
                            : Color.appBorder.opacity(isSubtle ? 0.3 : 0.5)
                    )
                )
                .overlay(
                    Capsule().stroke(
                        isActive
                            ? Color(hex: 0x00E676).opacity(0.45)
                            : Color.appBorder.opacity(0.3),
                        lineWidth: 1
                    )
                )
                .foregroundStyle(isActive ? Color(hex: 0x00E676) : Color.appTextSecondary)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isActive)
    }
}

// MARK: - LeaderboardRow

/// One row of `AgentLeaderboardView`. Mirrors RN `LeaderboardRow`.
private struct LeaderboardRow: View {
    let entry: AgentLeaderboardEntry
    let rank: Int
    let lockStats: Bool
    let isEntitlementsLoading: Bool
    let isBottomMode: Bool
    let onTap: () -> Void
    @Environment(\.rosterTrends) private var trends
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        Button(action: onTap) {
            layout {
                AgentMascot(
                    index: trends[entry.avatarId]?.spriteIndex ?? entry.spriteIndex,
                    color: AgentColorPalette.primary(for: entry.avatarColor),
                    size: 52, identity: entry.avatarId
                )
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        AgentRankLabel(rank: rank)
                        Text(entry.name)
                            .font(.body.weight(.medium))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    }
                    Text(entry.preferredSports.rosterSummary(with: record))
                        .font(.subheadline)
                        .foregroundStyle(Color.appTextSecondary)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                    winRateBadge
                    if isEntitlementsLoading {
                        ProgressView().controlSize(.mini)
                    } else if lockStats {
                        Image(systemName: "lock.fill").accessibilityLabel("Units locked")
                    } else {
                        Text(netUnitsLabel)
                            .font(.subheadline)
                            .foregroundStyle(entry.netUnits >= 0 ? Color.appWin : Color.appLoss)
                        RosterSparkline(trend: trends[entry.avatarId])
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 82)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var winRateBadge: some View {
        let label = entry.winRate.map { String(format: "%.1f%%", $0 * 100) } ?? "-"
        let color: Color = {
            if isBottomMode {
                if let wr = entry.winRate, wr < 0.35 { return .appLoss }
                return Color(hex: 0xF97316)
            }
            return .appTextPrimary
        }()
        return Text(label)
            .font(.body.weight(.medium))
            .foregroundStyle(color)
    }

    private var record: String {
        var s = "\(entry.wins)-\(entry.losses)"
        if entry.pushes > 0 { s += "-\(entry.pushes)" }
        return s
    }

    private var netUnitsLabel: String {
        let sign = entry.netUnits >= 0 ? "+" : ""
        return String(format: "%@%.2fu", sign, entry.netUnits)
    }
}

/// Overlapping sport-icon coins under the agent name. Compact enough that a
/// 4–5 sport agent never wraps the way "NFL NCAAB +2" text did.
struct LeaderboardSportIconCluster: View {
    let sports: [AgentSport]
    var coinSize: CGFloat = 18

    var body: some View {
        if sports.isEmpty {
            EmptyView()
        } else {
            HStack(spacing: -7) {
                ForEach(Array(sports.enumerated()), id: \.element) { idx, sport in
                    ZStack {
                        Circle().fill(Color.appSurfaceMuted)
                        Image(systemName: sport.sfSymbol)
                            .font(.system(size: coinSize * 0.44, weight: .bold))
                            .foregroundStyle(Color.appTextPrimary)
                    }
                    .frame(width: coinSize, height: coinSize)
                    .overlay(Circle().stroke(Color.appBorder.opacity(0.6), lineWidth: 1))
                    .zIndex(Double(sports.count - idx))
                    .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sports.map(\.label).joined(separator: ", "))
            .fixedSize(horizontal: true, vertical: true)
        }
    }
}
