package com.wagerproof.app.features.agents

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.lerp
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

private const val TURN = (PI * 2).toFloat()
private val palette = listOf(
    Color(0xFFFF6991), Color(0xFFFFAE68), Color(0xFFD4ED5A), Color(0xFF49EC94),
    Color(0xFF48E5D8), Color(0xFF669FFF), Color(0xFFBF7EFF), Color(0xFFF78CDD),
)
private val rainbow = Array(256) { i ->
    val slot = i * palette.size / 256f
    lerp(palette[slot.toInt()], palette[(slot.toInt() + 1) % palette.size], slot % 1f)
}

/** Reusable geometry for one canvas. No per-frame bitmap allocation or compositing surface. */
internal class AgentRenderer {
    private val camera = AgentCamera()
    private val body = AgentSilhouette()
    private val previous = AgentSilhouette()
    private val crown = AgentCrown()
    private val outline = Path()
    private val eye = Path()
    private val exclamation = Path().apply {
        moveTo(-6.5f, -22f)
        cubicTo(-7.3f, -31f, 7.3f, -31f, 6.5f, -22f)
        lineTo(3.8f, 9f)
        cubicTo(3.5f, 14f, -3.5f, 14f, -3.8f, 9f)
        close()
    }

    fun draw(
        scope: DrawScope, sprite: Int, color: Color, frame: AgentFrame,
        previousSprite: Int = sprite, shapeProgress: Float = 1f, intro: Boolean = false,
        diameter: Float = scope.size.minDimension,
        action: AgentAction = AgentAction.Idle, age: Float = 0f, weights: FloatArray? = null,
        metal: CrownMetal? = null, glint: Float = -1f,
    ) = with(scope) {
        val detailed = diameter >= 36f * density
        val compact = size.minDimension < 64f * density
        translate(center.x, center.y) {
            scale(diameter / 100f, pivot = Offset.Zero) {
                if (frame.signal > 0f) drawAgentSignal(action, age, color, frame.signal)
                if (frame.mark > 0f) {
                    scale(frame.mark, pivot = Offset(0f, 12f)) {
                        drawPath(exclamation, color, alpha = frame.mark)
                    }
                }
                if (frame.dots > 0f) drawSideDots(frame, color)
                if (frame.spark > 0f) drawParticles(frame, color)
                val beat = dotBeat(frame.wave, 1)
                val settle = frame.dots.ramp(.988f, 1f)
                translate(frame.x, frame.y - 3f * beat * settle) {
                    if (frame.trails > .01f) drawTrails(frame, front = false, compact)
                    val dotRadius = (8.5f + 2.1f * beat) / 48f
                    rotate(frame.roll, Offset.Zero) {
                        scale(frame.scaleX + (dotRadius - frame.scaleX) * settle,
                            frame.scaleY + (dotRadius - frame.scaleY) * settle, Offset.Zero) {
                            drawBody(sprite, previousSprite, shapeProgress, color, frame, intro, weights, metal, detailed, glint)
                        }
                    }
                    if (frame.trails > .01f) drawTrails(frame, front = true, compact)
                }
            }
        }
    }

