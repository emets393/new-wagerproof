package com.wagerproof.app.features.watchlist

import com.wagerproof.core.services.BetslipLinkRow
import com.wagerproof.core.services.BetslipLinks
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.SavedPick
import com.wagerproof.core.stores.homefeed.WatchlistEstimate

/** Why a counted pick stays out of a book's slip. */
internal enum class LinkIssue(val message: String) {
    UNSUPPORTED("Link unavailable"),
    MISSING("No link at this book"),
    FAILED("Couldn’t check link"),
    INCOMPATIBLE("Can’t combine at this book"),
}

/**
 * One snapshot drives the book picker, the row badges, the estimate and the outgoing link, so they
 * can't disagree. Port of iOS `WatchlistCoverage`.
 */
internal class WatchlistCoverage(
    picks: List<SavedPick>,
    links: Map<String, List<BetslipLinkRow>>,
    failed: Set<String>,
    chosen: String?,
    preferred: String,
) {
    /** Picks saved without a price that at least one book now quotes. */
    val quotedIds: Set<String>
    val offers: List<Offer>
    val selected: Offer

    init {
        val live = BetslipLinks.launchBooks.associateWith { book ->
            picks.filter { it.price == null && it.game !in failed }.mapNotNull { pick ->
                bookQuote(pick, links[pick.game].orEmpty(), book)?.takeIf { SavedPick.valid(it.price) != null }?.let { pick.id to it }
            }.toMap()
        }
        quotedIds = live.values.flatMapTo(mutableSetOf()) { it.keys }
        val counted = WatchlistEstimate(picks, quotedIds).ids
        val selectedPicks = picks.filter { it.id in counted }
        offers = BetslipLinks.launchBooks.map { book ->
            // Unticking a pick that only has a live price keeps that price on its row.
            Offer(book, selectedPicks, links, failed, picks.associateBy { it.id }, live.getValue(book) - counted)
        }
        val best = offers.maxOf { it.included.size }
        selected = offers.firstOrNull { it.book == chosen && it.included.isNotEmpty() }
            ?: offers.firstOrNull { it.book == preferred && it.included.size == best }
            ?: offers.first { it.included.size == best }
    }

    class Offer(
        val book: String,
        picks: List<SavedPick>,
        links: Map<String, List<BetslipLinkRow>>,
        failed: Set<String>,
        all: Map<String, SavedPick>,
        displayOnly: Map<String, BetslipLinkRow>,
    ) {
        val included: List<SavedPick>
        val omitted: List<SavedPick>
        val issues: Map<String, LinkIssue>
        /** The book's line for each pick whose line differs from the saved one. */
        val lineChanges: Map<String, String>
        val rows: List<BetslipLinkRow>
        val url: String?
        private val quotes: Map<String, BetslipLinkRow>

        init {
            val problems = mutableMapOf<String, LinkIssue>()
            val matches = linkedMapOf<String, BetslipLinkRow>()
            for (pick in picks) {
                val row = if (pick.game in failed) null else bookQuote(pick, links[pick.game].orEmpty(), book)
                when {
                    pick.bookMarket() == null -> problems[pick.id] = LinkIssue.UNSUPPORTED
                    pick.game in failed -> problems[pick.id] = LinkIssue.FAILED
                    row == null -> problems[pick.id] = LinkIssue.MISSING
                    else -> matches[pick.id] = row
                }
            }
            // Never open an arbitrary single when the legs can't be combined.
            if (matches.size > 1) matches.filterValues { !BetslipLinks.canCombine(it) }.keys.forEach {
                problems[it] = LinkIssue.INCOMPATIBLE
                matches.remove(it)
            }
            url = BetslipLinks.url(book, matches.values.toList())
            if (url == null) {
                matches.keys.forEach { problems[it] = LinkIssue.INCOMPATIBLE }
                matches.clear()
            }
            quotes = displayOnly + matches
            issues = problems
            rows = matches.values.toList()
            included = picks.filter { it.id in matches }
            omitted = picks.filter { it.id in problems }
            lineChanges = quotes.mapNotNull { (id, row) ->
                val point = row.point?.takeIf { it != all[id]?.line } ?: return@mapNotNull null
                id to (if (point > 0 && row.market.startsWith("spreads")) "+" else "") + HomeFeedFormat.number(point)
            }.toMap()
        }

        val total get() = included.size + omitted.size
        val partial get() = included.isNotEmpty() && included.size < total

        /** Only this copy gets the book's price. The saved pick keeps its own quote and grading line. */
        fun priced(pick: SavedPick): SavedPick {
            val row = quotes[pick.id] ?: return pick
            val price = SavedPick.valid(row.price) ?: return pick
            return pick.copy(price = price, quotedAt = HomeFeedFormat.instant(row.updatedAt)?.toEpochMilli())
        }

        /** A usable link can arrive before its price. The estimate keeps the saved odds until then. */
        fun pricePending(pick: SavedPick): Boolean {
            if (pick.sameGame != null || pick.side == "undecided") return false
            return quotes[pick.id]?.let { SavedPick.valid(it.price) == null } ?: (pick.price == null)
        }

        val priceSource: String get() {
            val priced = rows.count { SavedPick.valid(it.price) != null }
            val name = BetslipLinks.title(book)
            return if (priced == 0) "saved prices" else if (priced == total) "$name prices"
            else "$name prices where available, otherwise saved prices"
        }
    }
}
