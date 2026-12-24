package com.wagerproof.app.features.agents

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

internal const val DEGREE = (PI / 180.0).toFloat()
private const val SAMPLES = 96

internal fun agentMotionSeed(sprite: Int, identity: String) =
    identity.encodeToByteArray().fold(sprite * 53) { acc, byte ->
        (acc * 31 + (byte.toInt() and 255)) % 997
    }

/** Orthographic projection. The camera looks along -z, with +y down. */
internal class AgentCamera {
    private var cy = 1f
    private var sy = 0f
    private var cp = 1f
    private var sp = 0f

    fun orient(yaw: Float, pitch: Float) {
        cy = cos(yaw * DEGREE)
        sy = sin(yaw * DEGREE)
        cp = cos(pitch * DEGREE)
        sp = sin(pitch * DEGREE)
    }

    fun x(x: Float, z: Float) = cy * x + sy * z
    fun y(x: Float, y: Float, z: Float) = cp * y + sp * (cy * z - sy * x)
    fun depth(x: Float, y: Float, z: Float) = cp * (cy * z - sy * x) - sp * y
}

private val dx = FloatArray(SAMPLES) { cos(2 * PI * it / SAMPLES).toFloat() }
private val dy = FloatArray(SAMPLES) { sin(2 * PI * it / SAMPLES).toFloat() }

// Each solid is either a union of lobes or a rounded hull about these anchors.
// The box and arch have front and back faces so a turn reveals a real side.
private class Ball(val x: Float, val y: Float, val z: Float, val radius: Float)
private class Solid(val depth: Float, val balls: Array<Ball>, val lobes: Boolean = false)
private fun ball(x: Int, y: Int, r: Int, z: Int = 0) = Ball(x.toFloat(), y.toFloat(), z.toFloat(), r.toFloat())

private val solids = arrayOf(
    Solid(47f, arrayOf(ball(0, 0, 48))),
    Solid(41f, arrayOf(ball(0, 6, 43), ball(0, -7, 37), ball(0, -19, 29), ball(0, -32, 17))),
    Solid(30f, arrayOf(ball(-18, 7, 31), ball(18, 7, 31), ball(0, -18, 31)), lobes = true),
    Solid(31f, Array(8) { i ->
        ball(if (i and 1 == 0) 23 else -23, if (i and 2 == 0) 23 else -23, 17, if (i < 4) 14 else -14)
    }),
    Solid(25f, Array(5) { i ->
        val a = (i * 72 - 90) * DEGREE
        Ball(24f * cos(a), 24f * sin(a), 0f, 25f)
    }, lobes = true),
    Solid(34f, arrayOf(ball(-13, 0, 36), ball(13, 0, 36))),
    Solid(22f, arrayOf(
        ball(0, 0, 21), ball(-15, 0, 21), ball(15, 0, 21), ball(0, -15, 21), ball(0, 15, 21),
        ball(-29, 0, 21), ball(29, 0, 21), ball(0, -29, 21), ball(0, 29, 21),
    ), lobes = true),
    Solid(32f, arrayOf(
        ball(0, -11, 33), ball(-15, -6, 27), ball(15, -6, 27),
        ball(-24, 24, 18, 12), ball(24, 24, 18, 12), ball(-24, 24, 18, -12), ball(24, 24, 18, -12),
    )),
)

internal fun faceDepth(sprite: Int) = solids.getOrElse(sprite) { solids[0] }.depth

// Intersect each ray with the closest supporting plane of the rounded hull.
private fun intersectSupports(supports: FloatArray, radii: FloatArray) {
    for (i in radii.indices) {
        var radius = supports[i]
        for (j in 1 until SAMPLES / 4) {
            val a = supports[(i + j) % SAMPLES]
            val b = supports[(i - j + SAMPLES) % SAMPLES]
            radius = min(radius, min(a, b) / dx[j])
        }
        radii[i] = radius
    }
}

