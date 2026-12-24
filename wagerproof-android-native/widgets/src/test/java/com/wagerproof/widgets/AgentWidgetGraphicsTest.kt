package com.wagerproof.widgets

import androidx.compose.ui.graphics.Color
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class AgentWidgetGraphicsTest {
    @Test
    fun gradientUsesSavedPrimary() {
        assertEquals(Color(0xFF6366F1), WidgetTheme.parseHex("gradient:#6366f1,#ec4899"))
        assertNull(WidgetTheme.parseHex("gradient:invalid"))
    }

    @Test
    fun missingHistoryHasNoSparkline() {
        assertTrue(AgentWidgetGraphics.sparklinePoints(emptyList(), 100f, 80f).isEmpty())
        assertTrue(AgentWidgetGraphics.sparklinePoints(listOf(1.0), 100f, 80f).isEmpty())
    }

    @Test
    fun flatWeekSitsAtTheCenterBetweenInsets() {
        val week = AgentWidgetGraphics.sparklinePoints(List(8) { 0.0 }, 100f, 80f)
        assertEquals(8, week.size)
        assertTrue(week.all { it.y == 37f })
    }
}
