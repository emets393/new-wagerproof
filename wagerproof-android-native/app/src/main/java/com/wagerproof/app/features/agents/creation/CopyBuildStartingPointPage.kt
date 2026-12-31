package com.wagerproof.app.features.agents.creation

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.onboarding.pages.OnboardingBuilderArchetypePage
import com.wagerproof.app.features.onboarding.pages.SetupStyleRow
import com.wagerproof.core.stores.AgentCreationStore

/** A copied custom build has no archetype ID. Its source distinguishes it from balanced defaults. */
@Composable
internal fun CopyBuildStartingPointPage(
    creation: AgentCreationStore,
    copiedDraft: AgentCreationStore.Draft,
    source: AgentCreationStore.CopySource,
    isCopySelected: Boolean,
    onCopySelectionChanged: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
) {
    val onboarding = appGraph().onboarding
    OnboardingBuilderArchetypePage(
        creation = creation,
        modifier = modifier,
        copySelected = isCopySelected,
        onSelectOtherStyle = { onCopySelectionChanged(false) },
    ) { react ->
        SetupStyleRow("Copy this build", "Start with ${source.name}’s strategy.", isCopySelected, onSelect = {
            if (isCopySelected) return@SetupStyleRow react()
            creation.draft = copiedDraft
            creation.hasCustomizedAppearance = false
            onCopySelectionChanged(true)
            onboarding.setArchetypeChosen()
            react()
        }) {
            AgentMascot(source.spriteIndex, source.avatarColor, 36.dp, identity = source.agentId, static = true)
        }
    }
}