    private fun DrawScope.drawBody(
        sprite: Int, previousSprite: Int, progress: Float, color: Color, frame: AgentFrame, intro: Boolean,
        weights: FloatArray?, metal: CrownMetal?, detailed: Boolean, glint: Float,
    ) {
        camera.orient(frame.yaw, frame.pitch)
        val collapse = maxOf(frame.dots, frame.mark, frame.collapse).coerceIn(0f, 1f)
        val alpha = (1f - frame.signal) * (1f - frame.dots * .48f * (1f - dotBeat(frame.wave, 1)))
        if (alpha <= 0f) return
        if (collapse >= .999f) {
            drawCircle(color, 48f, Offset.Zero, alpha = alpha)
            return
        }
        var depth = if (intro) {
            body.intro(frame.morph)
        } else {
            body.project(sprite, camera)
            faceDepth(sprite)
        }
        if (weights != null) {
            var total = progress
            for (i in weights.indices) {
                val weight = weights[i] * (1f - progress)
                if (weight <= 0f) continue
                previous.project(i, camera)
                val fraction = total / (total + weight)
                body.blend(previous, fraction)
                depth = faceDepth(i) * (1f - fraction) + depth * fraction
                total += weight
            }
        } else if (progress < 1f && previousSprite != sprite) {
            previous.project(previousSprite, camera)
            body.blend(previous, progress)
            depth = faceDepth(previousSprite) * (1f - progress) + depth * progress
        }
        body.round(collapse)
        outline.rewind()
        outline.moveTo(body.x(0), body.y(0))
        for (i in 1 until body.size) outline.lineTo(body.x(i), body.y(i))
        outline.close()
        // Symbols and the intro's abstract shapes have no head to wear it.
        val worn = if (metal == null) 0f else {
            (1f - 2.2f * maxOf(collapse, frame.signal)).coerceAtLeast(0f) * (if (intro) 1f - frame.morph.coerceIn(0f, 1f) else 1f)
        }
        if (metal != null && worn > 0f) {
            crown.fit(camera, frame, metal, detailed, sprite, previousSprite, progress, weights, intro, collapse)
            crown.draw(this, front = false, alpha = worn, glint = glint)
        }
        drawPath(outline, color, alpha = alpha)
        clipPath(outline) {
            if (worn == 1f) crown.drawShadow(this)
            // Keep the eyes on the face when crossing the narrower center of the plus.
            val narrow = (weights?.get(6) ?: if (previousSprite == 6) 1f else 0f) * (1f - progress) + (if (sprite == 6) progress else 0f)
            val spacing = frame.eyeGap * (1f - (.2f - .24f * abs(frame.smile)) * narrow)
            drawEye(frame, -1f, spacing, depth, (1f - collapse) * (1f - frame.signal))
            drawEye(frame, 1f, spacing, depth, (1f - collapse) * (1f - frame.signal))
        }
        if (worn > 0f) crown.draw(this, front = true, alpha = worn, glint = glint)
    }

    // Sample a capsule on the curved face. Suppressing back-facing samples lets the
    // far eye narrow to a sliver, disappear, then return naturally after a spin.
    private fun DrawScope.drawEye(f: AgentFrame, side: Float, gap: Float, depth: Float, alpha: Float) {
        val blink = (if (side < 0f) f.blinkL else f.blinkR).coerceIn(0f, 1f)
        val waiting = f.eyeWidth > f.eyeHeight * 1.5f && f.smile == 0f
        val smile = abs(f.smile)
        val inspectWidth = if (side < 0f) 8f else 19f
        val inspectHeight = if (side < 0f) 8f else 27f
        val width = f.eyeWidth + (21f - f.eyeWidth) * smile + (inspectWidth - f.eyeWidth) * f.inspect - 4f * f.bend
        val height = f.eyeHeight + (8f - f.eyeHeight) * smile + (inspectHeight - f.eyeHeight) * f.inspect
        val w = (if (waiting) width * (1f - blink) + 3f * blink else width) / 2f
        val h = (if (waiting) height else height * (1f - blink) + 1.8f * blink) / 2f
        val r = min(w, h)
        if (r <= 0f || alpha <= 0f) return
        val c = cos(side * f.slant * DEGREE)
        val s = sin(side * f.slant * DEGREE)
        eye.rewind()
        var visible = 0
        for (i in 0 until EYE_COUNT) {
            val u = eyeCos[i]
            val v = eyeSin[i]
            val localX = u * r + eyeX[i] * (w - r)
            val localY = v * r + eyeY[i] * (h - r) +
                f.smile * (localX * localX / (w * w) - .5f) * 7f
            val bend = side * f.bend * (abs(localY) / h - .5f) * 10f
            val x = side * gap * .5f + c * (localX + bend) - s * localY
            val y = s * localX + c * localY
            val z = sqrt((47f * 47f - x * x - y * y).coerceAtLeast(0f))
            // Normal of the oblate surface accounts for the shorter front of a slab.
            if (camera.depth(x, y, z * 47f / depth) < 0f) continue
            val px = camera.x(x, z * depth / 47f)
            val py = camera.y(x, y, z * depth / 47f)
            if (visible++ == 0) eye.moveTo(px, py) else eye.lineTo(px, py)
        }
        if (visible > 2) {
            eye.close()
            drawPath(eye, Color.White, alpha = alpha)
        }
    }

