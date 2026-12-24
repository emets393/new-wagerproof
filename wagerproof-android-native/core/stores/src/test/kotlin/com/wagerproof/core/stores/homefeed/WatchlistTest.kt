package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.stores.GamesStore
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.time.Instant
import kotlin.test.*

class WatchlistTest {
    private val now = Instant.parse("2026-12-24T20:00:00Z")
    private val leg = SavedPick("nba|1", "NBA", "Celtics −3.5", "BOS @ MIA", "spread", "away", -3.5, null,
        "2026-12-24", now.plusSeconds(3600).toEpochMilli(), -110)
    private val second = leg.copy(game = "nba|2", title = "Knicks ML", market = "moneyline", line = null, price = 125)

    @Test fun combinedOddsProfitAndChance() {
        val estimate = WatchlistEstimate(listOf(leg, second))
        assertEquals(330, estimate.odds)
        assertEquals(98.863636, estimate.profit(30), .00001)
        assertEquals("23%", estimate.chance)
        assertTrue(estimate.share(30).contains("$30 to win $98.86"))
    }

    @Test fun onePerGameAndExplicitSelection() {
        val easy = leg.copy(line = 2.5, price = -190)
        val picks = listOf(easy, leg)
        assertEquals(setOf(leg.id), WatchlistEstimate(picks).ids)
        val changed = picks.choose(easy, true)
        assertEquals(setOf(easy.id), WatchlistEstimate(changed).ids)
        assertNull(WatchlistEstimate(changed.choose(easy, false)).odds)
    }

    @Test fun undecidedAndMissingPricesAreSavedOnly() {
        val items = listOf(leg.copy(side = "undecided"), second.copy(price = null))
        assertTrue(WatchlistEstimate(items).ids.isEmpty())
        assertEquals(items, Json.decodeFromString<List<SavedPick>>(Json.encodeToString(items)))
    }

    @Test fun invalidOddsAndDateBoundary() {
        assertEquals(-110, SavedPick.parsePrice("−110"))
        assertEquals(100, SavedPick.parsePrice("EVEN"))
        assertNull(SavedPick.parsePrice("-99"))
        assertNull(SavedPick.valid(Int.MIN_VALUE))
        assertFalse(leg.upcoming(now.plusSeconds(3600)))
        assertTrue(leg.copy(start = null).upcoming(Instant.parse("2026-12-25T04:59:00Z")))
        assertFalse(leg.copy(start = null).upcoming(Instant.parse("2026-12-25T05:00:00Z")))
    }

    @Test fun gameAndAgentSelectionsResolveToSameBet() {
        val row = HomePick("nba|1|spread|away", GamesStore.Sport.nba, "1", HomePick.Team("Boston Celtics", "BOS"),
            HomePick.Team("Miami Heat", "MIA"), HomePick.Market.SPREAD, HomePick.Side.AWAY, -3.5, leg.title,
            -110, now.plusSeconds(3600), leg.date, "", .75, emptyList())
        val p = AgentPick("ticket", "agent", "1", com.wagerproof.core.models.AgentSport.NBA,
            leg.matchup, leg.date, "spread", "Celtics -3.5", "-112")
        fun convert(pick: AgentPick) = SavedPick.from(AgentBetItem.Pick(pick), listOf(row), now)
        assertEquals(SavedPick.from(row, null), convert(p).single())
        assertEquals(-112, convert(p.copy(pickSelection = "Celtics -4")).single().price)
        assertNotEquals(leg.id, convert(p.copy(period = "h1")).single().id)
        assertTrue(convert(p.copy(result = AgentPick.PickResultStatus.WON)).isEmpty())
    }

    @Test fun stricterPropsCoverOnlyIdenticalPlayerAndMarket() {
        val under = leg.copy(market = "prop", side = "under", line = 7.5, playerMarket = "sam|rebounds")
        assertTrue(under.covers(under.copy(line = 8.5)))
        assertFalse(under.covers(under.copy(line = 8.5, playerMarket = "max|rebounds")))
    }

    @Test fun expiredPollAndFailureCauseARefresh() = runBlocking {
        val store = AgentActivityStore({ listOf("running") }) {}
        store.appOpened("user", now)
        assertEquals(1, store.finishedRuns)
        assertFalse(store.isActive)
        val failing = AgentActivityStore({ if (it) error("offline") else listOf("running") }) {}
        failing.appOpened("user", now)
        assertEquals(1, failing.finishedRuns)
    }

    @Test fun lateAccountResponseCannotClearNewUsersRun() = runBlocking {
        val first = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val second = CompletableDeferred<Unit>()
        val finish = CompletableDeferred<Unit>()
        val store = AgentActivityStore(call = { status ->
            if (status) emptyList() else if (first.complete(Unit)) {
                release.await()
                listOf("a")
            } else listOf("b")
        }, pause = { second.complete(Unit); finish.await() })
        val a = launch { store.appOpened("first", now) }
        first.await()
        val b = launch { store.appOpened("second", now) }
        second.await()
        release.complete(Unit)
        a.join()
        assertEquals(setOf("b"), store.activeIds)
        finish.complete(Unit)
        b.join()
    }
}
