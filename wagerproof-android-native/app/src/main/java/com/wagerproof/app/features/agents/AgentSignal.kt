package com.wagerproof.app.features.agents

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.translate
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin

// The caller owns the face transition and clock. These marks use a 100-unit
// coordinate space centered on the face, even while the body contracts.
internal fun DrawScope.drawAgentSignal(
    action: AgentAction, age: Float, color: Color, strength: Float,
) {
    if (strength <= 0f) return
    val t = age.coerceAtLeast(0f)
    val tau = 2f * PI.toFloat()
    val tint = color.copy(alpha = color.alpha * strength.coerceAtMost(1f))

    fun unit(x: Float) = x.coerceIn(0f, 1f)

    fun ease(x: Float): Float {
        val u = unit(x)
        return u * u * (3f - 2f * u)
    }

    fun dot(radius: Float, x: Float = 0f, y: Float = 0f, alpha: Float = 1f) {
        if (alpha > 0f) drawCircle(tint, radius, Offset(x, y), alpha = alpha)
    }

    fun ring(radius: Float, width: Float, alpha: Float) {
        if (alpha > 0f) drawCircle(tint, radius, Offset.Zero, alpha = alpha, style = Stroke(width))
    }

    when (action) {
        AgentAction.Radar -> {
            for (i in 0..2) {
                val wave = (t / 1.3f + i / 3f) % 1f
                ring(8f + 34f * wave, width = 1.4f - 0.6f * wave, alpha = 0.9f * (1f - wave))
            }
            dot(7.7f)
        }

        AgentAction.Progress, AgentAction.Loading -> {
            val fill = unit(t / 2.2f)
            val radius = 25.5f + 2.5f * (1f - ease(t / 0.4f))
            ring(radius, width = 2f, alpha = 0.16f)
            drawArc(
                tint, startAngle = -90f, sweepAngle = 360f * fill, useCenter = false,
                topLeft = Offset(-radius, -radius), size = Size(2f * radius, 2f * radius),
                style = Stroke(2f),
            )
            dot(if (action == AgentAction.Loading) 7.7f + 0.55f * sin(t * tau) else 7.7f)
        }

        AgentAction.Spawning -> {
            // Five arrivals spiral into the central dot, then hold for the face to return.
            for (i in 0..4) {
                val u = unit((t - 0.18f * i) / 0.66f)
                val distance = 40f * (1f - u) * (1f - 0.65f * u)
                val angle = i * 2.4f + u * 1.05f
                val intensity = sin(PI.toFloat() * u)
                dot(
                    1.7f + 1.3f * intensity, x = distance * cos(angle), y = distance * sin(angle),
                    alpha = 0.9f * intensity,
                )
            }
            dot(7.7f)
        }

        AgentAction.Dictating -> {
            // A delayed pulse reaches the outer pair with a short lull between phrases.
            for (i in 1..2) {
                val time = t - 0.09f * (i - 1)
                val beat = 0.5f + 0.5f * cos((time - 0.23f) * tau / 0.54f)
                val phrase = 0.5f + 0.5f * cos((time - 0.36f) * tau / 3.6f)
                val pulse = beat * (0.22f + 0.78f * phrase * phrase)
                val offset = 18f * i * (0.78f + 0.22f * strength)
                dot(3.2f + 2.6f * pulse, x = -offset, y = -1.8f * pulse)
                dot(3.2f + 2.6f * pulse, x = offset, y = -1.8f * pulse)
            }
            dot(6.7f)
        }

        AgentAction.Sending, AgentAction.Receiving -> {
            val sending = action == AgentAction.Sending
            val period = if (sending) 1.5f else 1.7f
            val beat = t % period
            val wave = unit((beat - (if (sending) 0.31f else 0.95f)) / (if (sending) 0.38f else 0.5f))
            val extent = if (sending) 14f else 11f
            ring(8f + extent * wave * (2f - wave), width = 1f, alpha = 0.75f * (1f - wave) * ease(wave * 6f))
            if (sending) {
                for (i in 0..1) {
                    val u = unit((beat - 0.66f - 0.13f * i) / 0.5f)
                    val distance = u * (0.55f + 0.45f * u)
                    val size = if (i == 0) 1f else 0.5f
                    dot(
                        (3.7f - 1.7f * distance) * size, x = 35f * distance, y = -30f * distance,
                        alpha = (1f - distance * distance) * size * size,
                    )
                }
            } else {
                val u = unit(beat / 0.57f)
                val heading = -2.65f + 2.7f * sin(0.68f * floor(t / period)) + 0.35f * u
                val distance = 42f * (1f - u) * (1f - 0.7f * u)
                dot(
                    1.6f + 2.1f * u, x = distance * cos(heading), y = distance * sin(heading),
                    alpha = ease(u / 0.65f),
                )
            }
            dot(8.1f + 0.9f * sin(PI.toFloat() * wave))
        }

        AgentAction.Uploading -> {
            // Two incoming points settle into opposite phases of an inclined orbit.
            val angle = (t - 1.38f) * tau / 5.8f
            for (i in 0..1) {
                val u = unit((t - 0.17f - i * 1.2f) / 0.84f)
                val approach = (1f - u) * (1f - u) * (1f - u)
                val side = if (i == 0) 1f else -1f
                val x = side * 17f * cos(angle) * (1f - approach) - 50f * approach
                val y = -side * 8.5f * sin(angle) * (1f - approach) + 44f * approach
                dot(2.6f + 1.5f * ease(u * 2f), x = x, y = y, alpha = ease(u * 2.5f))
            }
            dot(8.1f)
        }

        AgentAction.Writing -> {
            val beat = t % 2.4f
            val travel = ease(beat / 1.72f)
            val lift = ease((beat - 1.72f) / 0.68f)
            val end = -22f + 50f * travel
            val start = -22f + 50f * ease((beat - 1.7f) / 0.48f)
            if (start < end) {
                val ink = Path()
                ink.moveTo(start, 19f + 1.3f * sin(start * 0.38f))
                for (i in 1..40) {
                    val x = start + (end - start) * i / 40f
                    ink.lineTo(x, 19f + 1.3f * sin(x * 0.38f))
                }
                drawPath(ink, tint, style = Stroke(2.3f, cap = StrokeCap.Round))
            }
            // The raised nib returns above the ink as the old line clears from the left.
            val y = 18f + 1.3f * sin(end * 0.38f) - 8f * sin(PI.toFloat() * lift)
            translate(end - 50f * lift, y) {
                rotate(17f, pivot = Offset.Zero) {
                    drawLine(tint, Offset(0f, -47f), Offset(0f, -23f), 12.2f, cap = StrokeCap.Round)
                    val nib = Path()
                    nib.moveTo(0f, 0f)
                    nib.cubicTo(-2f, -3f, -11f, -13f, 0f, -14f)
                    nib.cubicTo(11f, -13f, 2f, -3f, 0f, 0f)
                    drawPath(nib, tint)
                }
            }
        }

        AgentAction.PoweringDown -> {
            val glow = 0.5f + 0.5f * sin(t * tau / 4f)
            dot(10.4f + 3.1f * glow, alpha = 0.055f + 0.095f * glow)
            dot(5.4f, alpha = 0.92f - 0.39f * glow)
        }

        else -> return
    }
}
