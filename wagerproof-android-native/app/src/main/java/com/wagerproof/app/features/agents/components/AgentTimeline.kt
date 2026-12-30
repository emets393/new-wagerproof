package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Block
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.PriorityHigh
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentActivityEvent
import com.wagerproof.app.features.agents.AgentDay
import com.wagerproof.app.features.agents.AgentTimelineDays
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.stores.AgentDetailStore
import com.wagerproof.core.stores.LoadState
import java.time.ZoneId
import java.util.Date

/**
 * Every recorded check, published ticket and grade, grouped by local day.
 *
 * Owners get the run ledger, which includes passes and failed checks. Everyone
 * else gets only what the authorized snapshot and pick history already carry.
 * Settings changes have no stored event, so none appear here.
 */
@Stable
internal class AgentTimelineState(private val store: AgentDetailStore, private val owner: Boolean) {
    var dayCount by mutableIntStateOf(7)
    var retries by mutableIntStateOf(0)

    /** The ledger only answers the owner, and only with server-side access. */
    val canLoadRuns: Boolean get() = owner && store.serverCanViewAgentPicks

    val oldestRunDay: String?
        get() = store.activityRuns.mapNotNull { AgentDay.instant(it.startedAt) }.minOrNull()?.let(AgentDay.local::key)

    /**
     * Load pages until they cover the visible days. Days beyond the oldest
     * loaded run stay hidden, because they would wrongly look quiet.
     */
    suspend fun load() {
        if (!canLoadRuns || store.isVisualFixture) return
        store.loadActivity()
        val start = AgentDay.local.key(daysAgo = dayCount - 1)
        while (store.activityLoadState == LoadState.Loaded && store.hasMoreActivity) {
            val oldest = oldestRunDay ?: break
            if (oldest < start) break
            val count = store.activityRuns.size
            store.loadActivity(older = true)
            if (store.activityRuns.size == count) break
        }
    }
}

/** Restarts when a run begins or ends, so its row is current. */
@Composable
internal fun rememberAgentTimeline(
    store: AgentDetailStore, owner: Boolean, visible: Boolean, generating: Boolean, refreshCount: Int,
): AgentTimelineState {
    val state = remember(store, owner) { AgentTimelineState(store, owner) }
    if (visible) {
        LaunchedEffect(state, state.dayCount, state.retries, refreshCount, generating, state.canLoadRuns) { state.load() }
    }
    return state
}

