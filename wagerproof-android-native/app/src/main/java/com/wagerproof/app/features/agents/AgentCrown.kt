package com.wagerproof.app.features.agents

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.lerp
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.acos
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.pow
import kotlin.math.round
import kotlin.math.sin

/**
 * Gold, silver and bronze are jeweled. Other ranks get a low circlet in the
 * character's own color.
 */
internal class CrownMetal(val light: Color, val base: Color, val shade: Color, val deep: Color, val gem: Color? = null) {
    val inside = lerp(deep, shade, .35f)

    // The light stays put, so facets and gems catch it as the head turns.
    fun sheen(reach: Float) = Brush.linearGradient(
        0f to shade, .14f to base, .34f to light, .56f to base, .86f to shade, 1f to lerp(shade, deep, .5f),
        start = Offset(-reach, 0f), end = Offset(reach, 0f),
    )

    companion object {
        private val gold = CrownMetal(Color(0xFFFFF0A6), Color(0xFFF5B921), Color(0xFFB87408), Color(0xFF7A4705), Color(0xFFE5484D))
        private val silver = CrownMetal(Color(0xFFFFFFFF), Color(0xFFBECAD8), Color(0xFF7F8DA0), Color(0xFF4A5668), Color(0xFF4F8DF7))
        private val bronze = CrownMetal(Color(0xFFFFD3AC), Color(0xFFCF8248), Color(0xFF8E4C24), Color(0xFF5B2E14), Color(0xFF2FB588))

        fun forRank(rank: Int?, tint: Color): CrownMetal? = when {
            rank == null || rank <= 0 -> null
            rank == 1 -> gold
            rank == 2 -> silver
            rank == 3 -> bronze
            else -> CrownMetal(
                lerp(tint, Color.White, .62f), lerp(tint, Color.White, .28f),
                lerp(tint, Color.Black, .22f), lerp(tint, Color.Black, .48f),
            )
        }
    }
}

/** Progress of an occasional glint across the metal, or -1 between them. */
internal fun crownGlint(ms: Long, seed: Int): Float {
    if (ms < 0L) return -1f
    val t = ((ms + (seed % 97) * 370L) % 6400L) / 1100f
    return if (t < 1f) t else -1f
}

/**
 * Seat height, ring radii at that cross-section of the head, crown height and
 * the upward slope of the surface there, which decides what the head can hide.
 * Same order as the solids: ball, egg, cloud, box, flower, pill, plus, arch.
 */
private val crownFits = arrayOf(
    floatArrayOf(-36f, 31.7f, 31.7f, 25f, 1.1f),
    floatArrayOf(-34f, 25.5f, 25.5f, 23f, .87f),
    floatArrayOf(-36f, 25.2f, 25.2f, 23f, .71f),
    floatArrayOf(-35.5f, 31f, 24.5f, 23f, 1.2f),
    floatArrayOf(-36f, 22f, 22f, 22f, .55f),
    floatArrayOf(-29f, 30f, 21.3f, 23f, 1.2f),
    floatArrayOf(-38f, 19.2f, 19.2f, 21.5f, .47f),
    floatArrayOf(-35f, 23f, 22.5f, 23f, 1.1f),
)

private const val SPACING = (2 * PI / 5).toFloat()
private const val SLICE = SPACING / 8f
private const val FLARE = .1f
private const val HALF_PI = (PI / 2).toFloat()
private const val FULL_TURN = (2 * PI).toFloat()

/**
 * A crown worn by the head, in the same 3D space as the solids. It is a ring of
 * revolution seated on the surface, so yaw, pitch, bank, squash and morphs carry
 * it with the face. Its far side passes behind the head.
 *
 * Geometry is scratch storage for one renderer. Call [fit] before drawing.
 */
internal class AgentCrown {
    private val fit = FloatArray(5)
    private val angles = FloatArray(64)
    private var count = 0
    private val shell = Path()
    private val facets = Path()
    private val line = Path()
    private val stone = Path()

    private lateinit var camera: AgentCamera
    private lateinit var metal: CrownMetal
    private var detailed = true
    private var height = 0f
    private var band = 0f
    private var cp = 1f
    private var rise = 0f
    private var turn = 0f
    private var origin = 0f
    private var reach = 1f

    // Angles run around the ring from the point nearest the camera.
    private val arcFrom = FloatArray(4)
    private val arcTo = FloatArray(4)

    private var sheen: Brush? = null
    private var sheenMetal: CrownMetal? = null
    private var sheenReach = 0f

