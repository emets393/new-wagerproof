package com.wagerproof.app.widgets

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import com.wagerproof.app.AppGraph
import com.wagerproof.core.models.PicksWidgetSnapshot
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.models.WidgetAccess
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.homefeed.PicksWidgetProjection
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Observe the built feed, never a view's filtered results or preview data. */
@Composable
fun SyncFeedWidgets(graph: AppGraph) {
    val owner = (graph.auth.phase as? AuthStore.Phase.Authenticated)?.userId ?: return
    val feed = graph.homeFeed
    val access = graph.proAccess
    if (access.isLoading || access.isPreviewing || feed.isFixture || graph.games.slatePreviewEnabled ||
        !owner.equals(graph.agents.userId, ignoreCase = true)) return
    val plan = WidgetAccess(
        picks = access.hasAccess(SubscriptionTier.STANDARD),
        agents = !access.isTierRestricted(SubscriptionTier.PRO),
        outliers = !access.isTierRestricted(SubscriptionTier.PREMIUM),
    )
    val states = graph.games.loadState.values
    val settled = feed.hasBuilt && states.all { it == LoadState.Loaded || it is LoadState.Failed }
    val failed = states.any { it is LoadState.Failed }
    val picks = feed.picks
    LaunchedEffect(owner, plan, settled, failed, picks) {
        // Retract locked content even if the user's next slate fails to load.
        WidgetSyncCoordinator.publishFeed(graph.application, owner, plan, null)
        if (!settled) return@LaunchedEffect
        delay(1000)
        val now = Instant.now()
        val items = withContext(Dispatchers.Default) {
            PicksWidgetProjection.items(picks, now).map {
                if (plan.agents) it else it.copy(agents = emptyList())
            }.filter { plan.outliers || !it.url.startsWith("wagerproof://props") }
        }
        if (items.isEmpty() && failed) return@LaunchedEffect
        WidgetSyncCoordinator.publishFeed(graph.application, owner, plan, PicksWidgetSnapshot(items, now.toEpochMilli()))
    }
}
