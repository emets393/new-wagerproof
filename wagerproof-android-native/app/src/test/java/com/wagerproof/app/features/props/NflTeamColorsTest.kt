package com.wagerproof.app.features.props

import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Test

class NflTeamColorsTest {
    /** Prop rows carry abbreviations; the palette is keyed by name. */
    @Test
    fun `an abbreviation finds the same color as the full name`() {
        assertEquals(Color(0xFFE31837), nflTeamColors("KC").first)
        listOf(
            "BUF" to "Buffalo Bills", "LAC" to "Los Angeles Chargers", "LA" to "Los Angeles Rams",
            "NYG" to "New York Giants", "NYJ" to "New York Jets", "GB" to "Green Bay Packers", "WSH" to "Washington Commanders",
        ).forEach { (code, name) -> assertEquals(code, nflTeamColors(name), nflTeamColors(code)) }
    }
}
