package com.wagerproof.app.features.agents.creation

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.slideInVertically
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.AssistChip
import androidx.compose.material3.AssistChipDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentArchetype
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.stores.AgentCreationStore
import kotlinx.coroutines.delay

/** The instant local options use only explicit settings, never the free-text insights. */
internal fun nameIdeas(sport: AgentSport?, style: AgentArchetype?, risk: Int, existing: List<String>): List<String> {
    val words = when (sport) {
        AgentSport.NFL, AgentSport.CFB -> listOf("Blitz", "Pocket", "Huddle")
        AgentSport.NBA, AgentSport.NCAAB -> listOf("Baseline", "Rim", "Pivot")
        AgentSport.MLB -> listOf("Dugout", "Bullpen", "Slider")
        null -> listOf("Scout", "Replay", "Tempo")
    }
    val call = when (style) {
        AgentArchetype.CONTRARIAN -> "Maverick"
        AgentArchetype.CHALK_GRINDER -> "Anchor"
        AgentArchetype.PLUS_MONEY_HUNTER -> "Hawk"
        AgentArchetype.MODEL_TRUTHER -> "Vector"
        AgentArchetype.POLYMARKET_PROPHET -> "Echo"
        AgentArchetype.MOMENTUM_RIDER -> "Dash"
        AgentArchetype.WEATHER_WATCHER -> "Storm"
        AgentArchetype.THE_ANALYST -> "Cipher"
        null -> when { risk < 3 -> "Sage"; risk > 3 -> "Rocket"; else -> "Compass" }
    }
    val taken = existing.mapTo(mutableSetOf()) { it.trim().lowercase() }
    return listOf("${words[0]} $call", "${words[1]} Fox", "${words[2]} Scout", "Coach $call",
        "Atlas", "Night Owl", "Radar", "Box Score").filter { taken.add(it.lowercase()) }.take(6)
}

@Composable
internal fun AgentNameSuggestions(creation: AgentCreationStore) {
    val draft = creation.draft
    if (draft.name.isNotEmpty()) return
    val ideas = nameIdeas(draft.preferredSports.firstOrNull(), draft.archetype,
        draft.personalityParams.riskTolerance, creation.existingAgentNames)
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        ideas.forEachIndexed { index, candidate ->
            key(candidate) {
                var visible by remember { mutableStateOf(false) }
                LaunchedEffect(Unit) { delay(55L * index); visible = true }
                AnimatedVisibility(visible, enter = fadeIn() + slideInVertically { it / 3 }) {
                    AssistChip(
                        onClick = {
                            if (creation.draft.name.isEmpty()) creation.draft = creation.draft.copy(name = candidate)
                        },
                        modifier = Modifier.semantics { contentDescription = "Use name $candidate" },
                        colors = AssistChipDefaults.assistChipColors(containerColor = AppColors.appSurfaceElevated,
                            labelColor = AppColors.appTextPrimary),
                        label = { Text(candidate) },
                    )
                }
            }
        }
    }
}

/** Only the in-app builder supplies a dock. Onboarding keeps the pinned preview. */
internal class AgentSetupDock {
    var progress by mutableFloatStateOf(0f)
}
internal val LocalAgentDock = staticCompositionLocalOf<AgentSetupDock?> { null }
