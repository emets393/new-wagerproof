package com.wagerproof.app.features.agents

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.services.AgentDay
import com.wagerproof.core.services.weeklyAgentCloses
import com.wagerproof.core.services.AgentForm
import com.wagerproof.core.services.AgentTrendService
import com.wagerproof.core.stores.AgentsStore
import com.wagerproof.core.stores.AuthStore
import java.time.LocalDate

internal val LocalAgentForms = staticCompositionLocalOf<Map<String, AgentForm>> { emptyMap() }

/** All visible rows share the same reads. Searching and sorting never trigger queries. */
@Composable
internal fun AgentFormProvider(content: @Composable () -> Unit) {
    val graph = appGraph()
    val user = (graph.auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase()
    if (user == null || LocalFeatureGatePreview.current) {
        content()
        return
    }
    val agents = graph.agents
    val tab = agents.activeTab
    val today = LocalDate.now()
    val publicIds = when (tab) {
        // Follows, plus the few public agents in the previews below the roster.
        AgentsStore.InnerTab.MyAgents -> graph.followedAgents.follows.mapTo(linkedSetOf()) { it.avatarId }.apply {
            graph.agentsLeaderboard.entries.take(BOARD_PREVIEW).mapTo(this) { it.id }
            graph.topAgentPicks.sections.take(PICKS_PREVIEW).mapTo(this) { it.agentId }
        }
        AgentsStore.InnerTab.Leaderboard -> graph.agentsLeaderboard.entries.mapTo(linkedSetOf()) { it.id }
        AgentsStore.InnerTab.TopPicks -> graph.topAgentPicks.items.mapTo(linkedSetOf()) { it.avatarId }
    }
    val ids = if (tab == AgentsStore.InnerTab.MyAgents && agents.userId == user) {
        agents.agents.mapTo(linkedSetOf()) { it.id } + publicIds
    } else publicIds
    val refreshed = when (tab) {
        AgentsStore.InnerTab.MyAgents -> agents.lastRefreshedAt
        AgentsStore.InnerTab.Leaderboard -> graph.agentsLeaderboard.lastRefreshedAt
        AgentsStore.InnerTab.TopPicks -> graph.topAgentPicks.lastRefreshedAt
    }
    AgentFormScope(user, today, tab to refreshed, ids, publicIds, content)
}

@Composable
internal fun AgentFormScope(
    user: String?,
    today: LocalDate,
    refreshKey: Any?,
    ids: Set<String>,
    publicIds: Set<String>,
    content: @Composable () -> Unit,
) {
    if (user == null || LocalFeatureGatePreview.current) {
        content()
        return
    }
    val forms = remember(user, today, refreshKey) { mutableStateMapOf<String, AgentForm>() }
    LaunchedEffect(user, today, refreshKey, ids, publicIds) {
        AgentTrendService.batches(ids - forms.keys, today, publicIds).collect { forms.putAll(it) }
    }
    CompositionLocalProvider(LocalAgentForms provides forms, content = content)
}

/** Start at zero, then plot each day's cumulative win-loss differential. */
internal fun agentCloses(days: List<AgentDay>): List<Int> = weeklyAgentCloses(days)

@Composable
internal fun AgentTrendChart(agentId: String, compact: Boolean = false) {
    val days = LocalAgentForms.current[agentId]?.days.orEmpty()
    AgentTrendChart(days, compact)
}

@Composable
internal fun AgentTrendChart(days: List<AgentDay>, compact: Boolean = false) {
    val values = remember(days) { agentCloses(days) }
    if (values.isEmpty()) return
    val color = when {
        values.last() > 0 -> AppColors.appWin
        values.last() < 0 -> AppColors.appLoss
        else -> AppColors.appTextMuted
    }
    val label = "Last seven days, ${days.sumOf { it.wins }} wins and ${days.sumOf { it.losses }} losses"
    Canvas(
        Modifier.size(if (compact) 62.dp else 72.dp, if (compact) 20.dp else 26.dp)
            .semantics { contentDescription = label },
    ) {
        val stroke = 1.8.dp.toPx()
        val step = (size.width - stroke) / values.lastIndex
        val high = values.max()
        val low = values.min()
        fun y(value: Int) = if (high == low) size.height / 2
            else stroke / 2 + (high - value) * (size.height - stroke) / (high - low)
        val path = Path().apply {
            moveTo(stroke / 2, y(values.first()))
            for (i in 1..values.lastIndex) {
                val x = stroke / 2 + (i - 1) * step
                val next = y(values[i])
                cubicTo(x + step * .4f, y(values[i - 1]), x + step * .6f, next, x + step, next)
            }
        }
        drawPath(path, color, style = Stroke(width = stroke, cap = StrokeCap.Round))
    }
}
