package com.wagerproof.app.features.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.outlined.CalendarToday
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.components.AgentGradeButton
import com.wagerproof.app.features.agents.components.AgentGradeStamp
import com.wagerproof.app.features.agents.medals.AgentMedalShelf
import com.wagerproof.app.features.agents.components.AgentDetailHero
import com.wagerproof.app.features.agents.components.AgentDetailTabs
import com.wagerproof.app.features.agents.components.AgentPerformanceCharts
import com.wagerproof.app.features.agents.components.DetailTab
import com.wagerproof.app.features.agents.components.PastWeek
import com.wagerproof.app.features.agents.components.ProfileCollapse
import com.wagerproof.app.features.agents.components.ProfileEmpty
import com.wagerproof.app.features.agents.components.ProfileHeading
import com.wagerproof.app.features.agents.components.ProfileLoading
import com.wagerproof.app.features.agents.components.ProfileNote
import com.wagerproof.app.features.agents.components.TicketDeletion
import com.wagerproof.app.features.agents.components.agentPastWeek
import com.wagerproof.app.features.agents.components.agentTickets
import com.wagerproof.app.features.agents.components.agentTimeline
import com.wagerproof.app.features.agents.components.heroFaceHeight
import com.wagerproof.app.features.agents.components.rememberAgentTimeline
import com.wagerproof.app.features.agents.components.rememberTicketDeletion
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.services.TriggerV3RunStatus
import com.wagerproof.core.stores.AgentDetailStore
import com.wagerproof.core.stores.LoadState
import kotlin.math.max
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The "Check again" control beside Today's picks. Owners only. */
internal class AgentCheckAgain(val runsLeft: Int?, val isOpen: Boolean, val onClick: () -> Unit)

private val sidePadding = PaddingValues(horizontal = 20.dp)

