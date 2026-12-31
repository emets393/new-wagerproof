package com.wagerproof.app.features.mlb

import com.wagerproof.app.features.gamecards.MatchupLean
import com.wagerproof.core.models.MLBGame
import com.wagerproof.core.models.SportsbookBookRow
import com.wagerproof.core.models.SportsbookGameOdds
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class MLBMatchupPicksTest {
    private val game = MLBGame(
        id = "77", gamePk = 77, officialDate = "2099-07-04", gameTimeEt = "2099-07-04T23:05:00Z",
        awayTeamName = "Yankees", homeTeamName = "Red Sox", awayAbbr = "NYY", homeAbbr = "BOS",
        awayMl = 130, homeMl = -150, totalLine = 9.0,
        mlHomeWinProb = 0.55, mlAwayWinProb = 0.45, homeMlEdgePct = -5.0, awayMlEdgePct = 1.5,
        ouDirection = "OVER", ouFairTotal = 9.8, ouEdge = 0.8,
        f5HomeWinProb = 0.6, f5AwayWinProb = 0.4, f5OuEdge = -0.6, f5FairTotal = 4.4, f5TotalLine = 5.0,
    )
    private val matchup = mlbMatchup(game)

    private fun pick(id: String, of: MLBGame = game, odds: SportsbookGameOdds? = null) =
        mlbMarkets(matchup, of, odds, emptySet()).firstOrNull { it.pick.id == id }?.pick

    @Test
    fun `value side can differ from the projected winner`() {
        assertEquals(true, matchup.winnerIsHome)
        assertEquals("Yankees ML", pick("moneyline")?.title)
    }

    @Test
    fun `first five markets show beside the full game`() {
        assertEquals(listOf("moneyline", "total", "f5-moneyline", "f5-total"), mlbMarkets(matchup, game, null, emptySet()).map { it.pick.id })
        assertEquals("Under 5", pick("f5-total")?.title)
        assertEquals(true, pick("f5-moneyline")?.isHome)
    }

    @Test
    fun `a missing chance on the chosen side hides the pick`() {
        assertNull(pick("moneyline", game.copy(mlAwayWinProb = null)))
    }

    @Test
    fun `book line drives the rail and flags a line past the projection`() {
        val odds = SportsbookGameOdds(listOf(SportsbookBookRow(bookKey = "draftkings", totalPoint = 10.0, totalOverPrice = -105.0)), null)
        val total = assertNotNull(pick("total", odds = odds))
        assertEquals("Over 10", total.title)
        assertEquals(MatchupLean.SLIM, total.lean)
        assertNotNull(total.note)
        assertEquals(-105, total.saved?.price)
        assertNull(pick("total")?.note)
    }

    @Test
    fun `book groups list both sides and skip empty markets`() {
        val odds = SportsbookGameOdds(listOf(SportsbookBookRow(bookKey = "draftkings", mlHome = -150.0, mlAway = 130.0)), null)
        val groups = mlbBookGroups(odds, matchup)
        assertEquals(listOf("Moneyline"), groups.map { it.title })
        assertEquals(listOf("NYY", "BOS"), groups.single().lines.map { it.selection })
    }
}
