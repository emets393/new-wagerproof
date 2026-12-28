package com.wagerproof.core.stores

import com.wagerproof.core.models.NbaSlateProp
import kotlin.test.*

class SearchMarketTest {
    private val row = NbaSlateProp(playerName = "Nikola Jokić", athleteId = "1", market = "player_rebounds",
        marketLabel = "Rebounds", awayAbbr = "DEN", homeAbbr = "LAL", line = 11.5)

    @Test fun matchesPlayerAndMarketInAnyOrder() {
        val rows = SearchMarket.index(emptyList(), emptyList(), listOf(row, row, row.copy(athleteId = "2", reportStatus = "Out"),
            row.copy(athleteId = "3", line = null)))
        assertEquals(1, rows.size)
        for (q in listOf("Jokic reb", "rebounds Nikola", "DEN jokic", "jokić 11.5")) {
            assertEquals(SearchMarket.Source.Nba(row.id), SearchMarket.results(rows, q, 3).single().source)
        }
        for (q in listOf("", "Jokic assists", "Jokic 10.5", "Jokic 115", "Jokic 11", "Jokic 1", "DEN NYK")) {
            assertTrue(SearchMarket.results(rows, q, 3).isEmpty())
        }
    }

    @Test fun nameMatchesOutrankTeamBeforeLimit() {
        val named = row.copy(athleteId = "2", playerName = "Deni Avdija", awayAbbr = "POR")
        val rows = SearchMarket.index(emptyList(), emptyList(), listOf(row, named))
        assertEquals(named.playerName, SearchMarket.results(rows, "den", 1).single().player)
    }

    @Test fun queryAliases() {
        val rows = listOf("A.J. Brown", "Ja’Marr Chase", "Josh Allen").map {
            SearchMarket(SearchMarket.Source.Nfl(it), it, it, "player_pass_yds", "Pass Yards", "NFL", 10.5, "Kansas City Chiefs")
        }
        for (q in listOf("AJ Brown", "Jamarr vs Chiefs", "Allen passing yards")) {
            assertEquals(1, SearchMarket.results(rows, q, 3).size)
        }
    }
}
