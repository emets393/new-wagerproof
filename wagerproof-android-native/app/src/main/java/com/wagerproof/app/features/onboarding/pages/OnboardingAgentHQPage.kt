package com.wagerproof.app.features.onboarding.pages

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentFrame
import com.wagerproof.app.features.agents.AgentMotionProvider
import com.wagerproof.app.features.agents.AgentRenderer
import com.wagerproof.app.features.agents.agentClock
import com.wagerproof.app.features.agents.ramp
import com.wagerproof.app.features.agents.wave
import com.wagerproof.app.features.onboarding.LocalOnboardingPageIsActive
import com.wagerproof.app.features.onboarding.LocalOnboardingReduceMotion
import com.wagerproof.app.features.onboarding.onboardingPressable
import com.wagerproof.app.features.onboarding.pageEntrance
import kotlin.math.abs

@Composable
fun OnboardingAgentHQPage(modifier: Modifier = Modifier) {
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp).pageEntrance(0),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        val animate = LocalOnboardingPageIsActive.current && !LocalOnboardingReduceMotion.current
        AgentMotionProvider(animate) {
            val team = remember { SportsTeam() }
            val clock = agentClock()
            var cheerStart by remember { mutableLongStateOf(0) }
            Canvas(
                Modifier.widthIn(max = 398.dp).fillMaxWidth().aspectRatio(350f / 320f)
                    .semantics { contentDescription = "Five sports agents in their team gear" }
                    .then(if (animate) Modifier.onboardingPressable(onClickLabel = "Cheer for the team") {
                        cheerStart = clock.time.longValue
                    } else Modifier),
            ) {
                team.draw(this, clock.time.longValue, cheerStart)
            }
        }
        Column(
            Modifier.semantics(mergeDescendants = true) { heading() },
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text("We solve this with", color = Color.White, fontSize = 30.sp, lineHeight = 37.sp,
                fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            Text("Sports Agents", color = Color(0xFF24D889), fontSize = 36.sp, lineHeight = 44.sp,
                fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        }
    }
}

private enum class Teammate(
    val sprite: Int, val color: Color, val x: Float, val y: Float, val diameter: Float,
    val tilt: Float, val gaze: Float, val delay: Float,
) {
    Batter(3, Color(0xFFFF7810), 77f, 92f, 83f, -13f, 18f, .13f),
    PointGuard(2, Color(0xFF945CFF), 254f, 77f, 86f, 10f, -16f, .26f),
    Fan(1, Color(0xFF437BFA), 59f, 236f, 75f, 11f, 16f, 0f),
    Coach(4, Color(0xFFF261A1), 286f, 237f, 77f, -9f, -14f, .4f),
    Captain(0, Color(0xFF15BC79), 170f, 176f, 125f, -7f, 5f, .56f),
}

/** One clock, canvas and reusable set of paths for the entire team. Accessories
 * share each face's local coordinate system through every tilt and jump. */
private class SportsTeam {
    private val renderer = AgentRenderer()
    private val frame = AgentFrame(roll = 0f)
    private val path = Path()
    private val navy = Color(0xFF142541)
    private val blue = Color(0xFF3474FF)
    private val gold = Color(0xFFFFCF36)

    fun draw(scope: DrawScope, nowMs: Long, startMs: Long) = with(scope) {
        val time = nowMs.coerceAtLeast(0L) / 1000f
        val cheer = if (nowMs < 0L) 4f else ((nowMs - startMs) % 7200L) / 1000f
        scale(size.width / 350f, pivot = Offset.Zero) {
            for (player in Teammate.entries) {
                val phase = player.ordinal * .21f
                val float = wave(time / 3.2f + phase)
                val t = cheer - player.delay
                val jump = t.ramp(.08f, .36f) - t.ramp(.36f, .74f)
                val dip = t.ramp(0f, .08f) - t.ramp(.08f, .19f) + t.ramp(.63f, .74f) - t.ramp(.74f, .91f)
                val blink = 1f - abs((time + phase * 2.6f) % 3.9f - 2.85f).ramp(0f, .13f)
                frame.yaw = player.gaze + 9f * wave(time / 5f + phase)
                frame.pitch = 3f * wave(time / 3.5f + phase) - 4f * jump
                frame.blinkL = blink
                frame.blinkR = if (player == Teammate.Captain) maxOf(blink, jump) else blink
                frame.smile = if (player == Teammate.Captain) 0f else jump
                val unit = player.diameter / 100f
                translate(player.x, player.y + float * 4f - jump * 13f + dip * 3f) {
                    rotate(player.tilt + 4f * wave(time / 4.2f + phase) + 6f * jump, Offset.Zero) {
                        scale(unit * (1f + .065f * dip), unit * (1f - .09f * dip + .045f * jump), Offset.Zero) {
                            // The renderer places a 100-unit face at the canvas center.
                            translate(-center.x, -center.y) {
                                renderer.draw(this, player.sprite, player.color, frame, diameter = 100f)
                            }
                            when (player) {
                                Teammate.Batter -> baseballCap()
                                Teammate.PointGuard -> headband(time)
                                Teammate.Fan -> foamFinger(time)
                                Teammate.Coach -> visorAndWhistle(time)
                                Teammate.Captain -> footballHelmet()
                            }
                        }
                    }
                }
            }
        }
    }

