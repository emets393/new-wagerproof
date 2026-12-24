package com.wagerproof.widgets

import android.content.Context
import androidx.glance.GlanceId
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.provideContent
import com.wagerproof.core.models.TopAgentWidgetData
import com.wagerproof.core.models.WidgetClock
import com.wagerproof.core.models.WidgetFace
import com.wagerproof.core.shared.AppGroup
import com.wagerproof.core.shared.WidgetPayloadStore
import java.time.Instant
import java.util.Locale
import kotlin.math.abs

class AgentMonitorGlanceWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Responsive(WidgetSizes.ALL)
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        AppGroup.initialize(context)
        provideContent { RenderCard(currentCard(WidgetKind.AGENTS)) }
    }
}

class AgentMonitorWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = AgentMonitorGlanceWidget()
}

internal fun agentsCard(now: Instant): WidgetCard {
    val agents = WidgetPayloadStore.read().topAgentPicks
    return WidgetCard(
        WidgetKind.AGENTS, agents.take(3).map { agentRow(it, now) }, agents.firstOrNull()?.updatedAt,
        message = "Open WagerProof to choose your active agents.",
    )
}

internal fun agentRow(agent: TopAgentWidgetData, now: Instant): CardRow {
    val pick = agent.picks.firstOrNull {
        it.result == null && it.gameDate.orEmpty().take(10) >= WidgetClock.day(now)
    } ?: agent.picks.firstOrNull { it.result != null }
    val line = when (pick?.result) {
        null -> pick?.let { listOfNotNull(it.pickSelection, it.odds).joinToString(" ") } ?: "No picks right now"
        "won" -> "Won · ${pick.pickSelection}"
        "lost" -> "Lost · ${pick.pickSelection}"
        "push" -> "Push · ${pick.pickSelection}"
        else -> "${pick.result} · ${pick.pickSelection}"
    }
    val record = agent.record
    val hasResults = record.split("-").any { (it.toIntOrNull() ?: 0) > 0 }
    val amount = "%.1f".format(Locale.US, abs(agent.netUnits))
    val sign = if (amount == "0.0") "" else if (agent.netUnits > 0) "+" else "−"
    val streak = when {
        agent.currentStreak > 1 -> " · W${agent.currentStreak}"
        agent.currentStreak < -1 -> " · L${abs(agent.currentStreak)}"
        else -> ""
    }
    return CardRow(
        title = agent.agentName, subtitle = line,
        figure = if (hasResults) "$sign${amount}u" else "",
        label = if (hasResults) record + streak else "No results yet",
        detail = pick?.let { listOf(it.matchup, it.sport.uppercase(), WidgetClock.label(null, it.gameDate, now))
            .filter(String::isNotBlank).joinToString(" · ") }.orEmpty(),
        faces = listOf(WidgetFace(agent.agentColor, agent.resolvedSpriteIndex)), form = agent.form,
    )
}