/** The empty roster's shapes are upright at rest and still rotate during a spin. */
private object IntroShapes {
    private val c = cos(19f * DEGREE)
    private val s = sin(19f * DEGREE)
    val egg = FloatArray(SAMPLES) { i ->
        val y = dy[i] * c - dx[i] * s
        48f * (1f + (.14f * y - .1f) * (1f - y * y))
    }
    val hexagon = polygon(6, 39f, 0f)
    val triangle = polygon(3, 45f, 11.25f)

    private fun polygon(sides: Int, radius: Float, shift: Float): FloatArray {
        val supports = FloatArray(SAMPLES)
        for (vertex in 0 until sides) {
            val angle = (360f * vertex / sides - 90f) * DEGREE
            val x = radius * cos(angle)
            val y = radius * sin(angle) + shift
            val centerX = x * c - y * s
            val centerY = x * s + y * c
            for (i in supports.indices) {
                supports[i] = maxOf(supports[i], centerX * dx[i] + centerY * dy[i] + 10f)
            }
        }
        return FloatArray(SAMPLES).also { intersectSupports(supports, it) }
    }
}

/**
 * Radii from the origin give every silhouette corresponding points for morphs.
 * All scratch storage is per renderer, reused even during an interrupted turn.
 */
internal class AgentSilhouette {
    private val radii = FloatArray(SAMPLES)
    private val supports = FloatArray(SAMPLES)
    private val centerX = FloatArray(9)
    private val centerY = FloatArray(9)

    fun project(sprite: Int, camera: AgentCamera) {
        val solid = solids.getOrElse(sprite) { solids[0] }
        for (i in solid.balls.indices) {
            val b = solid.balls[i]
            centerX[i] = camera.x(b.x, b.z)
            centerY[i] = camera.y(b.x, b.y, b.z)
        }
        if (sprite == 0) {
            radii.fill(48f)
        } else if (solid.lobes) {
            // Silhouette of overlapping spheres. A ray takes the farthest hit.
            for (i in radii.indices) {
                var radius = 0f
                for (j in solid.balls.indices) {
                    val r = solid.balls[j].radius
                    val d = centerX[j] * dy[i] - centerY[j] * dx[i]
                    if (abs(d) <= r) {
                        val along = centerX[j] * dx[i] + centerY[j] * dy[i]
                        radius = maxOf(radius, along + sqrt(r * r - d * d))
                    }
                }
                radii[i] = radius
            }
        } else {
            for (i in supports.indices) {
                var support = 0f
                for (j in solid.balls.indices) {
                    support = maxOf(support, centerX[j] * dx[i] + centerY[j] * dy[i] + solid.balls[j].radius)
                }
                supports[i] = support
            }
            intersectSupports(supports, radii)
        }
    }

    /** Morph only the intro silhouette and return its matching eye depth. */
    fun intro(morph: Float): Float {
        val egg = (1f - abs(morph - 1f)).coerceAtLeast(0f)
        val hex = (1f - abs(morph - 2f)).coerceAtLeast(0f)
        val triangle = (morph - 2f).coerceIn(0f, 1f)
        for (i in radii.indices) {
            radii[i] = 48f + egg * (IntroShapes.egg[i] - 48f) +
                hex * (IntroShapes.hexagon[i] - 48f) + triangle * (IntroShapes.triangle[i] - 48f)
        }
        return 45f - 17f * triangle
    }

    fun blend(from: AgentSilhouette, fraction: Float) {
        for (i in radii.indices) radii[i] = from.radii[i] + (radii[i] - from.radii[i]) * fraction
    }

    fun round(amount: Float) {
        if (amount <= 0f) return
        for (i in radii.indices) radii[i] += (48f - radii[i]) * amount
    }

    val size get() = SAMPLES
    fun x(i: Int) = radii[i] * dx[i]
    fun y(i: Int) = radii[i] * dy[i]
}
