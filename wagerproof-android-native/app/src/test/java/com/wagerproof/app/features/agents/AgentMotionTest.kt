package com.wagerproof.app.features.agents

import com.wagerproof.core.services.TriggerV3RunMetadata
import com.wagerproof.core.services.TriggerV3RunStatus
import androidx.compose.ui.graphics.Color
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

class AgentMotionTest {
    @Test
    fun interruptMorphKeepsTheVisibleShapeAndTint() {
        val morph = AgentAppearance(0, Color.Blue, 460f)
        morph.update(2, Color.Red, 0L)
        assertEquals(.5f, morph.update(2, Color.Red, 230L))
        val midway = morph.color
        assertEquals(0f, morph.update(7, Color.Green, 230L))
        assertEquals(midway, morph.color)
        assertEquals(.5f, morph.weights[0])
        assertEquals(.5f, morph.weights[2])
        morph.update(7, Color.Green, 460L)
        morph.update(3, Color.Blue, 460L)
        assertEquals(.5f, morph.weights[7])
        assertEquals(1f, morph.weights.sum())
        assertEquals(1f, morph.update(4, Color.Red, -1L))
        assertEquals(Color.Red, morph.color)
    }

    private fun at(action: AgentAction, seconds: Float, seed: Int = 0, compact: Boolean = false) =
        AgentChoreography.frame(seconds, seed, action, seconds, compact)

    @Test
    fun seedIsStableAcrossPlatformsAndUnrelatedAgentsHaveIndependentMovement() {
        assertEquals(817, agentMotionSeed(3, "Idle"))
        assertEquals(350, agentMotionSeed(1, "Working"))
        assertEquals(550, agentMotionSeed(5, "Waiting"))
        assertEquals(151, agentMotionSeed(4, "A💥é"))
        assertNotEquals(at(AgentAction.Idle, 2f, 1), at(AgentAction.Idle, 2f, 2))
        val poses = (0..600).map { at(AgentAction.Idle, it / 25f) }
        assertTrue(poses.all { it.trails == 0f && it.dots == 0f && it.mark == 0f })
        assertTrue(poses.any { it.blinkL == 1f })
    }

    @Test
    fun tapsCycleAndEachGestureSettlesBeforeTheNext() {
        val gestures = listOf(AgentAction.Wink to 1.3f, AgentAction.Bounce to .95f, AgentAction.Nod to .85f,
            AgentAction.Spin to 1.6f, AgentAction.Done to 6.2f)
        assertEquals(null, agentTapAction(0))
        gestures.forEachIndexed { index, (action, duration) ->
            assertEquals(action, agentTapAction(index + 1))
            assertEquals(action, agentTapAction(index + 6))
            assertEquals(at(AgentAction.Idle, duration), at(action, duration))
        }
        assertEquals(1.07f, at(AgentAction.Bounce, .060f).scaleX, .0001f)
        assertEquals(-15f, at(AgentAction.Bounce, .327f).y, .0001f)
        assertEquals(.91f, at(AgentAction.Bounce, .590f).scaleY, .0001f)
        assertEquals(1f, at(AgentAction.Bounce, .660f).scaleY, .0001f)
        assertEquals(17f, at(AgentAction.Nod, .263f).pitch)
        assertEquals(0f, at(AgentAction.Nod, .500f).pitch)
        assertEquals(-5f, at(AgentAction.LookLeft, .5f).x)
        assertEquals(720f, at(AgentAction.Spin, 1.33f).yaw)
    }

    @Test
    fun rosterOnlyCuesFreshTicketsAndNeverQueuesABatch() {
        val clock = AgentClock()
        assertTrue(!clock.claimArrival("a", 90, 100, 0))
        assertTrue(!clock.claimArrival("a", 110, 100, -1))
        assertTrue(clock.claimArrival("a", 120, 100, 10))
        assertTrue(!clock.claimArrival("b", 120, 100, 10))
        assertTrue(!clock.claimArrival("b", 120, 100, 8000))
        assertTrue(!clock.claimArrival("a", 120, 100, 8000))
        assertTrue(clock.claimArrival("a", 130, 100, 8100))
    }