/**
 * The profile page shared by the owner's and the public route. Each route owns
 * its actions, sheets and access checks, and passes only what this page shows.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AgentDetailScaffold(
    agent: Agent,
    store: AgentDetailStore,
    owner: Boolean,
    canSeePicks: Boolean,
    accent: Color,
    /** Today's confirmed tickets. They stay visible while the next check runs. */
    todayItems: List<AgentBetItem>,
    generating: Boolean,
    isRefreshing: Boolean,
    onRefresh: () -> Unit,
    onHistory: () -> Unit,
    /** Opens one day's tickets at the tapped position. */
    onSelect: (List<AgentBetItem>, Int) -> Unit,
    /** Run progress, the first swipe of the day, or the empty state. */
    today: @Composable () -> Unit,
    feedback: @Composable () -> Unit,
    /** Changes when the owner refreshes, so a visible Activity tab reloads. */
    refreshCount: Int = 0,
    message: AgentMessage? = null,
    /** A short live status beside the heading. It replaces [checkAgain]. */
    reviewStatus: String? = null,
    checkAgain: AgentCheckAgain? = null,
    onShare: (() -> Unit)? = null,
    canShare: Boolean = false,
    onSettings: (() -> Unit)? = null,
    /** Beside the sports, on the same line. */
    status: (@Composable () -> Unit)? = null,
    /** Under the four headline numbers. */
    controls: @Composable () -> Unit = {},
    /** Under every tab. */
    footer: @Composable () -> Unit = {},
) {
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    var tab by rememberSaveable(agent.id) { mutableStateOf(DetailTab.Picks) }

    // The first review of the day, and a run with nothing to show yet.
    val large = owner && canSeePicks && todayItems.isEmpty()
    val collapse = remember(list, large, density) {
        val height = with(density) { heroFaceHeight(large).toPx() }
        ProfileCollapse { if (list.firstVisibleItemIndex > 0) 1f else list.firstVisibleItemScrollOffset / height }
    }

    // Grouping a long history is not free, so do it when tickets change and
    // never while scrolling.
    val live by rememberUpdatedState(todayItems)
    val sortedLive by remember { derivedStateOf { live.sortedWith(AgentTally.chronological) } }
    val items by remember(store) { derivedStateOf { AgentTally.items(store) } }
    val createdAt by rememberUpdatedState(agent.createdAt)
    val slateDay = AgentDay.slate.today
    val pastWeek by remember(store, slateDay) {
        derivedStateOf {
            if (store.performanceLoadState == LoadState.Loaded || store.performancePicks.isNotEmpty()) {
                val days = agentPastDays(items, live.mapTo(HashSet()) { it.id }, createdAt)
                PastWeek.Ready(days, agentWeekTally(live, days, slateDay))
            } else if (store.performanceLoadState is LoadState.Failed) PastWeek.Failed else PastWeek.Loading
        }
    }
    val timeline = rememberAgentTimeline(store, owner, visible = canSeePicks && tab == DetailTab.Activity, generating, refreshCount)
    val events = if (!canSeePicks || tab != DetailTab.Activity) emptyMap() else {
        val runs = store.activityRuns
        val latest = store.todaysGenerationRun
        val today = AgentDay.local.today
        remember(items, runs, latest, agent, owner, today) {
            val local = AgentDay.local
            AgentActivityEvent.build(items, runs, latest, agent, owner).groupBy { local.key(it.date) }
        }
    }
    val deletion = rememberTicketDeletion(if (owner) store else null)

    val action = profileAction(agent, store, generating, isRefreshing)
    val celebrate = rememberCelebration(agent.id, if (canSeePicks && store.snapshot != null) todayItems else null, action == null && agent.isActive && !reduceMotion)

    // Fills a short tab, so its content can still sit under pinned tabs.
    var filler by remember { mutableIntStateOf(0) }
    LaunchedEffect(list) {
        snapshotFlow {
            val info = list.layoutInfo
            val end = info.visibleItemsInfo.lastOrNull { it.key == FILLER } ?: return@snapshotFlow null
            // With its top scrolled away, the tab is already taller than the screen.
            val start = info.visibleItemsInfo.firstOrNull { it.key == PANEL } ?: return@snapshotFlow 0
            val header = info.visibleItemsInfo.firstOrNull { it.key == TABS }?.size ?: return@snapshotFlow null
            max(0, info.viewportSize.height - header - (end.offset - start.offset))
        }.collect { needed -> if (needed != null && needed != filler) filler = needed }
    }

    Column(Modifier.fillMaxSize()) {
        AgentDetailTopBar(
            agent, collapse, onShare = onShare, canShare = canShare, onSettings = onSettings,
            onTitle = { scope.launch { if (reduceMotion) list.scrollToItem(0) else list.animateScrollToItem(0) } },
        )
        PullToRefreshBox(isRefreshing = isRefreshing, onRefresh = onRefresh, modifier = Modifier.weight(1f)) {
            LazyColumn(Modifier.fillMaxSize(), state = list) {
                item("hero") {
                    AgentDetailHero(
                        agent, store.snapshot?.performance, accent, canSeePicks, activity = action, celebrate = celebrate,
                        collapse = collapse, large = large, message = message?.takeIf { tab == DetailTab.Picks },
                        // The breakdown spells out net units, which stay locked, so only the letter shows.
                        grade = {
                            if (canSeePicks) AgentGradeButton(store.snapshot?.performance)
                            else AgentGradeStamp(store.snapshot?.performance, size = 32.dp)
                        },
                        status = status, controls = controls,
                    )
                }
                stickyHeader(key = TABS) {
                    AgentDetailTabs(tab) { target ->
                        if (target == tab) return@AgentDetailTabs
                        val pinned = list.firstVisibleItemIndex > 0
                        // Each tab opens at its top with the header still tucked away.
                        // Reserve the room first, then measure what the tab really needs.
                        if (pinned) filler = list.layoutInfo.viewportSize.height
                        tab = target
                        if (pinned) scope.launch { list.scrollToItem(1) }
                    }
                }
                item(PANEL) { Spacer(Modifier.height(6.dp)) }
                if (!canSeePicks) {
                    item("locked") { AgentPicksLocked() }
                } else when (tab) {
                    DetailTab.Picks -> picksTab(
                        store, accent, owner, generating, sortedLive, slateDay, pastWeek, items.size, reviewStatus, checkAgain,
                        deletion, onHistory, onSelect, today, feedback,
                    )
                    DetailTab.Performance -> item("performance") {
                        val load = store.performanceLoadState
                        val empty = store.performancePicks.isEmpty() && store.performanceParlays.isEmpty()
                        when {
                            empty && (load == LoadState.Idle || load == LoadState.Loading) -> ProfileLoading(160)
                            load is LoadState.Failed -> ProfileNote("Couldn’t load performance. Pull down to retry.", 120)
                            else -> AgentPerformanceCharts(items, agent.preferredSports, Modifier.padding(sidePadding)) {
                                AgentMedalShelf(agent.id, items)
                            }
                        }
                    }
                    DetailTab.Activity -> when {
                        store.snapshot != null -> agentTimeline(timeline, store, agent, owner, items, events, sidePadding)
                        store.snapshotLoadState is LoadState.Failed ->
                            item("activity.failed") { ProfileNote("Couldn’t load activity. Pull down to retry.", 120) }
                        else -> item("activity.loading") { ProfileLoading(160) }
                    }
                }
                item("footer") {
                    Box(Modifier.fillMaxWidth().navigationBarsPadding().padding(sidePadding).padding(top = 20.dp, bottom = 54.dp)) { footer() }
                }
                // Always at least a pixel, so it is laid out and can be measured against.
                item(FILLER) { Spacer(Modifier.height(with(density) { filler.coerceAtLeast(1).toDp() })) }
            }
        }
    }
}

