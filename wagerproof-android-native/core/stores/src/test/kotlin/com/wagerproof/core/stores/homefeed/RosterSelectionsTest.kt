package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.AgentParlay
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.serialization.WagerproofJson
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals

/** Same cases as iOS `RosterSelectionsTests`, plus the parlays and reasons around them. */
class RosterSelectionsTest {
    // 9 PM Eastern on the 24th: already the next day in UTC.
    private val now = Instant.parse("2026-12-25T02:00:00Z")

    private fun pick(
        id: String, owner: String = "ABC", date: String = "2026-12-24",
        result: AgentPick.PickResultStatus = AgentPick.PickResultStatus.PENDING,
    ) = AgentPick(id = id, avatarId = owner, gameId = "test", gameDate = date, result = result, createdAt = "2026-12-24T10:0$id:00Z")

    @Test
    fun onlyCurrentPendingTicketsAreGroupedByOwner() {
        val result = RosterSelections(
            picks = listOf(
                pick("1"), pick("2", owner = "abc"), pick("2"), pick("3", date = "2026-12-23"),
                pick("4", result = AgentPick.PickResultStatus.LOST), pick("5", owner = "DEF"), pick("6", date = "2026-12-27"),
            ),
            parlays = emptyList(), now = now,
        )
        assertEquals(listOf("pick_2", "pick_1", "pick_6"), result.byAgent["abc"]?.map { it.id })
        assertEquals(1, result.byAgent["def"]?.size)
        assertEquals("2026-12-24T10:06:00Z", result.latest["abc"])
    }

    @Test
    fun parlaysJoinTheSameRailWithoutCollidingWithPicks() {
        val parlay = AgentParlay(id = "1", avatarId = "abc", targetDate = "2026-12-24", createdAt = "2026-12-24T11:00:00Z")
        val result = RosterSelections(listOf(pick("1")), listOf(parlay, parlay), now)
        assertEquals(listOf("parlay_1", "pick_1"), result.byAgent["abc"]?.map { it.id })
        assertEquals("2026-12-24T11:00:00Z", result.latest["abc"])
    }

    @Test
    fun reasonsPreferMeasuredFactsAndSkipRepeatsOfThem() {
        val trace = WagerproofJson.parseToJsonElement(
            """{"leaned_metrics":[{"metric_key":"model_spread_edge","metric_value":"+4.5 pts"},
               {"metric_key":"unknown","metric_value":"12"},{"metric_key":"home_ats_record","metric_value":"none"}]}""",
        )
        val lines = rosterReasons(listOf("Edge of +4.5 pts on the model", "Form", "Rest: three days off", "Bench has been much deeper"), "", trace)
        assertEquals(
            listOf(
                HomePick.Reason("Model spread edge", "+4.5 pts"), HomePick.Reason("Rest", "three days off"),
                HomePick.Reason("Why", "Bench has been much deeper"),
            ),
            lines,
        )
        assertEquals(listOf(HomePick.Reason("Why", "Home side is rested")), rosterReasons(null, "\nHome side is rested. More text.", null))
        assertEquals(emptyList(), rosterReasons(listOf("Form"), "", null))
    }
}
