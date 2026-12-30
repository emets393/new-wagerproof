package com.wagerproof.app.features.agents

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitTouchSlopOrCancellation
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.round
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.wagerproof.app.features.agents.components.RowSwipeAction
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentWithPerformance
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlinx.coroutines.flow.filterNotNull

internal const val MAX_PINS = 6
private const val PHONE_COLUMNS = 3

/**
 * The slot a dragged pin is over. Always measured from where the drag began: a
 * moving origin would make the tile skip or oscillate between two slots.
 */
internal fun pinDestination(from: Int, drag: Offset, cell: Float, pitch: Float, columns: Int, count: Int): Int {
    val column = (from % columns + (drag.x / cell).roundToInt()).coerceIn(0, columns - 1)
    val row = (from / columns + (drag.y / pitch).roundToInt()).coerceIn(0, (count - 1) / columns)
    return minOf(count - 1, row * columns + column)
}

/** The order the grid shows while [held] hovers over slot [to]. */
internal fun pinPreview(ids: List<String>, held: String?, to: Int): List<String> {
    if (held == null || held !in ids) return ids
    return (ids - held).toMutableList().apply { add(to.coerceIn(0, size), held) }
}

/**
 * Up to six pinned agents. A phone always keeps both rows of three, so the list
 * below never jumps as a fourth pin comes or goes; the open row offers "Pin agent".
 */
