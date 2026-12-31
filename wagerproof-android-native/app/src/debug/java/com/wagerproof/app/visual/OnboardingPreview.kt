package com.wagerproof.app.visual

import com.wagerproof.app.features.onboarding.LocalOnboardingReduceMotion
import com.wagerproof.app.features.agents.AgentStage
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentColorPalette
import com.wagerproof.app.features.agents.creation.CopyBuildStartingPointPage
import com.wagerproof.app.features.onboarding.AgentSetupBackground
import com.wagerproof.app.features.onboarding.OnboardingCarouselContainer
import com.wagerproof.app.features.onboarding.OnboardingPageShell
import com.wagerproof.app.features.onboarding.cinematic.OnboardingGenerationCinematic
import com.wagerproof.app.features.onboarding.cinematic.OnboardingRevealView
import com.wagerproof.app.features.onboarding.cinematic.OnboardingTimeSummaryView
import com.wagerproof.app.features.onboarding.toBuilderDraft
import com.wagerproof.core.models.AgentCustomInsights
import com.wagerproof.core.models.SportLeague
import com.wagerproof.core.services.AgentPersonalityParamsPartial
import com.wagerproof.core.services.PresetArchetypeRow
import com.wagerproof.core.stores.AgentCreationStore
import com.wagerproof.core.stores.OnboardingStore

/** Visual fixtures use historical step IDs. The real creation coordinator is never started. */
@Composable
internal fun OnboardingPreview(slug: String) {
    val store = appGraph().onboarding
    val copy = slug.endsWith("copy")
    val creation = remember(slug) {
        val raw = slug.split('-')[1].toIntOrNull() ?: 15
        val page = OnboardingStore.Step.fromRaw(raw) ?: OnboardingStore.Step.TERMS
        store.resetToStart()
        store.debugSetStep(page)
        store.setAgentPitchSlide((slug.split('-').getOrNull(2)?.toIntOrNull() ?: 1) - 1)
        store.debugSetSurvey(OnboardingStore.SurveyAnswers(
            bettorType = OnboardingStore.BettorType.Serious, bettingPitfalls = listOf("Chasing Losses", "FOMO Bets"),
            mainGoal = "Analyze data to improve strategy", acquisitionSource = "YouTube",
            researchTimeBucket = "h1to2", weeklyStakesBucket = "h150to400",
        ))
        store.debugSetAgentDraft(OnboardingStore.AgentDraft(
            preferredSports = listOf(SportLeague.NFL, SportLeague.NBA, SportLeague.MLB),
            name = "Line Hawk", spriteIndex = 7, avatarColor = "#3B82F6",
        ))
        if (page >= OnboardingStore.Step.BUILDER_ARCHETYPE) store.setArchetypeChosen()
        AgentCreationStore().apply {
            draft = if (copy) AgentCreationStore.Draft.copying(VisualFixtures.agents.first().agent)
                else store.agentDraft.toBuilderDraft()
            archetypeRows = listOf(
                Triple("contrarian", "The Contrarian", "#F97316"),
                Triple("chalk_grinder", "Chalk Grinder", "#10B981"),
                Triple("plus_money_hunter", "Plus Money Hunter", "#8B5CF6"),
            ).mapIndexed { index, (id, name, color) ->
                PresetArchetypeRow(
                    id, name, "", "", color, draft.preferredSports, AgentPersonalityParamsPartial(),
                    AgentCustomInsights.empty, index,
                )
            }
            archetypesLoadState = AgentCreationStore.ArchetypesLoadState.Loaded
        }
    }
    DisposableEffect(creation) { onDispose { creation.close() } }
    val tint = if (store.currentStep == OnboardingStore.Step.AGENT_HQ) Color(0xFF15BC79)
        else com.wagerproof.app.features.onboarding.OnboardingTheme.accent(store.survey.bettorType)
    AgentSetupBackground(tint)
    if (copy) {
        val original = remember { creation.draft }
        var selected by remember { mutableStateOf(true) }
        OnboardingPageShell("Continue", {}, {}, progress = .25, canGoBack = true, ctaTint = Color.White) {
            CopyBuildStartingPointPage(creation, original, requireNotNull(original.copySource), selected, { selected = it })
        }
        return
    }
    AgentStage(LocalOnboardingReduceMotion.current) {
        when (store.currentStep) {
            OnboardingStore.Step.GENERATION -> OnboardingGenerationCinematic(null, tint)
            OnboardingStore.Step.REVEAL -> OnboardingRevealView(null, tint)
            OnboardingStore.Step.TIME_SUMMARY -> OnboardingTimeSummaryView(tint)
            else -> OnboardingCarouselContainer(store, creation)
        }
    }
}
