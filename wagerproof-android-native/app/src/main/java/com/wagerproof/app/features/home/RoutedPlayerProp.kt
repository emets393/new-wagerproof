package com.wagerproof.app.features.home

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.AppGraph
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.PlayerPropRoute
import kotlinx.coroutines.flow.first

/**
 * The player page behind a prop tapped anywhere outside a props board: Home, a
 * link, an agent ticket, a parlay leg or the Watchlist. iOS `RoutedPlayerProp`.
 */
@Composable
internal fun RoutedPlayerProp(route: PlayerPropRoute, onBack: () -> Unit) {
    val graph = appGraph()
    // Held once found, so a slate refresh cannot replace the page being read.
    var destination by remember(route) { mutableStateOf<HomePropDestination?>(null) }
    var failed by remember(route) { mutableStateOf(false) }
    var attempt by remember(route) { mutableIntStateOf(0) }

    Box(Modifier.fillMaxSize().background(AppColors.appSurface).testTag("playerProp.route"), contentAlignment = Alignment.Center) {
        TieredAccessGate(SubscriptionTier.PREMIUM, "Player Props") {
            // A locked plan sees this blurred, and must not load the slate behind it.
            val preview = LocalFeatureGatePreview.current
            LaunchedEffect(route, attempt, preview) {
                if (preview || destination != null) return@LaunchedEffect
                failed = false
                val cached = HomePropDestination.resolve(route, graph.props, graph.homeFeed)
                if (cached == null && !graph.homeFeed.isFixture) refresh(graph, route.sport)
                destination = cached ?: HomePropDestination.resolve(route, graph.props, graph.homeFeed)
                failed = destination == null
            }
            val found = destination
            when {
                found != null -> {
                    // The MLB and NFL pages already count themselves.
                    if (found is HomePropDestination.Nba) DisposableEffect(Unit) { onDispose { graph.reviewPrompts.recordResearchDetailViewed() } }
                    HomePropPage(found, graph.homeFeed, initialLine = route.line, onBack = onBack)
                }
                failed -> Unavailable(route.title) { attempt++ }
                else -> Column(
                    Modifier.padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    CircularProgressIndicator(color = AppColors.appPrimary)
                    Text(route.title, color = AppColors.appTextSecondary, fontSize = 15.sp, textAlign = TextAlign.Center)
                }
            }
        }
        // The detail pages draw their own.
        if (destination == null) {
            IconButton(onClick = onBack, modifier = Modifier.align(Alignment.TopStart).safeDrawingPadding().padding(4.dp).size(48.dp)) {
                Icon(AppIcon.CHEVRON_LEFT.imageVector, contentDescription = "Back", tint = AppColors.appTextPrimary)
            }
        }
    }
}

@Composable
private fun Unavailable(title: String, onRetry: () -> Unit) {
    Column(
        Modifier.padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(AppIcon.PERSON_CROP_CIRCLE.imageVector, contentDescription = null, tint = AppColors.appTextMuted, modifier = Modifier.size(44.dp))
        Text(title, color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        Text(
            "This player’s market is no longer on the loaded slate.", color = AppColors.appTextSecondary, fontSize = 15.sp, textAlign = TextAlign.Center,
        )
        Button(onClick = onRetry, colors = ButtonDefaults.buttonColors(containerColor = AppColors.appPrimary, contentColor = Color.Black)) {
            Text("Try Again", fontWeight = FontWeight.SemiBold)
        }
    }
}

private suspend fun refresh(graph: AppGraph, sport: GamesStore.Sport) {
    when (sport) {
        GamesStore.Sport.mlb -> graph.props.refreshMLB(force = true)
        GamesStore.Sport.nfl -> graph.props.refreshNFL(force = true)
        GamesStore.Sport.nba -> {
            // A second call returns at once while one is running, so wait for that one.
            if (graph.homeFeed.isLoadingNba) snapshotFlow { graph.homeFeed.isLoadingNba }.first { !it }
            else graph.homeFeed.refreshNba(force = true)
        }
        GamesStore.Sport.cfb, GamesStore.Sport.ncaab -> Unit
    }
}