private const val TABS = "tabs"
private const val PANEL = "panel"
private const val FILLER = "filler"

private fun LazyListScope.picksTab(
    store: AgentDetailStore,
    accent: Color,
    owner: Boolean,
    generating: Boolean,
    live: List<AgentBetItem>,
    slateDay: String,
    pastWeek: PastWeek,
    historyCount: Int,
    reviewStatus: String?,
    checkAgain: AgentCheckAgain?,
    deletion: TicketDeletion,
    onHistory: () -> Unit,
    onSelect: (List<AgentBetItem>, Int) -> Unit,
    today: @Composable () -> Unit,
    feedback: @Composable () -> Unit,
) {
    if (store.snapshot == null) {
        item("picks.pending") {
            if (store.snapshotLoadState is LoadState.Failed) ProfileNote("Couldn’t load picks. Pull down to retry.", 120)
            else ProfileLoading(120)
        }
    } else {
        item("picks.heading") {
            Row(
                Modifier.fillMaxWidth().padding(sidePadding).padding(top = 6.dp).heightIn(min = 44.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
            ) {
                ProfileHeading("Today’s picks", Modifier.weight(1f))
                if (reviewStatus != null) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Box(Modifier.size(6.dp).background(AppColors.appWin, CircleShape))
                        Text(reviewStatus, color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    }
                } else if (checkAgain != null) CheckAgainButton(checkAgain)
            }
        }
        // The owner's review card changes form but never leaves the feed.
        if (owner || generating || live.isEmpty()) item("picks.today") { Box(Modifier.fillMaxWidth().padding(sidePadding)) { today() } }
        agentTickets("live", live, accent, deletion, sidePadding, day = slateDay, onSelect = onSelect)
        agentPastWeek(pastWeek, accent, deletion, sidePadding, onSelect)
    }
    item("picks.history") { HistoryRow(store.performanceLoadState, historyCount, onHistory) }
    item("picks.feedback") {
        Column(Modifier.padding(sidePadding)) {
            HorizontalDivider(thickness = 0.5.dp, color = AppColors.appBorder)
            feedback()
        }
    }
}

