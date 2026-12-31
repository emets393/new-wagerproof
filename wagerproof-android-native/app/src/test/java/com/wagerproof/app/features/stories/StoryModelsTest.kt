package com.wagerproof.app.features.stories

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.Instant
import java.time.ZoneId

class StoryModelsTest {
    private val bucks = StoryPick.Team("Milwaukee Bucks", "MIL")
    private val thunder = StoryPick.Team("Oklahoma City Thunder", "OKC")
    private val start = "2026-12-31T01:00:00Z"
    private val spread = StoryPick("nba", "7", start, "MIL @ OKC", bucks, thunder, "spread", "away", 12.5, -110.0, title = "Bucks Spread (+12.5)")
    private val prop = StoryPick("nba", "7", start, "MIL @ OKC", bucks, thunder, "prop", "over", 27.5, -115.0,
        player = "Giannis Antetokounmpo", propMarket = "player_points", title = "Giannis Over 27.5 Points")

    @Test fun savedPickIsWordedLikeTheGameCard() {
        assertEquals("MIL +12.5", spread.savedPick()?.title)
        assertEquals("OKC ML", spread.copy(market = "moneyline", side = "home", line = null).savedPick()?.title)
        assertEquals("Under 228.5", spread.copy(market = "total", side = "under", line = 228.5).savedPick()?.title)
    }

    @Test fun savedPropNamesTheMarketOnce() {
        assertEquals("Giannis Antetokounmpo · Points Over 27.5", prop.savedPick()?.title)
    }

    @Test fun anytimeTouchdownWithoutASideSavesAsYes() {
        val td = prop.copy(sport = "nfl", side = null, line = null, player = "Josh Allen", propMarket = "player_anytime_td").savedPick()
        assertEquals("over", td?.side)
        assertEquals("Josh Allen · Anytime Td Yes", td?.title)
    }

    @Test fun typedPickCannotBeSaved() = assertNull(spread.copy(gameId = null).savedPick())

    @Test fun gamesListsEachGameOnceAndEachPlayerOnce() {
        val note = spread.copy(gameId = "8", market = null, title = null)
        val page = StoryPage("s", picks = listOf(spread, spread.copy(market = "total", side = "over"), prop, prop.copy(player = "Shai"), note))
        assertEquals(listOf("7", "7", "7", "8"), page.games.map { it.gameId })
        assertEquals(4, page.bets.size)
    }

    @Test fun contextNamesTheTeamsAndTheDay() {
        val zone = ZoneId.of("America/New_York")
        assertEquals("Bucks at Thunder · Tonight", spread.context(Instant.parse("2026-12-30T18:00:00Z"), zone))
        assertEquals("Bucks at Thunder · Tomorrow", spread.context(Instant.parse("2026-12-29T18:00:00Z"), zone))
        assertEquals("Bucks at Thunder · Wednesday", spread.context(Instant.parse("2026-12-27T18:00:00Z"), zone))
    }
}