    /** Follow the visible silhouette, including a morph that was interrupted. */
    fun fit(
        camera: AgentCamera, frame: AgentFrame, metal: CrownMetal, detailed: Boolean,
        sprite: Int, previousSprite: Int, progress: Float, weights: FloatArray?, intro: Boolean, roundness: Float,
    ) {
        this.camera = camera
        this.metal = metal
        this.detailed = detailed
        (if (intro) crownFits[0] else fitFor(sprite)).copyInto(fit)
        if (!intro && weights != null) {
            var total = progress
            for (i in weights.indices) {
                val weight = weights[i] * (1f - progress)
                if (weight <= 0f) continue
                total += weight
                blend(fitFor(i), weight / total)
            }
        } else if (!intro && progress < 1f && previousSprite != sprite) {
            blend(fitFor(previousSprite), 1f - progress)
        }
        blend(crownFits[0], roundness)

        val jeweled = metal.gem != null
        height = fit[3] * (if (jeweled) 1f else .62f)
        band = height * (if (jeweled) .34f else .4f)
        val rx = fit[1]
        val rz = fit[2]
        val cy = cos(frame.yaw * DEGREE)
        val sy = sin(frame.yaw * DEGREE)
        turn = atan2(sy * rz, cy * rx)
        // Center a point over the brow in the resting pose.
        origin = turn - atan2(REST_SIN * rz, REST_COS * rx)
        reach = hypot(cy * rx, sy * rz) * (1f + FLARE)

        // Split where the ring turns away from the camera, and where its seat
        // crosses the head's horizon. Exact angles keep a spin free of popping.
        cp = cos(frame.pitch * DEGREE).let { if (abs(it) < .001f) .001f else it }
        rise = sin(frame.pitch * DEGREE) * fit[4]
        val horizon = acos((-rise / cp).coerceIn(-1f, 1f))
        val near = minOf(horizon, HALF_PI)
        val far = maxOf(horizon, HALF_PI)
        arcFrom[0] = -near; arcTo[0] = near
        arcFrom[1] = near; arcTo[1] = far
        arcFrom[2] = -far; arcTo[2] = -near
        arcFrom[3] = far; arcTo[3] = FULL_TURN - far
    }

    private fun fitFor(sprite: Int) = crownFits.getOrElse(sprite) { crownFits[0] }

    private fun blend(to: FloatArray, fraction: Float) {
        if (fraction <= 0f) return
        for (i in fit.indices) fit[i] += (to[i] - fit[i]) * fraction
    }

    private fun x(angle: Float, up: Float): Float {
        val a = angle - turn
        val s = 1f + FLARE * up / height
        return camera.x(fit[1] * sin(a) * s, fit[2] * cos(a) * s)
    }

    private fun y(angle: Float, up: Float): Float {
        val a = angle - turn
        val s = 1f + FLARE * up / height
        return camera.y(fit[1] * sin(a) * s, fit[0] - up, fit[2] * cos(a) * s)
    }

    private fun top(angle: Float): Float {
        val k = (angle - origin) / SPACING
        return band + (height - band) * (1f - 2f * abs(k - round(k))).coerceAtLeast(0f).pow(1.35f) + .06f * height
    }

    /** Sample an arc, always including the tips and valleys inside it. */
    private fun sample(from: Float, to: Float) {
        count = 0
        angles[count++] = from
        var k = floor((from - origin) / SLICE) + 1f
        while (origin + k * SLICE < to - .001f && count < angles.size - 1) {
            angles[count++] = origin + k * SLICE
            k += 1f
        }
        angles[count++] = to
    }

    private inline fun eachTip(from: Float, to: Float, action: (Float) -> Unit) {
        var k = ceil((from - origin) / SPACING)
        while (origin + k * SPACING < to) {
            action(origin + k * SPACING)
            k += 1f
        }
    }

    private inline fun Path.trace(up: (Float) -> Float) {
        for (i in 0 until count) {
            val a = angles[i]
            if (i == 0) moveTo(x(a, up(a)), y(a, up(a))) else lineTo(x(a, up(a)), y(a, up(a)))
        }
    }

    /** Close the current samples into a strip between a level and the points. */
    private fun Path.strip(level: Float) {
        trace { level }
        for (i in count - 1 downTo 0) {
            val a = angles[i]
            lineTo(x(a, top(a)), y(a, top(a)))
        }
        close()
    }

    private fun isOuter(arc: Int) = cp * cos((arcFrom[arc] + arcTo[arc]) / 2f) > 0f
    private fun isFront(arc: Int) = cp * cos((arcFrom[arc] + arcTo[arc]) / 2f) + rise > 0f
    private fun empty(arc: Int) = arcTo[arc] - arcFrom[arc] <= .001f

    /** Ground the band on the head. The caller clips this to the silhouette. */
    fun drawShadow(scope: DrawScope) = with(scope) {
        for (arc in arcFrom.indices) {
            if (empty(arc) || !isOuter(arc) || !isFront(arc)) continue
            sample(arcFrom[arc], arcTo[arc])
            line.rewind()
            line.trace { -1.8f }
            drawPath(line, Color.Black, alpha = .2f, style = Stroke(3.6f))
        }
    }

