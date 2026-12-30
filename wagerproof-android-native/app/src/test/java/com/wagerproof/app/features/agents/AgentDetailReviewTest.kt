package com.wagerproof.app.features.agents

import com.wagerproof.app.features.agents.components.PerformanceSpan
import com.wagerproof.app.features.agents.components.PickSort
import com.wagerproof.app.features.agents.components.performanceBySport
import com.wagerproof.app.features.agents.components.unitTicks
import com.wagerproof.app.features.agents.sheets.AgentShareDesign
import com.wagerproof.app.features.agents.sheets.AgentSharePreview
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPerformance
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentPick.PickResultStatus
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.stores.AgentDetailStore.DailyReviewState
import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The owner page's review state, and the numbers the Performance tab and share cards show. */
class AgentDetailReviewTest {
    private val agentId = "0F8FAD5B-D9CB-469F-A165-70867728950E"
    private val slate = AgentDay(ZoneId.of("America/New_York")) { Instant.parse("2026-12-24T18:00:00Z") }

    private fun pick(id: String, date: String, result: PickResultStatus = PickResultStatus.WON, units: Double = 1.0,
        owner: String = agentId, sport: AgentSport = AgentSport.NFL, odds: String = "+100") = AgentBetItem.Pick(
        AgentPick(id, owner, "g-$id", sport, "Buffalo Bills @ Kansas City Chiefs", date, "spread", "Bills +2.5", odds, units, 3,
            result = result, createdAt = "${date}T14:00:00Z"),
    )

    private fun result(live: Set<String> = setOf("a"), before: Set<String> = setOf("a"), run: String? = "r1", runBefore: String? = "r1",
        passed: Boolean = false, owner: Boolean = true, running: Boolean = false, timedOut: Boolean = false, error: String? = null) =
        ReviewResult.of(live, before, run, runBefore, passed, owner, running, timedOut, error)

    // Reviews

    @Test fun onlyTicketsAddedByTheRunAreNew() {
        val added = result(live = setOf("a", "b"), run = "r2")
        assertEquals(setOf("b"), added.fresh)
        assertNull(added.outcome)
        assertNull(added.note)
        assertEquals(ReviewOutcome.Passed, result(run = "r2").outcome)
    }

    @Test fun aFailedWeeklyCheckDoesNotHideTheDailyResult() {
        val picks = result(live = setOf("a", "b"), run = "r2", error = "Weekly limit.")
        assertEquals(setOf("b"), picks.fresh)
        assertNull(picks.outcome)
        assertEquals("The weekly parlay check didn’t finish. Weekly limit.", picks.note)
        assertEquals(ReviewOutcome.Passed, result(run = "r2", passed = true, error = "Weekly limit.").outcome)
    }

    @Test fun failuresAndSlowRunsAreNotPasses() {
        assertEquals(ReviewOutcome.Failed, result(error = "Stopped").outcome)
        assertEquals(ReviewOutcome.Delayed, result(timedOut = true, error = "Slow").outcome)
        assertEquals(ReviewOutcome.Delayed, result(running = true).outcome)
        // An automatic run without a record has nothing to say.
        assertNull(result(owner = false).outcome)
        assertEquals(ReviewOutcome.Passed, result(owner = false, passed = true).outcome)
    }

    @Test fun reviewModeFollowsTheRunThenTheOutcomeThenTheStore() {
        fun mode(state: DailyReviewState, outcome: ReviewOutcome? = null, generating: Boolean = false) =
            ownerReviewMode(generating, state, outcome, canReview = true, weakSlate = true)
        assertEquals(AgentReviewMode.Reviewing, mode(DailyReviewState.Tickets, ReviewOutcome.Failed, generating = true))
        assertEquals(AgentReviewMode.Failed, mode(DailyReviewState.Ready, ReviewOutcome.Failed))
        assertEquals(AgentReviewMode.Reviewing, mode(DailyReviewState.Running, ReviewOutcome.Passed))
        assertEquals(AgentReviewMode.Delayed, mode(DailyReviewState.Running, ReviewOutcome.Delayed))
        assertEquals(AgentReviewMode.Passed(weakSlate = true), mode(DailyReviewState.Passed))
        assertEquals(AgentReviewMode.Tickets, mode(DailyReviewState.Tickets))
        assertEquals(AgentReviewMode.Ready(true), mode(DailyReviewState.Ready))
        assertEquals(AgentReviewMode.Unavailable, mode(DailyReviewState.Unavailable))
    }

    // Performance

