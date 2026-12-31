package com.wagerproof.app.features.onboarding

import com.wagerproof.core.services.AnalyticsService

import android.provider.Settings
import androidx.activity.compose.BackHandler
import com.wagerproof.app.features.agents.AgentStage
import com.wagerproof.app.features.agents.AgentDestination
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.onboarding.cinematic.OnboardingGenerationCinematic
import com.wagerproof.app.features.onboarding.cinematic.OnboardingGenesisModel
import com.wagerproof.app.features.onboarding.cinematic.OnboardingRevealView
import com.wagerproof.app.features.onboarding.cinematic.OnboardingTimeSummaryView
import com.wagerproof.app.features.onboarding.pages.OnboardingAcquisitionPage
import com.wagerproof.app.features.onboarding.pages.OnboardingAgentHQPage
import com.wagerproof.app.features.onboarding.pages.OnboardingAgentLeaderboardPage
import com.wagerproof.app.features.onboarding.pages.OnboardingAgentPitchIntroPage
import com.wagerproof.app.features.onboarding.pages.OnboardingBettingPitfallsPage
import com.wagerproof.app.features.onboarding.pages.OnboardingBettorTypePage
import com.wagerproof.app.features.onboarding.pages.OnboardingBuilderArchetypePage
import com.wagerproof.app.features.onboarding.pages.OnboardingBuilderBetStylePage
import com.wagerproof.app.features.onboarding.pages.OnboardingBuilderDataTrustPage
import com.wagerproof.app.features.onboarding.pages.OnboardingBuilderIdentityPage
import com.wagerproof.app.features.onboarding.pages.OnboardingBuilderInsightsPage
import com.wagerproof.app.features.onboarding.pages.OnboardingBuilderMindsetPage
import com.wagerproof.app.features.onboarding.pages.OnboardingBuilderSportRulesPage
import com.wagerproof.app.features.onboarding.pages.OnboardingBuilderSportsPage
import com.wagerproof.app.features.onboarding.pages.OnboardingPrimaryGoalPage
import com.wagerproof.app.features.onboarding.pages.OnboardingResearchCostPage
import com.wagerproof.app.features.onboarding.pages.OnboardingResearchReclaimPage
import com.wagerproof.app.features.onboarding.pages.OnboardingResearchTimePage
import com.wagerproof.app.features.onboarding.pages.OnboardingStakesPage
import com.wagerproof.app.features.onboarding.pages.OnboardingTermsPage
import com.wagerproof.app.features.agents.AgentColorPalette
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.components.LocalHazeState
import com.wagerproof.core.design.components.liquidGlassSource
import com.wagerproof.core.models.AgentArchetype
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.models.SportLeague
import com.wagerproof.core.stores.AgentCreationStore
import com.wagerproof.core.stores.OnboardingStore
import kotlinx.coroutines.delay
import dev.chrisbanes.haze.HazeState

/** Shared by agent onboarding and the in-app builder. The mascot owns the motion. */
@Composable
internal fun AgentSetupBackground(tint: Color) {
    Box(Modifier.fillMaxSize().drawWithCache {
        val glow = Brush.radialGradient(
            colors = listOf(tint.copy(alpha = 0.06f), tint.copy(alpha = 0f)),
            center = Offset(size.width / 2, size.height * 0.28f),
            radius = size.minDimension * 0.76f,
        )
        onDrawBehind {
            drawRect(AppColors.appSurface)
            drawRect(glow)
        }
    })
}

