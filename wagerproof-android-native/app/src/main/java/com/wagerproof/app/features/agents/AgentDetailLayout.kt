package com.wagerproof.app.features.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.components.*
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.services.TriggerV3RunMetadata
import com.wagerproof.core.stores.AgentDetailStore
import com.wagerproof.core.stores.LoadState
import kotlinx.coroutines.launch

/** Shared profile layout. Public agents expose only today's bets and never owner-only controls. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AgentDetailScaffold(
    agent: Agent,
    store: AgentDetailStore,
    public: Boolean,
    userId: String?,
    canSeePicks: Boolean,
    accent: Color,
    isRefreshing: Boolean,
    onRefresh: () -> Unit,
    onHistory: () -> Unit,
    onTapItem: (Int) -> Unit,
    onSettings: (() -> Unit)? = null,
    controls: @Composable () -> Unit,
    generation: (@Composable () -> Unit)? = null,
    disclaimer: (@Composable () -> Unit)? = null,
) {
    val working = !public && (store.isGenerating || store.isGenerationRequested)
    val bets = if (!canSeePicks) emptyList() else if (public) store.todaysBetItems else store.activeBetItems
    // Prioritize the original swipe and then the live status. The owner
    // controls and the same metrics follow the research panel on empty days.
    val showResearch = !public && canSeePicks && generation != null && (working || bets.isEmpty())
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    var tab by rememberSaveable(agent.id) { mutableStateOf(DetailTab.Picks) }
    val collapse = with(LocalDensity.current) { 155.dp.toPx() }
    val compact by remember(list, collapse) {
        derivedStateOf { list.firstVisibleItemIndex > 0 || list.firstVisibleItemScrollOffset > collapse }
    }
    LaunchedEffect(working) {
        if (working) {
            tab = DetailTab.Picks
            list.scrollToItem(0)
        }
    }
    Column(Modifier.fillMaxSize()) {
        AgentDetailTopBar(if (compact) agent else null, onSettings)
        PullToRefreshBox(isRefreshing = isRefreshing, onRefresh = onRefresh, modifier = Modifier.weight(1f)) {
            LazyColumn(
                Modifier.fillMaxSize().navigationBarsPadding(), state = list,
                contentPadding = PaddingValues(bottom = 32.dp),
            ) {
                item("profile") {
                    AgentDetailHero(
                        agent, store.snapshot?.performance, public, !canSeePicks, working, isRefreshing,
                        activity = if (working) generationActivity(store.liveRunState?.metadata) else null,
                        showResearch = showResearch,
                    )
                    if (!showResearch) {
                        Box(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 10.dp)) { controls() }
                    }
                }
                stickyHeader(key = "tabs") {
                    AgentDetailTabs(tab) { target ->
                        tab = target
                        if (list.firstVisibleItemIndex > 0) scope.launch { list.scrollToItem(1) }
                    }
                }
                when (tab) {
                    DetailTab.Picks -> {
                        if (!showResearch) item("summary") {
                            Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp),
                                verticalAlignment = Alignment.CenterVertically) {
                                Text("Today's picks", Modifier.weight(1f), fontSize = 17.sp,
                                    color = AppColors.appTextPrimary, fontWeight = FontWeight.SemiBold)
                                if (canSeePicks) DetailHistoryButton(onHistory)
                            }
                        }
                        when {
                            !canSeePicks -> item { DetailMessage("Upgrade to view picks", locked = true) }
                            !working && store.snapshotLoadState is LoadState.Loading && bets.isEmpty() ->
                                item { Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { AgentThinkingDots() } }
                            (working || bets.isEmpty()) && generation != null -> item("generation") { generation() }
                            bets.isEmpty() -> item { DetailMessage("No picks yet today") }
                            else -> itemsIndexed(bets, key = { _, item -> item.id }) { index, item ->
                                DetailBetRow(item, onClick = { onTapItem(index) })
                            }
                        }
                    }
                    DetailTab.Performance -> item("performance") {
                        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp)) {
                            when {
                                !canSeePicks -> DetailMessage("Upgrade to view pick charts", locked = true)
                                isPerformanceSettling(store) -> AgentPerformanceChartSkeleton()
                                else -> AgentPerformanceCharts(
                                    items = store.performancePicks.map { AgentBetItem.Pick(it) } +
                                        store.performanceParlays.map { AgentBetItem.Parlay(it) },
                                    preferredSports = agent.preferredSports, agentColor = accent, showsTitle = false,
                                )
                            }
                        }
                    }
                    DetailTab.Activity -> item("activity") {
                        AgentTimeline(
                            agent, store.snapshot?.performance?.takeIf { canSeePicks }, store.todaysPicks, store.todaysParlays,
                            store.todaysGenerationRun, Modifier.padding(horizontal = 20.dp, vertical = 14.dp),
                        )
                        AgentHistoryLink(
                            totalCount = store.fullBetHistory.size,
                            loading = canSeePicks && isHistoryLoading(store) && store.fullBetHistory.isEmpty(),
                            locked = !canSeePicks, onTap = onHistory,
                            modifier = Modifier.padding(horizontal = 20.dp),
                        )
                    }
                }
                if (showResearch) {
                    item("researchControls") {
                        Column(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 14.dp),
                            verticalArrangement = Arrangement.spacedBy(22.dp),
                        ) {
                            controls()
                            AgentStats(store.snapshot?.performance, locked = !canSeePicks)
                            if (tab == DetailTab.Picks) {
                                DetailHistoryButton(onHistory, Modifier.align(Alignment.CenterHorizontally))
                            }
                        }
                    }
                }
                if (tab != DetailTab.Performance && !working) {
                    item("feedback") {
                        AgentPickFeedbackCard(userId, agent, bets.ifEmpty { store.fullBetHistory.take(20) },
                            Modifier.padding(horizontal = 20.dp, vertical = 12.dp))
                    }
                }
                if (disclaimer != null) item("disclaimer") { disclaimer() }
            }
        }
    }
}

@Composable
private fun DetailHistoryButton(onHistory: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier.heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onHistory),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Icon(Icons.Outlined.History, null, Modifier.size(17.dp), tint = AppColors.appTextSecondary)
        Text("History", color = AppColors.appTextSecondary, fontSize = 14.sp)
    }
}

@Composable
private fun DetailMessage(message: String, locked: Boolean = false) {
    Column(Modifier.fillMaxWidth().padding(26.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        if (locked) Icon(Icons.Outlined.Lock, null, tint = AppColors.appTextSecondary)
        Text(message, Modifier.padding(top = 10.dp), color = AppColors.appTextSecondary, fontSize = 15.sp)
    }
}

@Composable
internal fun AgentDetailTopBar(agent: Agent? = null, onSettings: (() -> Unit)? = null) {
    val nav = LocalAppNavigator.current
    Row(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 13.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically) {
        DetailIconButton(Icons.AutoMirrored.Rounded.ArrowBack, "Back") { nav.popAgents() }
        Row(Modifier.weight(1f).padding(horizontal = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically) {
            if (agent != null) {
                AgentMascot(agent.spriteIndex, agent.avatarColor, 26.dp, identity = agent.id, paused = !agent.isActive)
                Text(agent.name, color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (onSettings != null) DetailIconButton(Icons.Outlined.Settings, "Settings", onSettings)
        else Spacer(Modifier.width(48.dp))
    }
}

@Composable
private fun DetailIconButton(icon: ImageVector, label: String, onClick: () -> Unit) {
    IconButton(onClick = onClick) {
        Box(Modifier.size(40.dp).background(AppColors.appSurfaceMuted, CircleShape), contentAlignment = Alignment.Center) {
            Icon(icon, label, Modifier.size(22.dp), tint = AppColors.appTextPrimary)
        }
    }
}

internal data class BetRowLabels(val title: String, val subtitle: String, val price: String)

internal fun detailBetLabels(item: AgentBetItem): BetRowLabels {
    val pick = (item as? AgentBetItem.Pick)?.pick
    val parlay = (item as? AgentBetItem.Parlay)?.parlay
    val title = when (item) {
        is AgentBetItem.Pick -> item.pick.pickSelection.ifBlank { PickTicketFormat.market(item.pick) }
        is AgentBetItem.Parlay -> (if (item.parlay.isWeekly) "Weekly · " else "") + "${item.parlay.displayLegsCount}-leg parlay"
    }
    val teams = pick?.awayHomeNames()
    val subtitle = when {
        pick != null && teams != null -> {
            val away = PickTicketFormat.teamCode(teams.first, pick.sport)
            val home = PickTicketFormat.teamCode(teams.second, pick.sport)
            "${pick.sport.label} · $away at $home"
        }
        pick != null -> listOf(pick.sport.label, pick.matchup).filter(String::isNotBlank).joinToString(" · ")
        else -> parlay?.legs?.map { it.sport.label }?.distinct()?.joinToString(" · ").orEmpty()
            .ifBlank { parlay?.sport?.label.orEmpty() }
    }
    val price = (pick?.odds ?: parlay?.combinedOdds)?.takeIf(String::isNotBlank) ?: "—"
    return BetRowLabels(title, subtitle, price)
}

@Composable
internal fun DetailBetRow(item: AgentBetItem, onClick: () -> Unit, history: Boolean = false) {
    val (title, subtitle, price) = remember(item) { detailBetLabels(item) }
    val pick = (item as? AgentBetItem.Pick)?.pick
    val teams = pick?.awayHomeNames()
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)
        .heightIn(min = 80.dp).padding(horizontal = 20.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
            if (pick != null && teams != null) {
                PickTeamAvatar(PickTicketFormat.teamVisual(teams.first, pick.sport), 32.dp, Modifier.align(Alignment.TopStart))
                PickTeamAvatar(PickTicketFormat.teamVisual(teams.second, pick.sport), 32.dp, Modifier.align(Alignment.BottomEnd))
            } else {
                Box(Modifier.size(42.dp).background(AppColors.appSurfaceMuted, CircleShape), contentAlignment = Alignment.Center) {
                    Icon(pick?.sport?.iconVector() ?: Icons.Outlined.Layers, null,
                        tint = AppColors.appTextPrimary, modifier = Modifier.size(22.dp))
                }
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, fontWeight = FontWeight.SemiBold, fontSize = 16.sp, lineHeight = 20.sp, color = AppColors.appTextPrimary)
            val date = if (history) " · ${PickTicketFormat.gameDate(item.gameDate)}" else ""
            Text(subtitle + date, fontSize = 14.sp, lineHeight = 18.sp, color = AppColors.appTextSecondary)
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(price, color = AppColors.appTextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
            if (item.result == AgentPick.PickResultStatus.PENDING) {
                Text(PickTicketFormat.units(item.units), color = AppColors.appTextSecondary, fontSize = 14.sp)
            } else {
                Text(item.result.ticketLabel, fontWeight = FontWeight.Medium, color = item.result.ticketColor, fontSize = 13.sp)
            }
        }
    }
}

/** Trigger metadata keeps the last phase until the next tool call or submission. */
internal fun generationActivity(run: TriggerV3RunMetadata?): AgentAction {
    val tool = run?.currentTool.orEmpty()
    return when {
        run?.phase == "done" -> AgentAction.Done
        run?.phase == "submitting" -> AgentAction.Streaming
        tool.startsWith("Reading ") || tool.startsWith("Reviewing ") -> AgentAction.Reading
        tool.startsWith("Scanning ") || tool.startsWith("Looking for ") -> AgentAction.Searching
        tool.isBlank() && run?.phase == "loading_slate" -> AgentAction.Searching
        else -> AgentAction.Working
    }
}
