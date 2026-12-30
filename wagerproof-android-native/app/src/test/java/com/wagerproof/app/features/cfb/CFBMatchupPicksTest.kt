package com.wagerproof.app.features.cfb

import com.wagerproof.core.models.CFBPrediction
import com.wagerproof.core.models.SportsbookBookRow
import com.wagerproof.core.models.SportsbookGameOdds
import java.time.LocalDate
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class CFBMatchupPicksTest {
    private val game = CFBPrediction(
        id = "g1", awayTeam = "Texas", homeTeam = "Oklahoma", gameDate = "2099-10-11", gameTime = "2099-10-11T16:00:00Z",
        trainingKey = "g1", uniqueId = "g1", convictionTierRaw = "none", mammoth = false, flags = emptyList(),
        fgSpreadClose = -3.5, fgTotalClose = 51.5, fgPredMargin = -2.0, fgPredTotal = 55.0, fgHomeWinProb = 0.45,
        fgMlHomeClose = -160, fgMlAwayClose = 140, h1MlPick = "AWAY", h1MlAwayClose = 130,
    )
    private val matchup = cfbMatchup(game)
    private val spread = CFBSlatePickRow(
        cardGroup = "spread", pickSide = "AWAY", pickTeam = "Texas", vegasLine = 3.5, vegasPrice = -108.0,
        modelLine = -2.0, conviction = "high", hasPlay = true,
    )
    private val total = CFBSlatePickRow(
        cardGroup = "total", pickSide = "OVER", vegasLine = 51.5, vegasPrice = -110.0, modelLine = 55.0, conviction = "med", hasPlay = true,
    )

    private fun markets(vararg rows: CFBSlatePickRow, of: CFBPrediction = game) = cfbMarkets(matchup, of, rows.toList())
    private fun List<CFBMarket>.id(id: String) = assertNotNull(firstOrNull { it.pick.id == id })

    @Test
    fun `picked-side numbers become one consistent spread`() {
        val pick = markets(spread).id("spread").pick
        assertEquals(false, pick.isHome)
        assertEquals(3.5, pick.saved?.line)
        assertEquals(-108, pick.saved?.price)
        // Home margins: market has Oklahoma by 3.5, the model has Texas by 2.
        assertEquals(3.5, pick.railMarket)
        assertEquals(-2.0, pick.railModel)
    }

    @Test
    fun `moneyline is context and follows the projected score`() {
        val market = markets().id("moneyline")
        assertEquals(false, market.pick.isHome)
        assertEquals(0, market.tier)
        assertEquals(false, matchup.winnerIsHome)
    }

    @Test
    fun `an off-market spread is never a play`() {
        val capped = game.copy(fgSpreadCapped = true)
        val market = markets(spread, of = capped).id("spread")
        assertEquals(0, market.tier)
        assertNotNull(market.pick.note)
    }

    @Test
    fun `first-half moneyline shows without a model chance`() {
        val pick = markets().id("h1-ml").pick
        assertEquals(false, pick.isHome)
        assertEquals("—", pick.modelText)
    }

    @Test
    fun `parlay needs both official plays at one book`() {
        fun row(key: String, away: Double?, over: Double?) = SportsbookBookRow(
            bookKey = key, spreadAway = 3.5.takeIf { away != null }, spreadAwayPrice = away,
            totalPoint = 51.5.takeIf { over != null }, totalOverPrice = over,
        )
        val split = SportsbookGameOdds(listOf(row("draftkings", -110.0, null), row("fanduel", null, -110.0)), null)
        assertNull(cfbParlay(markets(spread, total), split, emptySet()))

        val both = SportsbookGameOdds(listOf(row("draftkings", -110.0, -110.0), row("fanduel", 100.0, 100.0)), null)
        val best = assertNotNull(cfbParlay(markets(spread, total), both, emptySet()))
        assertEquals("FanDuel", best.book)
        assertEquals(300, best.american)
        assertEquals("DraftKings", cfbParlay(markets(spread, total), both, setOf("draftkings"))?.book)
        assertEquals(2, assertNotNull(best.saved(matchup)).sameGame?.legs?.size)
        // The model never made this total a play.
        assertNull(cfbParlay(markets(spread, total.copy(hasPlay = false)), both, emptySet()))
    }

    @Test
    fun `bowl games belong to the season that started in autumn`() {
        assertEquals(2026, currentFootballSeason(LocalDate.of(2027, 1, 8)))
        assertEquals(2026, currentFootballSeason(LocalDate.of(2026, 9, 1)))
        assertTrue(currentFootballSeason() >= 2025)
    }
}
