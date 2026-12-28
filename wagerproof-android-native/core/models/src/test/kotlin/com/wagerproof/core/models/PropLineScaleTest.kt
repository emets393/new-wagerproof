package com.wagerproof.core.models

import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.test.Test

class PropLineScaleTest {
    @Test
    fun `the range spans recent results and marks unquoted lines as previews`() {
        val scale = PropLineScale(26.5, listOf(19.0, 27.0, 33.0))
        assertTrue(18.5 in scale.lines)
        assertTrue(33.5 in scale.lines)
        assertTrue(scale.adjustment(27.5)!!.isPreview)
        assertNull(scale.adjustment(26.5))
        assertNull(scale.adjustment(null))
        assertNull(scale.adjustment(1000.0))
    }

    @Test
    fun `a price only attaches to its exact line`() {
        val scale = PropLineScale(
            6.5, emptyList(),
            overs = listOfNotNull(PropLinePrice.of(7.0, 120, "a"), PropLinePrice.of(7.0, 130, "b"), PropLinePrice.of(7.5, 160, "c")),
            unders = listOfNotNull(PropLinePrice.of(7.5, -190, "d")),
        )
        assertEquals(listOf(6.5, 7.0, 7.5), scale.lines)
        val seven = scale.adjustment(7.0)!!
        assertEquals(130, seven.over?.odds)
        assertEquals("b", seven.over?.book)
        assertNull(seven.under)
        assertFalse(seven.isPreview)
        assertEquals(-190, scale.adjustment(7.5)?.under?.odds)
    }

    @Test
    fun `unusable quotes are rejected`() {
        assertNull(PropLinePrice.of(Double.NaN, 100))
        assertNull(PropLinePrice.of(null, 100))
        assertNull(PropLinePrice.of(1.5, 0))
        assertNull(PropLinePrice.of(1.5, 99))
        assertNull(PropLinePrice.of(1.5, Int.MIN_VALUE))
        assertNull(PropLinePrice.of(1.5, null))
    }

    @Test
    fun `no base means no slider and no sample means only the base`() {
        assertTrue(PropLineScale(null, listOf(4.0)).lines.isEmpty())
        assertTrue(PropLineScale(Double.NaN, listOf(4.0)).lines.isEmpty())
        assertEquals(listOf(3.5), PropLineScale(3.5, emptyList()).lines)
    }

    @Test
    fun `lines stay above zero and outliers cannot grow the slider without bound`() {
        assertEquals(0.5, PropLineScale(0.5, listOf(0.0, 0.0)).lines.first(), 0.0)
        val scale = PropLineScale(255.5, listOf(Double.POSITIVE_INFINITY, 22.0, 1e300))
        assertTrue(scale.lines.size <= 301)
        assertEquals(scale.lines.sorted(), scale.lines)
    }
}