    @Test fun sevenDaysIncludesToday() {
        val items = listOf(pick("in", "2026-12-18"), pick("out", "2026-12-17"), pick("month", "2026-11-25"), pick("old", "2026-11-24"))
        assertEquals(listOf("in"), PerformanceSpan.Week.of(items, slate).map { it.id.removePrefix("pick_") })
        assertEquals(listOf("in", "out", "month"), PerformanceSpan.Month.of(items, slate).map { it.id.removePrefix("pick_") })
        assertEquals(4, PerformanceSpan.All.of(items, slate).size)
    }

    @Test fun preferredSportsComeFirst() {
        val items = listOf(pick("a", "2026-12-20"), pick("b", "2026-12-20", sport = AgentSport.MLB), pick("c", "2026-12-21"))
        val groups = performanceBySport(items, listOf(AgentSport.MLB, AgentSport.NBA))
        assertEquals(listOf(AgentSport.MLB, AgentSport.NFL), groups.map { it.first })
        assertEquals(listOf(1, 2), groups.map { it.second.size })
    }

    @Test fun axisAlwaysIncludesZero() {
        assertEquals(listOf(0.0), unitTicks(0.0, 0.0))
        for ((low, high) in listOf(-3.2 to 8.4, 1.0 to 1.4, -120.0 to -40.0, -0.01 to 0.02)) {
            val ticks = unitTicks(low, high)
            assertTrue("$ticks", 0.0 in ticks && ticks.size in 2..6)
            assertTrue("$ticks", ticks.first() <= low + 1e-9 && ticks.last() >= minOf(high, 0.0) - 1e-9 && ticks.last() + 1e-9 >= high)
        }
    }

    @Test fun historySorts() {
        val items = listOf(pick("a", "2026-12-20", units = 1.0), pick("b", "2026-12-22", units = .5), pick("c", "2026-12-21", units = 3.0))
        assertEquals(listOf("b", "c", "a"), PickSort.Newest.sort(items).map { it.id.removePrefix("pick_") })
        assertEquals(listOf("a", "c", "b"), PickSort.Oldest.sort(items).map { it.id.removePrefix("pick_") })
        assertEquals(listOf("c", "a", "b"), PickSort.Units.sort(items).map { it.id.removePrefix("pick_") })
    }

    // Sharing

    private fun agent(public: Boolean) = Agent(id = agentId, userId = "u", name = "Ace", preferredSports = listOf(AgentSport.NFL),
        isPublic = public, createdAt = "2026-12-01T12:00:00Z")

    @Test fun privateAgentsShareNoLink() {
        assertNull(AgentSharePreview.of(agent(false), null, emptyList(), slate).profileUrl)
        assertEquals("https://wagerproof.bet/agents?selected=${agentId.lowercase()}",
            AgentSharePreview.of(agent(true), null, emptyList(), slate).profileUrl)
    }

    @Test fun lockedResultsLeaveOnlyThePortrait() {
        assertEquals(listOf(AgentShareDesign.Portrait), AgentSharePreview.of(agent(true), null, emptyList(), slate).designs)
        // Another agent's cached numbers never reach the card.
        val other = AgentPerformance(avatarId = "someone-else", wins = 4, losses = 1, netUnits = 3.0)
        assertEquals(listOf(AgentShareDesign.Portrait),
            AgentSharePreview.of(agent(true), other, listOf(pick("x", "2026-12-23", owner = "someone-else")), slate).designs)
    }

    @Test fun shareCardsSpeakTheirTotals() {
        val stats = AgentPerformance(avatarId = agentId, wins = 7, losses = 3, netUnits = 4.25, currentStreak = 2,
            lastCalculatedAt = "2026-12-24T12:00:00Z")
        val preview = AgentSharePreview.of(agent(true), stats, emptyList(), slate)
        val spoken = preview.spoken(preview.designs.first())
        assertTrue(spoken, "Net units +4.25u" in spoken && "Win rate 70.0%" in spoken)
    }

    @Test fun theWeekHoldsItsTotalOnQuietDays() {
        val week = AgentSharePreview.week(agentId, listOf(
            pick("a", "2026-12-18"), pick("b", "2026-12-21", PickResultStatus.LOST, units = 2.0),
            pick("open", "2026-12-24", PickResultStatus.PENDING), pick("old", "2026-12-17"),
        ), slate)!!
        assertEquals(listOf(0.0, 1.0, 1.0, 1.0, -1.0, -1.0, -1.0, -1.0), week.curve)
        assertEquals(2, week.graded)
        assertEquals("1–1", week.record)
        assertEquals("Dec 18 – Dec 24", week.period)
        assertFalse(week.net > 0)
    }
}
