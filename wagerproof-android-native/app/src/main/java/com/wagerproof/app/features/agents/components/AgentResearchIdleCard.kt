package com.wagerproof.app.features.agents.components

import android.content.Context
import android.os.VibrationEffect
import android.os.VibratorManager
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.agentSymbol
import com.wagerproof.core.design.tokens.AppColors
import kotlinx.coroutines.launch

// MARK: - Swipe to generate pill

/**
 * Building per-notch haptics ramping 0.35->1.0 (iOS `UIImpactFeedbackGenerator
 * .soft`), plus a heavier commit rumble. Uses raw `VibrationEffect` amplitude
 * control (minSdk 31 guarantees `VibratorManager`) since Compose's semantic
 * `HapticFeedbackType` has no intensity dial.
 */
private class SwipePillHaptics(context: Context) {
    private val vibrator = (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
        ?.defaultVibrator

    fun notch(intensity: Float) {
        val amp = (intensity.coerceIn(0f, 1f) * 255).toInt().coerceIn(1, 255)
        vibrator?.vibrate(VibrationEffect.createOneShot(12, amp))
    }

    fun commit() {
        vibrator?.vibrate(VibrationEffect.createOneShot(45, VibrationEffect.DEFAULT_AMPLITUDE))
    }

    fun reject() {
        vibrator?.vibrate(VibrationEffect.createOneShot(18, 110))
    }
}

/** Recolor the label inside the same coordinate system as the advancing thumb. */
@Composable
private fun SwipeLabel(title: String, fillWidthPx: Float, confirmed: Boolean, filled: Boolean, modifier: Modifier = Modifier) {
    Box(modifier.alpha(if (confirmed) 0f else 1f), contentAlignment = Alignment.Center) {
        val text = Modifier.fillMaxWidth().padding(horizontal = 56.dp, vertical = 8.dp)
        Text(title, text, color = if (filled) Color(0xFF052617) else Color.White,
            fontSize = 15.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.Center)
        Text(title, Modifier.drawWithContent {
            clipRect(right = fillWidthPx) { this@drawWithContent.drawContent() }
        }.then(text), color = Color.Black, fontSize = 15.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.Center)
    }
}

/** Static locked capsule, no gesture — port of iOS `SwipeToGeneratePill.lockedLabel`. */
@Composable
private fun LockedPill(title: String, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .height(56.dp)
            // TalkBack still needs to hear WHY the button can't be activated, not just
            // silence — matches iOS's disabled accessibility trait on the locked pill.
            .semantics {
                role = Role.Button
                contentDescription = title
                disabled()
            }
            .background(Color.White.copy(alpha = 0.08f), CircleShape)
            .border(1.dp, Color.White.copy(alpha = 0.10f), CircleShape),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        Icon(agentSymbol("lock.fill"), contentDescription = null, tint = AppColors.appTextSecondary, modifier = Modifier.size(13.dp))
        Spacer(Modifier.width(7.dp))
        Text(title, color = AppColors.appTextSecondary, fontSize = 14.sp, fontWeight = FontWeight.Black, maxLines = 1)
    }
}

