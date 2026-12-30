package com.wagerproof.app.features.gamewidgets

import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.models.TopAgentPickFeedRow
import kotlin.test.Test
import kotlin.test.assertEquals

class MatchupAgentPicksTest {
    private fun row(
        id: String, agent: String, rank: Int?, game: String = "g1", result: AgentPick.PickResultStatus = AgentPick.PickResultStatus.PENDING,
    ) = TopAgentPickFeedRow(
        id = id, avatarId = agent, gameId = game, sport = AgentSport.NFL, pickSelection = "BUF -3", createdAt = "", agentRank = rank, result = result,
    )

    @Test
    fun `keeps open picks on this game, grouped by agent in rank order`() {
        val groups = matchupAgentPicks(
            listOf(
                row("1", "b", 4), row("2", "a", 1), row("3", "b", 4), row("3", "b", 4), row("4", "a", 1, game = "g2"),
                row("5", "a", 1, result = AgentPick.PickResultStatus.WON),
            ),
            "nfl", "g1",
        )
        assertEquals(listOf(listOf("2"), listOf("1", "3")), groups.map { group -> group.map { it.id } })
    }
}
