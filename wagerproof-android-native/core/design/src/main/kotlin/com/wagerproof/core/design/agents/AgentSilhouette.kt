package com.wagerproof.core.design.agents

import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import kotlin.math.cos
import kotlin.math.sin

/** Keep the body visible against a dark surface without washing out the eyes. */
fun agentMascotColor(primary: Color): Color = when {
    primary.luminance() < .04f -> lerp(primary, Color.White, .35f)
    primary.luminance() > .75f -> lerp(primary, Color.Black, .25f)
    else -> primary
}

/** Static equivalent for widgets and drawing contexts without a Compose clock. */
fun DrawScope.drawStaticAgentMascot(sprite: Int, color: Color) {
    val diameter = size.minDimension
    translate((size.width - diameter) / 2, (size.height - diameter) / 2) {
        scale(diameter / 100f, pivot = Offset.Zero) {
            rotate(-24f, Offset(50f, 50f)) {
                drawMascotShape(sprite, agentMascotColor(color))
                for (x in 46..65 step 19) {
                    drawRoundRect(Color.White, Offset(x.toFloat(), 28f), Size(10f, 24f), CornerRadius(5f))
                }
            }
        }
    }
}

// Shared 100 × 100 coordinate space keeps avatars consistent at every size.
fun DrawScope.drawMascotShape(sprite: Int, color: Color) {
    when (sprite) {
        1 -> drawPath(Drop, color)
        2 -> {
            drawCircle(color, 31f, Offset(32f, 57f))
            drawCircle(color, 31f, Offset(68f, 57f))
            drawCircle(color, 31f, Offset(50f, 32f))
        }
        3 -> drawRoundRect(color, Offset(10f, 10f), Size(80f, 80f), CornerRadius(17f))
        4 -> repeat(5) {
            val angle = Math.toRadians(it * 72.0 - 90)
            drawCircle(color, 25f, Offset(50f + 24f * cos(angle).toFloat(), 50f + 24f * sin(angle).toFloat()))
        }
        5 -> drawRoundRect(color, Offset(1f, 14f), Size(98f, 72f), CornerRadius(36f))
        6 -> {
            drawRoundRect(color, Offset(0f, 29f), Size(100f, 42f), CornerRadius(21f))
            drawRoundRect(color, Offset(29f, 0f), Size(42f, 100f), CornerRadius(21f))
        }
        7 -> drawPath(Arch, color)
        else -> drawCircle(color, 48f, Offset(50f, 50f))
    }
}

private val Drop = Path().apply {
    moveTo(50f, 0f)
    cubicTo(62f, 0f, 94f, 35f, 94f, 56f)
    cubicTo(94f, 81f, 75f, 98f, 50f, 98f)
    cubicTo(25f, 98f, 6f, 81f, 6f, 56f)
    cubicTo(6f, 35f, 38f, 0f, 50f, 0f)
    close()
}

private val Arch = Path().apply {
    moveTo(8f, 48f)
    cubicTo(8f, 25f, 27f, 6f, 50f, 6f)
    cubicTo(73f, 6f, 92f, 25f, 92f, 48f)
    lineTo(92f, 74f)
    cubicTo(92f, 84f, 84f, 92f, 74f, 92f)
    lineTo(26f, 92f)
    cubicTo(16f, 92f, 8f, 84f, 8f, 74f)
    close()
}