    @Test
    fun explicitCompletionReturnsToIdle() {
        fun reaction(now: Long) = AgentChoreography.frame(
            now / 1000f, 0, AgentAction.Done, (now - 10000) / 1000f, compact = true,
        )
        assertEquals(3, reaction(11500).bands)
        assertEquals(1f, reaction(11500).trails)
        assertEquals(0f, reaction(14100).trails)
        assertEquals(-27f, reaction(14100).slant)
        assertEquals(reaction(14600).yaw, reaction(15300).yaw, .001f)
        for (ms in 16200L..60000L step 200L) {
            assertEquals(at(AgentAction.Idle, ms / 1000f, compact = true), reaction(ms))
        }
    }

    @Test
    fun waitingLooksAroundAndBlinksWhileReducedMotionHoldsTheSemanticPose() {
        val sleeping = at(AgentAction.Sleeping, 0f)
        assertEquals(1f, sleeping.blinkL)
        assertEquals(1f, sleeping.blinkR)
        assertTrue(sleeping.y != at(AgentAction.Sleeping, 1f).y)
        val waiting = at(AgentAction.Waiting, 0f)
        assertTrue(waiting.eyeHeight < waiting.eyeWidth)
        assertTrue(at(AgentAction.Waiting, 7f).yaw < 0 && waiting.yaw > 0)
        assertEquals(1f, at(AgentAction.Waiting, 2.53f).blinkL)
        for (action in AgentAction.entries) {
            fun reduced(time: Float) = AgentChoreography.frame(time, 2, action, time, compact = false, reduced = true)
            assertEquals(reduced(.1f), reduced(80f))
        }
        val track = AgentTrack()
        assertEquals(1f, track.frame(-1L, 0, AgentAction.Thinking, false).dots)
        assertEquals(1f, track.frame(-1L, 0, AgentAction.Blocked, false).mark)
    }

    @Test
    fun turnsAndSweepsHaveSeparateTimingsForRefreshAndContinuousWork() {
        assertEquals(0f, at(AgentAction.Working, .7f).trails)
        assertEquals(1f, at(AgentAction.Refresh, .7f).trails)
        assertEquals(1f, at(AgentAction.Working, 2.1f).trails)
        assertEquals(203f, at(AgentAction.Working, 2.1f).bank)
        assertTrue(at(AgentAction.Working, 2.1f).orbit > 0f)
        assertTrue(at(AgentAction.Working, 1.7f).orbit < 0f)
        assertEquals(at(AgentAction.Idle, 3f), at(AgentAction.Refresh, 3f))
        assertTrue(at(AgentAction.Working, 2.4f).yaw > 360f)
    }

    @Test
    fun actionInterruptionsBeginAtTheLastFrameAndReturnAlongTheShortArc() {
        val track = AgentTrack()
        val ready = track.frame(1000, 1, AgentAction.Idle, false)
        assertEquals(ready, track.frame(1001, 1, AgentAction.Thinking, false))
        val dots = track.frame(1600, 1, AgentAction.Thinking, false)
        assertEquals(1f, dots.dots)
        assertEquals(dots.copy(yaw = -150f), track.frame(1601, 1, AgentAction.Blocked, false))
        val middle = track.frame(1791, 1, AgentAction.Blocked, false)
        assertTrue(middle.dots in .49f..0.51f)
        assertEquals(middle, track.frame(1792, 1, AgentAction.Idle, false))
        assertEquals(at(AgentAction.Idle, 2.2f, 1), track.frame(2200, 1, AgentAction.Idle, false))
        val from = AgentFrame(yaw = -3230f)
        val to = AgentFrame(yaw = 15f)
        assertTrue(abs(from.blend(to, .5f).yaw - from.yaw) < 3f)
        val crossing = AgentFrame(yaw = 181f)
        val anchored = AgentFrame(yaw = 0f).blend(crossing, .5f, anchor = AgentFrame(yaw = 179f))
        assertEquals(90.5f, anchored.yaw)
    }

    @Test
    fun timedSignalsRestoreTheOriginalFace() {
        for (action in listOf(AgentAction.Progress, AgentAction.Loading, AgentAction.Spawning)) {
            assertEquals(1f, at(action, 1f).signal)
            val end = at(action, if (action == AgentAction.Spawning) 2.4f else 2.9f)
            assertEquals(0f, end.signal)
            assertEquals(1f, end.scaleX)
            assertEquals(0f, end.blinkL)
        }
    }

