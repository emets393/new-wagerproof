package com.wagerproof.app.features.agents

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
        assertEquals(BetRowLabels("Bills +2.5", "NFL · BUF at KC", "-110"), detailBetLabels(AgentBetItem.Pick(pick)))
    }

    @Test
    fun unstructuredMatchupsAndMissingPricesStayReadable() {
        val pick = AgentPick("first", "agent", "game", AgentSport.NFL, "Opening game", betType = "spread", odds = " ")
        assertEquals(BetRowLabels("Spread", "NFL · Opening game", "—"), detailBetLabels(AgentBetItem.Pick(pick)))
    }

    @Test
    fun weeklyTicketUsesCombinedOddsAndDeDuplicatesSports() {
        val ticket = AgentParlay(
            "weekly", "agent", scope = AgentParlayScope.WEEKLY, combinedOdds = "+325",
            legs = listOf(AgentSport.NFL, AgentSport.CFB, AgentSport.NFL).mapIndexed { i, sport ->
                AgentParlayLeg("leg-$i", sport = sport, odds = "-110")
            },
        )
        assertEquals(
            BetRowLabels("Weekly · 3-leg parlay", "NFL · CFB", "+325"),
            detailBetLabels(AgentBetItem.Parlay(ticket)),
        )
    }
}
