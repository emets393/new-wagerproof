package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.wagerproof.app.features.agents.AgentMascot

/** Older row previews share the current silhouette and the host's motion clock. */
@Composable
fun AgentPixelAvatarTile(
    spriteIndex: Int,
    avatarColor: String,
    modifier: Modifier = Modifier,
    size: Dp = 52.dp,
    animated: Boolean = true,
) {
    Box(modifier) {
        AgentMascot(spriteIndex, avatarColor, size, static = !animated)
    }
}
