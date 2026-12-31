package com.wagerproof.app.features.home

import android.os.SystemClock
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.rememberUpdatedState
import kotlinx.coroutines.flow.collectLatest
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.keyframes
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.wagerproof.app.features.agents.AgentColorPalette
import com.wagerproof.app.features.agents.AgentFrame
import com.wagerproof.app.features.agents.AgentRenderer
import com.wagerproof.app.features.agents.CrownMetal
import com.wagerproof.app.features.agents.agentMotionSeed
import com.wagerproof.app.features.agents.crownGlint
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.core.design.agents.agentMascotColor
import com.wagerproof.core.design.agents.drawStaticAgentMascot
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.HomePick
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import java.time.Instant
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

/** One clock for every visible face. Read only in Canvas so frames never recompose a pick row. */
internal class MatchMotion(val list: LazyListState, val reduced: Boolean) {
    val lead = mutableLongStateOf(0)
    val behind = mutableLongStateOf(0)
    val moving by derivedStateOf { list.isScrollInProgress }
    val revealed = mutableStateMapOf<String, Boolean>()
    /** Row and agent key, with the line that agent is saying. */
    var speech by mutableStateOf<Pair<String, String>?>(null)
    var presenting by mutableStateOf(false)
    private val spoken = hashSetOf<String>()
    private var nextSpeech = 0L

    // Use actual layout order, including after filtering and sorting. The key
    // excludes odds and rationale so a data refresh can't restart the queue.
    fun viewport(picks: Map<String, HomePick>): List<List<String>> {
        if (presenting) return emptyList()
        val layout = list.layoutInfo
        return layout.visibleItemsInfo.mapNotNull { item ->
            val pick = picks[item.key as? String ?: return@mapNotNull null] ?: return@mapNotNull null
            val height = minOf(item.offset + item.size, layout.viewportEndOffset) -
                maxOf(item.offset, layout.viewportStartOffset)
            if (height < item.size * .65f || pick.agents.isEmpty()) return@mapNotNull null
            buildList {
                add(pick.id)
                pick.agents.take(MAX_FACES).forEach { add(pick.id + "|" + it.id) }
                if (pick.agents.size > MAX_FACES) add(pick.id + "|+more")
            }
        }
    }

    suspend fun cascade(rows: List<List<String>>, line: (row: String, agent: String) -> String?) {
        val pending = rows.flatMap { it.drop(1) }.filterNot { it in revealed }
        val start = SystemClock.elapsedRealtime()
        val step = minOf(110L, 680L / maxOf(1, pending.size - 1))
        pending.forEachIndexed { index, key ->
            if (!reduced && !moving) delay(start + index * step - SystemClock.elapsedRealtime())
            revealed[key] = true
        }
        if (moving) return
        val row = rows.firstOrNull { it.first() !in spoken } ?: return
        delay(maxOf(750L, nextSpeech - SystemClock.elapsedRealtime()))
        spoken.add(row.first())
        // An agent with nothing of its own to say stays quiet.
        val text = line(row.first(), row[1].removePrefix(row.first() + "|")) ?: return
        nextSpeech = SystemClock.elapsedRealtime() + 9_000
        speech = row[1] to text
        try { delay(3_200) } finally { speech = null }
    }
}

internal val LocalMatchMotion = staticCompositionLocalOf<MatchMotion?> { null }

@Composable
internal fun HomeMatchMotion(
    list: LazyListState, picks: List<HomePick>, owner: String?, showing: Boolean, content: @Composable () -> Unit,
) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val context = LocalContext.current
    val reduced = remember(context) { isReduceMotionEnabled(context) }
    val day = HomeFeedFormat.dateKey(Instant.now())
    val clock = remember(list, owner, day, reduced) { MatchMotion(list, reduced) }
    val hasMatches = remember(picks) { picks.any { it.agents.isNotEmpty() } }
    val latest by rememberUpdatedState(remember(picks) { picks.associateBy { it.id } })
    LaunchedEffect(clock, lifecycle, showing) {
        if (!showing) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            snapshotFlow { clock.moving to clock.viewport(latest) }.collectLatest { (_, rows) ->
                clock.cascade(rows) { row, agent -> latest[row]?.let { AgentVoice.line(it, agent) } }
            }
        }
    }
    val ticking = showing && hasMatches && !clock.reduced && !clock.moving
    LaunchedEffect(clock, lifecycle, ticking) {
        if (!ticking) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            var previous = 0L
            while (isActive) {
                withFrameMillis { ms ->
                    if (previous != 0L) {
                        clock.lead.longValue += (ms - previous).coerceIn(0, 80)
                        if (clock.lead.longValue - clock.behind.longValue >= 100) {
                            clock.behind.longValue = clock.lead.longValue
                        }
                    }
                    previous = ms
                }
                delay(24)
            }
        }
    }
    CompositionLocalProvider(LocalMatchMotion provides clock, content = content)
}

