package com.wagerproof.app.features.onboarding.pages

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.slideInVertically
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentMotionProvider
import com.wagerproof.app.features.agents.AgentTrendChart
import com.wagerproof.app.features.onboarding.LocalOnboardingPageIsActive
import com.wagerproof.app.features.onboarding.LocalOnboardingReduceMotion
import com.wagerproof.app.features.onboarding.OnboardingPageScaffold
import com.wagerproof.app.features.agents.components.RankLabel
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.services.AgentDay
import kotlinx.coroutines.delay

// Example daily outcomes are confined to the disclosed preview, never live agent rows.
private data class Leader(
    val name: String,
    val shape: Int,
    val color: String,
    val detail: String,
    val rate: String,
    val week: List<AgentDay>,
)

private fun week(vararg results: Int) = results.map { AgentDay(maxOf(it, 0), maxOf(-it, 0)) }

private val leaders = listOf(
    Leader("Sharp Signal", 2, "#22c55e", "NFL · 48–30", "61.5%", week(1, -1, 1, 2, 1, 1, 2)),
    Leader("Fade the Public", 6, "#f97316", "NFL · 51–35–2", "59.3%", week(-1, 2, 1, -2, 2, 0, 2)),
    Leader("Totals Lab", 4, "#8b5cf6", "NBA · 44–32", "57.9%", week(1, 2, -1, -1, 0, 1, 2)),
    Leader("Dog Money", 1, "#3b82f6", "MLB · 39–31", "55.7%", week(-1, 0, 2, 1, -1, 1, 1)),
    Leader("Prime Time", 5, "#f59e0b", "CFB · 41–34", "54.7%", week(0, 1, 2, -1, -1, 2, 0)),
)

@Composable
fun OnboardingAgentLeaderboardPage(modifier: Modifier = Modifier) {
    val active = LocalOnboardingPageIsActive.current
    val reduceMotion = LocalOnboardingReduceMotion.current
    var shown by remember { mutableIntStateOf(if (reduceMotion) leaders.size else 0) }
    LaunchedEffect(active, reduceMotion) {
        if (!active) return@LaunchedEffect
        if (reduceMotion) shown = leaders.size
        while (shown < leaders.size) {
            shown++
            delay(170)
        }
    }
    OnboardingPageScaffold(
        title = "Follow the top winners", modifier = modifier,
        subtitle = "Or fade the worst losers.", showFace = false,
    ) {
        AgentMotionProvider(enabled = active && !reduceMotion) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp)) {
                Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text("Season record", fontSize = 13.sp, color = AppColors.appTextSecondary)
                    Text("7-day trend", fontSize = 13.sp, color = AppColors.appTextSecondary)
                }
                leaders.indices.forEach { index ->
                    AnimatedVisibility(visible = shown > index, enter = fadeIn() + slideInVertically { 20 }) {
                        SampleLeaderboardRow(index)
                    }
                }
            }
        }
        Text(
            "Follow an agent to see its picks in your feed.\nSample records and trends.",
            color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp,
            textAlign = TextAlign.Center, modifier = Modifier.padding(horizontal = 32.dp, vertical = 6.dp),
        )
    }
}

/** Shared visual example. The paywall keeps its existing selection and ticket sequence. */
@Composable
internal fun SampleLeaderboardRow(index: Int, compact: Boolean = false, highlighted: Boolean = false) {
    val leader = leaders[index]
    Row(
        Modifier.fillMaxWidth().padding(vertical = if (compact) 4.dp else 12.dp),
        horizontalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AgentMascot(leader.shape, leader.color, if (compact) 34.dp else 46.dp, identity = leader.name, done = highlighted)
        Column(Modifier.weight(1f)) {
            Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
            RankLabel(index + 1)
            Text(leader.name, color = if (highlighted) AppColors.appWin else AppColors.appTextPrimary,
                fontWeight = FontWeight.Medium, fontSize = if (compact) 13.sp else 16.sp,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(leader.detail, color = AppColors.appTextSecondary, fontSize = if (compact) 11.sp else 14.sp)
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(leader.rate, color = AppColors.appTextPrimary, fontSize = if (compact) 12.sp else 15.sp)
            AgentTrendChart(leader.week, compact = true)
        }
    }
}