/** Commit past 90% travel, or use the equivalent TalkBack action. */
@Composable
fun SwipeToGeneratePill(
    title: String,
    accent: Color,
    onCommit: () -> Unit,
    modifier: Modifier = Modifier,
    isEnabled: Boolean = true,
    filled: Boolean = false,
) {
    if (!isEnabled) {
        LockedPill(title = title, modifier = modifier)
        return
    }
    val density = LocalDensity.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val haptics = remember(context) { SwipePillHaptics(context) }

    val height = if (density.fontScale > 1.25f) 76.dp else 56.dp
    val thumbInset = 4.dp
    val thumbSize = 48.dp

    var trackWidthPx by remember { mutableStateOf(0f) }
    val dragProgress = remember { Animatable(0f) }
    var confirmed by remember { mutableStateOf(false) }
    var lastNotch by remember { mutableStateOf(0) }

    // Mirrors iOS's `.onChange(of: title) { reset() }` — a locked->unlocked
    // copy swap (e.g. quota resetting) shouldn't leave a stale drag position.
    LaunchedEffect(title) {
        confirmed = false
        lastNotch = 0
        dragProgress.snapTo(0f)
    }

    // Shared by the drag gesture's success path and the accessibility action below —
    // TalkBack users can't perform the swipe gesture, so onClick must do the same thing.
    val latestCommit by rememberUpdatedState(onCommit)
    fun commit() {
        if (confirmed) return
        confirmed = true
        scope.launch {
            dragProgress.animateTo(1f, tween(180))
            haptics.commit()
            latestCommit()
        }
    }

    Box(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = height)
            .onSizeChanged { trackWidthPx = it.width.toFloat() }
            // iOS adds .isButton + accessibilityAction { onCommit() } here (AgentResearchIdleCard.swift:295-299) —
            // without it, TalkBack users have no way to generate picks.
            .semantics {
                role = Role.Button
                contentDescription = title
                onClick(title) {
                    if (!confirmed) commit()
                    true
                }
            }
            .background(if (filled) Color(0xFF6AEAA4) else Color.White.copy(alpha = 0.08f), CircleShape)
            .border(1.dp, Color.White.copy(alpha = 0.12f), CircleShape)
            .clip(CircleShape),
    ) {
        val thumbPx = with(density) { thumbSize.toPx() }
        val insetPx = with(density) { thumbInset.toPx() }
        val maxDragPx = (trackWidthPx - thumbPx - insetPx * 2).coerceAtLeast(1f)
        val p = dragProgress.value
        val fillWidthPx = p * maxDragPx + thumbPx + insetPx * 2

        // Follow thumb travel with a single solid fill.
        Box(Modifier.matchParentSize()) {
            Box(Modifier.width(with(density) { fillWidthPx.toDp() }).fillMaxHeight()
                .background(Color.White.copy(alpha = (p / .1f).coerceIn(0f, 1f)), CircleShape))
        }

        // 3. Centered recoloring label.
        SwipeLabel(title = title, fillWidthPx = fillWidthPx, confirmed = confirmed, filled = filled, modifier = Modifier.align(Alignment.Center))

        // 4. Draggable thumb.
        val thumbOffset = with(density) { (p * maxDragPx).toDp() } + thumbInset
        Box(
            modifier = Modifier
                .align(Alignment.CenterStart)
                .offset(x = thumbOffset)
                .size(thumbSize)
                .background(if (filled) Color(0xFF0D392A) else Color.White, CircleShape)
                .pointerInput(trackWidthPx, title) {
                    detectHorizontalDragGestures(
                        onDragEnd = {
                            if (dragProgress.value > 0.9f) {
                                commit()
                            } else {
                                scope.launch {
                                    lastNotch = 0
                                    dragProgress.animateTo(0f, spring(dampingRatio = 0.7f, stiffness = Spring.StiffnessMedium))
                                    haptics.reject()
                                }
                            }
                        },
                        onDragCancel = {
                            if (!confirmed) scope.launch {
                                lastNotch = 0
                                dragProgress.animateTo(0f, spring(stiffness = Spring.StiffnessMedium))
                            }
                        },
                        onHorizontalDrag = { change, amount ->
                            if (confirmed) return@detectHorizontalDragGestures
                            change.consume()
                            // Read + coerce inside the launch — two pointer events can fire
                            // before the first coroutine dispatches, and reading .value out
                            // here would let the second overwrite the first's delta.
                            scope.launch {
                                val next = (dragProgress.value + amount / maxDragPx).coerceIn(0f, 1f)
                                dragProgress.snapTo(next)
                                val notch = (next * 14).toInt()
                                if (notch != lastNotch) {
                                    lastNotch = notch
                                    haptics.notch(0.35f + next * 0.65f)
                                }
                            }
                        },
                    )
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                agentSymbol(if (confirmed) "sparkles" else "chevron.right"),
                contentDescription = null,
                tint = if (filled) Color.White else AppColors.appSurface,
                modifier = Modifier.size(17.dp),
            )
        }
    }
}
