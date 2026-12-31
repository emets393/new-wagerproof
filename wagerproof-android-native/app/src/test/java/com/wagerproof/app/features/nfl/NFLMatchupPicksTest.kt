package com.wagerproof.app.features.nfl

import com.wagerproof.core.models.NFLPrediction
import com.wagerproof.core.models.NFLPropPlayer
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class NFLMatchupPicksTest {
    @Test fun publicSplitHandlesFractionsPercentagesAndMissingSides() {
        assertEquals(1.0, awayShare("1%", "99%"))
        assertEquals(60.0, awayShare("0.6", "0.4"))
        assertEquals(30.0, awayShare(null, "70%"))
        assertNull(awayShare("0%", "0%"))
        assertNull(awayShare("NaN", null))
    }

    private val game = NFLPrediction(
        idRaw = "g1", awayTeamRaw = "Miami Dolphins", homeTeamRaw = "Buffalo Bills", awayAb = "MIA", homeAb = "BUF",
        gameDateRaw = "2099-10-11", homeSpread = -6.5, awaySpread = 6.5, overLine = 47.5, homeMl = -280, awayMl = 230,
        fgPredMargin = 3.0, predTotal = 44.0,
    )
    private val matchup = nflMatchup(game)

    private fun player(gameId: String, date: String) = NFLPropPlayer(
        playerName = "Player", playerId = "p", headshotUrl = null, team = "BUF", opponent = "MIA", isHome = true, position = "QB",
        gameId = gameId, eventId = null, gameDate = date, slot = null, week = null, reportStatus = null, practiceStatus = null,
        markets = emptyList(),
    )

    @Test
    fun `projections fill in without a published row and never read as a play`() {
        val spread = assertNotNull(nflMarkets(matchup, game, emptyList()).firstOrNull { it.pick.id == "spread" })
        assertEquals(false, spread.pick.isHome)
        assertEquals("Dolphins +6.5", spread.pick.title)
        assertEquals(0, nflTier(spread.row))
        val total = assertNotNull(nflMarkets(matchup, game, emptyList()).firstOrNull { it.pick.id == "total" })
        assertEquals(false, total.pick.isOver)
    }

    @Test
    fun `a published play is left alone`() {
        val play = NFLSlatePickRow(
            cardGroup = "spread", pickTeam = "Buffalo Bills", vegasLine = -6.5, modelLine = -9.0, conviction = "high", hasPlay = true,
        )
        val spread = nflMarkets(matchup, game, listOf(play)).first { it.pick.id == "spread" }
        assertEquals(play, spread.row)
        assertEquals(true, spread.pick.isHome)
    }

    @Test
    fun `duplicate rows get unique section keys`() {
        val row = NFLSlatePickRow(cardGroup = "total", pickSide = "UNDER", vegasLine = 47.5, modelLine = 44.0, hasPlay = true)
        val ids = nflMarkets(matchup, game, listOf(row, row)).map { it.pick.id }
        assertEquals(ids.distinct(), ids)
    }

    @Test
    fun `two meetings of the same teams never share props`() {
        val sunday = player("alias", "2099-10-11")
        val rematch = player("other", "2099-12-20")
        assertEquals("alias", nflPropsForGame(listOf(sunday, rematch), matchup)?.first)
        assertNull(nflPropsForGame(listOf(rematch), matchup))
    }
}
