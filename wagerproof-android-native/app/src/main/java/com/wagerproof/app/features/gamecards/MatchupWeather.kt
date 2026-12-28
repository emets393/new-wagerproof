package com.wagerproof.app.features.gamecards

import android.animation.ValueAnimator
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.unit.dp
import kotlin.math.sin

internal enum class Precipitation { SNOW, RAIN }

internal fun precipitation(sky: String?, indoor: Boolean?): Precipitation? {
    val text = sky?.lowercase() ?: return null
    return when {
        indoor == true || "indoor" in text || "dome" in text -> null
        "snow" in text || "sleet" in text || "flurr" in text -> Precipitation.SNOW
        "rain" in text || "shower" in text || "thunder" in text || "storm" in text -> Precipitation.RAIN
        else -> null
    }
}

/** Only the visible hero draws weather. The animation is read in the draw pass. */
@Composable
internal fun Modifier.matchupWeather(sky: String?, indoor: Boolean? = null): Modifier {
    val kind = precipitation(sky, indoor) ?: return this
    if (!ValueAnimator.areAnimatorsEnabled()) return this
    val snow = kind == Precipitation.SNOW
    val phase = rememberInfiniteTransition(label = "Weather").animateFloat(
        0f, 1f, infiniteRepeatable(tween(if (snow) 11500 else 3600, easing = LinearEasing)), label = "Fall",
    )
    return drawBehind {
        val t = phase.value
        clipRect {
            repeat(if (snow) 36 else 52) { i ->
                val depth = (i % 3 + 1)
                val y = ((i * 0.618034f + t * (depth + 1)) % 1f) * size.height
                val x = (i * 0.3819f % 1f) * size.width +
                    if (snow) sin(i + t * 6.283185f) * 8.dp.toPx() else -y * 0.09f
                val tint = Color.White.copy(alpha = depth * 0.09f)
                if (snow) drawCircle(tint, (depth * 0.7f).dp.toPx(), Offset(x, y))
                else drawLine(tint, Offset(x, y), Offset(x - 1.dp.toPx(), y + 9.dp.toPx()), 0.8.dp.toPx())
            }
        }
    }
}
