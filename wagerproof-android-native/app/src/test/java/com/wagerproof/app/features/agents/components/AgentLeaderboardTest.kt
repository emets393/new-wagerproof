package com.wagerproof.app.features.agents.components

import com.wagerproof.core.models.AgentLeaderboardEntry
import com.wagerproof.core.models.AgentSport
import kotlin.test.Test
import kotlin.test.assertEquals

class AgentLeaderboardTest {
    @Test
    fun searchKeepsEachAgentsPlaceOnTheFullBoard() {
        val board = listOf("Hawk" to AgentSport.NFL, "Edge" to AgentSport.NBA, "Night Hawk" to AgentSport.MLB)
            .mapIndexed { i, (name, sport) -> AgentLeaderboardEntry("id$i", name, userId = "owner", preferredSports = listOf(sport)) }
        assertEquals(listOf(1, 2, 3), rankedEntries(board, "  ").map { it.first })
        assertEquals(listOf(1, 3), rankedEntries(board, " HAWK ").map { it.first })
        assertEquals(listOf(2), rankedEntries(board, "nba").map { it.first })
        assertEquals(emptyList(), rankedEntries(board, "zzz"))
    }
}
