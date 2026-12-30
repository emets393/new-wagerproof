package com.wagerproof.app.features.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.components.SwatchGrid
import com.wagerproof.core.design.agents.agentMascotColor

internal val agentShapeNames = listOf("Circle", "Drop", "Cloud", "Square", "Flower", "Capsule", "Plus", "Arch")

private val palette = listOf(
    "Red" to "#ef4444", "Orange" to "#f97316", "Amber" to "#f59e0b",
    "Green" to "#22c55e", "Teal" to "#14b8a6", "Cyan" to "#06b6d4",
    "Blue" to "#3b82f6", "Indigo" to "#6366f1", "Violet" to "#8b5cf6", "Pink" to "#ec4899",
)

// Preserve the full saved value when tapping the matching solid primary of a legacy gradient.
internal fun agentSwatches(original: String): List<Pair<String, String>> {
    val primary = AgentColorPalette.primary(original)
    val match = palette.indexOfFirst { AgentColorPalette.primary(it.second) == primary }
    if (match < 0) return palette + ("Original" to original)
    return palette.mapIndexed { index, pair -> if (index == match) pair.first to original else pair }
}

@Composable
internal fun AgentIdentityPicker(
    sprite: Int,
    avatarColor: String,
    onShape: (Int) -> Unit,
    onColor: (String) -> Unit,
    modifier: Modifier = Modifier,
    showPreview: Boolean = true,
    originalColor: String? = null,
    nameField: @Composable () -> Unit,
) {
    val haptics = LocalHapticFeedback.current
    val colors = remember(originalColor) { agentSwatches(originalColor ?: avatarColor) }
    val primary = AgentColorPalette.primary(avatarColor)
    var nameFocused by remember { mutableStateOf(false) }
    var edits by remember { mutableIntStateOf(0) }
    var expression by remember { mutableStateOf(AgentAction.Waking) }
    Column(modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        if (showPreview) {
            Box(Modifier.padding(top = 20.dp, bottom = 8.dp)) {
                AgentMascot(
                    sprite, avatarColor, 104.dp, identity = "preview", floating = true,
                    action = if (nameFocused) AgentAction.Listening else expression, reaction = edits,
                )
            }
        }
        Box(Modifier.onFocusChanged { nameFocused = it.hasFocus }.focusGroup()) { nameField() }
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Shape", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            SwatchGrid(items = agentShapeNames.indices.toList(), columns = 4, verticalSpacing = 6.dp) { index ->
                val selected = index == sprite
                Box(
                    Modifier.size(52.dp)
                        .border(1.5.dp, if (selected) Color.White else Color.Transparent, CircleShape)
                        .selectable(selected, role = Role.RadioButton) {
                            if (!selected) {
                                haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                expression = AgentAction.Bounce
                                edits++
                                onShape(index)
                            }
                        }.semantics { contentDescription = agentShapeNames[index] },
                    contentAlignment = Alignment.Center,
                ) {
                    AgentMascot(index, if (selected) avatarColor else "#8f939c", 36.dp, static = true)
                }
            }
            Text("Color", Modifier.padding(top = 4.dp), color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            SwatchGrid(items = colors, columns = 5, verticalSpacing = 2.dp) { (name, raw) ->
                val color = AgentColorPalette.primary(raw)
                val selected = primary == color
                Box(
                    Modifier.size(48.dp).selectable(selected, role = Role.RadioButton) {
                        if (!selected) {
                            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            expression = AgentAction.Wink
                            edits++
                            onColor(raw)
                        }
                    }.semantics { contentDescription = name },
                    contentAlignment = Alignment.Center,
                ) {
                    Box(Modifier.size(40.dp).border(2.dp, if (selected) Color.White else Color.Transparent, CircleShape)
                        .padding(5.dp).background(agentMascotColor(color), CircleShape))
                }
            }
        }
    }
}
