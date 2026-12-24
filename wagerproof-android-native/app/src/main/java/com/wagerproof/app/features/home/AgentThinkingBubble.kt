package com.wagerproof.app.features.home

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import kotlin.math.PI
import kotlin.math.sin

/**
 * The small thinking bubble over the Agents tab while one of the user's agents is
 * working. Compose it only then: the dots animate for as long as it is on screen.
 */
@Composable
internal fun AgentThinkingBubble(modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val phase: State<Float>? = if (reduceMotion) null else {
        rememberInfiniteTransition(label = "agent-thinking").animateFloat(
            initialValue = 0f, targetValue = 1f,
            animationSpec = infiniteRepeatable(tween(1_100, easing = LinearEasing), RepeatMode.Restart), label = "phase",
        )
    }
    // The state is read in the draw phase only, so the tab bar never recomposes.
    Canvas(
        modifier
            .size(width = 34.dp, height = 31.dp)
            .testTag("agents.thinking")
            .semantics { contentDescription = "Agents are checking games" },
    ) {
        val body = Size(size.width, 23.dp.toPx())
        drawRoundRect(BUBBLE, size = body, cornerRadius = CornerRadius(body.height / 2))
        drawCircle(BUBBLE, radius = 3.dp.toPx(), center = Offset(7.dp.toPx(), 23.dp.toPx()))
        drawCircle(BUBBLE, radius = 1.5.dp.toPx(), center = Offset(2.dp.toPx(), 28.5.dp.toPx()))
        repeat(3) { index ->
            // Each dot runs 0.16 s behind the one before it.
            val local = phase?.let { (it.value - index * 0.145f + 1f) % 1f } ?: 0f
            val lift = if (phase == null || local > 0.6f) 0f else sin(local / 0.6f * PI.toFloat())
            drawCircle(
                DOT.copy(alpha = if (phase == null) 1f else 0.45f + 0.55f * lift), radius = 2.dp.toPx(),
                center = Offset(body.width / 2 + (index - 1) * 7.dp.toPx(), body.height / 2 + (1f - 3f * lift).dp.toPx()),
            )
        }
    }
}

private val BUBBLE = Color(0xFFE6FFF4)
private val DOT = Color(0xFF142C22)