@Composable
internal fun MatchPortrait(
    pick: HomePick, agent: HomePick.AgentRef, rank: Int?, position: Int, working: Boolean, modifier: Modifier, inFeed: Boolean = true,
) {
    val motion = LocalMatchMotion.current.takeIf { inFeed }
    val key = pick.id + "|" + agent.id
    val color = remember(agent.color) { agentMascotColor(AgentColorPalette.primary(agent.color)) }
    val metal = remember(rank, color) { CrownMetal.forRank(rank, color) }
    val seed = remember(key) { agentMotionSeed(agent.spriteIndex, key) }
    val visible by remember(motion, pick.id) {
        derivedStateOf { motion == null || motion.list.layoutInfo.visibleItemsInfo.any { it.key == pick.id } }
    }
    val ready = motion == null || motion.reduced || motion.revealed[key] == true
    val pop = remember(motion, key) { Animatable(if (ready) 1f else 0f) }
    LaunchedEffect(ready, key, motion) {
        if (ready && pop.value == 0f) {
            if (motion?.moving == true) { pop.snapTo(1f); return@LaunchedEffect }
            pop.snapTo(.22f)
            pop.animateTo(1f, keyframes {
                durationMillis = 385
                1.13f at 177
                .97f at 285
            })
        }
    }
    Box(modifier.size(34.dp).graphicsLayer {
        alpha = (pop.value * 2).coerceAtMost(1f)
        translationY = (1 - pop.value) * 7.dp.toPx()
        scaleX = pop.value
        scaleY = pop.value
        rotationZ = (1 - pop.value) * 14
    }) {
        if (ready && visible && motion?.moving != true) {
            val renderer = remember { AgentRenderer() }
            val path = remember { Path() }
            val frame = remember { AgentFrame() }
            Canvas(Modifier.size(34.dp)) {
                val ms = if (position == 0) motion?.lead?.longValue ?: 0L else motion?.behind?.longValue ?: 0L
                val t = (ms % 3600000) * .001f + seed * .137f
                // Read the title and reason line, then glance toward the viewer for a beat.
                val glance = ((cos(t * .72f) - .78f) / .22f).coerceIn(0f, 1f)
                frame.yaw = -31f + 30f * glance
                frame.pitch = -7f + 12f * sin(1.4f * t)
                frame.roll = 9f + 4f * sin(t)
                frame.y = 2.2f * cos(1.9f * t)
                frame.smile = glance
                frame.blinkL = if (ms == 0L) 0f else (1f - abs(t % 4.4f - .12f) / .09f).coerceAtLeast(0f)
                frame.blinkR = frame.blinkL
                if (pick.hasMassiveSignal) drawFlame(t, path, position == 0)
                renderer.draw(this, agent.spriteIndex, color, frame, metal = metal, glint = crownGlint(ms, seed))
            }
        } else if (ready) {
            Canvas(Modifier.size(34.dp)) {
                scale(-1f, 1f) { drawStaticAgentMascot(agent.spriteIndex, color) }
            }
        }
        if (working) AgentThinkingBubble(Modifier.offset(x = (-12).dp, y = (-12).dp))
    }
}

// Curved, independently moving tips and rising sparks extend past the top of the head.
// The flame is painted after the price in the parent row, so its tips can cross the odds.
private fun DrawScope.drawFlame(t: Float, path: Path, lead: Boolean) {
    val unit = size.width
    val heat = if (lead) 1f else .67f
    drawCircle(Color(0x1AFF6A09), unit * .54f, Offset(unit * .5f, unit * .14f))
    repeat(5) { i ->
        val phase = t * 7.2f + i * 2.3f
        val x = unit * (.14f + i * .18f)
        val y = unit * .34f
        val height = unit * (.89f - abs(i - 2) * .15f + .105f * sin(phase)) * heat
        val sway = unit * .12f * cos(phase * .69f)
        repeat(3) { layer ->
            val h = height * (1f - .23f * layer)
            val w = unit * (.17f - .04f * layer)
            path.rewind()
            path.moveTo(x - w, y)
            path.cubicTo(x - w, y - .46f * h, x + sway, y - .51f * h, x - sway * .5f, y - h)
            path.cubicTo(x + w + sway, y - .59f * h, x + w, y - .42f * h, x + w, y)
            path.close()
            drawPath(path, when (layer) {
                0 -> Color(0xEDFF4824)
                1 -> Color(0xFFFF9D14)
                else -> Color(0xFFFFEC86)
            })
        }
        if (lead) {
            val age = (t * 1.36f + i * .37f) % 1f
            drawCircle(Color(0xFFFFB53B), unit * .039f * (1f - age), Offset(x + sway, -age * unit * .65f), 1f - age)
        }
    }
}
