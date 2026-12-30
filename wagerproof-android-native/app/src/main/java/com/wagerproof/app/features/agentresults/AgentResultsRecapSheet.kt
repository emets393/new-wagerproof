package com.wagerproof.app.features.agentresults

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.RemoveCircle
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.medals.AgentUnlockedMedals
import com.wagerproof.core.design.components.AppModalBottomSheet
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.AppTypography
import com.wagerproof.core.design.tokens.CornerRadius
import com.wagerproof.core.design.tokens.Spacing
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentMedalAward
import com.wagerproof.core.models.AgentMedalUnlock
import com.wagerproof.core.models.AgentPick.PickResultStatus
import com.wagerproof.core.models.AgentResultsRecap
import com.wagerproof.core.models.AgentSettledTicket
import kotlin.math.abs

private const val MEDALS_KEY = "medals:"
private val tabular = TextStyle(fontFeatureSettings = "tnum")

/**
 * Wins, losses, pushes, net units and new medals since the last visit. Each
 * result opens to show the final score, price and stake.
 */
@Composable
internal fun AgentResultsRecapSheet(
    recap: AgentResultsRecap,
    /** Keyed by lowercase agent ID. */
    agents: Map<String, Agent>,
    /** Called as each agent's medals come on screen. */
    onMedalsSeen: (List<AgentMedalUnlock>) -> Unit,
    onOpenAgent: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val list = rememberLazyListState()
    val medalsSeen by rememberUpdatedState(onMedalsSeen)
    // The list composes rows ahead of the scroll, so only laid-out visible
    // rows count. This needs the sheet to open fully, which it does by default.
    LaunchedEffect(list, recap) {
        snapshotFlow { list.layoutInfo.visibleItemsInfo.mapNotNull { (it.key as? String)?.takeIf { key -> key.startsWith(MEDALS_KEY) } } }
            .collect { keys -> keys.forEach { medalsSeen(recap.medalsFor(it.removePrefix(MEDALS_KEY))) } }
    }

    AppModalBottomSheet(onDismissRequest = onDismiss) {
        Row(Modifier.fillMaxWidth().padding(start = Spacing.lg, end = Spacing.sm), verticalAlignment = Alignment.CenterVertically) {
            Text(if (recap.hasResults) "While you were away" else "New achievements",
                Modifier.weight(1f).semantics { heading() }, color = AppColors.appTextPrimary, style = AppTypography.title)
            TextButton(onClick = onDismiss) { Text("Skip", color = AppColors.appTextSecondary) }
        }
        LazyColumn(state = list, contentPadding = PaddingValues(start = Spacing.lg, end = Spacing.lg, top = Spacing.sm, bottom = Spacing.xxl)) {
            if (recap.settled.isNotEmpty()) item("summary") { Summary(recap) }
            for (group in recap.groups) {
                val agent = agents[group.agentID]
                val medals = recap.medalsFor(group.agentID)
                item("agent:${group.agentID}") { AgentHeader(group, agent) { onOpenAgent(agent?.id ?: group.agentID) } }
                if (medals.isNotEmpty()) item(MEDALS_KEY + group.agentID) {
                    AgentUnlockedMedals(remember(medals) { AgentMedalAward.best(medals) }, Modifier.padding(vertical = Spacing.xs))
                }
                items(group.tickets, key = { "ticket:${it.id}" }) { ResultRow(it) }
            }
            if (recap.corrections.isNotEmpty()) {
                item("corrections") {
                    Column(Modifier.padding(top = Spacing.xl), verticalArrangement = Arrangement.spacedBy(Spacing.sm)) {
                        Text("Corrected results", Modifier.semantics { heading() }, color = AppColors.appTextPrimary, style = AppTypography.headline)
                        // Kept out of the totals, because the user already saw these once.
                        Footnote("These changed after you last saw them." +
                            if (recap.settled.isEmpty()) "" else " They aren’t in the totals above.")
                    }
                }
                items(recap.corrections, key = { "correction:${it.id}" }) {
                    ResultRow(it.ticket, AgentResultsFormat.correction(it, agents[it.ticket.agentID]?.name))
                }
            }
            if (recap.hasEstimatedPrice) item("estimate") {
                Footnote("A win with no recorded price uses the app’s standard payout, so its units are an estimate.", Modifier.padding(top = Spacing.xl))
            }
        }
    }
}

@Composable
private fun Summary(recap: AgentResultsRecap) {
    Column(verticalArrangement = Arrangement.spacedBy(Spacing.md)) {
        Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(Spacing.xs)) {
            Text(AgentResultsFormat.units(recap.tally.netUnits), color = tint(recap.tally.netUnits), style = AppTypography.displayLarge)
            Text("${AgentResultsFormat.count(recap.tally.settled, "result")} since ${AgentResultsFormat.day(recap.since)}",
                color = AppColors.appTextSecondary, fontSize = 15.sp)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(Spacing.sm)) {
            Tile(recap.tally.wins, "Won", AppColors.appWin)
            Tile(recap.tally.losses, "Lost", AppColors.appLoss)
            Tile(recap.tally.pushes, "Pushed", AppColors.appPush)
        }
    }
}

