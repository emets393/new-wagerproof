package com.wagerproof.app.nav

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.staticCompositionLocalOf
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.core.stores.MainTabStore
import com.wagerproof.core.stores.homefeed.PlayerPropRoute

/**
 * Thin navigation facade handed to feature screens so they can push/pop routes
 * and raise shell overlays without knowing about [TabBackStacks] internals.
 * The Android stand-in for iOS pushing onto a per-tab `NavigationStack` +
 * flipping `MainTabStore` sheet flags. Provided by [MainScaffold] via
 * [LocalAppNavigator]; the current visible tab is captured at construction.
 */
@Stable
class AppNavigator(
    private val backStacks: TabBackStacks,
    private val tabStore: MainTabStore,
) {
    private val agentsTab = MainTabStore.Tab.Agents
    private val currentTab: MainTabStore.Tab
        get() = tabStore.selected.takeIf { it in TabBackStacks.BAR_TABS }
            ?: MainTabStore.Tab.Games

    /**
     * Push a per-sport game-detail carousel onto the Games tab stack. The caller
     * has already set the matching sheet store's `selectedGame`; this route only
     * carries the ids so [com.wagerproof.app.features.games.GameDetailScreen] can
     * resolve the store + sorted slate.
     */
    fun openGameDetail(sport: String, gameId: String) =
        backStacks.push(MainTabStore.Tab.Games, AppRoute.GameDetail(sport, gameId))

    fun openAgentDetail(agentId: String, isPublic: Boolean) =
        backStacks.push(agentsTab, AppRoute.AgentDetail(agentId, isPublic))

    fun openAgentCreate() = backStacks.push(agentsTab, AppRoute.AgentCreate)

    fun openAgentEdit(agentId: String) = backStacks.push(agentsTab, AppRoute.AgentEdit(agentId))

    fun popGames() {
        backStacks.pop(MainTabStore.Tab.Games)
    }

    fun openSettings() = backStacks.push(currentTab, AppRoute.Settings)

    fun openChat() = backStacks.push(currentTab, AppRoute.WagerBotChat)

    /** Opens over whatever tab the prop was tapped on, so back returns there. */
    fun openPlayerProp(prop: PlayerPropRoute, fromWatchlist: Boolean = false) =
        backStacks.push(currentTab, AppRoute.PlayerProp(prop, fromWatchlist))

    fun popCurrent() {
        backStacks.pop(currentTab)
    }

    fun popAgents() {
        backStacks.pop(agentsTab)
    }

    /**
     * Reset the Agents tab to the list. Used after DELETING an agent: the editor
     * can be reached from the agent's own detail screen, so a single pop would
     * land on the detail of a row that no longer exists.
     */
    fun popAgentsToRoot() {
        backStacks.popToRoot(agentsTab)
    }
}

val LocalAppNavigator = staticCompositionLocalOf<AppNavigator> {
    error("LocalAppNavigator not provided — wrap content in MainScaffold")
}

/**
 * Opens a prop's player page. Null outside the shell, so shared cards also render in
 * paywalls, share images and previews. A sheet provides its own to close itself first.
 */
val LocalPropOpener = staticCompositionLocalOf<((PlayerPropRoute) -> Unit)?> { null }

/** [LocalPropOpener], or null behind a locked feature, where nothing may be tapped. */
@Composable
fun propOpener(): ((PlayerPropRoute) -> Unit)? = LocalPropOpener.current.takeUnless { LocalFeatureGatePreview.current }
