package com.wagerproof.app.features.agents

import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentGenerationRunSummary
import com.wagerproof.core.models.AgentParlay
import com.wagerproof.core.models.AgentParlayScope
import com.wagerproof.core.models.AgentPersonalityParams
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentPick.PickResultStatus
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.stores.AgentActivityRun
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.ZoneId

class AgentProfileModelTest {
    /** 9:30 PM in New York on Dec 24, already Dec 25 in UTC. */
    private val now = Instant.parse("2026-12-25T02:30:00Z")
    private val slate = AgentDay(ZoneId.of("America/New_York")) { now }
    private val utc = AgentDay(ZoneId.of("UTC")) { now }

    private fun agent(risk: Int = 3, sports: List<AgentSport> = listOf(AgentSport.NFL, AgentSport.NBA), active: Boolean = true,
        created: String = "2026-12-01T12:00:00Z", params: AgentPersonalityParams.() -> Unit = {}) = Agent(
        id = "a", userId = "u", name = "Ace", preferredSports = sports, isActive = active, createdAt = created,
        personalityParams = AgentPersonalityParams().apply { riskTolerance = risk; params() },
    )

    private fun pick(id: String, date: String = "2026-12-24", result: PickResultStatus = PickResultStatus.PENDING,
        bet: String = "spread", selection: String = "Bills +2.5", created: String = "${date}T14:00:00Z",
        graded: String? = null, confidence: Int = 3, units: Double = 1.0, sport: AgentSport = AgentSport.NFL) = AgentBetItem.Pick(
        AgentPick(id, "a", "g-$id", sport, "Buffalo Bills @ Kansas City Chiefs", date, bet, selection, "-110", units, confidence,
            result = result, gradedAt = graded, createdAt = created),
    )

    private fun parlay(id: String, date: String = "2026-12-24", weekly: Boolean = false, created: String = "${date}T14:00:00Z") =
        AgentBetItem.Parlay(AgentParlay(id, "a", legsCount = 2, targetDate = date, createdAt = created,
            scope = if (weekly) AgentParlayScope.WEEKLY else AgentParlayScope.DAILY))

    private fun run(id: String, start: String, end: String? = null, status: String = "succeeded", type: String = "manual",
        picks: Int? = null, weekly: Boolean = false, appOpen: Boolean = false) =
        AgentActivityRun(id, start, end, status, type, picksGenerated = picks, isWeekly = weekly, startedOnAppOpen = appOpen)

    private fun events(items: List<AgentBetItem> = emptyList(), runs: List<AgentActivityRun> = emptyList(),
        latest: AgentGenerationRunSummary? = null, owner: Boolean = true) =
        AgentActivityEvent.build(items, runs, latest, agent(), owner, now, utc)

    // Days

    @Test fun slateDayStaysEasternAfterUtcMidnight() {
        assertEquals("2026-12-24", slate.today)
        assertEquals("2026-12-25", utc.today)
        assertEquals("Today", slate.label("2026-12-24"))
        assertEquals("Yesterday", slate.label("2026-12-23"))
        assertEquals("Tomorrow", slate.label("2026-12-25"))
        assertEquals("Sun, Dec 20", slate.label("2026-12-20"))
        assertEquals("Wed, Dec 24, 2025", slate.label("2025-12-24"))
        assertEquals("someday", slate.label("someday"))
        assertEquals("Dec 20", slate.dated("2026-12-20"))
        assertEquals("Dec 24, 2025", slate.dated("2025-12-24"))
    }

    @Test fun parsesEveryPostgresTimestampShape() {
        val expected = Instant.parse("2026-12-24T14:00:05Z")
        for (raw in listOf("2026-12-24T14:00:05Z", "2026-12-24T14:00:05.1Z", "2026-12-24 14:00:05.123456+00",
            "2026-12-24T14:00:05.123+00:00", "2026-12-24T09:00:05-05:00")) assertEquals(raw, expected, AgentDay.instant(raw))
        for (raw in listOf(null, "", "2026-12-24", "nope")) assertNull(AgentDay.instant(raw))
    }

    // Tallies

    @Test fun unitsNeverShowNegativeZero() {
        assertEquals("0.00u", AgentTally.units(-0.004))
        assertEquals("+1.23u", AgentTally.units(1.234))
        assertEquals("−0.50u", AgentTally.units(-0.5))
        assertEquals("0.00u", AgentTally.units(Double.NaN))
    }

    @Test fun pushReturnsItsStake() {
        val tally = AgentTally(listOf(pick("1", result = PickResultStatus.WON, units = 2.0), pick("2", result = PickResultStatus.LOST),
            pick("3", result = PickResultStatus.PUSH), pick("4")))
        assertEquals("1–1–1", tally.record)
        assertEquals(3.0, tally.risked, 0.0)
        assertEquals(1, tally.pending)
        assertEquals(0.5, tally.winShare!!, 0.0)
        assertNull(AgentTally(listOf(pick("5", result = PickResultStatus.PUSH))).winShare)
    }