    private fun DrawScope.drawSideDots(f: AgentFrame, color: Color) {
        for (index in 0..2 step 2) {
            val beat = dotBeat(f.wave, index)
            drawCircle(
                color, (8f + 2.3f * beat) * f.dots, Offset((index - 1) * 28f * f.dots, -3f * beat),
                alpha = f.dots * (.52f + .48f * beat),
            )
        }
    }

    /** Split each banked orbit at the horizon so the same strand passes behind the head. */
    private fun DrawScope.drawTrails(f: AgentFrame, front: Boolean, compact: Boolean) {
        val steps = if (compact) 26 else 46
        val strands = if (f.bands == 1) 3 else if (compact) 1 else 2
        val sweep = 3.7f * f.trails
        for (plane in 0 until f.bands) {
            rotate(f.bank + 60f * plane, Offset.Zero) {
                for (strand in 0 until strands) {
                    val radius = 61f + 4f * strand
                    val head = f.orbit - plane * 2.09f - strand * .22f
                    val hue = (f.orbit * 24f).toInt() + plane * 87 + strand * 42
                    var point = Offset(radius * cos(head), .30f * radius * sin(head))
                    for (i in 1..steps) {
                        val u = i.toFloat() / steps
                        val a = head - u * sweep
                        val next = Offset(radius * cos(a), .30f * radius * sin(a))
                        if ((point.y + next.y > 0f) == front) {
                            val width = (if (f.bands == 1) 8.7f else 7.4f) * (1f - .94f * u * u) * f.trails
                            drawLine(
                                rainbow[(hue - (u * 117).toInt()) and 255], point, next,
                                strokeWidth = width, cap = StrokeCap.Round,
                            )
                        }
                        point = next
                    }
                }
            }
        }
    }

    private fun DrawScope.drawParticles(f: AgentFrame, color: Color) {
        for (i in 0 until 16) {
            val angle = i * TURN / 16f + f.orbit
            val radius = (27f + (i * 7) % 32) * f.spark
            drawCircle(color, 1.5f + i % 3, Offset(radius * cos(angle), radius * sin(angle)), alpha = f.spark)
        }
    }

    private companion object {
        // Include samples along each straight segment, not just the circular
        // ends. A cheeky bend or smile warps those segments into curves.
        const val QUARTER = 14
        const val ARC = 6
        const val EYE_COUNT = 4 * QUARTER
        fun angle(i: Int) = (i / QUARTER + min(ARC, i % QUARTER).toFloat() / ARC) * TURN / 4f
        val eyeCos = FloatArray(EYE_COUNT) { cos(angle(it)) }
        val eyeSin = FloatArray(EYE_COUNT) { sin(angle(it)) }
        val eyeX = FloatArray(EYE_COUNT) { i ->
            val across = (i % QUARTER - ARC).coerceAtLeast(0).toFloat() / (QUARTER - ARC)
            when (i / QUARTER) {
                0 -> 1f - 2f * across
                1 -> -1f
                2 -> -1f + 2f * across
                else -> 1f
            }
        }
        val eyeY = FloatArray(EYE_COUNT) { eyeX[(it + 3 * QUARTER) % EYE_COUNT] }
    }
}

private fun dotBeat(phase: Float, index: Int): Float {
    val value = maxOf(0f, cos(TURN * (phase - index / 3f)))
    return value * value
}
