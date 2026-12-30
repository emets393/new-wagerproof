package com.wagerproof.app.features.agents

import com.wagerproof.app.features.agents.components.TicketLabels
import com.wagerproof.app.features.agents.components.ticketLabels
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentParlay
import com.wagerproof.core.models.AgentParlayLeg
import com.wagerproof.core.models.AgentParlayScope
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import kotlin.test.Test
import kotlin.test.assertEquals

class AgentDetailLayoutTest {
    @Test
    fun singlePreservesSelectionAndPrice() {
        val pick = AgentPick(
            "first", "agent", "game", AgentSport.NFL, "Buffalo Bills @ Kansas City Chiefs",
            pickSelection = "Bills +2.5", odds = "-110",
        )
        assertEquals(TicketLabels("Bills +2.5", "BUF @ KC · NFL", "-110"), ticketLabels(AgentBetItem.Pick(pick)))
    }

    @Test
    fun unstructuredMatchupsAndMissingPricesStayReadable() {
        val pick = AgentPick("first", "agent", "game", AgentSport.NFL, "Opening game", betType = "spread", odds = " ")
        assertEquals(TicketLabels("Spread", "Opening game · NFL", "—"), ticketLabels(AgentBetItem.Pick(pick)))
    }

    @Test
    fun weeklyTicketUsesCombinedOddsAndNamesItsLegs() {
        val ticket = AgentParlay(
            "weekly", "agent", scope = AgentParlayScope.WEEKLY, combinedOdds = "+325",
            legs = listOf(AgentSport.NFL, AgentSport.CFB, AgentSport.NFL).mapIndexed { i, sport ->
                AgentParlayLeg("leg-$i", sport = sport, odds = "-110", pickSelection = listOf("Bills +2.5", "", "Over 47")[i])
            },
        )
        assertEquals(
            TicketLabels("3-leg weekly parlay", "Bills +2.5, Over 47", "+325"),
            ticketLabels(AgentBetItem.Parlay(ticket)),
        )
    }
}
