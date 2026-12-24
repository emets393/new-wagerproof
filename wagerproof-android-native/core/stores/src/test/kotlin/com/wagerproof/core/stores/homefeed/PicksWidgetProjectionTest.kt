package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.WidgetClock
import com.wagerproof.core.stores.GamesStore
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class PicksWidgetProjectionTest {
    private val now = Instant.parse("2026-12-25T04:45:00Z")
    private val base = HomePick(
        id = "line", sport = GamesStore.Sport.nfl, gameId = "game",
        away = HomePick.Team("Buffalo", "BUF"), home = HomePick.Team("Miami", "MIA"),
        market = HomePick.Market.SPREAD, side = HomePick.Side.AWAY, line = -3.5,
        title = "Buffalo −3.5", price = -110, startsAt = null, dateKey = "2026-12-24",
        timeLabel = "", strength = .67, reasons = listOf(HomePick.Reason("Model −6", "2.5 pt gap")),
    )

    @Test
    fun easternDayAndPreciseKickoffExpireIndependently() {
        val nextDay = Instant.parse("2026-12-25T05:00:00Z")
        val started = base.copy(id = "started", startsAt = now)
        val items = PicksWidgetProjection.items(listOf(base, started), now)
        assertEquals("±", items.single().mark)
        assertFalse(items.single().isUpcoming(nextDay))
        assertEquals(nextDay.toEpochMilli(), WidgetClock.expiry("2026-12-24"))
        assertEquals(now.toEpochMilli(), WidgetClock.expiry("2026-12-24T23:45:00-05:00"))
    }

    @Test
    fun reservesAreRankedAndBoundedAndHaveNoUndecidedPicks() {
        val games = (1..34).map { base.copy(id = "line-$it", gameId = "game-$it") }
        val browse = base.copy(id = "browse", side = HomePick.Side.UNDECIDED, strength = 1.0)
        val agentPick = base.copy(
            id = "with-agents", agents = (1..5).map { HomePick.AgentRef("$it", "private", "#121212", it) },
            title = "Player Under 47.5", market = HomePick.Market.PROP, side = HomePick.Side.UNDER,
            prop = HomePick.Prop("player", "A & B", "player_pass_yds", "Passing yards"),
        )
        val rows = PicksWidgetProjection.items(games + browse + agentPick, now)
        assertEquals(30, rows.size)
        assertTrue(rows.drop(1).all { it.mark == "±" && it.url == "wagerproof://feed" })
        assertEquals("↓", rows.first().mark)
        assertEquals("wagerproof://props?sport=nfl&player=A%20%26%20B&market=player_pass_yds", rows.first().url)
        assertEquals(3, rows.first().agents.size)
        assertEquals("Model −6 2.5 pt gap", rows.first().reason)
        assertFalse(rows.toString().contains("private"))
    }
}
