package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.ticketColor
import com.wagerproof.app.features.agents.ticketDay
import com.wagerproof.app.features.agents.ticketLabel
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import java.time.Instant

private val Figures = TextStyle(fontFeatureSettings = "tnum")
private val SlateShape = RoundedCornerShape(19.dp)

/**
 * Compact pick used both on the roster and under ranked agents. Port of iOS
 * `AgentSlateCard`. The selection wraps instead of truncating, because the
 * line or total is often the last word of a long player or team name.
 */
@Composable
internal fun AgentSlateCard(pick: AgentPick, accent: Color, modifier: Modifier = Modifier, time: String? = null) {
    val stacked = LocalDensity.current.fontScale >= 1.6f
    val epoch = rememberTeamIdentityEpoch()
    val teams = remember(pick.matchup) { PickTicketFormat.splitMatchup(pick.matchup) }
    val date = time ?: remember(pick.gameDate) { ticketDay(pick.gameDate, HomeFeedFormat.dateKey(Instant.now())) }
    val dark = AppColors.appSurface.luminance() < 0.5f
    val ink = if (dark) lerp(accent, Color.White, 0.40f) else lerp(accent, Color.Black, 0.36f)
    Column(
        modifier.heightIn(min = 130.dp).clip(SlateShape).background(AppColors.appSurfaceMuted)
            .background(Brush.linearGradient(listOf(accent.copy(alpha = 0.15f), accent.copy(alpha = 0.015f))))
            .border(1.dp, AppColors.appTextSecondary.copy(alpha = 0.16f), SlateShape)
            .padding(horizontal = 15.dp, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(11.dp, Alignment.CenterVertically),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (teams.size == 2) {
                val visuals = remember(teams, pick.sport, epoch) { teams.map { PickTicketFormat.teamVisual(it, pick.sport) } }
                Row(Modifier.clearAndSetSemantics {}, horizontalArrangement = Arrangement.spacedBy((-4).dp)) {
                    visuals.forEach {
                        // The ring keeps the two badges apart where they overlap.
                        Box(Modifier.background(AppColors.appSurfaceMuted, CircleShape).padding(1.dp)) { PickTeamAvatar(it, 24.dp) }
                    }
                }
            }
            Text(
                if (teams.size == 2) teams.joinToString(" @ ") { PickTicketFormat.teamCode(it, pick.sport) }
                else pick.matchup.ifEmpty { pick.sport.label },
                Modifier.weight(1f), fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold,
                color = AppColors.appTextPrimary.copy(alpha = 0.86f),
            )
            Text(date, fontSize = 12.sp, color = AppColors.appTextSecondary)
        }
        SlateLine(stacked, {
            Text(
                pick.pickSelection.withMinus(), it, fontSize = 20.sp, lineHeight = 25.sp, letterSpacing = (-0.45).sp,
                fontWeight = FontWeight.Bold, color = AppColors.appTextPrimary,
            )
        }) {
            pick.odds?.takeIf { it.isNotEmpty() }?.let {
                Text(it.withMinus(), fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = AppColors.appTextPrimary, style = Figures, maxLines = 1)
            }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(AppColors.appTextSecondary.copy(alpha = 0.16f)))
        SlateLine(stacked, {
            Text(
                "${PickTicketFormat.market(pick)} · ${PickTicketFormat.units(pick.units)}", it,
                fontSize = 15.sp, lineHeight = 20.sp, color = AppColors.appTextSecondary,
            )
        }) {
            if (pick.result != AgentPick.PickResultStatus.PENDING) {
                Text(pick.result.ticketLabel, fontSize = 15.sp, color = pick.result.ticketColor)
            } else if (pick.confidence in 1..5) {
                Row(
                    Modifier.clearAndSetSemantics { contentDescription = "Confidence ${pick.confidence} of 5" },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                        for (n in 1..5) Box(
                            Modifier.size(5.dp, 11.dp).background(
                                if (n <= pick.confidence) ink else AppColors.appTextSecondary.copy(alpha = 0.32f), RoundedCornerShape(2.dp),
                            ),
                        )
                    }
                    Text("${pick.confidence}/5", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = ink, style = Figures)
                }
            }
        }
    }
}

/** Two values share a line until the text is too large for both. */
@Composable
private fun SlateLine(stacked: Boolean, leading: @Composable (Modifier) -> Unit, trailing: @Composable () -> Unit) {
    if (stacked) {
        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            leading(Modifier.fillMaxWidth())
            trailing()
        }
    } else {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            leading(Modifier.weight(1f))
            trailing()
        }
    }
}

/** A real minus sign lines up with the plus in tabular figures. "Over-time" style hyphens stay as they are. */
private fun String.withMinus(): String = replace(Regex("(^|\\s)-(?=\\d)"), "$1−")
