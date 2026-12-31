package com.wagerproof.app.features.watchlist

import com.wagerproof.core.services.BetslipLinkRow
import com.wagerproof.core.stores.homefeed.SavedPick
import com.wagerproof.core.stores.homefeed.WatchlistEstimate
import kotlin.test.*

class WatchlistCoverageTest {
    private val boston = SavedPick("nba|1", "NBA", "Boston -3.5", "BOS @ MIA", "spread", "away", -3.5, null, "2099-12-30", null, -110)
    private val denver = boston.copy(game = "nba|2", title = "Denver +2.5", matchup = "DEN @ LAL", line = 2.5)
    private fun quote(book: String, point: Double, price: Int? = -105, sid: String = "1", link: String = "https://sportsbook.draftkings.com/?outcomes=$sid") =
        BetslipLinkRow(book, market = "spreads", selection = "away", point = point, price = price, link = link, sid = sid)

    private fun coverage(picks: List<SavedPick>, links: Map<String, List<BetslipLinkRow>>, failed: Set<String> = emptySet(), chosen: String? = null, preferred: String = "draftkings") =
        WatchlistCoverage(picks, links, failed, chosen, preferred)

    @Test fun missingAndFailedPicksAreNamed() {
        val offer = coverage(listOf(boston, denver), mapOf("nba|1" to listOf(quote("draftkings", -3.5)))).selected
        assertTrue(offer.partial)
        assertEquals(listOf(denver), offer.omitted)
        assertEquals(LinkIssue.MISSING, offer.issues[denver.id])
        val failed = coverage(listOf(boston, denver), emptyMap(), setOf("nba|1", "nba|2")).selected
        assertNull(failed.url)
        assertEquals(setOf(LinkIssue.FAILED), failed.issues.values.toSet())
    }

    @Test fun aMovedLineIsShownWithoutChangingTheSavedPick() {
        val offer = coverage(listOf(denver), mapOf("nba|2" to listOf(quote("draftkings", 3.5, 105)))).selected
        assertEquals("+3.5", offer.lineChanges[denver.id])
        val priced = offer.priced(denver)
        assertEquals(105, priced.price)
        assertEquals(2.5, priced.line)
        assertEquals(denver.id, priced.id)
    }

    @Test fun aLinkWithoutAPriceKeepsSavedOdds() {
        val offer = coverage(listOf(boston), mapOf("nba|1" to listOf(quote("draftkings", -3.5, null)))).selected
        assertTrue(offer.pricePending(boston))
        assertEquals(-110, offer.priced(boston).price)
        assertEquals("saved prices", offer.priceSource)
    }

    @Test fun legsThatCannotCombineNeverOpenAsASingle() {
        // A FanDuel parlay needs the market id. A single opens from its own link without one.
        fun fanduel(point: Double, query: String) = quote("fanduel", point, link = "https://sportsbook.fanduel.com/addToBetslip?$query")
        val links = mapOf("nba|1" to listOf(fanduel(-3.5, "selectionId=1")), "nba|2" to listOf(fanduel(2.5, "marketId=7&selectionId=1")))
        val offer = coverage(listOf(boston, denver), links).offers.first { it.book == "fanduel" }
        assertEquals(LinkIssue.INCOMPATIBLE, offer.issues[boston.id])
        assertEquals(listOf(denver), offer.included)
        // Alone, the same link is fine.
        assertNotNull(coverage(listOf(boston), links).selected.url)
    }

    @Test fun theBookWithMostPicksWinsUnlessOneWasChosen() {
        val links = mapOf(
            "nba|1" to listOf(quote("draftkings", -3.5), quote("williamhill_us", -3.5, sid = "a", link = "https://sportsbook.caesars.com/us/nj/bet/betslip?selectionIds=a")),
            "nba|2" to listOf(quote("williamhill_us", 2.5, sid = "b", link = "https://sportsbook.caesars.com/us/nj/bet/betslip?selectionIds=b")),
        )
        assertEquals("williamhill_us", coverage(listOf(boston, denver), links).selected.book)
        assertEquals("draftkings", coverage(listOf(boston, denver), links, chosen = "draftkings").selected.book)
        // A book with nothing to open can't stay chosen.
        assertEquals("williamhill_us", coverage(listOf(boston, denver), links, chosen = "fanduel").selected.book)
    }

    @Test fun aLiveQuoteMakesAnUnpricedPickCount() {
        val bare = boston.copy(price = null)
        assertTrue(coverage(listOf(bare), emptyMap()).quotedIds.isEmpty())
        val quoted = coverage(listOf(bare), mapOf("nba|1" to listOf(quote("draftkings", -3.5))))
        assertEquals(setOf(bare.id), quoted.quotedIds)
        assertEquals(listOf(bare), quoted.selected.included)
        assertEquals(-105, WatchlistEstimate(listOf(quoted.selected.priced(bare)), quoted.quotedIds).odds)
    }
}
