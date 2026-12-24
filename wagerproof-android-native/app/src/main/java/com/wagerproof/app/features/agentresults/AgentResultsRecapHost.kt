package com.wagerproof.app.features.agentresults

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.ProcessLifecycleOwner
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.medals.AgentMedalCatalog
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.stores.AgentResultsRecapStore
import com.wagerproof.core.stores.MainTabStore
import com.wagerproof.core.stores.RootRouter
import kotlinx.coroutines.delay

private var recapStore: AgentResultsRecapStore? = null

/**
 * One store for the process, so a rotation neither closes the recap nor counts
 * as a return. It watches the process itself, because an activity can be gone
 * before the process reports that it stopped.
 */
private fun recapStore(context: Context): AgentResultsRecapStore = recapStore ?: run {
    val catalog = AgentMedalCatalog.get(context)
    AgentResultsRecapStore(medals = AgentResultsRecapStore.Medals(isKnown = { it in catalog })).also { store ->
        recapStore = store
        ProcessLifecycleOwner.get().lifecycle.addObserver(LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) store.enteredBackground()
        })
    }
}

/**
 * Shows newly settled results and new medals when the user comes back to the
 * app. Place it once, above the main app's content.
 *
 * Sheets and dialogs hold it back by themselves, since they take the window's
 * focus. Pass [blocked] for overlays drawn inside the activity's own window,
 * such as the paywall or the password reset.
 */
@Composable
internal fun AgentResultsRecapHost(userId: String?, blocked: Boolean) {
    val graph = appGraph()
    val context = LocalContext.current.applicationContext
    val store = remember(context) { recapStore(context) }
    val window = LocalWindowInfo.current
    val isBlocked by rememberUpdatedState(blocked)
    val isForeground = rememberIsForeground()

    // Null for fixtures, plan previews and signed-out sessions, so none of them
    // can read or record real results.
    val checkedUserId = userId?.lowercase()?.takeIf {
        graph.rootRouter.phase == RootRouter.Phase.Ready && !graph.proAccess.isPreviewing && !graph.homeFeed.isFixture
    }
    // Waits for the plan too, since it decides whether medals can show.
    val isReady = checkedUserId != null && !graph.proAccess.isLoading &&
        graph.agents.userId.equals(checkedUserId, ignoreCase = true) && graph.agents.lastRefreshedAt != null

    val bound = remember(checkedUserId) { mutableStateOf(false) }
    LaunchedEffect(checkedUserId, isReady, isForeground) {
        store.bind(checkedUserId)
        bound.value = true
        if (!isForeground || !isReady || store.presented != null) return@LaunchedEffect
        // A plan without agent results can't see what its medals say about them.
        store.check(graph.agents.agents.map { it.id }, includesMedals = !graph.proAccess.isTierRestricted(SubscriptionTier.PRO))
    }

    LaunchedEffect(store.pending?.id, isForeground) {
        if (!isForeground || store.pending == null) return@LaunchedEffect
        // After 30 seconds the recap waits for the next return instead of
        // interrupting whatever the user is doing.
        repeat(50) {
            delay(600)
            if (store.pending == null) return@LaunchedEffect
            // Medal celebrations go first.
            val isClear = store.presented == null && !isBlocked && window.isWindowFocused &&
                !graph.mainTab.isRoastPresented && graph.achievements.pending.isEmpty()
            if (isClear) {
                store.present(graph.agents.agents.associate { it.id.lowercase() to it.agent })
                return@LaunchedEffect
            }
        }
    }

    // Account switches and hard gates must hide a sheet synchronously, before
    // LaunchedEffect gets a chance to reset the previous account's store.
    if (bound.value && isReady && !blocked) store.presented?.let { shown ->
        AgentResultsRecapSheet(
            recap = shown.recap, agents = shown.agents, onMedalsSeen = store::markMedalsSeen,
            onOpenAgent = { agentID ->
                store.dismiss()
                graph.mainTab.selected = MainTabStore.Tab.Agents
                graph.mainTab.pendingAgentRoute = MainTabStore.PendingAgentRoute(agentID, isPublic = false)
            },
            onDismiss = store::dismiss,
        )
    }
}

@Composable
private fun rememberIsForeground(): Boolean {
    val lifecycle = remember { ProcessLifecycleOwner.get().lifecycle }
    var isForeground by remember { mutableStateOf(lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) }
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, _ -> isForeground = lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    return isForeground
}
