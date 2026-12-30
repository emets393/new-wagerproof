package com.wagerproof.app.features.agents

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

private data class Lead(
    val owner: Any, val sprite: Int, val tint: String, val size: Dp,
    val action: AgentAction, val reaction: Int, val center: Float,
)

private class Stage {
    var target by mutableStateOf<Lead?>(null)
    var visible by mutableStateOf(false)
    var top by mutableStateOf(0f)
    var firstOwner: Any? = null
}

private val LocalStage = staticCompositionLocalOf<Stage?> { null }
private val LocalDestination = staticCompositionLocalOf { true }

/** AnimatedContent retains outgoing pages. They must never reclaim the live canvas. */
@Composable
internal fun AgentDestination(active: Boolean, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalDestination provides (active && LocalDestination.current), content = content)
}

/** Preserve the real layout and touch target, moving only the lead's canvas. */
@Composable
internal fun PageAgent(
    sprite: Int, avatarColor: String, diameter: Dp, identity: String,
    floating: Boolean = true, action: AgentAction, reaction: Int = 0,
) {
    val stage = LocalStage.current
    if (stage == null || diameter < 40.dp) {
        AgentMascot(sprite, avatarColor, diameter, identity = identity, floating = floating,
            action = action, reaction = reaction)
        return
    }
    val active = LocalDestination.current
    val owner = remember { Any() }
    var center by remember { mutableStateOf<Float?>(null) }
    Spacer(Modifier.size(diameter).onGloballyPositioned {
        if (active) center = it.positionInRoot().y + it.size.height / 2f
    })
    if (active) {
        DisposableEffect(stage, owner) {
            onDispose { if (stage.target?.owner === owner) stage.visible = false }
        }
        center?.let { y ->
            SideEffect {
                if (stage.firstOwner == null) stage.firstOwner = owner
                val cue = if (action == AgentAction.Waking && stage.firstOwner !== owner) {
                    AgentAction.Idle
                } else action
                stage.target = Lead(owner, sprite, avatarColor, diameter, cue, reaction, y)
                stage.visible = true
            }
        }
    }
}

@Composable
internal fun AgentStage(reduced: Boolean, content: @Composable () -> Unit) {
    val stage = remember { Stage() }
    Box(Modifier.fillMaxSize().onGloballyPositioned { stage.top = it.positionInRoot().y }) {
        CompositionLocalProvider(LocalStage provides stage, content = content)
        val target = stage.target ?: return@Box
        val movement = if (reduced) snap<Float>() else spring(dampingRatio = .9f, stiffness = 230f)
        val y by animateFloatAsState(target.center - stage.top, movement, label = "Lead position")
        val ratio by animateFloatAsState(target.size.value / 100f, movement, label = "Lead size")
        val opacity by animateFloatAsState(if (stage.visible) 1f else 0f, movement, label = "Lead visibility")
        Box(Modifier.align(Alignment.TopCenter).graphicsLayer {
            translationY = y - this.size.height / 2
            scaleX = ratio * (.7f + .3f * opacity)
            scaleY = scaleX
            alpha = opacity
        }) {
            AgentMotionProvider(!reduced) {
                AgentMascot(target.sprite, target.tint, 100.dp, identity = "setup-lead", floating = true,
                    reaction = target.reaction, action = target.action, continuous = true)
            }
        }
    }
}