internal fun LazyListScope.agentTimeline(
    state: AgentTimelineState,
    store: AgentDetailStore,
    agent: Agent,
    owner: Boolean,
    items: List<AgentBetItem>,
    events: Map<String, List<AgentActivityEvent>>,
    padding: PaddingValues,
) {
    val picksReady = store.performanceLoadState == LoadState.Loaded || items.isNotEmpty()
    val runs = state.canLoadRuns
    val activity = store.activityLoadState
    val runsPending = runs && !store.isVisualFixture && store.activityRuns.isEmpty() &&
        (activity == LoadState.Idle || activity == LoadState.Loading)
    if (!picksReady && store.performanceLoadState is LoadState.Failed) {
        item("activity.failed") { ProfileNote("Couldn’t load activity. Pull down to retry.", 120) }
        return
    }
    if (!picksReady || runsPending) {
        item("activity.loading") { ProfileLoading(160) }
        return
    }
    val runsFailed = runs && activity is LoadState.Failed
    val loading = runs && activity == LoadState.Loading
    val days = AgentTimelineDays.of(
        count = state.dayCount, firstEvent = events.keys.minOrNull(), createdAt = agent.createdAt,
        partialFrom = if (runs && store.hasMoreActivity) state.oldestRunDay else null, day = AgentDay.local,
    )
    if (runsFailed) item("activity.runs.failed") {
        Row(Modifier.fillMaxWidth().padding(padding), verticalAlignment = Alignment.CenterVertically) {
            Text("Couldn’t load checks", Modifier.weight(1f), color = AppColors.appTextSecondary, fontSize = 15.sp)
            TextButton(onClick = { state.retries++ }) { Text("Try again", color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold) }
        }
    }
    days.keys.forEach { day ->
        val rows = events[day].orEmpty()
        item("activity.$day") {
            Row(Modifier.fillMaxWidth().padding(padding).padding(top = 18.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(AgentDay.local.label(day), Modifier.weight(1f).semantics { heading() },
                    color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                // Older days already carry their date in the label.
                if (day >= AgentDay.local.key(daysAgo = 1)) {
                    Text(AgentDay.local.short(day), color = AppColors.appTextSecondary, fontSize = 12.sp)
                }
            }
        }
        if (rows.isEmpty()) {
            item("activity.$day.empty") {
                // Without the ledger, silence is not proof that nothing ran.
                Text(if (runs && !runsFailed) "No activity" else "No picks or results",
                    Modifier.padding(padding).padding(vertical = 8.dp), color = AppColors.appTextSecondary, fontSize = 13.sp)
            }
        } else {
            items(rows.size, key = { "activity.$day.${rows[it].id}" }, contentType = { "event" }) { index ->
                ActivityRow(rows[index], last = index == rows.lastIndex, modifier = Modifier.padding(padding))
            }
        }
    }
    if (days.hasOlder) item("activity.older") {
        Column(Modifier.padding(padding).padding(top = 14.dp)) {
            HorizontalDivider(thickness = 0.5.dp, color = AppColors.appBorder)
            Row(
                Modifier.fillMaxWidth().clickable(enabled = !loading, role = Role.Button) { state.dayCount += 7 }.heightIn(min = 52.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(Icons.Outlined.History, null, Modifier.size(20.dp), tint = AppColors.appTextPrimary)
                Text(if (loading) "Loading activity…" else "Load earlier activity", Modifier.weight(1f),
                    color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                if (loading) CircularProgressIndicator(Modifier.size(18.dp), color = AppColors.appTextSecondary, strokeWidth = 2.dp)
            }
        }
    }
}

private val AgentActivityEvent.symbol: ImageVector
    get() = when (icon) {
        AgentActivityEvent.Icon.Check -> Icons.Rounded.Check
        AgentActivityEvent.Icon.Auto -> Icons.Rounded.Bolt
        AgentActivityEvent.Icon.Manual -> Icons.Rounded.TouchApp
        AgentActivityEvent.Icon.Pass -> Icons.Rounded.Remove
        AgentActivityEvent.Icon.Canceled -> Icons.Rounded.Block
        AgentActivityEvent.Icon.Problem -> Icons.Rounded.PriorityHigh
        AgentActivityEvent.Icon.Created -> Icons.Rounded.Add
    }

private val AgentActivityEvent.tint: Color
    get() = when (tone) {
        AgentActivityEvent.Tone.Positive -> AppColors.appWin
        AgentActivityEvent.Tone.Active -> AppColors.appAccentBlue
        AgentActivityEvent.Tone.Neutral -> AppColors.appTextSecondary
        AgentActivityEvent.Tone.Problem -> AppColors.appLoss
    }

@Composable
private fun ActivityRow(event: AgentActivityEvent, last: Boolean, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val zone = ZoneId.systemDefault()
    // Follows the phone's 12 or 24 hour setting.
    val time = remember(event.date, zone, context) {
        android.text.format.DateFormat.getTimeFormat(context).format(Date.from(event.date))
    }
    Row(modifier.fillMaxWidth().height(IntrinsicSize.Min).semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.width(31.dp).fillMaxHeight().padding(top = 7.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.size(31.dp).background(event.tint.copy(alpha = .14f), CircleShape), contentAlignment = Alignment.Center) {
                Icon(event.symbol, null, Modifier.size(16.dp), tint = event.tint)
            }
            if (!last) Box(Modifier.padding(top = 5.dp).width(1.dp).weight(1f).background(AppColors.appBorder))
        }
        Column(Modifier.weight(1f).padding(top = 10.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(event.title, Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Medium)
                Text(time, color = AppColors.appTextSecondary, fontSize = 12.sp, lineHeight = 20.sp, style = TabularFigures)
            }
            event.detail?.takeIf(String::isNotBlank)?.let {
                Text(it, color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp)
            }
        }
    }
}
