package com.wagerproof.app.visual

import com.wagerproof.app.AppGraph
import com.wagerproof.core.models.AgentDetailSnapshot
import com.wagerproof.core.models.AgentGenerationRunSummary
import com.wagerproof.core.models.AgentParlay
import com.wagerproof.core.models.AgentParlayLeg
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.services.TriggerV3RunMetadata
import com.wagerproof.core.services.TriggerV3RunStatus
import java.time.Instant
import java.time.LocalDate

/** Offline owner, public and in-flight views of the same account-independent sample. */
internal fun seedAgentDetail(graph: AppGraph, public: Boolean, working: Boolean, empty: Boolean, firstRun: Boolean = false) {
    val id = if (public) "visual-public-agent" else "visual-owner-agent"
    val base = VisualFixtures.agents.first()
    val today = LocalDate.now()
    val source = base.agent.copy(
        id = id, spriteIndexOverride = base.agent.spriteIndex,
        preferredSports = listOf(AgentSport.NFL, AgentSport.NBA, AgentSport.MLB),
        isPublic = public,
        dailyGenerationCount = if (firstRun && (empty || working)) 0 else 1,
        lastGenerationDate = if (firstRun && (empty || working)) null else today.toString(),
        lastGeneratedAt = if (firstRun && (empty || working)) null else "${today}T14:00:00Z",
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
    val history = List(42) { i ->
        val date = today.minusDays(i + 1L)
        val result = when {
            i == 12 || i == 36 -> AgentPick.PickResultStatus.PUSH
            i in setOf(3, 5, 6, 7, 9, 14, 17, 19, 20, 24, 27, 29, 31, 32, 37, 40) -> AgentPick.PickResultStatus.LOST
            else -> AgentPick.PickResultStatus.WON
        }
        singles[i % 3].copy(
            id = "history-$i", gameDate = date.toString(), createdAt = "${date}T14:00:00Z",
            units = 1.0, result = result, odds = if (i == 0 || i == 2 || i == 15 || i == 22) "+110" else "+120",
        )
    }
    val showPicks = !empty && !working
    val snapshot = AgentDetailSnapshot(
        agent = source,
        performance = if (firstRun) null else base.performance?.copy(
            winRate = .6, currentStreak = 3, lastCalculatedAt = "${today}T13:00:00Z",
        ),
        todaysPicks = if (showPicks) singles else emptyList(),
        todaysParlays = if (showPicks) listOf(parlay) else emptyList(),
        todaysGenerationRun = if (showPicks) AgentGenerationRunSummary(
            "demo-run", id, picksGenerated = 3, completedAt = "${today}T14:00:00Z",
        ) else null,
        canViewAgentPicks = true,
    )
    val run = if (!working) null else TriggerV3RunStatus(
        id = "demo-run", status = "EXECUTING", startedAt = Instant.now().minusSeconds(36).toString(),
        metadata = TriggerV3RunMetadata(
            currentTool = "Comparing lines", currentToolDetail = "NFL spreads", turn = 6, maxTurns = 10,
            picksAccepted = 2, toolCalls = 14,
        ),
    )
    graph.agentDetailStores.store(id).debugSet(snapshot, if (firstRun) emptyList() else history, run)
    graph.agents.debugSet(listOf(base.copy(agent = source)))
}
