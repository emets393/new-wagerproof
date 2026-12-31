package com.wagerproof.app.features.home

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathOperation
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentColorPalette
import com.wagerproof.core.design.agents.agentMascotColor
import com.wagerproof.core.design.agents.drawStaticAgentMascot
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.stores.homefeed.AgentInsight
import com.wagerproof.core.stores.homefeed.HomePick
import com.wagerproof.core.stores.homefeed.TalkingPoint
import com.wagerproof.core.stores.homefeed.talkingPoints

/** Same wording rules as iOS `AgentVoice`, without its optional on-device model. Main thread only. */
internal object AgentVoice {
    private data class Cue(val pick: String, val agent: String, val point: TalkingPoint)

    private val lines = LinkedHashMap<Cue, String>()
    private var recent = emptyList<String>()

    fun line(pick: HomePick, agentId: String): String? {
        val point = pick.talkingPoints[agentId] ?: return null
        return lines.getOrPut(Cue(pick.id, agentId, point)) {
            // Skip wording a recent bubble used. If all versions appeared, reuse the oldest.
            val line = point.lines.minByOrNull { recent.lastIndexOf(AgentInsight.cadence(it)) } ?: return null
            recent = (recent + AgentInsight.cadence(line)).takeLast(3)
            if (lines.size >= 128) lines.remove(lines.keys.first())
            line
        }
    }
}

/** Rounded body with a tail toward the agent. Port of iOS `SpeechShape`. */
private class SpeechShape(private val tailAtStart: Boolean) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline = with(density) {
        val flip = tailAtStart != (layoutDirection == LayoutDirection.Rtl)
        fun x(value: Float) = if (flip) size.width - value else value
        val right = (size.width - 7.dp.toPx()).coerceAtLeast(0f)
        val y = size.height / 2 + minOf(6.dp.toPx(), size.height / 8)
        val radius = minOf(17.dp.toPx(), size.height / 2)
        val body = Path().apply { addRoundRect(RoundRect(minOf(x(0f), x(right)), 0f, maxOf(x(0f), x(right)), size.height, CornerRadius(radius))) }
        val tail = Path().apply {
            moveTo(x(right - 6.dp.toPx()), y - 9.dp.toPx())
            quadraticTo(x(right), y, x(size.width), y + 4.dp.toPx())
            quadraticTo(x(right), y + 5.dp.toPx(), x(right - 6.dp.toPx()), y + 5.dp.toPx())
            close()
        }
        Outline.Generic(Path.combine(PathOperation.Union, body, tail))
    }
}

@Composable
internal fun AgentSpeechBubble(
    text: String, peer: HomePick.Peer?, accent: String, modifier: Modifier = Modifier, compact: Boolean = false, tailAtStart: Boolean = false,
) {
    val tint = AgentColorPalette.primary(accent).copy(alpha = 0.18f)
    Row(
        modifier
            .background(tint.compositeOver(AppColors.appSurfaceElevated), SpeechShape(tailAtStart))
            .padding(horizontal = if (compact) 10.dp else 12.dp, vertical = if (compact) 6.dp else 9.dp)
            .padding(start = if (tailAtStart) 7.dp else 0.dp, end = if (tailAtStart) 0.dp else 7.dp)
            .clearAndSetSemantics { contentDescription = listOfNotNull(peer?.name, text).joinToString(" ") },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (peer != null) {
            val color = agentMascotColor(AgentColorPalette.primary(peer.color))
            Canvas(Modifier.size(19.dp)) { drawStaticAgentMascot(peer.spriteIndex, color) }
        }
        Text(
            text, color = AppColors.appTextPrimary, fontSize = if (compact) 13.sp else 14.sp, lineHeight = if (compact) 16.sp else 19.sp,
            fontWeight = FontWeight.Medium, maxLines = if (compact) 2 else 5, overflow = TextOverflow.Ellipsis,
        )
    }
}

internal fun HomePick.peerFor(agentId: String): HomePick.Peer? = (talkingPoints[agentId] as? TalkingPoint.Peer)?.peer