    @Test fun aTicketLoadedTwiceCountsOnceAndTheFreshCopyWins() {
        val rows = AgentTally.unique(listOf(pick("1", result = PickResultStatus.WON), pick("1"), pick("2"), parlay("1")), setOf("pick_2"))
        assertEquals(listOf("pick_1", "parlay_1"), rows.map { it.id })
        assertEquals(PickResultStatus.WON, rows.first().result)
    }

    @Test fun marketsSplitTeamTotalsFromTotals() {
        fun market(bet: String) = AgentMarket.of(pick("x", bet = bet))
        assertEquals(AgentMarket.TeamTotal, market("team_total"))
        assertEquals(AgentMarket.Total, market("total"))
        assertEquals(AgentMarket.Moneyline, market("ML"))
        assertEquals(AgentMarket.Spread, market("run_line"))
        assertEquals(AgentMarket.Prop, market("player_prop"))
        assertEquals(AgentMarket.Other, market("futures"))
        assertEquals("1 spread, 2 totals", AgentMarket.breakdown(listOf(pick("1"), pick("2", bet = "total"), pick("3", bet = "total"), parlay("p"))))
        assertNull(AgentMarket.breakdown(listOf(parlay("p"))))
    }

    // Seven day feed

    @Test fun weekCoversSixEarlierDaysAndSkipsLiveTickets() {
        val live = pick("live", date = "2026-12-23")
        val days = agentPastDays(listOf(live, pick("old", "2026-12-18"), pick("older", "2026-12-17")), setOf(live.id), null, slate)
        assertEquals(listOf("2026-12-23", "2026-12-22", "2026-12-21", "2026-12-20", "2026-12-19", "2026-12-18"), days.map { it.key })
        assertEquals("No picks", days.first().summary)
        assertEquals("1 pending", days.last().summary)
    }

    @Test fun quietDaysBeforeTheAgentExistedAreHidden() {
        val days = agentPastDays(listOf(pick("early", "2026-12-19", PickResultStatus.WON)), emptySet(), "2026-12-23T01:00:00Z", slate)
        // Created 8 PM Eastern on the 22nd. A ticket from before that still shows.
        assertEquals(listOf("2026-12-23", "2026-12-22", "2026-12-19"), days.map { it.key })
        assertNull(days.last().summary)
    }

    @Test fun weekTotalLeavesOutLaterDays() {
        val live = listOf(pick("t", result = PickResultStatus.WON), pick("f", "2026-12-27", PickResultStatus.WON))
        assertEquals("1–0", agentWeekTally(live, emptyList(), slate.today).record)
    }

    @Test fun rowsNameOnlyADifferentDay() {
        assertNull(ticketDate(pick("1"), "2026-12-24", false, slate))
        assertEquals("Tomorrow", ticketDate(pick("1", "2026-12-25"), "2026-12-24", false, slate))
        assertEquals("Through Sun, Dec 27", ticketDate(parlay("w", "2026-12-27", weekly = true), "2026-12-24", false, slate))
        assertEquals("Sun, Dec 27", ticketDate(parlay("w", "2026-12-27", weekly = true), null, true, slate))
    }

    // Activity

    @Test fun aRunClaimsTheTicketsItWrote() {
        val rows = events(
            listOf(pick("1", created = "2026-12-24T14:01:00Z"), parlay("p", created = "2026-12-24T14:01:01Z"),
                parlay("w", weekly = true, created = "2026-12-24T14:01:02Z")),
            listOf(run("r", "2026-12-24T14:00:00Z", "2026-12-24T14:01:00Z", picks = 2)),
        )
        assertEquals(listOf("1 parlay published", "1 pick, 1 parlay published", "Manual check started", "Agent created"), rows.map { it.title })
        assertEquals("1 spread", rows[1].detail)
    }

    @Test fun aDeletedTicketKeepsTheRunTotalWithoutAPartialBreakdown() {
        val rows = events(listOf(pick("1", created = "2026-12-24T14:01:00Z")),
            listOf(run("r", "2026-12-24T14:00:00Z", "2026-12-24T14:01:00Z", picks = 3)))
        assertEquals("3 picks published", rows.first().title)
        assertNull(rows.first().detail)
    }

