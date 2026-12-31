package com.wagerproof.app.features.watchlist

import com.wagerproof.core.services.BetslipLinkRow
import com.wagerproof.core.stores.homefeed.SavedPick
import kotlin.test.*

class BookOfferTest {
    private val pick = SavedPick("nba|1", "NBA", "Boston -3.5", "BOS @ MIA", "spread", "away",
        -3.5, null, "2026-12-30", null, -110)
    private val quote = BetslipLinkRow("draftkings", market = "spreads", selection = "away", point = -3.5,
        price = -105, link = "https://sportsbook.draftkings.com/?outcomes=1", sid = "1")

    private data class Match(val matches: Map<String, BetslipLinkRow>, val url: String)
    private fun offer(picks: List<SavedPick>, rows: Map<String, List<BetslipLinkRow>>, book: String): Match? {
        val offer = WatchlistCoverage(picks, rows, emptySet(), null, book).offers.first { it.book == book }
        return offer.url?.let { Match(offer.included.map { p -> p.id }.zip(offer.rows).toMap(), it) }
    }

    @Test fun partialKeepsOnlyTheMatchedSelection() {
        val missing = pick.copy(game = "nba|2")
        val result = offer(listOf(pick, missing), mapOf(pick.game to listOf(quote)), "draftkings")
        assertEquals(mapOf(pick.id to quote), result?.matches)
        assertEquals(quote.link, result?.url)
    }

    @Test fun preferExactAndRejectAmbiguousAlternates() {
        fun match(vararg quotes: BetslipLinkRow) =
            offer(listOf(pick), mapOf(pick.game to quotes.toList()), "draftkings")?.matches?.get(pick.id)
        val moved = quote.copy(point = -4.5)
        assertEquals(quote, match(moved, quote))
        assertEquals(moved, match(moved))
        assertNull(match(moved, quote.copy(point = -5.5)))
        assertNull(match(quote.copy(bookmakerKey = "fanduel")))
        assertNull(match(quote.copy(link = "file:///test")))
    }

    @Test fun firstHalfCannotUseFullGameQuote() {
        val half = pick.copy(title = "1st Half Boston -3.5", market = "custom", periodMarket = "spread")
        fun match(q: BetslipLinkRow) = offer(listOf(half), mapOf(pick.game to listOf(q)), "draftkings")
        assertNull(match(quote))
        assertNotNull(match(quote.copy(market = "spreads_h1")))
    }

    @Test fun refreshOnlyIncompleteOrStaleMarkets() {
        val now = java.time.Instant.parse("2026-12-30T18:15:00Z")
        val all = com.wagerproof.core.services.BetslipLinks.launchBooks.map {
            quote.copy(bookmakerKey = it, updatedAt = now.toString())
        }
        assertTrue(refreshMarkets(listOf(pick), all, now).isEmpty())
        assertEquals(listOf("spreads"), refreshMarkets(listOf(pick), all.drop(1), now))
        assertEquals(listOf("spreads"), refreshMarkets(listOf(pick), all, now.plusSeconds(901)))
        assertEquals(listOf("spreads_h1"), refreshMarkets(listOf(pick.copy(title="1H Boston")), all, now))
    }
}