@Composable
fun OnboardingScreen(modifier: Modifier = Modifier) {
    val onboarding = appGraph().onboarding
    val agents = appGraph().agents

    // System back mirrors the chrome chevron. iOS has no hardware back, so this
    // is Android-only: without it, back finishes the Activity and silently
    // discards every survey answer and the agent draft (both live in memory
    // until markComplete). Registered first so the cinematic swallow below —
    // composed later, therefore higher priority — wins while it is enabled.
    BackHandler(
        enabled = !onboarding.currentStep.isCinematic &&
            onboarding.currentStep > OnboardingStore.Step.TERMS,
    ) {
        onboarding.back()
    }
    // Cinematic phases can't be rewound; exiting mid-generation would strand a
    // half-created agent, and the reveal/summary are one-way payoff beats.
    BackHandler(enabled = onboarding.currentStep.isCinematic) {}

    val context = LocalContext.current
    val reduceMotion = remember {
        runCatching {
            Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        }.getOrDefault(false)
    }
    val creation = remember(onboarding) {
        AgentCreationStore().apply { draft = onboarding.agentDraft.toBuilderDraft() }
    }
    val hazeState = remember { HazeState() }
    var genesis by remember { mutableStateOf<OnboardingGenesisModel?>(null) }
    var didSeedBuilder by remember { mutableStateOf(false) }

    LaunchedEffect(onboarding.currentStep, onboarding.agentPitchSlide) {
        onboarding.trackOnboardingStartedIfNeeded()
        onboarding.trackVisibleStep()
        if (onboarding.currentStep == OnboardingStore.Step.REVEAL) {
            AnalyticsService.track("Agent Reveal Viewed", mapOf("confirmed" to (genesis?.createdAgent != null), "is_teaser" to true))
        }
    }
    androidx.lifecycle.compose.LifecycleResumeEffect(onboarding) {
        onboarding.setOnboardingActive(true)
        onPauseOrDispose { onboarding.setOnboardingActive(false) }
    }
    LaunchedEffect(Unit) { creation.loadArchetypesIfNeeded() }
    DisposableEffect(Unit) {
        onDispose {
            genesis?.cancel()
            creation.close()
        }
    }

    // Seed once before the pitch/builder section, matching iOS: stable random
    // shape and NFL as a non-empty starting point.
    LaunchedEffect(onboarding.currentStep) {
        if (!didSeedBuilder && onboarding.currentStep >= OnboardingStore.Step.AGENT_VALUE_INTRO) {
            didSeedBuilder = true
            if (creation.draft.spriteIndex == null) {
                creation.draft = creation.draft.copy(spriteIndex = (0..7).random())
            }
            if (creation.draft.preferredSports.isEmpty()) {
                creation.draft = creation.draft.copy(preferredSports = listOf(AgentSport.NFL))
            }
        }
        projectDraft(creation, onboarding)
    }
    LaunchedEffect(creation.draft) { projectDraft(creation, onboarding) }

    val baseAccent = OnboardingTheme.accent(onboarding.survey.bettorType)
    val archetypeAccent = if (onboarding.hasChosenArchetype) {
        val id = creation.draft.archetype?.raw
        OnboardingTheme.archetypeAccent(creation.archetypeRows.firstOrNull { it.id == id }?.color)
    } else {
        null
    }
    val phaseAccent = archetypeAccent ?: baseAccent
    val accent = if (onboarding.currentStep == OnboardingStore.Step.GENERATION) {
        OnboardingTheme.generationBoost(phaseAccent)
    } else {
        phaseAccent
    }

    LaunchedEffect(onboarding.currentStep) {
        val needsGenesis = onboarding.currentStep == OnboardingStore.Step.GENERATION ||
            onboarding.currentStep == OnboardingStore.Step.REVEAL
        if (needsGenesis && genesis == null) {
            genesis = OnboardingGenesisModel(onboarding, creation, agents)
            if (onboarding.currentStep == OnboardingStore.Step.GENERATION) genesis?.start()
        }
    }

    androidx.compose.runtime.CompositionLocalProvider(
        LocalOnboardingReduceMotion provides reduceMotion,
        LocalHazeState provides hazeState,
    ) {
        Box(modifier.fillMaxSize().liquidGlassSource(hazeState)) {
            val glow = if (onboarding.currentStep == OnboardingStore.Step.AGENT_HQ) {
                Color(0xFF15BC79)
            } else {
                AgentColorPalette.primary(creation.draft.avatarColor)
            }
            AgentSetupBackground(glow)

            val phase = when (onboarding.currentStep) {
                OnboardingStore.Step.GENERATION -> OnboardingPhase.Generation
                OnboardingStore.Step.REVEAL -> OnboardingPhase.Reveal
                OnboardingStore.Step.TIME_SUMMARY -> OnboardingPhase.TimeSummary
                else -> OnboardingPhase.Carousel
            }
            AgentStage(reduceMotion) {
                AnimatedContent(
                    targetState = phase,
                    transitionSpec = {
                        val duration = if (reduceMotion) 1 else 450
                        fadeIn(tween(duration)) togetherWith fadeOut(tween(duration))
                    },
                    label = "onboardingPhase",
                ) { activePhase ->
                    AgentDestination(activePhase == phase) {
                        when (activePhase) {
                            OnboardingPhase.Carousel -> OnboardingCarouselContainer(onboarding, creation)
                            OnboardingPhase.Generation -> OnboardingGenerationCinematic(genesis, accent)
                            OnboardingPhase.Reveal -> OnboardingRevealView(genesis, accent)
                            OnboardingPhase.TimeSummary -> OnboardingTimeSummaryView(accent)
                        }
                    }
                }
            }
        }
    }
}

private enum class OnboardingPhase { Carousel, Generation, Reveal, TimeSummary }

