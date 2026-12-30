import SwiftUI
import WagerproofDesign
import WagerproofStores

/// Outliers tab — filterable NFL betting trends (teams, coaches, refs, players).
struct OutliersView: View {
    @Environment(MainTabStore.self) private var tabStore
    @Environment(AuthStore.self) private var auth
    @Environment(SettingsStore.self) private var settingsStore
    @Environment(RevenueCatStore.self) private var revenueCat
    @Environment(AdminModeStore.self) private var adminMode
    @Environment(ProAccessStore.self) private var proAccess
    // Shell-hoisted (MainTabView) so the Outliers tab and SearchView's "Outliers"
    // results section share one fetch. See .claude/docs/14_ios_primitives_index.md.
    @Environment(OutliersTrendsStore.self) private var trendsStore
    @Environment(ParlayGodStore.self) private var parlayGodStore

    var body: some View {
        TieredAccessGate(minimum: .premium, title: "Outliers") { tierContent }
    }

    @ViewBuilder
    private var tierContent: some View {
        NavigationStack {
            ScrollView {
                OutliersTrendsView(store: trendsStore)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle("Outliers")
            .navigationBarTitleDisplayMode(.large)
            .refreshable {
                // Pull-to-refresh re-pulls the Parlay God pool too — it has its
                // own fetch path and would otherwise sit on a stale/partial TTL.
                async let trends: () = trendsStore.refresh()
                async let parlays: () = parlayGodStore.refreshIfNeeded(force: true)
                _ = await (trends, parlays)
            }
            .task {
                if case .idle = trendsStore.loadState {
                    await trendsStore.refresh()
                }
            }
            .toolbar { mainToolbar }
            .wagerProofSettingsDestination(
                tabStore: tabStore,
                tab: .outliers,
                auth: auth,
                settingsStore: settingsStore,
                revenueCat: revenueCat,
                adminMode: adminMode,
                proAccess: proAccess
            )
            .wagerProofChatDestination(tabStore: tabStore, tab: .outliers)
        }
    }

    // WagerBot launcher hidden app-wide — see MainTabToolbar.swift's
    // WagerBotToolbarButton.
    @ToolbarContentBuilder
    private var mainToolbar: some ToolbarContent {
        WagerProofLeadingToolbarItem(isActive: tabStore.selected == .outliers)
        ToolbarItemGroup(placement: .topBarTrailing) {
            WatchlistToolbarButton(auth: auth, anchorsLightning: true)
            SettingsToolbarButton(tabStore: tabStore)
        }
    }
}

#if DEBUG
#Preview {
    OutliersView()
        .environment(AuthStore())
        .environment(ProAccessStore(revenueCat: RevenueCatStore(), adminMode: AdminModeStore()))
        .environment(MainTabStore())
        .environment(SettingsStore())
        .environment(RevenueCatStore())
        .environment(AdminModeStore())
        .environment(OutliersTrendsStore())
        .environment(ParlayGodStore())
}
#endif
