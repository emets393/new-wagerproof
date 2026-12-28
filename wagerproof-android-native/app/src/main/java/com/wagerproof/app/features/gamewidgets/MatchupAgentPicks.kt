package com.wagerproof.app.features.gamewidgets

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.components.WidgetCollapsingSection
import com.wagerproof.app.features.gamecards.Matchup
import com.wagerproof.app.features.watchlist.watchTap
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.app.nav.propOpener
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPerformance
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSpriteIndex
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.models.TopAgentPickFeedRow
import com.wagerproof.core.services.AgentPicksService
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.homefeed.PlayerPropRoute
import com.wagerproof.core.stores.homefeed.SavedPick
import java.time.Instant
import kotlinx.coroutines.CancellationException

/** This game's open picks, one group per agent, best-ranked agent first. */
internal fun matchupAgentPicks(rows: List<TopAgentPickFeedRow>, sport: String, gameId: String): List<List<TopAgentPickFeedRow>> =
    rows.filter { it.sport.raw == sport && it.gameId == gameId && it.result == AgentPick.PickResultStatus.PENDING && it.pickSelection.isNotBlank() }
        .distinctBy { it.id }
        .groupBy { it.avatarId }.values
        .sortedBy { it.first().agentRank ?: Int.MAX_VALUE }

/**
 * Open picks on this game from the ten top-ranked public agents, matching iOS.
 * Renders nothing when there are none or the request fails: the section adds to
 * the page and must never block it.
 *
 * [agentGameId] is the id agents write (`GameConsensusKey`), not the save id.
 */
@Composable
fun MatchupAgentPicks(matchup: Matchup, agentGameId: String) {
    val graph = appGraph()
    if (graph.proAccess.isTierRestricted(SubscriptionTier.PRO)) return
    val viewer = (graph.auth.phase as? AuthStore.Phase.Authenticated)?.userId
    var groups by remember(matchup.sport, agentGameId) { mutableStateOf<List<List<TopAgentPickFeedRow>>>(emptyList()) }
    LaunchedEffect(matchup.sport, agentGameId, viewer) {
        groups = try {
            // The feed has no game filter, so the team name narrows it on the server.
            matchupAgentPicks(
                AgentPicksService.fetchTopAgentPicksFeed("top10", viewer, matchup.home.name, 200),
                matchup.sport.name, agentGameId,
            )
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            emptyList()
        }
    }
    if (groups.isEmpty()) return
    WidgetCollapsingSection("Agent Picks") {
        Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
            groups.forEach { AgentGroup(it) }
        }
    }
}

@Composable
private fun AgentGroup(rows: List<TopAgentPickFeedRow>) {
    val agent = rows.first()
    val navigator = LocalAppNavigator.current
    val openProp = propOpener()
    val feed = appGraph().homeFeed.picks
    val performance = AgentPerformance(
        avatarId = agent.avatarId, wins = agent.agentWins, losses = agent.agentLosses, pushes = agent.agentPushes,
        netUnits = agent.agentNetUnits, currentStreak = agent.agentCurrentStreak,
    )
    val openAgent = { navigator.openAgentDetail(agent.avatarId, isPublic = true) }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                .clickable(role = Role.Button, onClickLabel = "Open agent", onClick = openAgent)
                .heightIn(min = 48.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            AgentMascot(AgentSpriteIndex.forSeed(agent.avatarId), agent.agentAvatarColor, 40.dp, static = true)
            Text(
                listOfNotNull(agent.agentRank?.let { "#$it" }, agent.agentName).joinToString(" "),
                color = AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
            )
            Column(horizontalAlignment = Alignment.End) {
                Text(
                    if (performance.currentStreak == 0) performance.recordLabel else "${performance.recordLabel} · ${performance.currentStreakLabel}",
                    color = AppColors.appTextPrimary, fontSize = 13.sp,
                )
                Text(
                    performance.netUnitsLabel, fontSize = 13.sp,
                    color = if (performance.netUnits >= 0) AppColors.appWin else AppColors.appLoss,
                )
            }
        }
        rows.forEach { row ->
            val item = remember(row) { AgentBetItem.Pick(row.asAgentPick) }
            val prop = remember(item, openProp) { if (openProp == null) null else PlayerPropRoute.of(item) }
            // Not AgentTicketRow: its swipe-to-save would take the pager's page swipe.
            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                    .background(AppColors.appTextPrimary.copy(alpha = 0.06f))
                    .watchTap(
                        onOpen = { if (prop != null) openProp?.invoke(prop) else openAgent() },
                        openLabel = if (prop != null) "Open player prop" else "Open agent",
                    ) { SavedPick.from(item, feed, Instant.now()).firstOrNull() }
                    .heightIn(min = 48.dp).padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(row.pickSelection, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                Text(row.odds?.takeIf { it.isNotBlank() } ?: "—", color = AppColors.appTextSecondary, fontSize = 14.sp)
            }
        }
    }
}
