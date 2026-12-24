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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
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
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentPickPayloadAuditSheet
import com.wagerproof.app.features.agents.DetailBetRow
import com.wagerproof.app.features.agents.agentSymbol
import com.wagerproof.app.features.agents.ticketColor
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport

/** Compact entrance to the full history, shared by both detail screens. */
@Composable
internal fun AgentHistoryLink(
    totalCount: Int, loading: Boolean, locked: Boolean, onTap: () -> Unit, modifier: Modifier = Modifier,
) {
    Row(
        modifier.fillMaxWidth().clickable(enabled = !locked && !loading, role = Role.Button, onClick = onTap)
            .heightIn(min = 62.dp).padding(vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Outlined.History, null, tint = AppColors.appTextSecondary, modifier = Modifier.size(21.dp))
        Text("Pick history", Modifier.weight(1f), color = AppColors.appTextPrimary, fontWeight = FontWeight.Medium, fontSize = 16.sp)
        Text(when {
            locked -> "Locked"
            loading -> "Loading…"
            else -> "$totalCount graded"
        }, color = AppColors.appTextSecondary, fontSize = 14.sp)
        if (!locked) Icon(agentSymbol("chevron.right"), null, Modifier.size(16.dp), tint = AppColors.appTextSecondary)
    }
}

// MARK: - Browse sheet

private enum class PickSort(val label: String) { Newest("Newest"), Oldest("Oldest"), Units("Most Units") }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PickHistorySheet(
    items: List<AgentBetItem>,
    agentName: String,
    agentColor: Color,
    onDismiss: () -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = AppColors.appSurface,
        // Full-bleed: no drag handle and no top inset, so the list gets the whole
        // screen. The sheet's own close button handles dismissal (the handle only
        // bought a few dp of grab target and cost ~40dp of list).
        dragHandle = null,
        contentWindowInsets = { WindowInsets(0) },
    ) {
        PickHistorySheetContent(items, agentName, agentColor, onDismiss)
    }
}

@Composable
private fun PickHistorySheetContent(
    items: List<AgentBetItem>,
    agentName: String,
    agentColor: Color,
    onDismiss: () -> Unit,
) {
    val haptics = LocalHapticFeedback.current
    var statusFilter by remember { mutableStateOf<AgentPick.PickResultStatus?>(null) }
    var sportFilter by remember { mutableStateOf<AgentSport?>(null) }
    var sortOrder by remember { mutableStateOf(PickSort.Newest) }
    var selected by remember { mutableStateOf<AgentBetItem?>(null) }

    val sportsAvailable = remember(items) { items.mapNotNull { it.sportForFilter }.distinct() }
    val filtered = remember(items, statusFilter, sportFilter, sortOrder) {
        items
            .filter { statusFilter == null || it.result == statusFilter }
            .filter { sportFilter == null || it.sportForFilter == sportFilter }
            .let { list ->
                when (sortOrder) {
                    PickSort.Newest -> list.sortedByDescending { sortKey(it) }
                    PickSort.Oldest -> list.sortedBy { sortKey(it) }
                    PickSort.Units -> list.sortedByDescending { it.units }
                }
            }
    }

    Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            IconButton(onClick = { if (selected != null) selected = null else onDismiss() }) {
                Icon(
                    if (selected == null) Icons.Outlined.Close else Icons.AutoMirrored.Rounded.ArrowBack,
                    if (selected == null) "Close history" else "Back to history", tint = AppColors.appTextPrimary,
                )
            }
            Text("$agentName · History", Modifier.weight(1f), color = AppColors.appTextPrimary, fontWeight = FontWeight.SemiBold,
                fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        val selectedItem = selected
        if (selectedItem != null) {
            ExpandedTicketArea(item = selectedItem, agentColor = agentColor, onCollapse = { selected = null })
        } else {
            Row(
                Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                FilterMenu(
                    text = statusFilter?.let { statusName(it) } ?: "Result",
                    isActive = statusFilter != null,
                    tint = statusFilter?.ticketColor ?: agentColor,
                    options = listOf<Pair<String, AgentPick.PickResultStatus?>>(
                        "All Results" to null,
                        "Wins" to AgentPick.PickResultStatus.WON,
                        "Losses" to AgentPick.PickResultStatus.LOST,
                        "Pushes" to AgentPick.PickResultStatus.PUSH,
                    ),
                    selected = statusFilter,
                    onSelect = { statusFilter = it; haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove) },
                )
                FilterMenu(
                    text = sportFilter?.label ?: "Sport",
                    isActive = sportFilter != null,
                    tint = agentColor,
                    options = listOf<Pair<String, AgentSport?>>("All Sports" to null) + sportsAvailable.map { it.label to it },
                    selected = sportFilter,
                    onSelect = { sportFilter = it; haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove) },
                )
                FilterMenu(
                    text = if (sortOrder == PickSort.Newest) "Sort By" else sortOrder.label,
                    isActive = sortOrder != PickSort.Newest,
                    tint = agentColor,
                    options = PickSort.entries.map { it.label to it },
                    selected = sortOrder,
                    onSelect = { sortOrder = it; haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove) },
                )
            }
            if (filtered.isEmpty()) {
                SheetEmptyState(items.isEmpty())
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Adaptive(340.dp),
                    contentPadding = PaddingValues(vertical = 8.dp),
                    modifier = Modifier.fillMaxWidth().weight(1f),
                ) {
                    items(filtered, key = { it.id }) { item ->
                        DetailBetRow(item, history = true, onClick = {
                            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            selected = item
                        })
                    }
                }
            }
        }
        val audit = appGraph().agentPickAudit
        // The store is shared app-wide — if the sheet is torn down (e.g. process death,
        // back gesture) while an audit is open, clear it so a stale pick can't reappear
        // when the screen-level AuditSheet next reads it.
        DisposableEffect(audit) {
            onDispose { audit.dismiss() }
        }
        val auditPick = audit.selectedPick
        if (audit.isPresented && auditPick != null) {
            AgentPickPayloadAuditSheet(auditPick, audit.payload) { audit.dismiss() }
        }
    }
}