@Composable
internal fun OnboardingCarouselContainer(
    store: OnboardingStore,
    creation: AgentCreationStore,
) {
    val reduceMotion = LocalOnboardingReduceMotion.current
    val step = store.currentStep
    val spec = OnboardingPageSpec.specFor(step)
    var previousRaw by remember { mutableStateOf(step.ordinal) }
    val forward = step.ordinal >= previousRaw
    LaunchedEffect(step) {
        delay(360)
        previousRaw = step.ordinal
    }

    OnboardingPageShell(
        progress = step.progress,
        continueTitle = spec.ctaTitle,
        isCTAEnabled = spec.isCTAEnabled(store) && !store.isTransitioning,
        isCTALoading = store.isTransitioning,
        canGoBack = step > OnboardingStore.Step.TERMS,
        ctaTint = Color.White,
        onContinue = { spec.onContinue(store) },
        onBack = store::back,
    ) {
        AnimatedContent(
            targetState = step,
            transitionSpec = {
                if (reduceMotion) {
                    fadeIn(tween(120)) togetherWith fadeOut(tween(120))
                } else {
                    val sign = if (forward) 1 else -1
                    (slideInHorizontally(tween(350)) { it * sign } + fadeIn(tween(180))) togetherWith
                        (slideOutHorizontally(tween(350)) { -it * sign } + fadeOut(tween(180)))
                }
            },
            label = "onboardingCarousel",
        ) { page ->
            AgentDestination(page == step) {
                when (page) {
                    OnboardingStore.Step.TERMS -> OnboardingTermsPage()
                    OnboardingStore.Step.BETTOR_TYPE -> OnboardingBettorTypePage()
                    OnboardingStore.Step.BETTING_PITFALLS -> OnboardingBettingPitfallsPage()
                    OnboardingStore.Step.ACQUISITION_SOURCE -> OnboardingAcquisitionPage()
                    OnboardingStore.Step.PRIMARY_GOAL -> OnboardingPrimaryGoalPage()
                    OnboardingStore.Step.RESEARCH_TIME -> OnboardingResearchTimePage()
                    OnboardingStore.Step.WEEKLY_STAKES -> OnboardingStakesPage()
                    OnboardingStore.Step.RESEARCH_COST -> OnboardingResearchCostPage()
                    OnboardingStore.Step.RESEARCH_RECLAIM -> OnboardingResearchReclaimPage()
                    OnboardingStore.Step.AGENT_HQ -> OnboardingAgentHQPage()
                    OnboardingStore.Step.AGENT_VALUE_INTRO -> OnboardingAgentPitchIntroPage()
                    OnboardingStore.Step.AGENT_LEADERBOARD -> OnboardingAgentLeaderboardPage()
                    OnboardingStore.Step.BUILDER_SPORTS -> OnboardingBuilderSportsPage(creation)
                    OnboardingStore.Step.BUILDER_ARCHETYPE -> OnboardingBuilderArchetypePage(creation)
                    OnboardingStore.Step.BUILDER_MINDSET -> OnboardingBuilderMindsetPage(creation)
                    OnboardingStore.Step.BUILDER_BET_STYLE -> OnboardingBuilderBetStylePage(creation)
                    OnboardingStore.Step.BUILDER_DATA_TRUST -> OnboardingBuilderDataTrustPage(creation)
                    OnboardingStore.Step.BUILDER_SPORT_RULES -> OnboardingBuilderSportRulesPage(creation)
                    OnboardingStore.Step.BUILDER_INSIGHTS -> OnboardingBuilderInsightsPage(creation)
                    OnboardingStore.Step.BUILDER_IDENTITY -> OnboardingBuilderIdentityPage(creation)
                    OnboardingStore.Step.GENERATION,
                    OnboardingStore.Step.REVEAL,
                    OnboardingStore.Step.TIME_SUMMARY -> Unit
                }
            }
        }
    }
}

// Seed the local builder from an in-progress onboarding session before projecting
// changes back to it. A remounted page must not replace a chosen shape or color.
internal fun OnboardingStore.AgentDraft.toBuilderDraft() = AgentCreationStore.Draft(
    preferredSports = preferredSports.mapNotNull { league -> AgentSport.entries.find { it.raw == league.raw } },
    archetype = AgentArchetype.entries.find { it.raw == archetype },
    name = name,
    avatarEmoji = avatarEmoji,
    avatarColor = avatarColor,
    spriteIndex = spriteIndex?.takeIf { it in 0..7 },
    personalityParams = personalityParams,
    customInsights = customInsights,
    autoGenerate = autoGenerate,
    autoGenerateTime = autoGenerateTime,
    autoGenerateTimezone = autoGenerateTimezone,
)

private fun projectDraft(creation: AgentCreationStore, onboarding: OnboardingStore) {
    val draft = creation.draft
    onboarding.setAgentDraft(
        OnboardingStore.AgentDraft(
            preferredSports = draft.preferredSports.mapNotNull { sport ->
                SportLeague.entries.firstOrNull { it.raw == sport.raw }
            },
            archetype = draft.archetype?.raw,
            name = draft.name,
            avatarEmoji = draft.avatarEmoji,
            avatarColor = draft.avatarColor,
            spriteIndex = draft.spriteIndex,
            personalityParams = draft.personalityParams,
            customInsights = draft.customInsights,
            autoGenerate = draft.autoGenerate,
            autoGenerateTime = draft.autoGenerateTime,
            autoGenerateTimezone = draft.autoGenerateTimezone,
        ),
    )
}
