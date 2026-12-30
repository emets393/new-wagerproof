package com.wagerproof.core.models

import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** Same cases as iOS `AgentPerformanceHighlightTests`. */
class AgentPerformanceHighlightTest {
    private val now = Instant.ofEpochSecond(1_800_000_000)
    private val won = AgentPick.PickResultStatus.WON
    private val lost = AgentPick.PickResultStatus.LOST

    private fun pick(
        id: Int, date: String, result: AgentPick.PickResultStatus = won, odds: String? = "+100",
        sport: AgentSport = AgentSport.NBA,
    ): AgentBetItem = AgentBetItem.Pick(
        AgentPick(
            id = "$id", avatarId = "a", gameId = "g", sport = sport, gameDate = date, betType = "spread",
            pickSelection = "BOS", odds = odds, units = 1.0, result = result, createdAt = "%03d".format(id),
        ),
    )

    @Test
    fun rollingWeekCountsCalendarDaysAcrossDstAndDropsOutsideLosses() {
        val items = listOf(
            pick(1, "2026-03-04", lost), pick(2, "2026-03-05"), pick(3, "2026-03-07"), pick(4, "2026-03-08", lost),
            pick(5, "2026-03-09", odds = "+150"), pick(6, "2026-03-11"), pick(7, "2026-03-12", lost),
        )
        val runs = AgentPerformanceHighlight.history(items.reversed(), now = now)
        val week = runs.first { it.kind == AgentPerformanceHighlight.Kind.WEEK }
        assertEquals("2026-03-05" to "2026-03-11", week.start to week.end)
        assertEquals(items.subList(1, 6).map { it.id }, week.items.map { it.id })
        assertEquals(3.5, week.items.sumOf { it.netUnitsContribution })
        assertFalse(runs.any { it.kind == AgentPerformanceHighlight.Kind.MONTH })
    }

    @Test
    fun monthNeedsFullHistoryAndDecisionsOnMultipleDays() {
        val month = AgentPerformanceHighlight.Kind.MONTH
        val items = (1..12).map { pick(it, "2026-01-%02d".format(it)) }
        assertFalse(AgentPerformanceHighlight.history(items, now = now).any { it.kind == month })
        val found = AgentPerformanceHighlight.history(items + pick(13, "2026-01-31", lost), now = now).first { it.kind == month }
        assertEquals("2026-01-01" to "2026-01-30", found.start to found.end)
        assertEquals(12, found.items.size)

        val sparse = (1..12).map { pick(it, "2026-01-01") } + pick(13, "2026-01-31", lost)
        assertTrue(AgentPerformanceHighlight.history(sparse, now = now).all { it.kind == AgentPerformanceHighlight.Kind.STREAK })
    }

    @Test
    fun streakUsesOnlyMatchingTicketsAndIncludesInterveningPushes() {
        val items = listOf(
            pick(1, "2026-04-01", lost), pick(2, "2026-04-01"), pick(3, "2026-04-01", AgentPick.PickResultStatus.PUSH),
            pick(4, "2026-04-02", AgentPick.PickResultStatus.PENDING), pick(5, "2026-04-02", lost, sport = AgentSport.NFL),
            pick(6, "2026-04-02"), pick(7, "2026-04-02"), pick(8, "2026-04-02", lost),
        )
        assertTrue(AgentPerformanceHighlight.history(items, now = now).isEmpty())
        val streak = AgentPerformanceHighlight.history(items + items[1], sport = AgentSport.NBA, now = now).first()
        assertEquals(AgentPerformanceHighlight.Kind.STREAK, streak.kind)
        assertEquals(listOf("pick_2", "pick_3", "pick_6", "pick_7"), streak.items.map { it.id })
        assertEquals("2026-04-01" to "2026-04-02", streak.start to streak.end)
    }

    @Test
    fun multiSportParlayIsOneTicketAtSettledPrice() {
        val parlay = AgentParlay(
            id = "1", avatarId = "a", legsCount = 3, combinedOdds = "+500", result = won, targetDate = "2026-01-03",
            aiAuditPayload = buildJsonObject { put("settled_decimal", 2.5) },
        )
        val items = listOf(pick(1, "2026-01-01"), pick(2, "2026-01-02"), AgentBetItem.Parlay(parlay))
        assertTrue(AgentPerformanceHighlight.history(items, sport = AgentSport.NBA, now = now).isEmpty())
        val streak = AgentPerformanceHighlight.history(items, now = now).first()
        assertEquals(3, streak.items.size)
        assertEquals(3.5, streak.items.sumOf { it.netUnitsContribution })
    }

    @Test
    fun noHighlightForFallbackPayoutsMalformedDatesOrLosingWindows() {
        val start = listOf(pick(1, "2026-01-01"), pick(2, "2026-01-02"))
        for (item in listOf(pick(3, "2026-01-03", odds = null), pick(3, "2026-02-30"), pick(3, "2099-12-31"))) {
            assertTrue(AgentPerformanceHighlight.history(start + item, now = now).isEmpty())
        }
        val losses = (3..7).map { pick(it, "2026-01-0$it", lost) }
        assertTrue(AgentPerformanceHighlight.history(start + losses, now = now).isEmpty())
    }
}
