package com.wagerproof.app.features.agents

import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.components.QuickFilterField
import com.wagerproof.core.design.components.liquidGlassCapsule
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.services.AgentPerformanceService.LeaderboardSortMode
import com.wagerproof.core.services.AgentPerformanceService.LeaderboardTimeframe
import com.wagerproof.core.stores.AgentsStore
import com.wagerproof.core.stores.LeaderboardStore
import com.wagerproof.core.stores.TopAgentPicksFeedStore

internal enum class RosterFilter(val label: String) { All("All"), Active("Active"), Paused("Paused"), Following("Following") }

/**
 * Search, sorting and one row of pills for all three Agents views. The first pill
 * switches the view and scrolls with the filters, exactly as on Home.
 */
@Composable
internal fun RosterFeedHeader(
    tab: AgentsStore.InnerTab,
    onTab: (AgentsStore.InnerTab) -> Unit,
    query: String,
    onQuery: (String) -> Unit,
    filter: RosterFilter,
    onFilter: (RosterFilter) -> Unit,
    sortOption: AgentSortOption,
    onSortOption: (AgentSortOption) -> Unit,
    listOnly: Boolean,
    onListOnly: (Boolean) -> Unit,
    leaderboard: LeaderboardStore,
    topPicks: TopAgentPicksFeedStore,
    /** Top Picks keeps only the view menu, so its hidden feed can't be searched or refetched. */
    picksLocked: Boolean,
    modifier: Modifier = Modifier,
) {
    val picks = tab == AgentsStore.InnerTab.TopPicks
    Column(modifier.fillMaxWidth().padding(bottom = 4.dp)) {
        if (!picks || !picksLocked) Row(Modifier.padding(horizontal = 14.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            QuickFilterField(
                value = if (picks) topPicks.searchText else query,
                onValueChange = { if (picks) topPicks.searchText = it else onQuery(it) },
                accessibilityLabel = if (picks) "Search top picks" else "Search agents",
                placeholder = if (picks) "Search agents, teams, picks…" else "Search agents, sports…",
                imeAction = ImeAction.Search,
                modifier = Modifier.weight(1f).testTag("agents.search"),
            )
            if (!picks) SortMenu(tab, sortOption, onSortOption, listOnly, onListOnly, leaderboard)
        }
        // Each view starts at the beginning of its own pills.
        val scroll = key(tab) { rememberScrollState() }
        Row(Modifier.fillMaxWidth().horizontalScroll(scroll).padding(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            ModeMenu(tab, onTab)
            when (tab) {
                AgentsStore.InnerTab.MyAgents -> RosterFilter.entries.forEach { option ->
                    Pill(option.label, filter == option, "roster.${option.name}", isAll = option == RosterFilter.All) {
                        // Tapping the pill that is on clears it.
                        onFilter(if (filter == option) RosterFilter.All else option)
                    }
                }
                AgentsStore.InnerTab.Leaderboard -> {
                    LeaderboardTimeframe.entries.forEach { period ->
                        Pill(period.label, leaderboard.timeframe == period, "board.${period.raw}", isAll = period == LeaderboardTimeframe.ALL_TIME) {
                            leaderboard.setTimeframe(period)
                        }
                    }
                    Pill("10+ picks", leaderboard.excludeUnder10Picks, "board.minimum") {
                        leaderboard.setExcludeUnder10Picks(!leaderboard.excludeUnder10Picks)
                    }
                }
                AgentsStore.InnerTab.TopPicks -> TopAgentPicksFeedStore.FilterMode.entries.filter { !picksLocked }.forEach { mode ->
                    Pill(mode.label, topPicks.filterMode == mode, "picks.${mode.raw}", isAll = mode == TopAgentPicksFeedStore.FilterMode.Top10) {
                        topPicks.filterMode = mode
                    }
                }
            }
        }
    }
}

@Composable
private fun SortMenu(
    tab: AgentsStore.InnerTab,
    sortOption: AgentSortOption,
    onSortOption: (AgentSortOption) -> Unit,
    listOnly: Boolean,
    onListOnly: (Boolean) -> Unit,
    leaderboard: LeaderboardStore,
) {
    var open by remember { mutableStateOf(false) }
    val mine = tab == AgentsStore.InnerTab.MyAgents
    val isActive = if (mine) sortOption != AgentSortOption.WinRate || listOnly else leaderboard.sortMode != LeaderboardSortMode.OVERALL
    Box {
        IconButton(onClick = { open = true }, modifier = Modifier.size(48.dp).testTag("agents.sort")) {
            Icon(
                AppIcon.ARROW_UP_ARROW_DOWN.imageVector,
                contentDescription = if (mine) "Sort and layout" else "Sort leaderboard",
                tint = if (isActive) AppColors.appPrimary else AppColors.appTextSecondary,
                modifier = Modifier.size(20.dp),
            )
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            if (mine) {
                AgentSortOption.entries.forEach { option ->
                    DropdownMenuItem(
                        text = { Text(option.label) },
                        leadingIcon = { Icon(agentSymbol(option.icon), null, modifier = Modifier.size(18.dp)) },
                        trailingIcon = if (option == sortOption) SelectedMark else null,
                        onClick = { onSortOption(option); open = false },
                    )
                }
                HorizontalDivider(color = AppColors.appBorder)
                DropdownMenuItem(
                    text = { Text("List only") },
                    trailingIcon = { Checkbox(checked = listOnly, onCheckedChange = null) },
                    onClick = { onListOnly(!listOnly); open = false },
                )
            } else {
                LeaderboardSortMode.entries.forEach { mode ->
                    DropdownMenuItem(
                        text = { Text(mode.label) },
                        trailingIcon = if (mode == leaderboard.sortMode) SelectedMark else null,
                        onClick = { leaderboard.setSortMode(mode); open = false },
                    )
                }
            }
        }
    }
}

private val SelectedMark: @Composable () -> Unit = {
    Icon(AppIcon.CHECKMARK.imageVector, contentDescription = "Selected", tint = AppColors.appPrimary, modifier = Modifier.size(18.dp))
}

@Composable
private fun ModeMenu(tab: AgentsStore.InnerTab, onTab: (AgentsStore.InnerTab) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val haptics = LocalHapticFeedback.current
    Box {
        Row(
            Modifier.heightIn(min = 48.dp).testTag("agents.mode").semantics { contentDescription = "View: ${tab.label}" }
                .clickable(role = Role.DropdownList) { open = true },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                Modifier.height(34.dp).liquidGlassCapsule().padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(tab.label, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                Icon(AppIcon.CHEVRON_DOWN.imageVector, null, tint = AppColors.appTextPrimary, modifier = Modifier.size(14.dp))
            }
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            AgentsStore.InnerTab.entries.forEach { option ->
                DropdownMenuItem(
                    text = { Text(option.label) },
                    trailingIcon = if (option == tab) SelectedMark else null,
                    onClick = {
                        if (option != tab) haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onTab(option)
                        open = false
                    },
                )
            }
        }
    }
}

/** Same pill as the Home header. */
@Composable
private fun Pill(title: String, isOn: Boolean, tag: String, isAll: Boolean = false, onClick: () -> Unit) {
    val haptics = LocalHapticFeedback.current
    val fill = if (isAll) AppColors.appTextPrimary else AppColors.appPrimary.copy(alpha = 0.14f)
    val stroke = if (!isOn) AppColors.appBorder else if (isAll) Color.Transparent else AppColors.appPrimary.copy(alpha = 0.45f)
    val ink = if (!isOn) AppColors.appTextSecondary else if (isAll) AppColors.appSurface else AppColors.appPrimary
    Box(
        Modifier.heightIn(min = 48.dp).testTag("agents.$tag").selectable(selected = isOn, role = Role.Button) {
            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            onClick()
        },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier.height(34.dp).liquidGlassCapsule(tint = fill.takeIf { isOn }).border(1.dp, stroke, CircleShape).padding(horizontal = 12.dp),
            contentAlignment = Alignment.Center,
        ) { Text(title, color = ink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1) }
    }
}
