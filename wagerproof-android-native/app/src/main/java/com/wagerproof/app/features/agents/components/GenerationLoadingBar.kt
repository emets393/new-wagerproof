package com.wagerproof.app.features.agents.components

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.services.TriggerV3RunStatus
import java.time.Instant
import java.time.OffsetDateTime
import java.util.Locale
import kotlinx.coroutines.delay

/**
 * Linear polling-progress bar tinted with the agent accent — port of iOS
 * `GenerationLoadingBar.swift`. [fraction] is turn / maxTurns, clamped 0..1.
 */
@Composable
fun GenerationLoadingBar(
    fraction: Float,
    accent: Color,
    modifier: Modifier = Modifier,
) {
    val animated by animateFloatAsState(
        targetValue = fraction.coerceIn(0f, 1f),
        animationSpec = tween(durationMillis = 500),
        label = "generationProgress",
    )
    LinearProgressIndicator(
        progress = { animated },
        modifier = modifier.fillMaxWidth(),
        color = accent,
        trackColor = AppColors.appSurfaceMuted,
    )
}

/** The profile owns the animated agent. This area reports actual run progress. */
@Composable
fun AgentGenerationCard(
    spriteIndex: Int,
    accent: Color,
    state: TriggerV3RunStatus?,
    isGenerating: Boolean,
    canGenerate: Boolean,
    lockedLabel: String,
    conclusion: String? = null,
    onGenerate: () -> Unit,
    modifier: Modifier = Modifier,
    remaining: Int? = null,
    includesWeekly: Boolean = false,
    weekly: Boolean = false,
) {
    Column(
        modifier = modifier.fillMaxWidth().animateContentSize().padding(top = 26.dp, bottom = 10.dp),
        verticalArrangement = Arrangement.spacedBy(13.dp),
    ) {
        if (!isGenerating) {
            if (conclusion != null) {
                Text("No picks this run", Modifier.fillMaxWidth(), textAlign = TextAlign.Center,
                    color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                Text(conclusion, Modifier.fillMaxWidth(), textAlign = TextAlign.Center,
                    color = AppColors.appTextSecondary, fontSize = 15.sp)
            }
            SwipeToGeneratePill(
                title = if (canGenerate) "Swipe to get picks" else lockedLabel,
                accent = accent, isEnabled = canGenerate, onCommit = onGenerate,
            )
            if (canGenerate && remaining != null) {
                val runs = if (remaining == 1) "1 run" else "$remaining runs"
                val extra = if (includesWeekly) " · Includes a weekly parlay check" else ""
                Text("$runs left today$extra", Modifier.fillMaxWidth(), textAlign = TextAlign.Center,
                    color = AppColors.appTextSecondary, fontSize = 14.sp)
            }
            return@Column
        }

        val meta = state?.metadata
        val stage = when {
            state?.isTerminal == true -> if (state.isSuccessful) "Loading results" else "Research stopped"
            weekly -> "Checking weekly parlays"
            else -> when (meta?.phase) {
                "queued", "starting" -> "Getting started"
                "loading_slate" -> "Finding today’s games"
                "analyzing" -> "Researching matchups"
                "finalizing" -> "Reviewing picks"
                "submitting" -> "Saving picks"
                "done" -> "Loading results"
                else -> "Researching today’s games"
            }
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Crossfade(stage, modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
                label = "researchStage") { title ->
                Text(title, color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            }
            ElapsedTimerText(state?.startedAt, AppColors.appTextSecondary)
        }
        val limit = meta?.maxTurns
        val turn = meta?.turn
        when {
            state?.isSuccessful == true -> GenerationLoadingBar(1f, accent)
            limit != null && limit > 0 && turn != null -> GenerationLoadingBar(turn.toFloat() / limit, accent)
            else -> LinearProgressIndicator(
                Modifier.fillMaxWidth(), color = accent, trackColor = AppColors.appSurfaceMuted,
            )
        }
        val detail = listOfNotNull(meta?.currentTool, meta?.currentToolDetail)
            .map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" · ")
            .ifBlank { meta?.phaseDetail.orEmpty() }
        if (state?.isTerminal != true && detail.isNotBlank() && detail != stage) {
            Crossfade(detail, label = "researchActivity") { text ->
                Text(text, color = AppColors.appTextSecondary, fontSize = 15.sp)
            }
        }
        val calls = meta?.toolCalls
        val accepted = meta?.picksAccepted
        if (calls != null || accepted != null) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween) {
                if (calls != null) {
                    Text("$calls " + if (calls == 1) "check" else "checks",
                        color = AppColors.appTextSecondary, fontSize = 14.sp)
                }
                if (accepted != null) {
                    AnimatedContent(targetState = accepted, label = "picksFound") { count ->
                        Text("$count " + if (count == 1) "pick found" else "picks found",
                            color = if (count > 0) AppColors.appWin else AppColors.appTextSecondary, fontSize = 14.sp)
                    }
                }
            }
        }
    }
}

/**
 * Elapsed-run readout beside the action verbs (iOS `ElapsedTimerText`). Seeded
 * from the run's `startedAt` when the server supplies one, so the timer stays
 * truthful across a screen re-entry mid-run instead of restarting at 00.0s;
 * falls back to first-composition when the timestamp is missing/unparseable.
 */
@Composable
private fun ElapsedTimerText(startedAt: String?, color: Color) {
    // Keyed on startedAt so a NEW run re-seeds; a re-composition of the same run does not.
    val originMillis = remember(startedAt) {
        parseRunStartMillis(startedAt) ?: System.currentTimeMillis()
    }
    var elapsed by remember(startedAt) { mutableStateOf(elapsedSeconds(originMillis, System.currentTimeMillis())) }
    LaunchedEffect(originMillis) {
        // 0.2s cadence: smooth enough for a tenths readout, ~5 updates/sec.
        while (true) {
            elapsed = elapsedSeconds(originMillis, System.currentTimeMillis())
            delay(200)
        }
    }
    Text(
        formatElapsed(elapsed),
        color = color,
        fontSize = 13.sp,
        fontWeight = FontWeight.Medium,
        fontFamily = FontFamily.Monospace,
        maxLines = 1,
    )
}

/**
 * Parse a Trigger.dev run `startedAt` (ISO-8601, with or without an offset) to
 * epoch millis. Returns null for null/blank/garbage so callers can fall back.
 */
internal fun parseRunStartMillis(raw: String?): Long? {
    val text = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    return runCatching { Instant.parse(text).toEpochMilli() }.getOrNull()
        ?: runCatching { OffsetDateTime.parse(text).toInstant().toEpochMilli() }.getOrNull()
}

/** Seconds between two epoch-millis stamps, floored at 0 (clock skew is not negative time). */
internal fun elapsedSeconds(originMillis: Long, nowMillis: Long): Double =
    ((nowMillis - originMillis).coerceAtLeast(0L)) / 1000.0

/** `%04.1fs` — zero-padded to a stable width so the row never reflows (iOS format). */
internal fun formatElapsed(seconds: Double): String =
    String.format(Locale.US, "%04.1fs", seconds)