// MARK: - Content states (loading shell / expanded ticket / wide grid / rolodex pile)

@Composable
private fun ExpandedTicketArea(item: AgentBetItem, agentColor: Color, onCollapse: () -> Unit) {
    val haptics = LocalHapticFeedback.current
    // Resolved here (composable scope) — the onAudit callback below runs outside composition.
    val auditStore = appGraph().agentPickAudit
    Column(
        Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp)
            .padding(top = 8.dp, bottom = 36.dp)
            .clickable {
                haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                onCollapse()
            },
    ) {
        when (item) {
            is AgentBetItem.Pick -> ExpandedAgentPickTicket(
                pick = item.pick, accent = agentColor,
                onAudit = { auditStore.present(item.pick) },
            )
            is AgentBetItem.Parlay -> ExpandedAgentParlayTicket(parlay = item.parlay, accent = agentColor)
        }
    }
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
    var open by remember { mutableStateOf(false) }
    Box {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier
                .heightIn(min = 44.dp)
                .clip(CircleShape)
                .background(AppColors.appSurfaceMuted)
                .then(if (isActive) Modifier.border(1.dp, tint.copy(alpha = 0.5f), CircleShape) else Modifier)
                .clickable { open = true }
                .padding(horizontal = 14.dp, vertical = 9.dp),
        ) {
            Text(text, color = if (isActive) tint else AppColors.appTextSecondary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            Icon(agentSymbol("chevron.down"), null, tint = AppColors.appTextSecondary, modifier = Modifier.size(10.dp))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            options.forEach { (label, value) ->
                DropdownMenuItem(
                    text = { Text(label) },
                    leadingIcon = if (value == selected) {
                        { Icon(agentSymbol("checkmark"), null, tint = tint, modifier = Modifier.size(16.dp)) }
                    } else null,
                    onClick = { open = false; onSelect(value) },
                )
            }
        }
    }
}

@Composable
private fun SheetEmptyState(noItems: Boolean, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier.fillMaxWidth().padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(agentSymbol(if (noItems) "tray" else "line.3.horizontal.decrease.circle"), null, tint = AppColors.appTextSecondary, modifier = Modifier.size(30.dp))
        Text(if (noItems) "No graded picks yet" else "Nothing matches", color = AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        Text(
            if (noItems) "Picks appear here once they're graded." else "No picks match these filters.",
            color = AppColors.appTextSecondary, fontSize = 13.sp,
        )
    }
}

private fun sortKey(item: AgentBetItem): String = "${item.gameDate}|${item.createdAt}"

private fun statusName(r: AgentPick.PickResultStatus): String = when (r) {
    AgentPick.PickResultStatus.WON -> "Wins"
    AgentPick.PickResultStatus.LOST -> "Losses"
    AgentPick.PickResultStatus.PUSH -> "Pushes"
    AgentPick.PickResultStatus.PENDING -> "Pending"
}
