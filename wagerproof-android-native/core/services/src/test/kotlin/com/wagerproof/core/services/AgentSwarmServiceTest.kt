package com.wagerproof.core.services

import com.wagerproof.core.models.AgentSport
import java.time.Instant
import kotlin.test.*
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject

class AgentSwarmServiceTest {
    private val now = Instant.parse("2026-12-24T16:00:00Z")
    private fun row(s: String) = Json.parseToJsonElement(s).jsonObject

    @Test fun footballWeekSpansTuesdayToMondayEasternEvenDuringBowls() {
        val games = listOf(
            row("""{"game":1,"start":"2026-12-24T14:00:00Z"}"""),
            row("""{"game":2,"start":"2026-12-24T18:00:00Z"}"""),
            row("""{"game":3,"start":"2026-12-29T04:59:59Z"}"""),
            row("""{"game":4,"start":"2026-12-29T05:00:00Z"}"""),
        )
        assertEquals(games.subList(1, 3), AgentSwarmService.footballWeek(games, now))
    }

    @Test fun excludesClosedGamesAndDuplicatesAndUsesOldestBoardTimestamp() {
        val games = listOf(row("""{"game":1}"""), row("""{"game":"1"}"""), row("""{"game":2,"postponed":true}"""),
            row("""{"game":3,"start":"2026-12-24T15:59:00Z"}"""))
        val game = row("""{"game":"1","market":"spread","has_play":true,"display_only":false,"updated":"2026-12-24T14:00:00Z"}""")
        val prop = row("""{"game":1,"market":"yards","player":5,"rank":2,"tier":"A-validated","updated":"2026-12-24T15:00:00Z"}""")
        val league = AgentSwarmService.summarize(AgentSport.NFL, now, games, listOf(game, game,
            row("""{"game":1,"market":"total","has_play":true,"display_only":false,"recommendation":" NO BET "}"""),
            row("""{"game":2,"market":"spread","has_play":true,"display_only":false}""")),
            listOf(prop, prop, row("""{"game":1,"player":"99","market":"yards","tier":"A-validated"}"""),
                row("""{"game":3,"player":"101","market":"yards"}""")))
        val report = SwarmReport(listOf(league))
        assertEquals(1, report.games)
        assertEquals(2, report.props)
        assertEquals(2, report.shortlisted)
        assertEquals(Instant.parse("2026-12-24T14:00:00Z"), report.asOf)
        assertFalse(report.partial)
        assertEquals("Agent Swarm shortlisted 2 picks", report.headline())
        assertEquals("WagerProof’s models flagged 1 game pick and 1 player prop for Nova to review.", report.summary("Nova"))
        assertEquals(mapOf("Spreads" to 1), league.gameBreakdown)
        assertEquals(mapOf("Yards" to 2), league.propsByMarket)
    }

    @Test fun conflictingFlagsAndAbsentPlayersDoNotQualify() {
        val league = AgentSwarmService.summarize(AgentSport.NBA, now, listOf(row("""{"game":1}""")), null, listOf(
            row("""{"game":1,"player":1,"market":"pts","flags":["h_over","b_under"]}"""),
            row("""{"game":1,"player":2,"market":"pts","flags":["h_over"],"status":"out"}"""),
            row("""{"game":1,"player":3,"market":"pts","flags":["test","b_under"]}"""),
        ), mapOf("test" to "u"))
        assertTrue(league.partial)
        assertNull(league.gamePicks)
        assertEquals(3, league.props)
        assertEquals(1, league.propPicks)
    }

    @Test fun rawBaseballLineAndFlaggedCopyCountOnlyOnce() {
        val league = AgentSwarmService.summarize(AgentSport.MLB, now, listOf(row("""{"game":3}""")),
            listOf(row("""{"game":3,"market":"full_ml","tier":"watch"}""")),
            listOf(row("""{"game":3,"player":"27","market":"strikeouts"}"""),
                row("""{"game":3,"player":27,"market":"strikeouts","tier":"strong"}""")))
        assertEquals(1, league.props)
        assertEquals(0, league.gamePicks)
        assertEquals(1, league.propPicks)
        assertEquals("Agent Swarm shortlisted 1 pick", SwarmReport(listOf(league)).headline())
    }

    @Test fun reportsMissingSourcesSeparatelyFromZero() {
        val none = SwarmReport(listOf(SwarmLeague(AgentSport.CFB)))
        assertNull(none.games)
        assertNull(none.shortlisted)
        val inactive = AgentSwarmService.summarize(AgentSport.NCAAB, now, listOf(row("""{"game":1}""")),
            listOf(row("""{"game":1,"market":"spread","tier":"watch"}""")), emptyList())
        assertEquals(0, SwarmReport(listOf(inactive)).shortlisted)
    }
}
