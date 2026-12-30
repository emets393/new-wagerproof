package com.wagerproof.app.features.agents

import androidx.compose.ui.geometry.Offset
import kotlin.test.Test
import kotlin.test.assertEquals

class RosterPinGridTest {
    private fun drop(from: Int, x: Float, y: Float, count: Int = 6) = pinDestination(from, Offset(x, y), 100f, 130f, 3, count)

    @Test
    fun aDragLandsOnTheNearestSlotAndStaysInsideTheGrid() {
        assertEquals(0, drop(0, 40f, 0f))
        assertEquals(2, drop(0, 200f, 0f))
        assertEquals(3, drop(0, 0f, 130f))
        assertEquals(1, drop(5, -100f, -130f))
        assertEquals(0, drop(4, -900f, -900f))
        assertEquals(5, drop(0, 900f, 900f))
        // The last row is only partly filled: an open slot means the last pin.
        assertEquals(3, drop(0, 200f, 130f, count = 4))
        // With one row there is nowhere to go down to.
        assertEquals(1, drop(1, 0f, 400f, count = 3))
    }

    @Test
    fun thePreviewMatchesWhatTheDropSaves() {
        val ids = listOf("a", "b", "c", "d", "e", "f")
        for (from in ids.indices) for (to in ids.indices) {
            assertEquals(movePinned(ids, ids[from], to - from), pinPreview(ids, ids[from], to))
        }
        assertEquals(listOf("b", "c", "a", "d", "e", "f"), pinPreview(ids, "a", 2))
        assertEquals(ids, pinPreview(ids, null, 3))
        assertEquals(ids, pinPreview(ids, "gone", 3))
    }
}
