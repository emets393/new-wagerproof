package com.wagerproof.app.features.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.dp
import com.wagerproof.core.design.tokens.AppColors

/** The iOS slider: thin track, white pill thumb, no ticks. Round [onValueChange] yourself, because `steps` draws a mark at every stop. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PillSlider(
    value: Float, onValueChange: (Float) -> Unit, valueRange: ClosedFloatingPointRange<Float>,
    modifier: Modifier = Modifier, steps: Int = 0, tint: Color = AppColors.appPrimary,
) {
    val colors = SliderDefaults.colors(activeTrackColor = tint, inactiveTrackColor = AppColors.appSurfaceMuted)
    Slider(
        value, onValueChange, modifier, valueRange = valueRange, steps = steps,
        thumb = { Box(Modifier.size(width = THUMB, height = 24.dp).background(Color.White, CircleShape)) },
        track = {
            // Material insets the track by half the thumb. Widen only the line, so the
            // thumb still stops inside the edges.
            val full = Modifier.layout { item, limits ->
                val extra = THUMB.roundToPx()
                val wide = item.measure(limits.copy(minWidth = limits.maxWidth + extra, maxWidth = limits.maxWidth + extra))
                layout(limits.maxWidth, wide.height) { wide.place(-extra / 2, 0) }
            }
            SliderDefaults.Track(it, full.height(6.dp), colors = colors, drawStopIndicator = null, drawTick = { _, _ -> }, thumbTrackGapSize = 0.dp)
        },
    )
}

private val THUMB = 34.dp
