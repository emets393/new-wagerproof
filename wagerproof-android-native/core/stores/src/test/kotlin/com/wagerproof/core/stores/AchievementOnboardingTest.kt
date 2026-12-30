package com.wagerproof.core.stores

import com.wagerproof.core.stores.OnboardingStore.Step
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class AchievementOnboardingTest {
    @Test
    fun retiredStepIdsResolveToTheNextLiveScreenWithoutChangingCurrentIds() {
        assertEquals(Step.AGENT_LEADERBOARD, Step.fromRaw(12))
        assertEquals(Step.BUILDER_SPORTS, Step.fromRaw(25))
        assertNull(Step.fromRaw(26))
        Step.entries.forEach { step -> assertEquals(step, Step.fromRaw(step.raw)) }
        assertEquals(23, Step.entries.size)
        assertEquals(Step.entries.size, Step.entries.map { it.analyticsName }.distinct().size)
        assertEquals(13, Step.AGENT_LEADERBOARD.raw)
        assertEquals(14, Step.BUILDER_SPORTS.raw)
        assertEquals(22, Step.GENERATION.raw)
        assertEquals(24, Step.TIME_SUMMARY.raw)
    }

    @Test
    fun leaderboardDirectlyBridgesThePitchAndSportsInBothDirections() {
        val board = Step.AGENT_LEADERBOARD
        assertEquals(Step.AGENT_VALUE_INTRO, Step.entries[board.ordinal - 1])
        assertEquals(Step.BUILDER_SPORTS, Step.entries[board.ordinal + 1])
        assertEquals(3, OnboardingStore.agentPitchSlideCount)
        assertEquals(11, board.carouselIndex)
        assertEquals(20, Step.carouselPageCount)
        assertEquals(1.0, Step.BUILDER_IDENTITY.progress)
        assertNull(Step.GENERATION.carouselIndex)
    }
}
