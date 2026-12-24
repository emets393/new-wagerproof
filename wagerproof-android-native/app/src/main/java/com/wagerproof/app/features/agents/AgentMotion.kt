package com.wagerproof.app.features.agents

import android.animation.ValueAnimator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.MotionDurationScale
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlin.math.PI
import kotlin.math.sin

/** One draw-phase clock for the screen. Sorting or backgrounding must not replay new picks. */
internal class AgentClock {
    val time = mutableLongStateOf(-1L)
    var elapsedMs = 0.0
    private var nextCue = 0L
    private val latest = mutableMapOf<String, Long>()

    // First render and recycled rows only display the unread badge. Consume
    // simultaneous arrivals together so they never queue up behind one another.
    fun claimArrival(id: String, created: Long, visibleSince: Long, now: Long): Boolean {
        if (now < 0 || created <= visibleSince || created <= (latest[id] ?: 0L)) return false
        latest[id] = created
        if (now < nextCue) return false
        nextCue = now + 5000L
        return true
    }
}

private val unboundClock = AgentClock()
internal val LocalAgentClock = staticCompositionLocalOf { unboundClock }

@Composable
private fun rememberRunningClock(enabled: Boolean): AgentClock {
    val clock = remember { AgentClock() }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(enabled, lifecycle) {
        if (!enabled) {
            clock.time.longValue = -1L
            return@LaunchedEffect
        }
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            var previous = 0L
            while (isActive) {
                val scale = coroutineContext[MotionDurationScale]?.scaleFactor ?: 1f
                if (scale <= 0 || !ValueAnimator.areAnimatorsEnabled()) {
                    clock.time.longValue = -1L
                    previous = 0
                    delay(500)
                    continue
                }
                withFrameMillis { now ->
                    if (previous != 0L) clock.elapsedMs += (now - previous) / scale.toDouble()
                    previous = now
                    clock.time.longValue = clock.elapsedMs.toLong()
                }
            }
        }
    }
    return clock
}

@Composable
internal fun AgentMotionProvider(enabled: Boolean, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalAgentClock provides rememberRunningClock(enabled), content = content)
}

/** Standalone faces, such as the chat welcome, can live outside a hub or profile. */
@Composable
internal fun agentClock(static: Boolean = false): AgentClock {
    val clock = LocalAgentClock.current
    return if (!static && clock === unboundClock) rememberRunningClock(true) else clock
}

/** The transition starts at the last visible pose, including an interrupted blend. */
internal class AgentTrack {
    private var active: AgentAction? = null
    private var trigger = 0
    private var started = 0L
    var age = 0f
        private set
    private var duration = .24f
    private var anchor: AgentFrame? = null
    private var from: AgentFrame? = null
    private var last: AgentFrame? = null

    fun frame(
        now: Long,
        seed: Int,
        action: AgentAction,
        compact: Boolean,
        reaction: Int = 0,
        knownAge: Float? = null,
    ): AgentFrame {
        if (now < 0L) {
            active = null
            anchor = null
            from = null
            last = null
            return AgentChoreography.frame(0f, seed, action, 0f, compact, reduced = true)
        }
        if (active != action || reaction != trigger) {
            val leavingSymbol = active == AgentAction.Blocked || active == AgentAction.Thinking || active == AgentAction.Alerting
            duration = when {
                leavingSymbol -> .38f
                action == AgentAction.Bounce -> .06f
                action == AgentAction.TuneUp || action == AgentAction.TuneDown ||
                    action == AgentAction.TypingLeft || action == AgentAction.TypingRight -> .075f
                action == AgentAction.Nod -> .12f
                action == AgentAction.Blocked || action == AgentAction.Thinking -> .075f
                else -> .24f
            }
            active = action
            trigger = reaction
            started = now
            val restoreFromLeft = leavingSymbol && last?.let { maxOf(it.dots, it.mark) > .95f } == true
            from = if (restoreFromLeft) last?.copy(yaw = -150f) else last
            anchor = if (from == null) null else {
                AgentChoreography.frame(now / 1000f, seed, action, knownAge ?: 0f, compact, reaction = reaction).also {
                    if (restoreFromLeft) it.yaw = 0f
                }
            }
        }
        val elapsed = ((now - started) / 1000f).coerceAtLeast(0f)
        age = knownAge ?: elapsed
        val target = AgentChoreography.frame(now / 1000f, seed, action, age, compact, reaction = reaction)
        if (elapsed >= duration) {
            anchor = null
            from = null
        }
        return (from?.blend(target, elapsed.ramp(0f, duration), anchor) ?: target).also { last = it }
    }
}

internal fun Float.ramp(start: Float, end: Float): Float {
    val t = ((this - start) / (end - start)).coerceIn(0f, 1f)
    return t * t * (3f - 2f * t)
}

internal fun wave(turns: Float) = sin(turns * 2f * PI.toFloat())

private val agentTapActions = listOf(AgentAction.Wink, AgentAction.Bounce, AgentAction.Nod, AgentAction.Spin, AgentAction.Done)

internal fun agentTapAction(taps: Int): AgentAction? =
    if (taps <= 0) null else agentTapActions[(taps - 1) % agentTapActions.size]
