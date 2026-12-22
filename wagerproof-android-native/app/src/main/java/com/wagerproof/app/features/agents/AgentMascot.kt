package com.wagerproof.app.features.agents

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Star
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.wagerproof.core.design.agents.agentMascotColor
import com.wagerproof.core.design.pixeloffice.PixelOfficeAgent
import com.wagerproof.core.design.tokens.AppColors

/** Changes to the selected silhouette and swatch stay on the same animated character. */
internal class AgentAppearance(sprite: Int, color: Color, private val duration: Float) {
    // Starting shape is a mixture of the last visible silhouettes, not an
    // interrupted animation's destination. Reuse it for both body and eyes.
    val weights = FloatArray(8)
    private var progress = 1f
    private var current = sprite
    private var target = color
    private var startColor = color
    var color = color
    private var started = -1000L

    fun update(sprite: Int, tint: Color, now: Long): Float {
        if (current != sprite || target != tint) {
            for (i in weights.indices) weights[i] *= 1f - progress
            weights[current.takeIf { it in weights.indices } ?: 0] += progress
            current = sprite
            startColor = color
            target = tint
            started = now
        }
        val amount = if (now < 0) 1f else (now - started).toFloat().ramp(0f, duration)
        progress = amount
        color = if (amount >= 1f) target else lerp(startColor, target, amount)
        return amount
    }
}

/** A single canvas carries the face through work, reactions and collapsed status indicators. */
@Composable
internal fun AgentMascot(
    sprite: Int,
    avatarColor: String,
    diameter: Dp,
    pinned: Boolean = false,
    unread: Boolean = false,
    paused: Boolean = false,
    refreshing: Boolean = false,
    lastGeneratedAt: String? = null,
    identity: String = sprite.toString(),
    floating: Boolean = false,
    showcase: Boolean = false,
    working: Boolean = false,
    done: Boolean = false,
    blocked: Boolean = false,
    static: Boolean = false,
    action: AgentAction? = null,
    reaction: Int = 0,
    continuous: Boolean = false,
) {
    val color = remember(avatarColor) { agentMascotColor(AgentColorPalette.primary(avatarColor)) }
    val clock = agentClock(static)
    val seed = remember(sprite, identity, continuous) { agentMotionSeed(if (continuous) 0 else sprite, identity) }
    val reactionKey = remember(identity, lastGeneratedAt) { "$identity:$lastGeneratedAt" }
    val appearance = remember(identity, continuous) { AgentAppearance(sprite, color, if (continuous) 460f else 320f) }
    val renderer = remember { AgentRenderer() }
    val track = remember(clock, identity) { AgentTrack() }
    val activity = action ?: when {
        blocked -> AgentAction.Blocked
        working -> AgentAction.Working
        paused -> AgentAction.Waiting
        refreshing -> AgentAction.Refresh
        done || unread -> AgentAction.Done
        showcase -> AgentAction.Intro
        else -> AgentAction.Idle
    }
    Box(Modifier.size(diameter)) {
        Canvas(Modifier.fillMaxSize()) {
            val ms = if (static) -1L else clock.time.longValue
            val readAge = if (unread && activity == AgentAction.Done && !done) clock.newPicksTime(reactionKey, ms) else null
            val frame = track.frame(ms, seed, activity, !floating && diameter < 80.dp, reaction, readAge)
            val progress = appearance.update(sprite, color, ms)
            val form = if (activity == AgentAction.Building) {
                AgentChoreography.formation(track.age, sprite, reduced = ms < 0L)
            } else null
            val opening = if (form == null || ms < 0L || !continuous) 1f else track.age.ramp(0f, .24f)
            val pigment = if (form == null) appearance.color else lerp(appearance.color, Color.White, opening * .46f * (1f - form.tint))
            renderer.draw(
                this, if (form != null && opening < 1f) form.from else form?.to ?: sprite, pigment, frame,
                previousSprite = if (opening < 1f) sprite else form?.from ?: sprite,
                shapeProgress = if (opening < 1f) opening else form?.fraction ?: progress,
                weights = if (form == null && progress < 1f) appearance.weights else null,
                intro = activity == AgentAction.Intro || activity == AgentAction.MorphPreview || frame.morph > 0f,
                action = activity, age = track.age,
            )
        }
        if (pinned) {
            Box(
                Modifier.align(Alignment.BottomEnd).size(diameter * .36f)
                    .background(AppColors.appAccentAmber, CircleShape)
                    .border(2.dp, AppColors.appSurface, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.Star, "Pinned", Modifier.size(diameter * .21f), tint = Color.White)
            }
        }
        if (unread) {
            Box(
                Modifier.align(Alignment.TopEnd).size(13.dp)
                    .graphicsLayer {
                        val t = if (static) -1f else clock.newPicksTime(reactionKey, clock.time.longValue)
                        val amount = if (t < 0) 1f else t.ramp(0f, .24f) + .22f * (t.ramp(.18f, .28f) - t.ramp(.28f, .38f))
                        scaleX = amount
                        scaleY = amount
                    }
                    .background(AppColors.brandGreenBright, CircleShape)
                    .border(2.dp, AppColors.appSurface, CircleShape)
                    .semantics { contentDescription = "New picks" },
            )
        }
    }
}

@Composable
internal fun AgentStatusGlyph(blocked: Boolean, modifier: Modifier = Modifier) {
    val renderer = remember { AgentRenderer() }
    val clock = agentClock()
    val track = remember(clock) { AgentTrack() }
    val action = if (blocked) AgentAction.Blocked else AgentAction.Thinking
    Canvas(modifier.size(60.dp).semantics { contentDescription = if (blocked) "Unable to load" else "Loading agents" }) {
        val frame = track.frame(clock.time.longValue, 0, action, compact = false)
        renderer.draw(this, 0, AppColors.appTextPrimary, frame, diameter = size.width)
    }
}

@Composable
internal fun AgentThinkingDots(modifier: Modifier = Modifier) =
    AgentStatusGlyph(false, modifier.size(76.dp, 40.dp))

@Composable
internal fun AgentBlocked(modifier: Modifier = Modifier) = AgentStatusGlyph(true, modifier)

/** HQ has its own lifecycle-aware simulation clock. Share its updates, including pauses. */
@Composable
internal fun rememberOfficeFaces(reduced: Boolean = false): DrawScope.(PixelOfficeAgent, Long) -> Unit =
    remember(reduced) {
        val actors = java.util.WeakHashMap<PixelOfficeAgent, OfficeFace>()
        val painter: DrawScope.(PixelOfficeAgent, Long) -> Unit = { agent, time ->
            val face = actors.getOrPut(agent) { OfficeFace(agent) }
            val ms = if (reduced || !android.animation.ValueAnimator.areAnimatorsEnabled()) -1L else time
            val action = when {
                !agent.isActive -> AgentAction.Waiting
                !agent.arrived -> AgentAction.Idle
                agent.state == "working" -> AgentAction.Working
                agent.state == "thinking" -> AgentAction.Thinking
                agent.state == "done" -> AgentAction.Done
                agent.state == "error" -> AgentAction.Blocked
                else -> AgentAction.Idle
            }
            val frame = face.track.frame(ms, face.seed, action, compact = true)
            face.renderer.draw(this, agent.avatarIdx, face.color, frame)
        }
        painter
    }

private class OfficeFace(agent: PixelOfficeAgent) {
    val renderer = AgentRenderer()
    val track = AgentTrack()
    val seed = agentMotionSeed(agent.avatarIdx, agent.displayName)
    val color = agentMascotColor(agent.accentColor)
}
