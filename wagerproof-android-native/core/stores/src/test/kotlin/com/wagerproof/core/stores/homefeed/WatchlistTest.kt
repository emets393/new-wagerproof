package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.models.ParlayGodCategory
import com.wagerproof.core.models.ParlayLeg
import com.wagerproof.core.models.ParlaySport
import com.wagerproof.core.models.ParlayTicket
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
        assertEquals(98.863636, assertNotNull(estimate.profit(30)), .00001)
        assertEquals("23%", estimate.chance)
        assertTrue(estimate.share(30).contains("$30 to win $98.86"))
    }

    @Test fun independentMarketsAndPeriodsStaySelected() {
        val total = leg.copy(market = "total", side = "over", line = 211.5, title = "Over 211.5")
        val half = total.copy(title = "1H Over 103", line = 103.0)
        val prop = total.copy(market = "prop", playerMarket = "A|points")
        val other = prop.copy(playerMarket = "B|points")
        val picks = listOf(leg, total, half, prop, other)
        assertEquals(5, WatchlistEstimate(picks).ids.size)
        assertEquals(setOf(leg.id, half.id, prop.id, other.id), WatchlistEstimate(picks.choose(total, false)).ids)
    }

    @Test fun sameGameSelectionsHaveNoCombinedPrice() {
        val total = leg.copy(market = "total", side = "over", line = 211.5, title = "Over 211.5")
        val estimate = WatchlistEstimate(listOf(leg, total, second))
        assertEquals(3, estimate.ids.size)
        assertTrue(estimate.sameGame)
        assertNull(estimate.odds)
        assertNull(estimate.profit(10))
        val text = estimate.share(10)
        assertTrue("Check the sportsbook for eligibility and combined odds." in text)
        assertFalse("to win" in text)
    }

    @Test fun liveQuoteMakesAnUnpricedPickSelectable() {
        val pending = second.copy(price = null, original = null)
        assertEquals(setOf(leg.id), WatchlistEstimate(listOf(leg, pending)).ids)
        val quoted = WatchlistEstimate(listOf(leg, pending.copy(price = 130)), setOf(pending.id))
        assertEquals(setOf(leg.id, pending.id), quoted.ids)
        assertNotNull(quoted.odds)
        // The book quoted it elsewhere, but this copy still has no price.
        assertNull(WatchlistEstimate(listOf(leg, pending), setOf(pending.id)).odds)
    }

    @Test fun onePerMarketAndExplicitSelection() {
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

    // Same-game tickets

    private val judge = SameGameLeg("100", "batter_hits", "over", "A. Judge · 2+ Hits", 135, 1.5, "9")
    private val yankees = SameGameLeg("100", "moneyline", "away", "NYY ML", -118)
    private val over = SameGameLeg("100", "total", "over", "Over 8.5", -105, 8.5)

    private fun save(legs: List<SameGameLeg>, time: String? = "2026-12-24T23:00:00Z", date: String = "2026-12-24", book: String? = null) =
        SavedPick.sameGame(GamesStore.Sport.mlb, "100", date, time, "NYY", "BOS", legs, book, now)

    @Test fun ticketIdentityIgnoresOrderAndPriceButNotTheLine() {
        val saved = assertNotNull(save(listOf(judge, yankees, over)))
        assertEquals(saved.id, save(listOf(over, judge.copy(odds = 150), yankees))?.id)
        assertNotEquals(saved.id, save(listOf(over.copy(line = 9.5), judge, yankees))?.id)
        assertNotEquals(saved.id, save(listOf(judge, yankees))?.id)
    }

    @Test fun unsafeTicketsAreRefused() {
        assertNull(save(listOf(judge)))
        assertNull(save(listOf(judge, judge.copy(line = 0.5))), "Alternate lines are one market")
        assertNull(save(listOf(over, over.copy(side = "under"))))
        assertNull(save(listOf(yankees, SameGameLeg("100", "f5_spread", "home", "F5 BOS -0.5", 110, -0.5))), "Opposite teams")
        assertNull(save(listOf(judge, over.copy(gameId = "101"))))
        assertNull(save(listOf(judge, over.copy(odds = 50))))
        assertNull(save(listOf(judge, over.copy(line = null))))
        assertNull(save(listOf(judge.copy(playerId = null), over)))
        assertNull(save(listOf(judge, yankees, over, judge.copy(playerId = "10"), judge.copy(playerId = "11"))), "Four legs at most")
    }

    @Test fun ticketNeedsAKnownStartOnGameDay() {
        assertNull(save(listOf(judge, over), time = null))
        val later = assertNotNull(save(listOf(judge, over), time = null, date = "2026-12-25"))
        assertTrue(later.upcoming(now))
        assertFalse(later.upcoming(Instant.parse("2026-12-25T06:00:00Z")))
        assertTrue(later.timeLabel.endsWith("Time TBD"))
    }

    @Test fun ticketIsStoredSharedAndNeverPriced() {
        val ticket = assertNotNull(save(listOf(judge, over), book = "FanDuel"))
        assertEquals(listOf(ticket), Json.decodeFromString<List<SavedPick>>(Json.encodeToString(listOf(ticket))))
        assertNull(ticket.price)
        val estimate = WatchlistEstimate(listOf(ticket, leg, second))
        assertEquals(setOf(leg.id, second.id), estimate.ids)
        assertEquals(330, estimate.odds)
        val text = estimate.share(25)
        assertTrue("A. Judge · 2+ Hits (+135)" in text)
        assertTrue("Individual prices at FanDuel. No combined quote." in text)
        assertNull(WatchlistEstimate(listOf(ticket)).odds)
        val sameGame = leg.copy(game = ticket.game)
        assertEquals(ticket, listOf(ticket, sameGame).choose(sameGame, true).first())
    }

    @Test fun picksSavedBeforeTicketsStillLoad() {
        val old = Json.encodeToString(listOf(leg)).replace(",\"sameGame\":null", "")
        assertEquals(listOf(leg), Json.decodeFromString<List<SavedPick>>(old))
    }

    private fun parlayLeg(kind: ParlayLeg.Kind, market: String, sport: ParlaySport = ParlaySport.MLB, over: Boolean? = null, line: Double? = null, player: String? = null) =
        ParlayLeg(kind, sport, ParlayGodCategory.RECENT_FORM, "100", "NYY @ BOS", "2026-12-25T00:10:00Z", if (player == null) "Yankees" else "A. Judge",
            "NYY", playerId = null, betText = if (player == null) "NYY ML" else "2+ Hits", odds = -118, evidence = "", streakN = 5, marketKey = market, backedTeamAbbr = if (player == null) "NYY" else null,
            propPlayerId = player, propLine = line, propOver = over)

    private fun parlay(vararg legs: ParlayLeg) = ParlayTicket("t", legs.map { it.sport }.distinct(), ParlayGodCategory.RECENT_FORM, legs.toList(), "+300")

    @Test fun engineTicketConvertsOnlyWhenEveryLegIsExact() {
        val team = parlayLeg(ParlayLeg.Kind.TEAM, "ml")
        val prop = parlayLeg(ParlayLeg.Kind.PROP, "batter_hits", over = true, line = 1.5, player = "9")
        val legs = assertNotNull(parlay(team, prop).sameGameLegs("100", "100", "NYY", "BOS"))
        assertEquals(listOf("moneyline" to "away", "batter_hits" to "over"), legs.map { it.market to it.side })
        assertNotNull(save(legs))
        assertNull(parlay(team, prop.copy(propOver = null)).sameGameLegs("100", "100", "NYY", "BOS"))
        assertNull(parlay(team, prop).sameGameLegs("100", "101", "NYY", "BOS"), "Another game")
        assertNull(parlay(team.copy(sport = ParlaySport.NFL), prop.copy(sport = ParlaySport.NFL)).sameGameLegs("100", "100", "NYY", "BOS"),
            "NFL team legs carry assumed juice, not a quote")
    }

    // Player page routes

    @Test fun everySourceOfAPropLeadsToTheSamePlayer() {
        val prop = parlayLeg(ParlayLeg.Kind.PROP, "batter_hits", over = true, line = 1.5, player = "9")
        val route = assertNotNull(PlayerPropRoute.of(prop))
        assertEquals("2026-12-24", route.date, "A late start is still the Eastern day")
        assertTrue(route.matchesPlayer("9", "Somebody Else"))
        assertFalse(route.matchesPlayer("10", "A. Judge"))
        assertNull(PlayerPropRoute.of(parlayLeg(ParlayLeg.Kind.TEAM, "ml")))

        val pick = AgentPick("t", "a", "100", AgentSport.MLB, "NYY @ BOS", "2026-12-24", "prop", "Judge over 1.5 hits", "+135",
            propPlayer = "José Ramírez", propMarket = "batter_hits", propLine = 1.5)
        val named = assertNotNull(PlayerPropRoute.of(AgentBetItem.Pick(pick)))
        assertTrue(named.matchesPlayer("5", "Jose Ramirez"))
        assertNull(PlayerPropRoute.of(AgentBetItem.Pick(pick.copy(result = AgentPick.PickResultStatus.WON))))
        assertNull(PlayerPropRoute.of(pick.copy(propPlayer = null)))

        val saved = PlayerPropRoute.of(leg.copy(game = "mlb|100", market = "prop", playerMarket = "jose ramirez|batter_hits"))
        assertEquals("100", saved?.gameId)
        assertEquals("batter_hits", saved?.market)
        assertNull(PlayerPropRoute.of(leg))
    }

    @Test fun routeDayComesFromTheStart() {
        val route = PlayerPropRoute(GamesStore.Sport.nfl, "g", "2026-12-24", null, "x", "m", null, "")
        assertTrue(route.matchesDay("2026-12-25", "2026-12-25T01:15:00Z"))
        assertFalse(route.matchesDay("2026-12-24", "2026-12-25T18:00:00Z"))
        assertTrue(route.matchesDay("2026-12-24", null))
        assertFalse(route.matchesDay(null, null))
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
