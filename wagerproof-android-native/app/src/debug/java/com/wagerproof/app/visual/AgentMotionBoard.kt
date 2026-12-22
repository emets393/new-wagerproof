package com.wagerproof.app.visual

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentAction
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentMotionProvider
import com.wagerproof.core.design.tokens.AppColors
import kotlinx.coroutines.delay

private data class MotionSample(val state: AgentAction, val sprite: Int, val color: String)

private val mainSamples = listOf(
    MotionSample(AgentAction.Idle, 3, "#FF7810"),
    MotionSample(AgentAction.Working, 1, "#437BFA"),
    MotionSample(AgentAction.Waiting, 5, "#945CFF"),
    MotionSample(AgentAction.Blocked, 0, "#F34D60"),
    MotionSample(AgentAction.Thinking, 2, "#18B9D2"),
    MotionSample(AgentAction.Done, 4, "#15BC79"),
)

/** Offline visual regression fixture. Launch with --es scenario agent-motion. */
@Composable
internal fun AgentMotionBoard(page: Int?) {
    val columns = if (page == null) 2 else 3
    val samples = remember(page) {
        if (page == null) mainSamples else {
            val colors = listOf("#15BC79", "#437BFA", "#18B9D2", "#FF7810", "#F261A1", "#945CFF", "#F34D60", "#EBAB18")
            AgentAction.entries.drop((page - 1) * 12).take(12).mapIndexed { index, action ->
                MotionSample(action, index % 8, colors[index % 8])
            }
        }
    }
    var active by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(if (page == null) 1000L else 600L)
        active = true
        if (page == null) {
            delay(6000)
            active = false
        }
    }
    AgentMotionProvider(enabled = true) {
        Column(
            Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(if (page == null) 52.dp else 48.dp, Alignment.CenterVertically),
        ) {
            repeat(samples.size / columns) { row ->
                Row(Modifier.fillMaxWidth()) {
                    repeat(columns) { column ->
                        val sample = samples[columns * row + column]
                        Column(
                            Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(if (page == null) 24.dp else 17.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            AgentMascot(
                                sample.sprite, sample.color, if (page == null) 90.dp else 65.dp, floating = true,
                                identity = if (page == null) sample.state.name else sample.state.name.replaceFirstChar { it.lowercase() },
                                action = if (active) sample.state else AgentAction.Idle,
                            )
                            Text(sample.state.name, fontSize = if (page == null) 17.sp else 14.sp, fontWeight = FontWeight.Medium, color = AppColors.appTextPrimary)
                        }
                    }
                }
            }
        }
    }
}