    @Test
    fun morphPreviewHoldsItsFinalShapeUntilTheNextAction() {
        for (time in listOf(0f, .8f, 1.9f, 2.95f, 23f)) {
            val preview = at(AgentAction.MorphPreview, time)
            assertEquals(at(AgentAction.Intro, 6.3f + minOf(2.95f, time)), preview)
            assertEquals(0f, preview.mark)
            assertEquals(0f, preview.dots)
        }
        val track = AgentTrack()
        track.frame(0L, 0, AgentAction.MorphPreview, compact = false)
        assertEquals(3f, track.frame(3100L, 0, AgentAction.MorphPreview, false).morph)
        assertEquals(3f, track.frame(3110L, 0, AgentAction.Working, false).morph)
        assertEquals(0f, track.frame(3410L, 0, AgentAction.Working, false).morph)
    }

    @Test
    fun buildingMorphsContinuouslyIntoEveryChosenBodyAndRespectsReducedMotion() {
        for (target in 0..7) {
            val forms = mutableSetOf<Int>()
            var previous = AgentChoreography.formation(0f, target)
            for (tick in 0..900) {
                val form = AgentChoreography.formation(tick / 60f, target)
                assertTrue(form.fraction in 0f..1f && form.tint >= previous.tint)
                if (form.from != previous.from) {
                    assertEquals(previous.to, form.from)
                    assertTrue(previous.fraction > .998f)
                }
                if (form.fraction == 0f) forms += form.from
                if (form.fraction == 1f) forms += form.to
                previous = form
            }
            assertEquals(8, forms.size)
            assertEquals(target, previous.to)
            assertEquals(1f, previous.tint)
            assertEquals(previous, AgentChoreography.formation(0f, target, reduced = true))
        }
        assertEquals(1f, at(AgentAction.Building, 0f).collapse)
        assertEquals(1f, at(AgentAction.Building, 10.8f).trails)
        assertEquals(at(AgentAction.Idle, 13.5f), at(AgentAction.Building, 13.5f))
    }

    @Test
    fun editsSetDirectionAndTheDownwardGazeHolds() {
        assertTrue(at(AgentAction.TuneDown, .08f).x < 0 && at(AgentAction.TuneUp, .08f).x > 0)
        assertTrue(at(AgentAction.TypingLeft, .08f).yaw < 0 && at(AgentAction.TypingRight, .08f).yaw > 0)
        assertTrue(at(AgentAction.WatchControls, 1f).pitch > 15)
        val still = AgentChoreography.frame(0f, 0, AgentAction.ShockedLookDown, 0f, false, reduced = true)
        for (pose in listOf(at(AgentAction.ShockedLookDown, .53f), at(AgentAction.ShockedLookDown, 20f), still)) {
            assertTrue(pose.pitch > 25 && pose.eyeHeight >= 30)
        }
        val track = AgentTrack()
        track.frame(0L, 1, AgentAction.Idle, false)
        track.frame(100L, 1, AgentAction.TuneUp, false, reaction = 1)
        val first = track.frame(180L, 1, AgentAction.TuneUp, false, reaction = 1)
        assertTrue(first.x > 0)
        assertEquals(first, track.frame(181L, 1, AgentAction.TuneDown, false, reaction = 2))
        val second = track.frame(261L, 1, AgentAction.TuneDown, false, reaction = 2)
        assertTrue(second.x < 0)
        assertEquals(second, track.frame(262L, 1, AgentAction.TuneDown, false, reaction = 3))
        val third = track.frame(342L, 1, AgentAction.TuneDown, false, reaction = 3)
        assertTrue(third.x > second.x && third.x < 0)
    }

    @Test
    fun allActionsReturnFiniteNonDegeneratePoses() {
        for (action in AgentAction.entries) for (step in 0..450) {
            val f = at(action, step / 20f)
            assertTrue(f.yaw.isFinite() && f.pitch.isFinite() && f.roll.isFinite())
            assertTrue(f.scaleX > 0f && f.scaleY > 0f)
            assertTrue(f.eyeWidth > 0f && f.eyeHeight > 0f)
            assertTrue(f.mark in 0f..1f && f.dots in 0f..1f && f.signal in 0f..1f)
        }
    }

