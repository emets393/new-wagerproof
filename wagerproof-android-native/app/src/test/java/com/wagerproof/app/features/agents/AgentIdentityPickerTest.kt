package com.wagerproof.app.features.agents

import com.wagerproof.app.features.onboarding.toBuilderDraft
import com.wagerproof.core.stores.OnboardingStore
import kotlin.test.Test
import kotlin.test.assertEquals

class AgentIdentityPickerTest {
    @Test
    fun restoredOnboardingDraftKeepsTheChosenIdentity() {
        val stored = OnboardingStore.AgentDraft(
            name = "Line Hawk", avatarEmoji = "🦉", avatarColor = "gradient:#3b82f6,#ec4899", spriteIndex = 7,
        )
        val draft = stored.toBuilderDraft()
        assertEquals(stored.name, draft.name)
        assertEquals(stored.avatarEmoji, draft.avatarEmoji)
        assertEquals(stored.avatarColor, draft.avatarColor)
        assertEquals(stored.spriteIndex, draft.spriteIndex)
    }

    @Test
    fun stableShapeOrder() {
        assertEquals(listOf("Circle", "Drop", "Cloud", "Square", "Flower", "Capsule", "Plus", "Arch"), agentShapeNames)
    }

    @Test
    fun legacyGradientMatchesOnceAndRetainsOriginalValue() {
        val raw = "gradient:#22C55E,#0EA5E9"
        val colors = agentSwatches(raw)
        assertEquals(10, colors.size)
        assertEquals("Green" to raw, colors.single { AgentColorPalette.primary(it.second) == AgentColorPalette.primary(raw) })
    }

    @Test
    fun presetOutsidePaletteRemainsSelectable() {
        val raw = "#ee8877"
        assertEquals("Original" to raw, agentSwatches(raw).last())
    }
}