@Composable
private fun CheckAgainButton(state: AgentCheckAgain) {
    val left = state.runsLeft?.let { "$it manual ${if (it == 1) "run" else "runs"} left today" }
    Row(
        Modifier.heightIn(min = 44.dp).clickable(role = Role.Button, onClick = state.onClick)
            .semantics { if (left != null) stateDescription = left },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Icon(if (state.isOpen) Icons.Rounded.Close else Icons.Rounded.Refresh, null, Modifier.size(16.dp), tint = AppColors.appTextSecondary)
        Text(if (state.isOpen) "Close" else "Check again", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun HistoryRow(load: LoadState, count: Int, onHistory: () -> Unit) {
    Column(Modifier.padding(sidePadding).padding(top = 14.dp)) {
        HorizontalDivider(thickness = 0.5.dp, color = AppColors.appBorder)
        Row(
            Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onHistory).heightIn(min = 52.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(Icons.Outlined.History, null, Modifier.size(20.dp), tint = AppColors.appTextPrimary)
            Text("Show full history", Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
            when (load) {
                LoadState.Loading -> CircularProgressIndicator(Modifier.size(18.dp), color = AppColors.appTextSecondary, strokeWidth = 2.dp)
                is LoadState.Failed -> Text("Pull to retry", color = AppColors.appTextSecondary, fontSize = 12.sp)
                else -> Text("$count", color = AppColors.appTextSecondary, fontSize = 15.sp)
            }
            Icon(Icons.Rounded.ChevronRight, null, Modifier.size(18.dp), tint = AppColors.appTextSecondary)
        }
    }
}

/** Shown when a day has no tickets and the viewer can't start a review. */
@Composable
internal fun NoPicksYet(detail: String? = null) = ProfileEmpty(Icons.Outlined.CalendarToday, "No picks yet", detail)

/** True for one celebration after a new ticket arrives on a loaded, idle profile. */
@Composable
private fun rememberCelebration(agentId: String, tickets: List<AgentBetItem>?, idle: Boolean): Boolean {
    val clock = LocalAgentClock.current
    val ids = tickets?.mapTo(HashSet()) { it.id }
    val seen = remember(agentId) { arrayOfNulls<Set<String>>(1) }
    var playing by remember(agentId) { mutableStateOf(false) }
    LaunchedEffect(agentId, ids) {
        val before = seen[0]
        seen[0] = ids
        if (!idle || before == null || ids == null || before.containsAll(ids) || clock.time.longValue < 0) return@LaunchedEffect
        try {
            playing = true
            delay(6_200)
        } finally {
            playing = false
        }
    }
    return playing && idle
}

// MARK: - Top bar

/**
 * The hero's face and name fade into the middle of this bar as they scroll
 * away. Leave [agent] out while there is no profile to show.
 */
@Composable
internal fun AgentDetailTopBar(
    agent: Agent? = null,
    collapse: ProfileCollapse? = null,
    onTitle: () -> Unit = {},
    onShare: (() -> Unit)? = null,
    canShare: Boolean = false,
    onSettings: (() -> Unit)? = null,
) {
    val nav = LocalAppNavigator.current
    val actions = listOfNotNull(onShare, onSettings).size
    Box(Modifier.fillMaxWidth().statusBarsPadding().heightIn(min = 54.dp).padding(horizontal = 13.dp, vertical = 3.dp)) {
        if (agent != null && collapse != null) {
            val compact by remember(collapse) { derivedStateOf { collapse.compact } }
            Row(
                // Equal room on both sides keeps the title centered beside one or two actions.
                Modifier.align(Alignment.Center).padding(horizontal = 48.dp * actions.coerceAtLeast(1))
                    .then(
                        // Until it is visible, it can't be tapped or read out.
                        if (compact) Modifier.clickable(role = Role.Button, onClickLabel = "Scroll to the top", onClick = onTitle)
                        else Modifier.clearAndSetSemantics {},
                    )
                    .heightIn(min = 44.dp)
                    .graphicsLayer {
                        alpha = collapse.handoff
                        translationY = 8.dp.toPx() * (1f - collapse.handoff)
                    },
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
            ) {
                AgentMascot(agent.spriteIndex, agent.avatarColor, 27.dp, identity = agent.id, paused = !agent.isActive)
                Text(agent.name, Modifier.widthIn(max = 220.dp).weight(1f, fill = false), color = AppColors.appTextPrimary, fontSize = 17.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        DetailIconButton(Icons.AutoMirrored.Rounded.ArrowBack, "Back", Modifier.align(Alignment.CenterStart)) { nav.popAgents() }
        Row(Modifier.align(Alignment.CenterEnd)) {
            if (onShare != null) DetailIconButton(Icons.Outlined.Share, "Share agent", enabled = canShare, onClick = onShare)
            if (onSettings != null) DetailIconButton(Icons.Outlined.Settings, "Agent settings", onClick = onSettings)
        }
    }
}

@Composable
private fun DetailIconButton(icon: ImageVector, label: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    IconButton(onClick = onClick, modifier = modifier, enabled = enabled) {
        Box(Modifier.size(40.dp).background(AppColors.appSurfaceMuted, CircleShape), contentAlignment = Alignment.Center) {
            Icon(icon, label, Modifier.size(22.dp), tint = AppColors.appTextPrimary.copy(alpha = if (enabled) 1f else .4f))
        }
    }
}

// MARK: - What the agent is doing

/** Null when idle. A paused agent sleeps on its own, so it is also null. */
private fun profileAction(agent: Agent, store: AgentDetailStore, generating: Boolean, refreshing: Boolean): AgentAction? = when {
    generating -> reviewAction(store.liveRunState)
    store.snapshotLoadState is LoadState.Failed || store.lastGenerationError != null -> AgentAction.Blocked
    !agent.isActive -> null
    refreshing -> AgentAction.Refresh
    else -> null
}

/**
 * Follows the run's phase, because a tool label can outlive the phase that set
 * it. Before a run reports anything, the server is still queueing it.
 */
internal fun reviewAction(run: TriggerV3RunStatus?): AgentAction = when {
    run == null -> AgentAction.Waiting
    run.isTerminal -> if (run.isSuccessful) AgentAction.Refresh else AgentAction.Blocked
    else -> when (run.metadata.phase) {
        "queued", "starting" -> AgentAction.Waiting
        "loading_slate" -> AgentAction.Searching
        "analyzing" -> if ((run.metadata.toolCalls ?: 0) > 0) AgentAction.Reading else AgentAction.Working
        "finalizing", "submitting" -> AgentAction.Streaming
        "done" -> AgentAction.Refresh
        else -> AgentAction.Working
    }
}
