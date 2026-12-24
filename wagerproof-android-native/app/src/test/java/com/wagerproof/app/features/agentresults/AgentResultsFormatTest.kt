package com.wagerproof.app.features.agentresults

import com.wagerproof.core.models.AgentPick.PickResultStatus
import com.wagerproof.core.models.AgentResultsRecap
import com.wagerproof.core.models.AgentSettledTicket
import java.time.ZoneOffset
import kotlin.test.Test
import kotlin.test.assertEquals

class AgentResultsFormatTest {
    @Test
    fun `units show a sign and a real minus`() {
        assertEquals("+1.25u", AgentResultsFormat.units(1.25))
        assertEquals("−0.91u", AgentResultsFormat.units(-0.909))
        assertEquals("0.00u", AgentResultsFormat.units(-0.004))
        assertEquals("0.00u", AgentResultsFormat.units(0.0))
    }

    @Test
    fun `stakes drop an empty decimal`() {
        assertEquals("1u", AgentResultsFormat.stake(1.0))
        assertEquals("1.5u", AgentResultsFormat.stake(1.5))
    }

    @Test
    fun `counts agree with their noun`() {
        assertEquals("1 result", AgentResultsFormat.count(1, "result"))
        assertEquals("2 results", AgentResultsFormat.count(2, "result"))
        assertEquals("1", AgentResultsFormat.day(0, ZoneOffset.UTC).substringAfter(' '))
    }

    @Test
    fun `a correction says what changed`() {
        fun correction(before: PickResultStatus, after: PickResultStatus) = AgentResultsRecap.Correction(
            AgentSettledTicket.of(
                kind = AgentSettledTicket.Kind.PICK, ticketID = "t", agentID = "a", selection = "LAL -3", matchup = "", sport = "nba",
                day = "2026-12-20", odds = "-110", stake = 1.0, result = after, actualResult = null, gradedAt = 0, legs = emptyList(),
            ),
            before, 1.0,
        )
        assertEquals("Max · Changed from push to won", AgentResultsFormat.correction(correction(PickResultStatus.PUSH, PickResultStatus.WON), "Max"))
        assertEquals("Units changed from +1.00u", AgentResultsFormat.correction(correction(PickResultStatus.WON, PickResultStatus.WON), null))
    }
}
