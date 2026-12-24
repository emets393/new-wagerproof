import SwiftUI
import WagerproofModels
import WagerproofServices
import WagerproofStores
import WidgetKit

/// Copies the Home feed and the plan to the App Group for the widgets.
///
/// Attach once, where the tab shell owns these stores:
///
///     .modifier(PicksWidgetSync(feed: homeFeedStore, games: gamesStore, agents: agentsStore))
///
/// It only reads state that is already loaded and never fetches. Sign-out is
/// handled by `WidgetSyncCoordinator.bind`, because this view is gone by then.
struct PicksWidgetSync: ViewModifier {
    let feed: HomeFeedStore
    let games: GamesStore
    let agents: AgentsStore

    @Environment(AuthStore.self) private var auth
    @Environment(ProAccessStore.self) private var proAccess
    @Environment(\.scenePhase) private var scenePhase

    /// Everything a write depends on. A change restarts the task below, so a
    /// burst of updates while Home loads becomes one write.
    private struct Key: Equatable {
        let userId: String?
        let access: WidgetAccess?
        let isSettled: Bool
        let picks: [HomePick]
        let isActive: Bool
    }

    private var key: Key {
        Key(userId: userId, access: access, isSettled: isSettled, picks: feed.picks, isActive: scenePhase == .active)
    }

    func body(content: Content) -> some View {
        content.task(id: key) {
            guard scenePhase == .active, userId != nil, let access else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            publish(access: access)
        }
    }

    /// The signed-in account, or nil whenever what is on screen is not that
    /// account's real data: fixtures, dummy data, a plan preview, or a staging slate.
    private var userId: String? {
        guard case .authenticated(let id) = auth.phase, !HomeFeedEnvironment.isFixture,
              !proAccess.isPreviewing, !games.slatePreviewEnabled else { return nil }
        #if DEBUG
        if DummyDataMode.isEnabled { return nil }
        #endif
        return id.uuidString.lowercased()
    }

    /// Nil until the plan is known. The same checks the tabs use, including the
    /// rule that older free accounts keep what they had.
    private var access: WidgetAccess? {
        guard !proAccess.isLoading else { return nil }
        return WidgetAccess(
            isSignedIn: true,
            picks: proAccess.hasAccess(to: .standard),
            agents: !proAccess.isTierRestricted(.pro),
            outliers: !proAccess.isTierRestricted(.premium)
        )
    }

    private var isFailed: Bool {
        GamesStore.Sport.allCases.contains { if case .failed = games.loadState[$0] { return true } else { return false } }
    }

    /// Every league has answered and the roster belongs to this account. Before
    /// that the feed is a partial list, and an empty one would be a lie.
    private var isSettled: Bool {
        guard feed.hasBuilt, agents.userId?.lowercased() == userId else { return false }
        return GamesStore.Sport.allCases.allSatisfy { sport in
            switch games.loadState[sport] {
            case .loaded, .failed: true
            default: false
            }
        }
    }

    private func publish(access: WidgetAccess) {
        if PicksWidgetCache.access() != access {
            PicksWidgetCache.write(access)
            for kind in [PicksWidgetCache.widgetKind, "AgentMonitorWidget", "TopOutliersWidget"] {
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            }
        }

        guard isSettled else { return }
        let now = Date()
        let items = PicksWidgetProjection.items(from: feed.picks, now: now)
        // A league that failed may be the one with the picks.
        if items.isEmpty, isFailed { return }
        // Same picks: only refresh the "Updated" time now and then.
        if let saved = PicksWidgetCache.picks(), saved.items == items, now.timeIntervalSince(saved.updatedAt) < 15 * 60 { return }
        PicksWidgetCache.write(PicksWidgetSnapshot(items: items, updatedAt: now))
        WidgetCenter.shared.reloadTimelines(ofKind: PicksWidgetCache.widgetKind)
    }
}
