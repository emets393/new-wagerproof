package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.History
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.agentSymbol
import com.wagerproof.app.features.agents.ticketColor
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.stores.AgentDetailStore

internal enum class PickSort(val label: String) {
    Newest("Newest"), Oldest("Oldest"), Units("Most Units");

    fun sort(items: List<AgentBetItem>): List<AgentBetItem> {
        val date = compareBy<AgentBetItem>({ it.gameDate }, { it.createdAt }, { it.id })
        return when (this) {
            Newest -> items.sortedWith(date.reversed())
            Oldest -> items.sortedWith(date)
            Units -> items.sortedByDescending { it.units }
        }
    }
}

private val resultFilters = listOf(
    "All Results" to null,
    "Wins" to AgentPick.PickResultStatus.WON,
    "Losses" to AgentPick.PickResultStatus.LOST,
    "Pending" to AgentPick.PickResultStatus.PENDING,
    "Pushes" to AgentPick.PickResultStatus.PUSH,
)

/**
 * Every ticket the agent has made, with filters. [ownerStore] is null for anyone
 * but the owner, who can still remove a ticket that has not settled.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PickHistorySheet(
    items: List<AgentBetItem>,
    agent: Agent?,
    accent: Color,
    ownerStore: AgentDetailStore?,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = AppColors.appSurface,
        // The list gets the whole screen. The close button handles dismissal.
        dragHandle = null,
        contentWindowInsets = { WindowInsets(0) },
    ) {
        PickHistoryContent(items, agent, accent, ownerStore, onDismiss)
    }
}

@Composable
private fun PickHistoryContent(
    items: List<AgentBetItem>, agent: Agent?, accent: Color, ownerStore: AgentDetailStore?, onDismiss: () -> Unit,
) {
    var result by rememberSaveable { mutableStateOf<AgentPick.PickResultStatus?>(null) }
    var sport by rememberSaveable { mutableStateOf<AgentSport?>(null) }
    var sort by rememberSaveable { mutableStateOf(PickSort.Newest) }
    // Fixed when a ticket opens, so a refresh can't move the page under the reader.
    var opened by remember { mutableStateOf<Pair<List<AgentBetItem>, Int>?>(null) }
    // A multi-sport parlay has no single sport, so it only appears under All Sports.
    val sports = remember(items) { items.mapNotNull { it.sportForFilter }.distinct() }
    val shown = remember(items, result, sport, sort) {
        sort.sort(items.filter { (result == null || it.result == result) && (sport == null || it.sportForFilter == sport) })
    }
    val list = rememberLazyListState()
    LaunchedEffect(result, sport, sort) { list.scrollToItem(0) }
    val deletion = rememberTicketDeletion(ownerStore)

    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onDismiss) { Icon(Icons.Outlined.Close, "Close history", tint = AppColors.appTextPrimary) }
            Text("${agent?.name ?: "Agent"} · History", Modifier.weight(1f).padding(start = 4.dp, end = 12.dp).semantics { heading() },
                color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Row(
            Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            FilterMenu(
                resultFilters.first { it.second == result }.first.takeIf { result != null } ?: "Result",
                isActive = result != null, tint = result?.ticketColor ?: accent, options = resultFilters, selected = result,
            ) { result = it }
            FilterMenu(
                sport?.label ?: "Sport", isActive = sport != null, tint = accent,
                options = listOf<Pair<String, AgentSport?>>("All Sports" to null) + sports.map { it.label to it }, selected = sport,
            ) { sport = it }
            FilterMenu(
                if (sort == PickSort.Newest) "Sort By" else sort.label, isActive = sort != PickSort.Newest, tint = accent,
                options = PickSort.entries.map { it.label to it }, selected = sort,
            ) { sort = it }
        }
        if (shown.isEmpty()) {
            ProfileEmpty(Icons.Outlined.History, if (items.isEmpty()) "No pick history yet" else "No matches")
        } else {
            LazyColumn(
                Modifier.fillMaxWidth().weight(1f), state = list,
                contentPadding = PaddingValues(bottom = 24.dp + WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()),
            ) {
                agentTickets("history", shown, accent, deletion, PaddingValues(horizontal = 20.dp), showDates = true) { tickets, index ->
                    opened = tickets to index
                }
            }
        }
    }
    opened?.let { (tickets, index) -> AgentTicketFocus(tickets, index, agent, accent) { opened = null } }
}

@Composable
private fun <T> FilterMenu(
    text: String,
    isActive: Boolean,
    tint: Color,
    options: List<Pair<String, T>>,
    selected: T,
    onSelect: (T) -> Unit,
) {
    val haptics = LocalHapticFeedback.current
    var open by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier.heightIn(min = 44.dp).clip(CircleShape).background(Color.White.copy(alpha = .08f))
                .then(if (isActive) Modifier.border(1.dp, tint.copy(alpha = .5f), CircleShape) else Modifier)
                .clickable(role = Role.DropdownList) { open = true }.padding(horizontal = 14.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(text, color = if (isActive) tint else AppColors.appTextSecondary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            Icon(agentSymbol("chevron.down"), null, Modifier.size(12.dp), tint = AppColors.appTextSecondary)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }, containerColor = AppColors.appSurfaceElevated) {
            options.forEach { (label, value) ->
                DropdownMenuItem(
                    text = { Text(label) },
                    leadingIcon = if (value == selected) {
                        { Icon(agentSymbol("checkmark"), "Selected", Modifier.size(16.dp), tint = tint) }
                    } else null,
                    onClick = {
                        open = false
                        if (value != selected) haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onSelect(value)
                    },
                )
            }
        }
    }
}
