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
    /** Leaderboard place. Gold, silver and bronze, then a quiet circlet. */
    crownRank: Int? = null,
    heroId: String? = null,
) {
    val color = remember(avatarColor) { agentMascotColor(AgentColorPalette.primary(avatarColor)) }
    val metal = remember(crownRank, color) { CrownMetal.forRank(crownRank, color) }
    val clock = agentClock(static)
    val seed = remember(sprite, identity, continuous) { agentMotionSeed(if (continuous) 0 else sprite, identity) }
    val appearance = remember(identity, continuous) { AgentAppearance(sprite, color, if (continuous) 460f else 320f) }
    val renderer = remember { AgentRenderer() }
    val track = remember(clock, identity) { AgentTrack() }
    val activity = action ?: when {
        blocked -> AgentAction.Blocked
        working -> AgentAction.Working
        paused -> AgentAction.Sleeping
        refreshing -> AgentAction.Refresh
        done -> AgentAction.Done
        showcase -> AgentAction.Intro
        else -> AgentAction.Idle
    }
    val trailColor = AppColors.appTextPrimary
    Box(Modifier.agentHero(heroId).size(diameter)) {
        val label = if (metal == null) Modifier else {
            Modifier.semantics { contentDescription = "Leaderboard rank $crownRank" }
        }
        Canvas(Modifier.fillMaxSize().then(label)) {
            val ms = if (static) -1L else clock.time.longValue
            val frame = track.frame(ms, seed, activity, !floating && diameter < 80.dp, reaction)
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
                action = activity, age = track.age, metal = metal, glint = crownGlint(ms, seed),
            )
            if (activity == AgentAction.Sleeping) {
                val unit = size.width / 100f
                repeat(3) { i ->
                    val phase = if (ms < 0L) .16f + i / 3f else
                        (track.age / 3.6f + kotlin.math.abs(seed % 71) / 71f + i / 3f) % 1f
                    val x = unit * ((if (crownRank == null) 20f else 11f) - 15f * phase + 3f * kotlin.math.sin(phase * 6.28f))
                    val y = unit * (35f - 44f * phase)
                    val r = unit * (2.7f + 4.2f * phase)
                    val z = androidx.compose.ui.graphics.Path().apply {
                        moveTo(x - r, y - r); lineTo(x + r, y - r)
                        lineTo(x - r, y + r); lineTo(x + r, y + r)
                    }
                    drawPath(z, trailColor, alpha = minOf(1f, phase * 7, (1 - phase) * 4) * .9f,
                        style = androidx.compose.ui.graphics.drawscope.Stroke(width = r * .52f,
                            cap = androidx.compose.ui.graphics.StrokeCap.Round, join = androidx.compose.ui.graphics.StrokeJoin.Round))
                }
            }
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
                !agent.isActive -> AgentAction.Sleeping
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
