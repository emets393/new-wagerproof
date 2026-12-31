package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.models.AgentWithPerformance
import com.wagerproof.core.models.NBAGame
import com.wagerproof.core.stores.GamesStore
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

/** Same cases as the talking-point half of iOS `HomeFeedTests`. */
class AgentInsightTest {
    private val now = Instant.parse("2026-12-22T17:00:00Z")
    private val game = NBAGame(
        id = "1", gameId = 1, awayTeam = "Boston Celtics", homeTeam = "Miami Heat", awayAbbr = "BOS", homeAbbr = "MIA",
        homeMl = 140, awayMl = -165, homeSpread = 3.5, awaySpread = -3.5, overLine = 224.5,
        gameDate = "2026-12-22", gameTime = "2026-12-22T23:30:00Z", trainingKey = "1", uniqueId = "1",
        homeAdjOffense = null, awayAdjOffense = null, homeAdjDefense = null, awayAdjDefense = null, homeAdjPace = null, awayAdjPace = null,
        homeAtsPct = null, awayAtsPct = 0.64, homeOverPct = null, awayOverPct = null,
        homeAwayMlProb = null, homeAwaySpreadCoverProb = null, ouResultProb = null, runId = null,
        homeScorePred = null, awayScorePred = null, modelFairHomeSpread = 7.0, modelFairTotal = 224.0,
    )

    private fun agents(vararg ids: String) = ids.map { AgentWithPerformance(Agent(id = it, userId = "u", name = it, createdAt = ""), null) }
    private fun pick(id: String, selection: String, period: String = "full", factors: List<String>? = null) = AgentPick(
        id = "$id-$selection", avatarId = id, gameId = "1", sport = AgentSport.NBA, betType = "spread",
        pickSelection = selection, odds = "-110", confidence = 4, period = period, keyFactors = factors,
    )
    private fun build(picks: List<AgentPick>, agents: List<AgentWithPerformance>) = HomeFeedBuilder.build(
        HomeFeedBuilder.Input(games = GamesStore.SportFeed(nba = listOf(game)), agentPicks = picks, agents = agents, includesInsights = true, now = now),
    )
    private fun options(title: String, vararg factors: String, reason: String = "") = AgentInsight.options(title, factors.toList(), reason)

    @Test fun talkingPointsShareOneSocialSlotAndSkipDuplicateFacts() {
        val ids = arrayOf("a", "b", "c", "d", "e")
        val row = build(
            ids.map { pick(it, "Celtics -3.5", factors = listOf("Model spread edge: 2.21 points", "Signal season record: 10-2")) }, agents(*ids),
        ).first()
        val plan = row.talkingPoints
        assertEquals(plan, row.talkingPoints)
        val mentions = plan.entries.filter { it.value is TalkingPoint.Peer }
        assertEquals(1, mentions.size)
        val peer = mentions.single().value as TalkingPoint.Peer
        assertNotEquals(mentions.single().key, peer.peer.id)
        assertFalse(peer.opposed)
        assertEquals(listOf("model", "signal"), plan.values.filterIsInstance<TalkingPoint.Insight>().map { it.insight.topic }.sorted())
        assertEquals(3, plan.size)
    }

    @Test fun commentaryUsesTheTicketLineAndPeriod() {
        val insight = options("Over 22.5 1H", "1H model total 26.1 vs 18.5 signal line").first()
        assertTrue(insight.lines.all { "22.5" in it && "halftime" in it && "18.5" !in it })
        assertTrue(options("Over 22.5 1H", "Model total 45.8 vs market 37.5").isEmpty())
    }

    @Test fun directSpreadUsesOnlyMatchingTeamAndPeriod() {
        val reason = "The first-half model makes Houston -11.49 versus a market line of -3.5."
        assertTrue(options("Houston Rockets 1H -3.5", reason = reason).first().lines.all { "-11.5" in it && "-3.5" in it })
        assertTrue(options("Houston Rockets -3.5", reason = reason).isEmpty())
        assertTrue(options("Boston 1H -3.5", reason = reason).isEmpty())
    }