    fun draw(scope: DrawScope, front: Boolean, alpha: Float, glint: Float) = with(scope) {
        // Inner walls first. The near wall always covers them.
        for (pass in 0..1) {
            for (arc in arcFrom.indices) {
                if (!empty(arc) && isOuter(arc) == (pass == 1) && isFront(arc) == front) paint(arc, pass == 1, front, alpha, glint)
            }
        }
    }

    private fun DrawScope.paint(arc: Int, outer: Boolean, front: Boolean, alpha: Float, glint: Float) {
        // Tuck hidden ends under their neighbor so no seam shows between them.
        val tuck = if (outer && front) 0f else .06f
        val from = arcFrom[arc]
        val to = arcTo[arc]
        val stroke = if (detailed) thin else thick
        shell.rewind()
        sample(from - tuck, to + tuck)
        shell.strip(0f)

        if (outer) {
            drawPath(shell, sheenBrush(), alpha = alpha)
            // Each point folds at its ridge, leaving one side in shade.
            facets.rewind()
            eachTip(from - SPACING, to) { tip ->
                val start = maxOf(from, tip)
                val end = minOf(to, tip + SPACING / 2f)
                if (end - start > .02f) {
                    sample(start, end)
                    facets.strip(band)
                }
            }
            drawPath(facets, metal.deep, alpha = .22f * alpha)
            sample(from - tuck, to + tuck)
            if (detailed) {
                line.rewind()
                line.trace { band }
                drawPath(line, metal.deep, alpha = .58f * alpha, style = stroke)
                line.rewind()
                line.trace { band - 1.6f }
                drawPath(line, metal.light, alpha = .58f * alpha, style = stroke)
            }
            if (glint >= 0f && metal.gem != null) {
                clipPath(shell) {
                    translate(left = reach * (2.5f * glint - 1.25f), top = fit[0]) {
                        drawRect(flash, Offset(-30f, -70f), Size(60f, 90f), alpha = alpha)
                    }
                }
            }
        } else {
            drawPath(shell, metal.inside, alpha = alpha)
        }

        line.rewind()
        line.trace { top(it) }
        if (outer && front) line.trace { 0f }
        drawPath(line, metal.deep, alpha = .86f * alpha, style = stroke)

        val gem = metal.gem ?: return
        eachTip(from, to) { tip ->
            val r = if (detailed) 2.9f else 3.5f
            val up = height * 1.06f + 1.5f
            val bead = Offset(x(tip, up), y(tip, up))
            drawCircle(metal.deep, r + stroke.width * .6f, bead, alpha = alpha)
            drawCircle(if (outer) metal.base else metal.shade, r, bead, alpha = alpha)
            if (detailed && outer) {
                drawCircle(metal.light, r * .38f, Offset(bead.x - r * .28f, bead.y - r * .32f), alpha = alpha)
                // Set in the band below each point, narrowing as it turns away.
                val half = 2.9f * cp * cos(tip)
                if (front && half > .35f) {
                    val gx = x(tip, band * .5f)
                    val gy = y(tip, band * .5f)
                    stone.rewind()
                    stone.moveTo(gx, gy - 2.7f)
                    stone.lineTo(gx + half, gy)
                    stone.lineTo(gx, gy + 2.7f)
                    stone.lineTo(gx - half, gy)
                    stone.close()
                    drawPath(stone, gem, alpha = alpha)
                    stone.rewind()
                    stone.moveTo(gx, gy - 2.7f)
                    stone.lineTo(gx, gy)
                    stone.lineTo(gx - half, gy)
                    stone.close()
                    drawPath(stone, Color.White, alpha = .5f * alpha)
                }
            }
        }
    }

    // Round crowns keep one width. An oval's only changes noticeably in a turn.
    private fun sheenBrush(): Brush {
        val cached = sheen
        if (cached != null && sheenMetal === metal && abs(sheenReach - reach) < .5f) return cached
        sheenMetal = metal
        sheenReach = reach
        return metal.sheen(reach).also { sheen = it }
    }

    private companion object {
        val REST_SIN = sin(AgentFrame().yaw * DEGREE)
        val REST_COS = cos(AgentFrame().yaw * DEGREE)
        val thin = Stroke(1.3f, cap = StrokeCap.Round, join = StrokeJoin.Round)
        val thick = Stroke(2f, cap = StrokeCap.Round, join = StrokeJoin.Round)
        val flash = Brush.linearGradient(
            listOf(Color.White.copy(alpha = 0f), Color.White.copy(alpha = .8f), Color.White.copy(alpha = 0f)),
            start = Offset(-8f, -3f), end = Offset(8f, 3f),
        )
    }
}
