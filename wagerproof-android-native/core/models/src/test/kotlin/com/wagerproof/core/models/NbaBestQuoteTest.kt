package com.wagerproof.core.models

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class NbaBestQuoteTest {
    private val quotes = listOf(
        NbaBookQuote("draftkings", 24.5, -110.0, -110.0),
        NbaBookQuote("fanduel", 24.5, -105.0, -120.0),
        // Best number on the board, but for a harder line.
        NbaBookQuote("betmgm", 27.5, 180.0, -240.0),
    )

    @Test
    fun `the best price comes from the requested line only`() {
        assertEquals(NbaBookPrice("fanduel", -105.0), nbaBestQuote(quotes, NbaPickSide.OVER, 24.5))
        assertEquals(NbaBookPrice("draftkings", -110.0), nbaBestQuote(quotes, NbaPickSide.UNDER, 24.5))
        assertEquals(NbaBookPrice("betmgm", 180.0), nbaBestQuote(quotes, NbaPickSide.OVER, 27.5))
        assertNull(nbaBestQuote(quotes, NbaPickSide.OVER, 25.5))
        assertNull(nbaBestQuote(quotes, NbaPickSide.OVER, null))
    }

    @Test
    fun `only real American prices survive`() {
        assertEquals(-110, nbaOdds(-110.0))
        assertEquals(125, nbaOdds(124.6))
        assertNull(nbaOdds(null))
        assertNull(nbaOdds(Double.NaN))
        assertNull(nbaOdds(1.91))
        assertNull(nbaOdds(1e12))
    }
}