@Composable
private fun RowScope.Tile(value: Int, label: String, tint: Color) {
    Column(
        Modifier.weight(1f).background(AppColors.appSurfaceMuted, RoundedCornerShape(CornerRadius.lg)).padding(vertical = Spacing.md)
            .clearAndSetSemantics { contentDescription = "$value ${label.lowercase()}" },
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Spacing.xxs),
    ) {
        Text("$value", color = if (value > 0) tint else AppColors.appTextSecondary, fontSize = 22.sp, fontWeight = FontWeight.Bold, style = tabular)
        Text(label, color = AppColors.appTextSecondary, fontSize = 12.sp)
    }
}

@Composable
private fun AgentHeader(group: AgentResultsRecap.AgentGroup, agent: Agent?, onOpen: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(top = Spacing.lg).heightIn(min = 48.dp)
            .clickable(role = Role.Button, onClickLabel = "Open this agent", onClick = onOpen),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.md),
    ) {
        if (agent != null) AgentMascot(agent.spriteIndex, agent.avatarColor, 32.dp, identity = agent.id, static = true)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Spacing.xxs)) {
            Text(agent?.name ?: "Your agent", color = AppColors.appTextPrimary, style = AppTypography.headline)
            if (group.tickets.isNotEmpty()) Text(group.tally.record, color = AppColors.appTextSecondary, fontSize = 12.sp, style = tabular)
        }
        if (group.tickets.isNotEmpty()) {
            Text(AgentResultsFormat.units(group.tally.netUnits), color = tint(group.tally.netUnits),
                fontSize = 15.sp, fontWeight = FontWeight.Bold, style = tabular)
        }
        Icon(AppIcon.CHEVRON_RIGHT.imageVector, null, Modifier.size(18.dp), tint = AppColors.appTextMuted)
    }
}

@Composable
private fun ResultRow(ticket: AgentSettledTicket, note: String? = null) {
    var isExpanded by rememberSaveable(ticket.id) { mutableStateOf(false) }
    val units = AgentResultsFormat.units(ticket.netUnits)
    val selection = ticket.selection.ifEmpty { "Pick" }
    val spoken = listOf(AgentResultsFormat.word(ticket.result), selection, ticket.matchup, units, note.orEmpty())
        .filter { it.isNotEmpty() }.joinToString(", ")
    Column(Modifier.fillMaxWidth()) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .clickable(role = Role.Button, onClickLabel = if (isExpanded) "Hide details" else "Show details") { isExpanded = !isExpanded }
                .semantics { contentDescription = spoken; stateDescription = if (isExpanded) "Expanded" else "Collapsed" }
                .padding(vertical = Spacing.xs),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.md),
        ) {
            Icon(symbol(ticket.result), null, Modifier.size(20.dp), tint = tint(ticket.result))
            // The row speaks once as a whole, so its parts stay quiet.
            Column(Modifier.weight(1f).clearAndSetSemantics {}, verticalArrangement = Arrangement.spacedBy(Spacing.xxs)) {
                Text(selection, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                if (ticket.matchup.isNotEmpty()) Text(ticket.matchup, color = AppColors.appTextSecondary, fontSize = 12.sp)
                if (note != null) Text(note, color = AppColors.appPending, fontSize = 12.sp, fontWeight = FontWeight.Medium)
            }
            Text(units + if (ticket.isPriceEstimated) " est." else "", Modifier.clearAndSetSemantics {},
                color = tint(ticket.result), fontSize = 15.sp, style = tabular)
            Icon(AppIcon.CHEVRON_DOWN.imageVector, null, Modifier.size(18.dp).rotate(if (isExpanded) 180f else 0f), tint = AppColors.appTextMuted)
        }
        AnimatedVisibility(isExpanded) {
            Column(Modifier.padding(vertical = Spacing.sm), verticalArrangement = Arrangement.spacedBy(Spacing.sm)) {
                ticket.actualResult?.takeIf { it.isNotEmpty() }?.let { Detail("Final", it) }
                for (leg in ticket.legs) {
                    Detail(AgentResultsFormat.word(leg.result), listOf(leg.selection, leg.matchup).filter { it.isNotEmpty() }.joinToString(" · "))
                }
                Detail("Price", ticket.odds ?: "Not recorded")
                Detail("Stake", AgentResultsFormat.stake(ticket.stake))
                Detail("Settled", AgentResultsFormat.time(ticket.gradedAt))
            }
        }
    }
}

@Composable
private fun Detail(title: String, value: String) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(Spacing.md)) {
        Text(title, color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp)
        Text(value, Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 13.sp, lineHeight = 18.sp, textAlign = TextAlign.End)
    }
}

@Composable
private fun Footnote(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier, color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp)
}

private fun tint(units: Double): Color =
    if (abs(units) < .005) AppColors.appTextPrimary else if (units > 0) AppColors.appWin else AppColors.appLoss

private fun tint(result: PickResultStatus): Color = when (result) {
    PickResultStatus.WON -> AppColors.appWin
    PickResultStatus.LOST -> AppColors.appLoss
    PickResultStatus.PUSH, PickResultStatus.PENDING -> AppColors.appTextSecondary
}

private fun symbol(result: PickResultStatus): ImageVector = when (result) {
    PickResultStatus.WON -> AppIcon.CHECKMARK_CIRCLE_FILL.imageVector
    PickResultStatus.LOST -> AppIcon.XMARK_CIRCLE_FILL.imageVector
    PickResultStatus.PUSH -> Icons.Rounded.RemoveCircle
    PickResultStatus.PENDING -> AppIcon.CLOCK.imageVector
}
