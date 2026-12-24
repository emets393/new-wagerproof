package com.wagerproof.app.features.agents

import androidx.compose.ui.unit.dp
import com.wagerproof.core.models.AgentPick
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class RosterPicksTest {
    private fun mark(bet: String, selection: String, market: String? = null, direction: String? = null) = ticketMark(
        AgentPick(
            id = "p", avatarId = "a", gameId = "g", betType = bet, pickSelection = selection,
            propMarket = market, propDirection = direction,
        ),
    )

    @Test
    fun oneTicketFillsTheRowAndSeveralLeaveAPeek() {
        assertEquals(360.dp, railCardWidth(360.dp, 1, 1f))
        assertEquals(312.dp, railCardWidth(360.dp, 2, 1f))
        assertEquals(336.dp, railCardWidth(360.dp, 2, 1.3f))
        assertEquals(390.dp, railCardWidth(900.dp, 2, 1f))
    }

    @Test
    fun aReleasedRailSettlesOnACardAndAFlingMovesOne() {
        fun stop(offset: Float, velocity: Float) = railStop(offset, velocity, step = 100f, end = 250f, minFling = 400f)
        assertEquals(100f, stop(120f, 0f))
        assertEquals(200f, stop(120f, 500f))
        assertEquals(100f, stop(120f, -500f))
        assertEquals(200f, stop(120f, 9_000f))
        assertEquals(0f, stop(20f, -500f))
        assertEquals(250f, stop(240f, 500f))
        assertEquals(30f, railStop(30f, 0f, step = 0f, end = 0f, minFling = 400f))
    }

    @Test
    fun marksNameTheBetWithoutReadingTeamNames() {
        assertEquals(TicketMark.OVER, mark("total", "Over 48.5"))
        assertEquals(TicketMark.UNDER, mark("team_total", "Heat under 110.5"))
        assertEquals(TicketMark.LINE, mark("total", "Thunder 220.5"))
        assertEquals(TicketMark.MONEYLINE, mark("moneyline", "Thunder ML"))
        assertEquals(TicketMark.SPREAD, mark("run_line", "Cubs -1.5"))
        assertEquals(TicketMark.UNDER, mark("prop", "Allen passing yards", "player_pass_yds", "under"))
        assertEquals(TicketMark.TOUCHDOWN, mark("prop", "Allen anytime TD", "player_anytime_td"))
        assertNull(mark("future", "Bills to win the East"))
    }

    @Test
    fun slateDaysReadNaturally() {
        assertEquals("Today", ticketDay("2026-12-24", "2026-12-24"))
        assertEquals("Tomorrow", ticketDay("2026-12-25", "2026-12-24"))
        assertEquals("Sun, Dec 27", ticketDay("2026-12-27", "2026-12-24"))
        assertEquals("Sat, Jan 2, 2027", ticketDay("2027-01-02", "2026-12-24"))
        assertEquals("soon", ticketDay("soon", "2026-12-24"))
    }
}