    @Test fun liveRunsExpireAfterTwelveMinutes() {
        val live = events(runs = listOf(run("r", "2026-12-25T02:25:00Z", status = "queued", type = "auto")))
        assertEquals(listOf("Automatic check started", "Agent created"), live.map { it.title })
        assertEquals("Waiting to start", live.first().detail)
        val stale = events(runs = listOf(run("r", "2026-12-25T02:00:00Z", status = "processing", appOpen = true)))
        assertEquals("App-open check started", stale.first().title)
        assertEquals("No result was recorded.", stale.first().detail)
        val failed = events(runs = listOf(run("r", "2026-12-25T02:00:00Z", status = "failed_retryable")))
        assertEquals("Check didn’t finish", failed.first().title)
    }

    @Test fun followersSeeOutcomesOnly() {
        val latest = AgentGenerationRunSummary("r", completedAt = "2026-12-24T14:00:00Z", generationType = "manual", weakSlate = true)
        val rows = events(runs = listOf(run("private", "2026-12-24T10:00:00Z", status = "failed_terminal")), latest = latest, owner = false)
        assertEquals(listOf("No new picks", "Agent created"), rows.map { it.title })
        assertEquals("The slate was too weak to pick from.", rows.first().detail)
    }

    @Test fun gradesClusterWithinAnHour() {
        val rows = events(listOf(
            pick("1", result = PickResultStatus.WON, graded = "2026-12-24T03:00:00Z"),
            pick("2", result = PickResultStatus.LOST, graded = "2026-12-24T03:30:00Z"),
            pick("3", result = PickResultStatus.PUSH, graded = "2026-12-24T05:00:00Z"),
        )).filter { it.title.endsWith("graded") }
        assertEquals(listOf("1 pick graded", "2 picks graded"), rows.map { it.title })
        assertEquals("1 push · 0.00u", rows[0].detail)
        assertTrue(rows[1].detail!!.startsWith("1 win, 1 loss · −"))
    }

    @Test fun daysNotYetCoveredByTheLedgerStayHidden() {
        val partial = AgentTimelineDays.of(7, "2026-12-20", "2026-01-01T00:00:00Z", "2026-12-22", utc)
        assertEquals(listOf("2026-12-25", "2026-12-24", "2026-12-23"), partial.keys)
        assertTrue(partial.hasOlder)
        val complete = AgentTimelineDays.of(7, "2026-12-24", "2026-12-23T00:00:00Z", null, utc)
        assertEquals(3, complete.keys.size)
        assertFalse(complete.hasOlder)
    }

    // Voice

    @Test fun riskSetsToneNotFacts() {
        val mode = AgentReviewMode.Ready(canReview = true)
        assertEquals("Ready for review.", agentProfileMessage(agent(1), mode, emptyList())!!.update)
        assertEquals("Ready to check the board.", agentProfileMessage(agent(3), mode, emptyList())!!.update)
        assertEquals("Let me at that board.", agentProfileMessage(agent(5), mode, emptyList())!!.update)
        assertNull(agentProfileMessage(agent(), AgentReviewMode.Ready(canReview = false), emptyList()))
        assertNull(agentProfileMessage(agent(), AgentReviewMode.Loading, emptyList()))
    }

    @Test fun pausedLeadsUnlessAReviewIsRunning() {
        val paused = agent(active = false)
        assertEquals("I’m paused.", agentProfileMessage(paused, AgentReviewMode.Tickets, listOf(pick("1")))!!.update)
        assertEquals("I’m checking the board.", agentProfileMessage(paused, AgentReviewMode.Reviewing, emptyList())!!.update)
    }

    @Test fun quotesOnlyAShortPendingPickWithHighConfidence() {
        fun line(vararg tickets: AgentBetItem) = agentProfileMessage(agent(), AgentReviewMode.Tickets, tickets.toList())?.update
        assertEquals("I rated Bills +2.5 4/5.", line(pick("1"), pick("2", confidence = 4)))
        assertEquals("I have 1 open NFL ticket.", line(pick("1", confidence = 5, selection = "A very long player prop selection name")))
        assertEquals("I have 2 open tickets.", line(pick("1"), pick("2", sport = AgentSport.NBA)))
        assertEquals("My tickets have settled.", line(pick("1", result = PickResultStatus.WON, confidence = 5)))
        assertNull(line())
    }

    @Test fun tappingCyclesUpdateTipSetup() {
        val message = assertNotNullAnd(agentProfileMessage(agent(sports = listOf(AgentSport.MLB)), AgentReviewMode.Reviewed, emptyList()))
        assertEquals("I’m focused on the MLB board.", message.setup)
        val tip = message.after(message.update)
        assertEquals(message.tip, tip)
        assertEquals(message.setup, message.after(tip))
        assertEquals(message.update, message.after(message.setup))
        assertEquals("I’m set to build parlays only.",
            agentProfileMessage(agent { parlaysOnly = true }, AgentReviewMode.Reviewed, emptyList())!!.setup)
    }

    private fun assertNotNullAnd(message: AgentMessage?): AgentMessage { assertNotNull(message); return message!! }
}
