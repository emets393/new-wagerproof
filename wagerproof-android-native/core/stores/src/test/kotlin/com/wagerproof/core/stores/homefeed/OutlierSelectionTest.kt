package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.*
import kotlin.test.*

class OutlierSelectionTest {
    private val game = OutliersTrendsGame("1",2026,1,"BOS","MIA","Boston","Miami",null,null,
        "2026-12-20T16:00:00Z",null,null)
    private val card = OutliersTrendsCard("test","1",game.label,OutliersTrendsSubjectKind.TEAM,"Boston",
        null,"BOS",null,"spread","Spread",.6,10,null,rows = emptyList())
    private val line = OutliersTrendsBettingLine("1","Boston","−3.5","-110")
    private fun pick(c: OutliersTrendsCard, quote: OutliersTrendsBettingLine = line) =
        OutlierSelections.from(c,quote,OutliersTrendsSport.NBA,game)

    @Test fun displayedTeamOverridesHistoricalTeam() {
        val saved = assertNotNull(pick(card,line.copy(teamAbbr="MIA",lineText="+3.5")))
        assertEquals("home",saved.side)
        assertEquals(3.5,saved.line)
        assertEquals(-110,saved.price)
        assertEquals("nba|1",saved.game)
    }
    @Test fun halfIsSeparateAndUnknownSelectionsAreRejected() {
        val half = assertNotNull(pick(card.copy(marketKey="h1_spread")))
        assertEquals("spread",half.periodMarket)
        assertNotEquals(half.id,pick(card)?.id)
        assertNull(pick(card.copy(gameId="other")))
        assertNull(pick(card.copy(teamAbbr=null)))
        assertNull(pick(card.copy(marketKey="total")))
        assertNull(pick(card,line.copy(lineText="−3.5 −4.5")))
    }
    @Test fun exactPlayerNameAndDirection() {
        val player = card.copy(subjectKind=OutliersTrendsSubjectKind.PLAYER,subjectName="Jane Doe",
            marketKey="player_points",betTypeLabel="Points")
        val saved = assertNotNull(pick(player,line.copy(label="Over",lineText="19.5")))
        assertEquals("jane doe|player_points",saved.playerMarket)
        assertNull(pick(player,line.copy(label="Over",lineText="Under 19.5")))
    }
}
