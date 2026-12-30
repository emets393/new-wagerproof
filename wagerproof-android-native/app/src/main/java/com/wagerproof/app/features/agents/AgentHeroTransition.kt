package com.wagerproof.app.features.agents

import androidx.compose.animation.AnimatedVisibilityScope
import androidx.compose.animation.ExperimentalSharedTransitionApi
import androidx.compose.animation.SharedTransitionScope
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.ui.Alignment
import androidx.compose.ui.unit.dp
import com.wagerproof.app.di.appGraph
import com.wagerproof.core.stores.LoadState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import com.wagerproof.app.features.paywall.isReduceMotionEnabled

/** Shared only by a roster face and its corresponding profile, never a ticket or sheet. */
@OptIn(ExperimentalSharedTransitionApi::class)
internal class AgentHeroTransition(
    val layout: SharedTransitionScope,
    val screen: AnimatedVisibilityScope,
    val selection: AgentHeroSelection,
    val isDetail: Boolean,
)

/** A face can appear in the pins, leaderboard and several Top Picks sections at
 * once. Only the tapped copy should move. Keep its appearance while the remote
 * profile loads, without caching any tickets or permissions. */
internal class AgentHeroSelection {
    data class Face(val id: String, val source: String, val sprite: Int, val color: String)
    private var selected: Face? = null

    fun select(id: String, source: String, sprite: Int, color: String) {
        selected = Face(id, source, sprite, color)
    }

    fun face(id: String) = selected?.takeIf { it.id.equals(id, ignoreCase = true) }
}

internal val LocalAgentHero = staticCompositionLocalOf<AgentHeroTransition?> { null }

@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
internal fun Modifier.agentHero(id: String?): Modifier {
    if (id == null) return this
    val hero = LocalAgentHero.current ?: return this
    val context = LocalContext.current
    if (remember(context) { isReduceMotionEnabled(context) }) return this
    val origin = if (hero.isDetail) hero.selection.face(id)?.source ?: id else id
    return with(hero.layout) {
        this@agentHero.sharedElement(
            rememberSharedContentState("agent:${origin.lowercase()}"),
            animatedVisibilityScope = hero.screen,
            boundsTransform = { _, _ -> tween(260) },
        )
    }
}

/** Give the transition a target on the first frame, even on a cold profile
 * request. Only the face already visible on the previous screen is available. */
@Composable
internal fun LoadingAgentFace(id: String) {
    val face = LocalAgentHero.current?.selection?.face(id) ?: return
    val registry = appGraph().agentDetailStores
    val detail = remember(registry, id) { registry.store(id) }
    if (detail.snapshot?.agent != null || detail.snapshotLoadState is LoadState.Failed) return
    Box(Modifier.fillMaxWidth().statusBarsPadding().padding(top = 62.dp), contentAlignment = Alignment.TopCenter) {
        AgentMascot(face.sprite, face.color, 104.dp, identity = face.id, heroId = face.id, floating = true)
    }
}
