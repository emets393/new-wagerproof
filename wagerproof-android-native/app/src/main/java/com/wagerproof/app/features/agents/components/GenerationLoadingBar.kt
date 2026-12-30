package com.wagerproof.app.features.agents.components

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.tokens.AppColors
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

/**
 * Elapsed-run readout beside the action verbs (iOS `ElapsedTimerText`). Seeded
 * from the run's `startedAt` when the server supplies one, so the timer stays
 * truthful across a screen re-entry mid-run instead of restarting at 00.0s;
 * falls back to first-composition when the timestamp is missing/unparseable.
 */
@Composable
internal fun ElapsedTimerText(startedAt: String?, color: Color) {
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