    @Test fun usefulComparisonBeatsStreakAndGenericRecord() {
        val row = build(
            listOf(pick("a", "Celtics -3.5", factors = listOf("Model home cover probability: 67.58%", "Signal season record: 10-2"))), agents("a"),
        ).first()
        val hot = row.copy(agents = row.agents.map { it.copy(streak = 5) })
        assertTrue(assertIs<TalkingPoint.Insight>(hot.talkingPoints["a"]).insight.lines.all { "67.6%" in it && "3.5" in it })
        val bare = hot.copy(agents = hot.agents.map { it.copy(insights = emptyList()) })
        assertEquals(listOf("I’ve won 5 straight."), bare.talkingPoints["a"]?.lines)
    }

    @Test fun combinedStatsAndNoInventedRoi() {
        val found = options("Reed Over 23.5 Points + Rebounds + Assists", "L5 average: 18.4", "Back-test: 55% ROI", reason = "Season hit rate 60%")
        assertEquals(1, found.size)
        assertTrue(found[0].lines.all { "18.4 PRA" in it })
    }

    @Test fun moneySplitKeepsPercentSignsAndCadenceIgnoresNumbers() {
        val split = options("Houston 1H -3.5", "Public spread money also leans Houston 77% vs 68% of tickets").first()
        assertTrue(split.lines.all { "77%" in it && "68%" in it })
        assertEquals(AgentInsight.cadence("My edge is 2.21."), AgentInsight.cadence("My edge is 7.9."))
    }

    @Test fun sparseLineupDoesNotRepeatAgreementOrRatings() {
        val ids = arrayOf("a", "b", "c", "d")
        assertEquals(1, build(ids.map { pick(it, "Celtics -3.5") }, agents(*ids)).first().talkingPoints.size)
    }

    @Test fun banterNeedsTheSameLineAndPeriod() {
        val rows = build(listOf(pick("a", "Celtics -3.5"), pick("b", "Miami Heat +4"), pick("c", "Miami Heat 1H +3.5", "h1")), agents("a", "b", "c"))
        assertTrue(rows.flatMap { it.agents }.any { it.id == "a" })
        assertTrue(rows.flatMap { it.agents }.all { it.opponents.isEmpty() })
        val same = build(listOf(pick("a", "Celtics -3.5"), pick("b", "Miami Heat +3.5")), agents("a", "b"))
        assertEquals(listOf("b"), same.flatMap { it.agents }.first { it.id == "a" }.opponents.map { it.id })
    }

    @Test fun structuredHalfStaysInTheTitleAndTheSavedBet() {
        assertEquals("Celtics -3.5 1H", HomeFeedFormat.periodTitle("Celtics -3.5", "h1"))
        assertEquals("Celtics 1H -3.5", HomeFeedFormat.periodTitle("Celtics 1H -3.5", "h1"))
        assertEquals("Celtics -3.5", HomeFeedFormat.periodTitle("Celtics -3.5", "full"))
        val ticket = pick("a", "Celtics -3.5", "h1")
        assertTrue(build(listOf(ticket), agents("a")).any { it.title == "Celtics -3.5 1H" })
    }

    @Test fun checkedCountsTheLatestManualOrAutomaticReviewOnTheEasternDay() {
        val agent = Agent(id = "a", userId = "u", name = "a", createdAt = "")
        assertFalse(HomeFeedFormat.checked(agent, "2026-12-23"))
        agent.lastGeneratedAt = "2026-12-22T23:00:00Z"
        agent.lastAutoGeneratedAt = "2026-12-24T04:59:59.150+00:00"
        assertTrue(HomeFeedFormat.checked(agent, "2026-12-23"))
        assertFalse(HomeFeedFormat.checked(agent, "2026-12-24"))
        agent.lastGeneratedAt = "2026-12-24T05:00:00Z"
        assertTrue(HomeFeedFormat.checked(agent, "2026-12-24"))
        agent.lastAutoGeneratedAt = "invalid"
        assertTrue(HomeFeedFormat.checked(agent, "2026-12-24"))
    }
}
