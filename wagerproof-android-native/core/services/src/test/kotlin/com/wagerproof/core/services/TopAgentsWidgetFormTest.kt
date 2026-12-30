package com.wagerproof.core.services

import com.wagerproof.core.models.TopAgentWidgetData
import com.wagerproof.core.models.serialization.WagerproofJson
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class TopAgentsWidgetFormTest {
    @Test
    fun noDecisionsMeansNoChart() {
        assertEquals(emptyList(), weeklyAgentCloses(List(7) { AgentDay() }))
    }

    @Test
    fun dailyClosesStartAtZeroAndCarryThroughDaysWithoutDecisions() {
        val days = listOf(AgentDay(2, 0), AgentDay(), AgentDay(0, 3), AgentDay(2, 1))
        assertEquals(listOf(0, 2, 2, -1, 0), weeklyAgentCloses(days))
    }

    @Test
    fun tiedDaysStillHaveRealObservations() {
        assertEquals(listOf(0, 0, 0), weeklyAgentCloses(listOf(AgentDay(), AgentDay(1, 1))))
    }

    // --- Payload contract ---------------------------------------------------

    @Test
    fun legacyPayloadWithoutTheNewFieldsStillDecodes() {
        // Widgets already on home screens hold pre-AND-036 JSON; a required
        // field here would leave those users with a permanently empty tile.
        val decoded = WagerproofJson.decodeFromString(
            TopAgentWidgetData.serializer(),
            """
            {"agentId":"a1","agentName":"Sharp Sam","agentEmoji":"🤖","agentColor":"#22C55E",
             "isFavorite":false,"netUnits":3.5,"currentStreak":2,"record":"5-2","picks":[]}
            """.trimIndent(),
        )
        assertEquals(0, decoded.bestStreak)
        assertTrue(decoded.form.isEmpty())
        // No stored sprite → the stable hash of the id, same rule as Agent.spriteIndex.
        assertEquals(com.wagerproof.core.models.AgentSpriteIndex.forSeed("a1"), decoded.resolvedSpriteIndex)
    }

    @Test
    fun storedSpriteWinsAndOutOfRangeValuesFallBackToTheHash() {
        val base = TopAgentWidgetData(
            agentId = "a1",
            agentName = "Sharp Sam",
            agentEmoji = "🤖",
            agentColor = "#22C55E",
            isFavorite = false,
            netUnits = 0.0,
            currentStreak = 0,
            record = "0-0",
        )
        assertEquals(5, base.copy(spriteIndex = 5).resolvedSpriteIndex)
        val hashed = com.wagerproof.core.models.AgentSpriteIndex.forSeed("a1")
        assertEquals(hashed, base.copy(spriteIndex = 99).resolvedSpriteIndex)
        assertEquals(hashed, base.copy(spriteIndex = -1).resolvedSpriteIndex)
    }
}
