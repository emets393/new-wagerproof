package com.wagerproof.app.features.props.detail

import com.wagerproof.core.models.PropLineAdjustment
import com.wagerproof.core.models.PropLinePrice
import com.wagerproof.core.stores.homefeed.HomePick
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PropPricesTest {
    @Test
    fun `an adjusted line never borrows the original price`() {
        val adjustment = PropLineAdjustment(27.5, PropLinePrice.of(27.5, 140, "fanduel"), null)
        val (over, under) = propTiles(false, 27.5, adjustment, over = -110, under = -110, overBook = "draftkings", underBook = "draftkings")
        assertEquals(PropTile(HomePick.Side.OVER, 140, "fanduel", true), over)
        assertNull(under.odds)
        assertNull(under.book)
        assertFalse(under.savable)
    }

    @Test
    fun `a what-if line offers nothing to save`() {
        assertTrue(propTiles(false, 28.5, PropLineAdjustment(28.5, null, null), -110, -110).isEmpty())
        assertTrue(propTiles(false, null, null, -110, -110).isEmpty())
    }

    @Test
    fun `a touchdown shows No only when it is priced`() {
        assertEquals(listOf(HomePick.Side.OVER), propTiles(true, null, null, 150, null).map { it.side })
        assertEquals(2, propTiles(true, null, null, 150, -190).size)
        assertTrue(propTiles(true, 0.5, null, null, null).isEmpty())
    }

    @Test
    fun `a push counts for neither side`() {
        val values = listOf(5.0, 6.0, 7.0, 7.0, 8.0)
        assertEquals(PropRecord(1, 3), PropRecord.of(values, 7.0))
        assertEquals(PropRecord(3, 5), PropRecord.of(values, 6.5))
        assertEquals(PropRecord(0, 0), PropRecord.of(values, null))
    }
}
