import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// Search narrows the current board without changing ranks or awarding new crowns.
struct AgentLeaderboardView<Header: View>: View {
    @Bindable var store: LeaderboardStore
    @Environment(AgentEntitlementsStore.self) private var entitlements
    let query: String
    @ViewBuilder let header: () -> Header
    var onApproachRow: (Int) -> Void = { _ in }
    var onRowTap: (AgentLeaderboardEntry) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    content.padding(.horizontal, 18)
                } header: { header() }
            }
            .padding(.bottom, Spacing.xl)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.refresh() }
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
        let matches = store.entries.enumerated().filter { _, entry in
            query.isEmpty || entry.name.localizedCaseInsensitiveContains(query)
                || entry.preferredSports.contains { $0.label.localizedCaseInsensitiveContains(query) }
        }
        return Group {
            if matches.isEmpty {
                ContentUnavailableView.search(text: query)
            }
            ForEach(matches, id: \.element.id) { idx, entry in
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

// MARK: - LeaderboardRow

/// One row of `AgentLeaderboardView`. Mirrors RN `LeaderboardRow`.
struct LeaderboardRow: View {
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
                    size: 52, identity: entry.avatarId,
                    crownRank: !isBottomMode && rank <= 3 ? rank : nil
                )
                .background(AgentAvatarAnchor(id: entry.avatarId, surface: .board))
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        AgentRankLabel(rank: rank)
                        Text(entry.name)
                            .font(.body.weight(.medium))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    }
                    HStack(spacing: 7) {
                        AgentSportCircles(sports: entry.preferredSports)
                        Text(record)
                    }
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