@Composable
internal fun RosterPinGrid(
    pins: List<AgentWithPerformance>,
    reordering: Boolean,
    /** Unpinned agents the open slot can add, owned first and then followed. */
    owned: List<AgentWithPerformance>,
    followed: List<AgentWithPerformance>,
    actions: (AgentWithPerformance) -> List<RowSwipeAction>,
    onMove: (id: String, delta: Int) -> Unit,
    onTogglePin: (String) -> Unit,
    onReorder: () -> Unit,
    reportBounds: (Rect) -> Unit,
    /** Draws one agent. A null `onLongPress` means the tile is being arranged. */
    tile: @Composable (row: AgentWithPerformance, compact: Boolean, onLongPress: (() -> Unit)?, modifier: Modifier) -> Unit,
) {
    val density = LocalDensity.current
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val ids = pins.map { it.id }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 8.dp).padding(top = 8.dp)) {
        val wide = maxWidth >= 700.dp
        val columns = if (wide) MAX_PINS else PHONE_COLUMNS
        val compact = !wide || pins.size > PHONE_COLUMNS
        // The two text lines grow with the system font size, and the slot with them.
        val pitch = (if (compact) 132.dp else 150.dp) + ((density.fontScale - 1f).coerceIn(0f, .3f) * 38f).dp
        val cell = maxWidth / columns
        val cellPx = with(density) { cell.toPx() }
        val pitchPx = with(density) { pitch.toPx() }

        var heldId by remember { mutableStateOf<String?>(null) }
        var heldOffset by remember { mutableStateOf<Offset?>(null) }
        // Read only where a tile lands, so the grid recomposes per slot and not per pixel.
        val preview by remember(ids, columns, cellPx, pitchPx) {
            derivedStateOf {
                val held = heldId
                val from = if (held == null) -1 else ids.indexOf(held)
                if (from < 0) ids
                else pinPreview(ids, held, pinDestination(from, heldOffset ?: Offset.Zero, cellPx, pitchPx, columns, ids.size))
            }
        }
        val move by rememberUpdatedState(onMove)

        Box(
            Modifier.fillMaxWidth().height(pitch * if (wide) 1 else 2)
                .onGloballyPositioned { reportBounds(it.boundsInRoot()) }
                // One recognizer on the still container. A moving tile can lose its
                // own gesture when another tile slides underneath it.
                .pointerInput(reordering, ids, columns, cellPx, pitchPx) {
                    if (!reordering) return@pointerInput
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val from = (down.position.y / pitchPx).toInt() * columns +
                            (down.position.x / cellPx).toInt().coerceIn(0, columns - 1)
                        val id = ids.getOrNull(from) ?: return@awaitEachGesture
                        try {
                            val start = awaitTouchSlopOrCancellation(down.id) { change, _ -> change.consume() }
                                ?: return@awaitEachGesture
                            heldOffset = start.position - down.position
                            heldId = id
                            val released = drag(start.id) { change ->
                                heldOffset = change.position - down.position
                                change.consume()
                            }
                            if (released) {
                                val to = pinDestination(from, heldOffset ?: Offset.Zero, cellPx, pitchPx, columns, ids.size)
                                if (to != from) move(id, to - from)
                            }
                        } finally {
                            heldId = null
                            heldOffset = null
                        }
                    }
                },
        ) {
            if (!wide && !reordering && pins.size < MAX_PINS && (owned.isNotEmpty() || followed.isNotEmpty())) {
                AddPin(
                    owned, followed, onTogglePin,
                    Modifier.offset(cell * maxOf(0, pins.size - PHONE_COLUMNS), pitch).size(cell, pitch),
                )
            }
            pins.forEachIndexed { index, row ->
                key(row.id) {
                    val held = heldId == row.id
                    val slot = if (held) index else preview.indexOf(row.id).takeIf { it >= 0 } ?: index
                    val target = IntOffset((slot % columns * cellPx).roundToInt(), (slot / columns * pitchPx).roundToInt())
                    val place = remember { Animatable(target, IntOffset.VectorConverter) }
                    LaunchedEffect(held, target) {
                        if (held) snapshotFlow { heldOffset }.filterNotNull().collect { place.snapTo(target + it.round()) }
                        else if (reduceMotion) place.snapTo(target)
                        else place.animateTo(target, tween(200))
                    }
                    val clock = LocalAgentClock.current
                    var menuOpen by remember { mutableStateOf(false) }
                    Box(
                        Modifier.zIndex(if (held) 1f else 0f).offset { place.value }.size(cell, pitch).padding(horizontal = 4.dp)
                            .graphicsLayer {
                                val scale = if (held && !reduceMotion) 1.08f else 1f
                                scaleX = scale
                                scaleY = scale
                                // The clock reads -1 while motion is off.
                                val time = if (reordering && !held) clock.time.longValue else -1L
                                rotationZ = if (time < 0) 0f else 2.2f * sin(time / 1000f * (26 + index % 3) + index * 2.1f)
                            },
                    ) {
                        tile(
                            row, compact, if (reordering) null else ({ menuOpen = true }),
                            Modifier.fillMaxWidth().height(pitch).semantics {
                                customActions = buildList {
                                    if (index > 0) add(CustomAccessibilityAction("Move left") { onMove(row.id, -1); true })
                                    if (index < pins.lastIndex) add(CustomAccessibilityAction("Move right") { onMove(row.id, 1); true })
                                    add(CustomAccessibilityAction("Unpin") { onTogglePin(row.id); true })
                                    if (pins.size > 1 && !reordering) add(CustomAccessibilityAction("Reorder") { onReorder(); true })
                                }
                            },
                        )
                        DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                            if (pins.size > 1) PinMenuItem(
                                RowSwipeAction("reorder", "Reorder", "arrow.up.arrow.down", AppColors.appPrimary, onReorder),
                            ) { menuOpen = false }
                            actions(row).forEach { action -> PinMenuItem(action) { menuOpen = false } }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PinMenuItem(action: RowSwipeAction, onClose: () -> Unit) {
    val ink = if (action.id == "delete" || action.id == "unfollow") AppColors.appLoss else AppColors.appTextPrimary
    DropdownMenuItem(
        text = { Text(action.title, color = ink) },
        leadingIcon = { Icon(agentSymbol(action.systemImage), null, tint = ink, modifier = Modifier.size(20.dp)) },
        onClick = { onClose(); action.action() },
    )
}

/** Pins from here too, so a collapsed group does not have to be opened first. */
@Composable
private fun AddPin(
    owned: List<AgentWithPerformance>,
    followed: List<AgentWithPerformance>,
    onPin: (String) -> Unit,
    modifier: Modifier,
) {
    var open by remember { mutableStateOf(false) }
    Box(modifier, contentAlignment = Alignment.TopCenter) {
        Column(
            Modifier.padding(top = 8.dp).clickable(role = Role.DropdownList) { open = true }.padding(horizontal = 8.dp, vertical = 9.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            Box(Modifier.size(50.dp).background(AppColors.appSurfaceMuted, CircleShape), contentAlignment = Alignment.Center) {
                Icon(AppIcon.PLUS.imageVector, null, tint = AppColors.appTextSecondary, modifier = Modifier.size(24.dp))
            }
            Text("Pin agent", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, maxLines = 1)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            PinChoices("My Agents", owned) { open = false; onPin(it) }
            if (owned.isNotEmpty() && followed.isNotEmpty()) HorizontalDivider(color = AppColors.appBorder)
            PinChoices("Following", followed) { open = false; onPin(it) }
        }
    }
}

@Composable
private fun PinChoices(title: String, agents: List<AgentWithPerformance>, onPin: (String) -> Unit) {
    if (agents.isEmpty()) return
    Text(
        title, color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp).semantics { heading() },
    )
    agents.forEach { row ->
        val sprite = LocalAgentForms.current[row.id]?.spriteIndex ?: row.agent.spriteIndex
        DropdownMenuItem(
            text = { Text(row.agent.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
            leadingIcon = { AgentMascot(sprite, row.agent.avatarColor, 26.dp, identity = row.id, static = true) },
            onClick = { onPin(row.id) },
        )
    }
}
