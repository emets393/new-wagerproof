package com.wagerproof.app.features.gamecards

import androidx.compose.ui.graphics.Color
import com.wagerproof.core.stores.GamesStore
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class MatchupPickTest {
    @Test fun weatherFollowsTheSkyAndRoof() {
        assertEquals(null, precipitation("Rain", true))
        assertEquals(null, precipitation("Dome, rain outside", false))
        assertEquals(null, precipitation("Clear", null))
        assertEquals(Precipitation.SNOW, precipitation("snow-showers-day", false))
        assertEquals(Precipitation.RAIN, precipitation("Thunderstorms", false))
    }

    private fun team(name: String) = MatchupTeam("nba", name, name.take(3).uppercase(), null, TeamColorPair(Color.Red, Color.Blue))
    private val matchup = Matchup(GamesStore.Sport.nba, "g1", "2099-01-10", "2099-01-11T00:00:00Z", team("Boston"), team("Denver"))

    @Test
    fun `spread takes the side the model likes and shows both numbers from it`() {
        val pick = assertNotNull(matchup.spread("spread", "Spread", -3.5, 1.0, MatchupCuts.nba.spread))
        assertEquals(false, pick.isHome)
        assertEquals("Boston +3.5", pick.title)
        assertEquals("+3.5", pick.marketText)
        assertEquals("-1", pick.modelText.replace('−', '-'))
        assertEquals(MatchupLean.STRONG, pick.lean)
        // Home margin: away sits left of the market on the rail.
        val rail = assertNotNull(pick.rail)
        assertTrue(rail.model < rail.market)
        assertEquals(3.5, assertNotNull(pick.saved).line)
    }

    @Test
    fun `published side wins over the numbers`() {
        assertEquals(true, matchup.spread("spread", "Spread", -3.5, 1.0, LeanCuts.none, pickHome = true)?.isHome)
    }

    @Test
    fun `total with no side is shown but never recommended or saved`() {
        val tied = assertNotNull(matchup.total("total", "Total", 220.5, 220.5, MatchupCuts.nba.total))
        assertTrue(tied.isTracking)
        assertNull(tied.isOver)
        assertNull(tied.saved)
        assertEquals("Even", tied.verdict)
        assertEquals("No line", matchup.total("total", "Total", null, 221.0, MatchupCuts.nba.total)?.verdict)
        assertNull(matchup.total("total", "Total", 220.5, null, MatchupCuts.nba.total))
    }

    @Test
    fun `moneyline separates the likely winner from good value`() {
        val pick = assertNotNull(matchup.moneyline("moneyline", "Moneyline", 0.7, -400, 320, MatchupCuts.nba.moneyline))
        assertEquals(true, pick.isHome)
        assertEquals("Win pick", pick.verdict)
        assertEquals(MatchupLean.SLIM, pick.lean)
    }

    @Test
    fun `football numbers without a published play stay slim`() {
        assertEquals(MatchupLean.SLIM, matchup.spread("spread", "Spread", -3.0, -20.0, LeanCuts.none)?.lean)
    }

    @Test
    fun `non-finite inputs never reach the screen`() {
        assertNull(matchup.spread("spread", "Spread", Double.NaN, Double.NaN, LeanCuts.none))
        assertNull(matchup.moneyline("moneyline", "Moneyline", Double.NaN, -110, -110, LeanCuts.none))
    }

    @Test
    fun `winner uses score first and a tie has none`() {
        assertEquals(true, Matchup.winner(20.0, 21.0, homeMargin = -3.0))
        assertNull(Matchup.winner(20.0, 20.0, homeChance = 0.9))
        assertEquals(false, Matchup.winner(null, null, homeChance = 0.4))
        assertNull(Matchup.winner(null, null, homeChance = 0.5))
    }

    @Test
    fun `tracking clears the save`() {
        val pick = assertNotNull(matchup.total("total", "Total", 220.5, 230.0, MatchupCuts.nba.total))
        assertFalse(pick.isTracking)
        assertNotNull(pick.saved)
        assertNull(pick.tracking().saved)
    }
}
