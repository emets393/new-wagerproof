package com.wagerproof.app.features.props.detail

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.PropLineScale
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import kotlin.math.roundToInt

/**
 * Slider over every line in [scale], with single-step buttons for long yardage
 * ranges. [selected] is null at the original line. Port of iOS `PropLineScrubber`.
 */
@Composable
internal fun PropLineScrubber(label: String, scale: PropLineScale, selected: Double?, onSelect: (Double?) -> Unit) {
    val base = scale.base ?: return
    val lines = scale.lines
    val index = lines.indexOf(selected ?: base)
    if (lines.size < 2 || index < 0) return
    val haptic = LocalHapticFeedback.current

    fun select(next: Int) {
        val line = lines.getOrNull(next) ?: return
        if (next == index) return
        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        onSelect(line.takeUnless { it == base })
    }

    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        StepButton(Icons.Rounded.Remove, "Decrease $label line", index > 0) { select(index - 1) }
        Slider(
            value = index.toFloat(),
            onValueChange = { select(it.roundToInt()) },
            valueRange = 0f..lines.lastIndex.toFloat(),
            steps = lines.size - 2,
            // A tick for each of up to 301 lines would paint over the track.
            colors = SliderDefaults.colors(
                thumbColor = AppColors.appWin, activeTrackColor = AppColors.appWin, inactiveTrackColor = AppColors.appBorderStrong,
                activeTickColor = Color.Transparent, inactiveTickColor = Color.Transparent,
            ),
            modifier = Modifier.weight(1f).semantics {
                contentDescription = "$label line"
                stateDescription = HomeFeedFormat.number(lines[index])
            },
        )
        StepButton(Icons.Rounded.Add, "Increase $label line", index < lines.lastIndex) { select(index + 1) }
        IconButton(onClick = { select(lines.indexOf(base)) }, enabled = selected != null, modifier = Modifier.size(44.dp)) {
            Icon(
                Icons.Rounded.Replay, "Reset $label to ${HomeFeedFormat.number(base)}", tint = AppColors.appWin,
                modifier = Modifier.size(20.dp).alpha(if (selected == null) 0.35f else 1f),
            )
        }
    }
}

@Composable
private fun StepButton(icon: ImageVector, description: String, enabled: Boolean, onClick: () -> Unit) {
    IconButton(onClick = onClick, enabled = enabled, modifier = Modifier.size(44.dp)) {
        Box(
            Modifier.padding(6.dp).size(32.dp).background(AppColors.appTextPrimary.copy(alpha = 0.08f), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, description, tint = AppColors.appTextPrimary.copy(alpha = if (enabled) 1f else 0.35f), modifier = Modifier.size(18.dp))
        }
    }
}
