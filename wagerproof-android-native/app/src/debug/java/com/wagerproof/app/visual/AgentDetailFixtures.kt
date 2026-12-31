package com.wagerproof.app.visual

import com.wagerproof.app.AppGraph
import com.wagerproof.core.models.AgentDetailSnapshot
import com.wagerproof.core.models.AgentGenerationRunSummary
import com.wagerproof.core.models.AgentParlay
import com.wagerproof.core.models.AgentParlayLeg
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.services.SwarmLeague
import com.wagerproof.core.services.SwarmReport
import com.wagerproof.core.services.TriggerV3RunMetadata
import com.wagerproof.core.services.TriggerV3RunStatus
import java.time.Instant
import java.time.LocalDate

/** Offline owner, public and in-flight views of the same account-independent sample. */
internal fun seedAgentDetail(graph: AppGraph, public: Boolean, working: Boolean, empty: Boolean, firstRun: Boolean = false, rosterId: String? = null) {
    val id = rosterId ?: if (public) "visual-public-agent" else "visual-owner-agent"
    val base = VisualFixtures.agents.first { rosterId == null || it.id == rosterId }
    val today = LocalDate.now(java.time.ZoneId.of("America/New_York"))
    val source = base.agent.copy(
        id = id, spriteIndexOverride = base.agent.spriteIndex,
        preferredSports = listOf(AgentSport.NFL, AgentSport.NBA, AgentSport.MLB),
        isPublic = public,
        dailyGenerationCount = if (empty || working) 0 else 1,
        lastGenerationDate = if (empty || working) null else today.toString(),
        lastGeneratedAt = if (empty || working) null else "${today}T14:00:00Z",
    )
    val singles = listOf(
        AgentPick(
            "first", id, "visual-nfl", AgentSport.NFL, "Buffalo Bills @ Kansas City Chiefs", today.toString(),
            "spread", "Bills +2.5", "-110", 1.0, 4,
            reasoningText = "Buffalo has protected the pocket well against pressure. That gives the Bills a path to keep this game close.",
            keyFactors = listOf("Pass protection", "Short spread"), createdAt = "${today}T14:00:02Z",
        ),
        AgentPick(
            "second", id, "visual-nba", AgentSport.NBA, "Boston Celtics @ Los Angeles Lakers", today.toString(),
            "total", "Over 224.5", "-105", 1.5, 3, reasoningText = "Both offenses create open shots early in the clock.",
            createdAt = "${today}T14:00:01Z",
        ),
        AgentPick(
            "third", id, "visual-mlb", AgentSport.MLB, "New York Yankees @ Boston Red Sox", today.toString(),
            "moneyline", "Yankees ML", "+128", 1.0, 4, reasoningText = "The bullpen matchup favors New York late.",
            createdAt = "${today}T14:00:00Z",
        ),
    )
    val parlay = AgentParlay(
        id = "combined", avatarId = id, legsCount = 2, combinedOdds = "+272",
        targetDate = today.toString(), createdAt = "${today}T13:59:59Z", confidence = 3,
        reasoningText = "These two plays depend on different games and markets.",
        legs = singles.take(2).map { pick ->
            AgentParlayLeg(
                pick.id, "combined", pick.gameId, pick.sport, pick.matchup, pick.gameDate, pick.betType,
                pickSelection = pick.pickSelection, odds = pick.odds,
            )
        },
    )
    val record = base.performance
    val wins = record?.wins ?: 0
    val losses = record?.losses ?: 0
    val decisions = wins + losses
    val history = List(record?.totalPicks ?: 0) { i ->
        val date = today.minusDays(i + 1L)
        val result = when {
            i >= decisions -> AgentPick.PickResultStatus.PUSH
            (i + 1) * losses / decisions > i * losses / decisions -> AgentPick.PickResultStatus.LOST
            else -> AgentPick.PickResultStatus.WON
        }
        singles[i % 3].copy(
            id = "history-$i", gameDate = date.toString(), createdAt = "${date}T14:00:00Z",
            units = 1.0, result = result, odds = if (i == 0 || i == 2 || i == 15 || i == 22) "+110" else "+120",
        )
    }
    if (!firstRun) com.wagerproof.core.stores.AgentGradeStore.shared.debugSet(id, history.map {
        com.wagerproof.core.models.AgentGradeTicket.pick(it.result, it.units, it.odds, it.gameDate)
    })
    val showPicks = !empty && !working
    val snapshot = AgentDetailSnapshot(
        agent = source,
        performance = if (firstRun) null else base.performance?.copy(
            avatarId = id, winRate = if (decisions > 0) wins.toDouble() / decisions else null, currentStreak = base.performance?.currentStreak ?: 0, lastCalculatedAt = "${today}T13:00:00Z",
        ),
        todaysPicks = if (showPicks) singles else emptyList(),
        todaysParlays = if (showPicks) listOf(parlay) else emptyList(),
        todaysGenerationRun = if (showPicks) AgentGenerationRunSummary(
            "demo-0", id, picksGenerated = 3, completedAt = "${today}T14:00:00Z",
        ) else null,
        canViewAgentPicks = true,
    )
    val run = if (!working) null else TriggerV3RunStatus(
        id = "demo-run", status = "EXECUTING", startedAt = Instant.now().minusSeconds(36).toString(),
        metadata = TriggerV3RunMetadata(
            phase = "analyzing", currentTool = "Comparing lines", currentToolDetail = "NFL spreads", turn = 6, maxTurns = 10,
            picksAccepted = 2, toolCalls = 14,
        ),
    )
    val runs = if (firstRun || public) emptyList() else List(12) { index ->
        val date = today.minusDays(index.toLong() + if (showPicks) 0L else 1L)
        com.wagerproof.core.stores.AgentActivityRun(
            id = "demo-$index", startedAt = "${date}T13:59:00Z", finishedAt = "${date}T14:00:00Z",
            status = "succeeded", generationType = if (index % 3 == 1) "manual" else "auto",
            startedOnAppOpen = index % 3 == 0, targetDate = date.toString(), picksGenerated = if (index == 0) 3 else 1,
        )
    }
    graph.agentDetailStores.store(id).debugSet(snapshot, if (firstRun) emptyList() else history, run, runs)
    if (rosterId == null) graph.agents.debugSet(listOf(base.copy(agent = source)))
}

/** Debug-only data for exercising both shortlist totals and their detail pages offline. */
internal fun previewResearch(): SwarmReport {
    val time = Instant.now().minusSeconds(480)
    val date = LocalDate.now(java.time.ZoneId.of("America/New_York")).toString()
    return SwarmReport(listOf(
        SwarmLeague(
            sport = AgentSport.NFL, games = 6, props = 186, gamePicks = 8, propPicks = 11,
            partial = false, updated = time, gameUpdate = time, propUpdate = time,
            gamesByDay = mapOf(date to 6), propsByMarket = mapOf("Receiving yards" to 120, "Rushing yards" to 66),
            gameBreakdown = mapOf("Spread" to 5, "Total" to 3), propBreakdown = mapOf("Receiving yards" to 11),
        ),
        SwarmLeague(
            sport = AgentSport.NBA, games = 5, props = 142, gamePicks = 4, propPicks = 7,
            partial = false, updated = time, gameUpdate = time, propUpdate = time,
            gamesByDay = mapOf(date to 5), propsByMarket = mapOf("Points" to 142),
            gameBreakdown = mapOf("Total" to 4), propBreakdown = mapOf("Points" to 7),
        ),
        SwarmLeague(AgentSport.MLB, games = 0, props = 0, gamePicks = 0, propPicks = 0, partial = false),
    ))
}
