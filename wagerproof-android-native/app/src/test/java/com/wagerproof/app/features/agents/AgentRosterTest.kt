package com.wagerproof.app.features.agents

import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentPerformance
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.models.AgentWithPerformance
import com.wagerproof.core.services.AgentDay
import com.wagerproof.core.stores.FollowedAgentsStore
import java.time.LocalDate
import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class AgentRosterTest {
    private val owned = listOf("Hawk", "Edge", "Scout", "Maven", "Hunter").mapIndexed { i, name ->
        AgentWithPerformance(
            Agent(
                id = "id$i", userId = "owner", name = name, createdAt = "",
                preferredSports = listOf(AgentSport.entries[i]),
            ),
        )
    }
    private val following = listOf(
        FollowedAgentsStore.FollowedAgent(
            avatarId = "followed", name = "Hawk Eye", avatarEmoji = "", avatarColor = "#abc123",
            isFavorite = false, preferredSports = listOf(AgentSport.NBA),
        ),
    )

    @Test
    fun mixedPinsAreOrderedCappedAndExcludedFromTheirSections() {
        val ids = listOf("missing", "followed", "id1", "id1", "id0", "id2", "id3", "id4")
        val roster = agentRoster(owned, following, false, null, ids)
        val pinned = roster.featured.map { it.id }
        assertEquals(listOf("followed", "id1", "id0", "id2", "id3", "id4"), pinned)
        assertTrue(roster.rows.isEmpty())
        assertTrue(roster.following.isEmpty())
        assertEquals("followed", movePinned(pinned, "followed", 9).last())
        assertEquals("id3", movePinned(pinned, "id3", -9).first())
        assertEquals(following, agentRoster(owned, following, false, null, emptyList()).following)
        assertEquals("67%", weeklyRate(2, 1))
        assertNull(weeklyRate(0, 0))
        assertEquals("0%", weeklyRate(0, 2))
    }

    @Test
    fun featuredPreservesSortedOrderWithoutDuplicatingRows() {
        for (count in 0..owned.size) {
            val sorted = owned.reversed().take(count)
            val roster = agentRoster(sorted, following, listOnly = false, search = null)
            assertEquals(minOf(3, count), roster.featured.size)
            assertEquals(sorted, roster.featured + roster.rows)
            assertEquals(following, roster.following)
        }
    }

    @Test
    fun listOnlyAndOpenSearchKeepAllRowsAvailableForSwiping() {
        val list = agentRoster(owned, following, listOnly = true, search = null)
        val search = agentRoster(owned, following, listOnly = false, search = " ")
        assertEquals(list, search)
        assertTrue(list.featured.isEmpty())
        assertEquals(owned, list.rows)
    }

    @Test
    fun nameAndSportSearchCoverOwnedAndFollowedAgents() {
        val byName = agentRoster(owned, following, listOnly = false, search = " HAWK ")
        assertEquals(listOf(owned[0]), byName.rows)
        assertEquals(following, byName.following)
        val bySport = agentRoster(owned, following, listOnly = false, search = "nba")
        assertEquals(listOf(owned[2]), bySport.rows)
        assertEquals(following, bySport.following)
        assertTrue(agentRoster(emptyList(), following, listOnly = false, search = "NFL").following.isEmpty())
    }

    @Test
    fun statsExcludePushesFromWinRateAndExplainAbsentDecisions() {
        val row = owned.first()
        assertEquals("No record yet", row.rosterSummary())
        // A run can finish without picking anything, so only an open ticket counts.
        assertEquals("No record yet", row.copy(agent = row.agent.copy(lastGeneratedAt = "2026-06-07T12:00:00Z")).rosterSummary())
        assertEquals("Picks available", row.rosterSummary(latestPick = "2026-06-07T12:00:00Z"))
        val pending = AgentPerformance(row.id, totalPicks = 4, pending = 4)
        assertEquals("No decisions yet", row.copy(performance = pending).rosterSummary())
        val graded = pending.copy(wins = 2, losses = 1, pushes = 1, pending = 0)
        assertEquals("2-1-1", row.copy(performance = graded).rosterSummary())
        assertEquals("Paused", row.copy(agent = row.agent.copy(isActive = false), performance = graded).rosterSummary())
    }

    @Test
    fun summaryReflectsTheSelectedRankingMetric() {
        val row = owned.first().copy(performance = AgentPerformance(
            "id0", totalPicks = 40, wins = 24, losses = 16, netUnits = 4.25, currentStreak = -2,
        ))
        assertEquals("24-16 · +4.25u", row.rosterSummary(AgentSortOption.Units))
        assertEquals("24-16 · L2", row.rosterSummary(AgentSortOption.Streak))
        assertEquals("24-16", row.rosterSummary(AgentSortOption.Newest))
        assertEquals("24-16", row.rosterSummary(AgentSortOption.Streak, showsStreak = false))
    }

    @Test
    fun filtersNarrowTheRosterAndIncludePinnedAgents() {
        val paused = owned[1].copy(agent = owned[1].agent.copy(isActive = false))
        val agents = listOf(owned[0], paused, owned[2])
        fun roster(filter: RosterFilter, search: String? = null) =
            agentRoster(agents, following, false, search, listOf("id0", "id1", "followed"), filter)

        assertEquals(3, roster(RosterFilter.All).featured.size)
        val active = roster(RosterFilter.Active)
        assertTrue(active.featured.isEmpty() && active.following.isEmpty())
        assertEquals(listOf("id0", "id2"), active.rows.map { it.id })
        assertEquals(listOf("id1"), roster(RosterFilter.Paused).rows.map { it.id })
        assertEquals(following, roster(RosterFilter.Following).following)
        assertTrue(roster(RosterFilter.Following).rows.isEmpty())
        assertTrue(roster(RosterFilter.Paused, "hawk").rows.isEmpty())
    }

    @Test
    fun aMissingWeeklyRateSaysWhy() {
        val quiet = AgentPerformance("id0", totalPicks = 3, wins = 2, losses = 1)
        assertEquals("Pending", weeklyStatus(null, "2026-12-24T12:00:00Z", hasForm = true))
        assertEquals("Pending", weeklyStatus(quiet.copy(pending = 1), null, hasForm = true))
        assertEquals("No picks yet", weeklyStatus(AgentPerformance("id0"), null, hasForm = true))
        assertEquals("No trend yet", weeklyStatus(quiet, null, hasForm = false))
        assertEquals("No grades in 7d", weeklyStatus(quiet, null, hasForm = true))
    }

    @Test
    fun sparklineNeedsDecisionsAndOffsetsWinsAgainstLossesInOrder() {
        assertTrue(agentCloses(List(7) { AgentDay() }).isEmpty())
        val week = listOf(AgentDay(1, 1), AgentDay(2), AgentDay(0, 3), AgentDay(), AgentDay(2), AgentDay(), AgentDay(1))
        assertEquals(listOf(0, 0, 2, -1, -1, 1, 1, 2), agentCloses(week))
        assertEquals(listOf(0, 0), agentCloses(listOf(AgentDay(1, 1))))
    }

    @Test
    fun lastActivityRespectsLocalMidnightAndMissingDates() {
        val zone = ZoneId.of("America/Chicago")
        val today = LocalDate.of(2026, 10, 6)
        assertEquals("Yesterday", activityLabel("2026-10-06T01:00:00.123+00:00", zone, today))
        assertNull(activityLabel("unknown", zone, today))
    }
}