    private inline fun DrawScope.ink(color: Color, width: Float = 0f, draw: Path.() -> Unit) {
        path.rewind()
        path.draw()
        drawPath(path, color, style = if (width == 0f) Fill else Stroke(width, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }

    private fun DrawScope.baseballCap() {
        drawCircle(blue, 5f, Offset(-6f, -62f))
        ink(blue) {
            moveTo(-44f, -19f)
            cubicTo(-48f, -76f, 30f, -76f, 39f, -26f)
            close()
        }
        ink(Color(0xFF2052CA), 2f) {
            moveTo(-6f, -61f)
            quadraticTo(-26f, -52f, -19f, -22f)
        }
        ink(Color(0xFF2052CA)) {
            moveTo(-44f, -19f)
            quadraticTo(-17f, -26f, 36f, -29f)
            quadraticTo(80f, -24f, 54f, -15f)
            close()
        }
        ink(Color.White, 3.5f) {
            moveTo(-2f, -45f)
            lineTo(4f, -34f)
            lineTo(8f, -44f)
            lineTo(15f, -35f)
            lineTo(17f, -47f)
        }
    }

    private fun DrawScope.headband(time: Float) {
        ink(Color.White, 14f) {
            moveTo(-35f, -24f)
            quadraticTo(1f, -32f, 35f, -24f)
        }
        ink(Color(0xFFFF7546), 3f) {
            moveTo(-40f, -22f)
            quadraticTo(1f, -32f, 40f, -22f)
        }
        val dribble = abs(wave(time / 1.7f))
        translate(58f, 46f - 42f * dribble) {
            rotate(25f + dribble * 87f, Offset.Zero) {
                drawCircle(Color(0xFFFF8639), 16f, Offset.Zero)
                ink(Color(0xFF68301C), 1.8f) {
                    moveTo(0f, -15.5f); lineTo(0f, 15.5f)
                    moveTo(-15.5f, 0f); lineTo(15.5f, 0f)
                    moveTo(-11f, -11f); quadraticTo(-3f, 0f, -11f, 11f)
                    moveTo(11f, -11f); quadraticTo(3f, 0f, 11f, 11f)
                }
            }
        }
    }

    private fun DrawScope.foamFinger(time: Float) {
        rotate(-17f + 6f * wave(time / 1.8f), Offset(-42f, 22f)) {
            translate(-42f, 10f) {
                ink(gold) {
                    moveTo(-15f, 19f); lineTo(-20f, -12f)
                    quadraticTo(-20f, -18f, -14f, -18f)
                    lineTo(-14f, -47f)
                    cubicTo(-14f, -57f, 0f, -57f, 0f, -47f)
                    lineTo(0f, -20f); lineTo(12f, -17f)
                    quadraticTo(17f, -16f, 16f, -9f)
                    lineTo(16f, -6f)
                    cubicTo(26f, -17f, 32f, -7f, 25f, 2f)
                    lineTo(15f, 15f); lineTo(15f, 19f); close()
                }
                ink(navy, 4f) {
                    moveTo(-7f, -3f); lineTo(0f, -9f); lineTo(0f, 9f)
                    moveTo(-7f, 9f); lineTo(7f, 9f)
                }
            }
        }
    }

    private fun DrawScope.visorAndWhistle(time: Float) {
        ink(gold, 12f) {
            moveTo(-35f, -24f)
            quadraticTo(-1f, -29f, 34f, -25f)
        }
        ink(Color(0xFFFF991D)) {
            moveTo(-41f, -25f)
            quadraticTo(-79f, -13f, -43f, -12f)
            quadraticTo(-18f, -12f, 20f, -22f)
            close()
        }
        val tip = Offset(-6f + 4f * wave(time / 2.1f), 47f)
        ink(navy, 3.2f) {
            moveTo(-31f, 21f); lineTo(tip.x, tip.y); lineTo(32f, 20f)
        }
        drawCircle(Color.White, 8f, tip)
        drawLine(Color.White, tip, tip + Offset(-16f, -5f), strokeWidth = 7f)
        drawCircle(navy, 3.2f, tip)
    }

    private fun DrawScope.footballHelmet() {
        ink(Color.White) {
            moveTo(-47f, 22f)
            cubicTo(-74f, -79f, 57f, -86f, 54f, -6f)
            lineTo(50f, 15f); quadraticTo(39f, 22f, 38f, 9f)
            lineTo(38f, -11f); quadraticTo(38f, -17f, 29f, -17f)
            lineTo(-19f, -17f); quadraticTo(-31f, -17f, -31f, -6f)
            lineTo(-31f, 17f); quadraticTo(-33f, 28f, -47f, 22f)
            close()
        }
        ink(blue) {
            moveTo(-7f, -56.5f)
            quadraticTo(0f, -57.5f, 6f, -57f)
            quadraticTo(14f, -47f, 12f, -17f)
            lineTo(-1f, -17f)
            quadraticTo(0f, -43f, -7f, -56.5f)
            close()
        }
        drawCircle(navy, 5.5f, Offset(-41f, -1f))
        drawCircle(navy, 4.3f, Offset(46f, -1f))
        ink(navy, 4f) {
            moveTo(-41f, 11f)
            cubicTo(-18f, 21f, 26f, 22f, 45f, 11f)
            moveTo(-30f, 15f)
            lineTo(-24f, 32f)
            cubicTo(-20f, 40f, 25f, 40f, 31f, 32f)
            lineTo(38f, 15f)
            moveTo(-7f, 20f); lineTo(-6f, 36f)
            moveTo(18f, 20f); lineTo(17f, 36f)
        }
    }
}
