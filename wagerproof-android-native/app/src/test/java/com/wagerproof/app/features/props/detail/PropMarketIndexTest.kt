package com.wagerproof.app.features.props.detail

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PropMarketIndexTest {
    private val focus = PropScrollFocus(available = 700f, density = 1f, count = 5)

    @Test
    fun `the requested market leads without reordering the rest`() {
        assertEquals(listOf("c", "a", "b"), listOf("a", "b", "c").leading { it == "c" })
        assertEquals(listOf("a", "b"), listOf("a", "b").leading { it == "missing" })
    }

    @Test
    fun `short labels fit the index`() {
        assertEquals("PTS", PropMarketOption("2026-12-22|77|player_points", "Points").shortLabel())
        assertEquals("P+R", PropMarketOption("player_points_rebounds", "Points + Rebounds").shortLabel())
        assertEquals("BVW", PropMarketOption("batter_very_weird", "Batter Very Weird").shortLabel())
        assertEquals("ODDI", PropMarketOption("batter_unknown", "Oddity").shortLabel())
    }

    @Test
    fun `every jump target selects the market it jumped to`() {
        for (index in 0 until 5) {
            val top = focus.target(index).toInt()
            // 330 is a typical card. The next one must stay below its own line.
            val visible = listOfNotNull(index to top, (index + 1 to top + 330).takeIf { index < 4 })
            assertEquals(index, focus.active(visible))
        }
    }

    @Test
    fun `the last market can reach its reading line`() {
        assertTrue(700f - focus.tail <= focus.line(4))
    }

    @Test
    fun `a tall card stays active until the next one passes its line`() {
        assertEquals(1, focus.active(listOf(2 to 600)))
        assertEquals(0, focus.active(listOf(0 to 400)))
        assertNull(focus.active(emptyList()))
    }
}
