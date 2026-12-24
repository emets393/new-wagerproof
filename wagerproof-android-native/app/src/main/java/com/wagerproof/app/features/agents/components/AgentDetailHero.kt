package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentAction
import com.wagerproof.app.features.agents.AgentColorPalette
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.LocalAgentClock
import com.wagerproof.app.features.agents.agentTapAction
import com.wagerproof.app.features.agents.wave
import com.wagerproof.core.design.agents.agentMascotColor
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentPerformance
import java.util.Locale

@Composable
internal fun AgentDetailHero(
    agent: Agent,
    performance: AgentPerformance?,
    public: Boolean,
    locked: Boolean,
    working: Boolean,
    refreshing: Boolean,
    activity: AgentAction? = null,
    showResearch: Boolean = false,
) {
    val tint = remember(agent.avatarColor) { agentMascotColor(AgentColorPalette.primary(agent.avatarColor)) }
    val clock = LocalAgentClock.current
    val haptics = LocalHapticFeedback.current
    var reactions by remember(agent.id, working, refreshing) { mutableIntStateOf(0) }
    Column(
        Modifier.fillMaxWidth().drawBehind {
            val time = if (working) clock.time.longValue else -1L
            val glow = if (time < 0) .15f else .23f + .07f * wave((time % 2800) / 2800f)
            drawRect(Brush.radialGradient(
                colors = listOf(tint.copy(alpha = glow), tint.copy(alpha = 0f)),
                center = Offset(center.x, 73.dp.toPx()), radius = 94.dp.toPx(),
            ))
        }.padding(horizontal = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier.size(if (showResearch) 158.dp else 143.dp).clip(CircleShape)
                .clickable(enabled = !working && agent.isActive, role = Role.Button, onClickLabel = "Animate agent") {
                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                    reactions++
                }
                .semantics { contentDescription = agent.name },
            contentAlignment = Alignment.Center,
        ) {
            AgentMascot(
                agent.spriteIndex, agent.avatarColor, if (showResearch) 118.dp else 104.dp, identity = agent.id,
                paused = !agent.isActive && !working, floating = true,
                working = working, refreshing = refreshing, reaction = reactions,
                action = activity ?: agentTapAction(reactions),
            )
        }
        Text(agent.name, color = AppColors.appTextPrimary, fontWeight = FontWeight.Bold,
            fontSize = 25.sp, lineHeight = 31.sp, textAlign = TextAlign.Center)
        val subtitle = buildList {
            if (public) add("Public")
            addAll(agent.preferredSports.map { it.label })
            if (working && !showResearch) add("Working") else if (!agent.isActive && !working) add("Paused")
        }
        if (subtitle.isNotEmpty()) {
            Text(subtitle.joinToString(" · "), Modifier.padding(top = 4.dp),
                color = AppColors.appTextSecondary, fontSize = 14.sp, textAlign = TextAlign.Center)
        }
        if (showResearch) {
            Spacer(Modifier.height(14.dp))
        } else {
            Spacer(Modifier.height(21.dp))
            AgentStats(performance, locked)
            Spacer(Modifier.height(19.dp))
        }
    }
}

@Composable
internal fun AgentStats(performance: AgentPerformance?, locked: Boolean) {
    val net = performance?.netUnits ?: 0.0
    val positive = if (net > 0) AppColors.appWin else if (net < 0) AppColors.appLoss else AppColors.appTextPrimary
    val fields = listOf(
        "Record" to (performance?.recordLabel ?: "0-0"),
        "Net units" to (performance?.netUnitsLabel ?: "0.00u"),
        "Win rate" to (performance?.winRate?.let { String.format(Locale.US, "%.1f%%", it * 100) } ?: "—"),
        "Streak" to (performance?.currentStreakLabel ?: "—"),
    )
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val columns = if (maxWidth.value / LocalDensity.current.fontScale < 315f) 2 else 4
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            fields.chunked(columns).forEach { group ->
                Row(Modifier.fillMaxWidth()) {
                    for ((label, value) in group) {
                        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                            val units = label == "Net units"
                            if (locked && units) {
                                Icon(Icons.Outlined.Lock, "Net units locked", Modifier.size(22.dp), tint = AppColors.appTextMuted)
                            } else {
                                Text(value, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold,
                                    textAlign = TextAlign.Center, color = if (units) positive else AppColors.appTextPrimary)
                            }
                            Text(label, Modifier.padding(top = 3.dp), fontSize = 13.sp, lineHeight = 17.sp,
                                textAlign = TextAlign.Center, color = AppColors.appTextSecondary)
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun AgentDetailAction(
    label: String,
    icon: ImageVector,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    busy: Boolean = false,
    primary: Boolean = false,
    active: Boolean? = null,
) {
    val fg = when {
        !enabled -> AppColors.appTextMuted
        primary -> AppColors.appSurface
        else -> AppColors.appTextPrimary
    }
    Row(
        modifier.fillMaxWidth().clip(CircleShape)
            .background(if (primary) AppColors.appTextPrimary else AppColors.appSurfaceMuted)
            .clickable(enabled = enabled && !busy, role = Role.Button, onClick = onClick)
            .heightIn(min = 46.dp).padding(horizontal = 10.dp, vertical = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(7.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (busy) CircularProgressIndicator(Modifier.size(17.dp), color = fg, strokeWidth = 2.dp)
        else Icon(icon, null, Modifier.size(17.dp), tint = fg)
        Text(label, Modifier.weight(1f, fill = false), color = fg, fontWeight = FontWeight.SemiBold,
            fontSize = 15.sp, lineHeight = 19.sp, textAlign = TextAlign.Center)
        if (active != null) {
            Box(Modifier.size(7.dp).background(if (active) AppColors.appWin else AppColors.appTextMuted, CircleShape)
                .semantics { contentDescription = if (active) "On" else "Off" })
        }
    }
}

internal enum class DetailTab { Picks, Performance, Activity }

@Composable
internal fun AgentDetailTabs(tab: DetailTab, onSelect: (DetailTab) -> Unit) {
    Row(
        Modifier.fillMaxWidth().background(AppColors.appSurface).selectableGroup().padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        DetailTab.entries.forEach { value ->
            val selected = tab == value
            Column(
                Modifier.weight(if (value == DetailTab.Performance) 1.42f else 1f)
                    .selectable(selected = selected, role = Role.Tab, onClick = { onSelect(value) })
                    .heightIn(min = 50.dp).padding(top = 13.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(value.name, color = if (selected) AppColors.appTextPrimary else AppColors.appTextSecondary,
                    fontSize = 15.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    textAlign = TextAlign.Center)
                Spacer(Modifier.height(10.dp))
                Box(Modifier.size(28.dp, 2.dp).background(if (selected) AppColors.appTextPrimary else Color.Transparent, CircleShape))
            }
        }
    }
}