    @Test
    fun projectedSilhouettesKeepTheirVolumeDuringTurnsAndMorphs() {
        val camera = AgentCamera()
        val body = AgentSilhouette()
        val circle = AgentSilhouette().apply { project(0, camera) }
        for (sprite in 0..7) for (angle in 0..360 step 10) {
            camera.orient(angle.toFloat(), -18f)
            body.project(sprite, camera)
            for (i in 0 until body.size) {
                val radius = hypot(body.x(i), body.y(i))
                assertTrue(radius in 16f..60f, "sprite $sprite at $angle degrees, radius $radius")
            }
            body.blend(circle, 0f)
            assertEquals(circle.x(0), body.x(0))
        }
        camera.orient(180f, 0f)
        assertTrue(camera.depth(0f, 0f, 47f) < 0f)
        camera.orient(90f, 0f)
        assertTrue(camera.depth(-12f, 0f, 47f) > 0f)
        assertTrue(camera.depth(12f, 0f, 47f) < 0f)
    }

    @Test
    fun introPolygonsHaveStraightEdgesAndKeepBothEyesInsideAtRest() {
        val body = AgentSilhouette()
        val hexagon = at(AgentAction.Intro, 8.2f)
        assertEquals(45f, body.intro(hexagon.morph))
        val roll = hexagon.roll * DEGREE
        fun x(i: Int) = cos(roll) * body.x(i) - sin(roll) * body.y(i)
        fun y(i: Int) = sin(roll) * body.x(i) + cos(roll) * body.y(i)
        val points = 0 until body.size
        // The 96 support normals sample the upright edges to within half a unit.
        val tolerance = .5f
        assertEquals(-49f, points.minOf { y(it) }, tolerance)
        for (i in points) if (abs(y(i)) < 14f) {
            assertEquals(39f * cos(30f * DEGREE) + 10f, abs(x(i)), tolerance)
        }

        val triangle = at(AgentAction.Intro, 9.2f)
        val depth = body.intro(triangle.morph)
        assertEquals(28f, depth)
        assertEquals(-43.75f, points.minOf { y(it) }, tolerance)
        assertEquals(43.75f, points.maxOf { y(it) }, tolerance)
        val camera = AgentCamera().apply { orient(triangle.yaw, triangle.pitch) }
        // Probe each outer corner of both eye bounds against every outline edge.
        for (side in listOf(-1f, 1f)) for (end in listOf(-1f, 1f)) {
            val px = side * (triangle.eyeGap + triangle.eyeWidth) / 2f
            val py = end * triangle.eyeHeight / 2f
            val pz = sqrt(47f * 47f - px * px - py * py) * depth / 47f
            for (i in points) {
                val j = (i + 1) % body.size
                val dx = body.x(j) - body.x(i)
                val dy = body.y(j) - body.y(i)
                val cross = dx * (camera.y(px, py, pz) - body.y(i)) - dy * (camera.x(px, pz) - body.x(i))
                assertTrue(cross / hypot(dx, dy) > 2f, "eye $side clips triangle edge $i")
            }
        }
    }

    @Test
    fun liveReviewFollowsTheReportedPhase() {
        fun action(phase: String?, tools: Int? = null, tool: String? = null, status: String = "EXECUTING") =
            reviewAction(TriggerV3RunStatus("run", status, TriggerV3RunMetadata(phase = phase, toolCalls = tools, currentTool = tool)))
        assertEquals(AgentAction.Waiting, reviewAction(null))
        assertEquals(AgentAction.Waiting, action("queued"))
        assertEquals(AgentAction.Searching, action("loading_slate"))
        assertEquals(AgentAction.Working, action("analyzing"))
        assertEquals(AgentAction.Reading, action("analyzing", tools = 3))
        // The last tool's label outlives its phase.
        assertEquals(AgentAction.Streaming, action("submitting", tools = 3, tool = "Reading market odds"))
        assertEquals(AgentAction.Refresh, action("done"))
        assertEquals(AgentAction.Refresh, action("submitting", status = "COMPLETED"))
        assertEquals(AgentAction.Blocked, action("analyzing", status = "CRASHED"))
    }
}
