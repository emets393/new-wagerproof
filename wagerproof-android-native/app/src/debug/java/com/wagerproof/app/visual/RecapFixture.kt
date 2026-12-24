package com.wagerproof.app.visual

import androidx.compose.runtime.*
import com.wagerproof.app.AppGraph
import com.wagerproof.app.features.agentresults.AgentResultsRecapSheet
import com.wagerproof.core.models.*
import com.wagerproof.core.stores.MainTabStore
import java.time.LocalDate
import java.time.ZoneId

/** Exercises the real return sheet, with no writes to the user's results ledger. */
@Composable
internal fun RecapFixture(graph: AppGraph) {
    var open by remember { mutableStateOf(true) }
    if (!open) return
    val agents = graph.agents.agents.associate { it.id to it.agent }
    val recap = remember {
        val now = System.currentTimeMillis()
        val yesterday = LocalDate.now(ZoneId.of("America/New_York")).minusDays(1).toString()
        val tickets = graph.homeFeed.agentPicks.mapIndexed { index, pick ->
            AgentSettledTicket.of(
                AgentSettledTicket.Kind.PICK, pick.id, pick.avatarId, pick.pickSelection, pick.matchup,
                pick.sport.name, yesterday, pick.odds, stake = 1.0,
                result = if (index == 4) AgentPick.PickResultStatus.LOST else AgentPick.PickResultStatus.WON,
                actualResult = null, gradedAt = now - 60000L * index,
            )
        }
        val baseline = AgentResultsLedger.baseline(emptyList(), now - 86400000L)
        requireNotNull(baseline.reconcile(tickets, now).recap).adding(
            listOf(AgentMedalUnlock.of("visual-a1", "agent.foundation.cornerstone", 1, yesterday)),
        )
    }
    AgentResultsRecapSheet(recap, agents, onMedalsSeen = {}, onOpenAgent = { id ->
        open = false
        graph.mainTab.pendingAgentRoute = MainTabStore.PendingAgentRoute(id, isPublic = false)
    }, onDismiss = { open = false })
}
