package com.wagerproof.app.features.home

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.parlaygod.ParlayGodAccessState
import com.wagerproof.app.features.parlaygod.ParlayGodDetailSheet
import com.wagerproof.app.features.parlaygod.ParlayGodRail
import com.wagerproof.app.features.paywall.PaywallDialogHost
import com.wagerproof.app.features.props.MlbBestPicksScreen
import com.wagerproof.app.features.props.PlayerPropSelection
import com.wagerproof.app.features.props.components.MlbBestPicksBanner
import com.wagerproof.app.features.props.detail.PlayerPropDetailScreen
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.ParlaySport
import com.wagerproof.core.models.ParlayTicket
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.services.RevenueCatService
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.MLBPlayerPropPicksStore

/**
 * The props tools, shown above the list while Home's Props filter is on. Each
 * appears only for a league in view, and only once it has something to open.
 * Mirrors the MLB, NFL and parlay tools in the iOS Home feed.
 */
@Composable
internal fun HomePropTools(sports: List<GamesStore.Sport>, bestPicks: MLBPlayerPropPicksStore, onOpenBestPicks: () -> Unit) {
    val graph = appGraph()
    var ticket by remember { mutableStateOf<ParlayTicket?>(null) }
    var showPaywall by remember { mutableStateOf(false) }
    val rails = listOf(GamesStore.Sport.nfl to ParlaySport.NFL, GamesStore.Sport.mlb to ParlaySport.MLB)
        .filter { (sport, parlay) -> sport in sports && graph.parlayGod.propsTickets(parlay).isNotEmpty() }
    val hasBestPicks = GamesStore.Sport.mlb in sports
    if (GamesStore.Sport.nfl in sports && !graph.homeFeed.isFixture && graph.proAccess.hasAccess(SubscriptionTier.PREMIUM)) {
        NflHomeTools(graph.props.nflCheat, graph.props.nflRecord)
    }
    if (rails.isNotEmpty() || hasBestPicks) {
        Column(Modifier.padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (hasBestPicks) MlbBestPicksBanner(store = bestPicks, onTap = onOpenBestPicks, modifier = Modifier.padding(horizontal = 16.dp))
            rails.forEach { (_, parlay) ->
                ParlayGodRail(
                    title = "Props Cheats", icon = AppIcon.SCOPE, tickets = graph.parlayGod.propsTickets(parlay), isLoading = false,
                    sports = graph.parlayGod.propsSports(parlay), onTicketClick = { ticket = it },
                    accessState = when {
                        graph.proAccess.isLoading -> ParlayGodAccessState.Resolving
                        graph.proAccess.hasAccess(SubscriptionTier.PREMIUM) -> ParlayGodAccessState.Granted
                        else -> ParlayGodAccessState.Locked
                    },
                    onRequestPro = { showPaywall = true },
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp), contentPadding = PaddingValues(0.dp),
                )
            }
        }
    }
    ticket?.let { ParlayGodDetailSheet(ticket = it, onDismiss = { ticket = null }) }
    PaywallDialogHost(show = showPaywall, placementId = RevenueCatService.Placement.GENERIC_FEATURE, onDismiss = { showPaywall = false })
}

/** The Best MLB Props report and the player history behind each of its picks. */
@Composable
internal fun HomeBestPicks(store: MLBPlayerPropPicksStore, onBack: () -> Unit) {
    val graph = appGraph()
    var detail by remember { mutableStateOf<Pair<PlayerPropSelection, Double?>?>(null) }
    Box(Modifier.fillMaxSize().background(AppColors.appSurface)) {
        MlbBestPicksScreen(store = store, propsStore = graph.props, onOpenDetail = { selection, line -> detail = selection to line }, onBack = onBack)
        detail?.let { (selection, line) ->
            BackHandler { detail = null }
            PlayerPropDetailScreen(selection = selection, initialLine = line, onBack = { detail = null })
        }
    }
}
