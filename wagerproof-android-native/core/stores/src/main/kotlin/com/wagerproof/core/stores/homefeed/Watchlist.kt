package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.stores.GamesStore
import kotlinx.serialization.Serializable
import java.text.NumberFormat
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt

/** Keep the original quote and exact bet offline. An agent and a feed row can represent the same leg. */
@Serializable
data class SavedPick(
    val game: String,
    val sport: String,
    val title: String,
    val matchup: String,
    val market: String,
    val side: String,
    val line: Double?,
    val playerMarket: String?,
    val date: String,
    val start: Long?,
    val original: Int?,
    val price: Int? = original,
    val quotedAt: Long? = null,
    val excluded: Boolean = false,
    val chosen: Boolean = false,
) {
    val id: String get() = when (market) {
        "custom" -> "$game|custom|${HomeFeedFormat.fold(title)}"
        else -> listOfNotNull(game, market, playerMarket, side, line?.let { if (it == 0.0) "0.0" else it.toString() }).joinToString("|")
    }
    val eligible get() = valid(price) != null && side != "undecided"

    fun upcoming(now: Instant): Boolean = start?.let { it > now.toEpochMilli() }
        ?: (date >= HomeFeedFormat.dateKey(now))

    val timeLabel: String get() = start?.let { stamp.format(Instant.ofEpochMilli(it)) } ?: date

    /** Prefer a stricter line when it already implies a win on the other pick. */
    fun covers(other: SavedPick): Boolean {
        if (game != other.game || side != other.side) return false
        if (market in margins && other.market in margins) {
            val mine = if (market == "moneyline") 0.0 else line ?: return false
            val theirs = if (other.market == "moneyline") 0.0 else other.line ?: return false
            return mine < theirs
        }
        if (market != other.market || market !in listOf("total", "prop") || playerMarket != other.playerMarket ||
            line == null || other.line == null) return false
        return if (side == "over") line > other.line else side == "under" && line < other.line
    }

    companion object {
        private val stamp = DateTimeFormatter.ofPattern("EEE, MMM d · h:mm a 'ET'", Locale.US).withZone(HomeFeedFormat.EASTERN)
        private val margins = setOf("spread", "moneyline")
        fun valid(price: Int?) = price?.takeIf { it in -1000000..-100 || it in 100..1000000 }
        fun parsePrice(raw: String?): Int? = when (val value = raw?.trim()?.lowercase()?.replace('−', '-')) {
            "ev", "even" -> 100
            else -> valid(value?.toIntOrNull())
        }

        fun from(p: HomePick, quotedAt: Long?): SavedPick {
            val key = p.prop?.let { "${HomeFeedFormat.fold(it.playerName)}|${it.marketKey}" }
            val td = p.prop?.marketKey == "player_anytime_td"
            val custom = key == null && p.id.startsWith("${p.gameKey}|${p.market.raw}|${p.side.raw}|")
            return SavedPick(
                p.gameKey, p.sport.label, p.title, p.matchup, if (custom) "custom" else p.market.raw,
                if (td && p.side != HomePick.Side.UNDER) "over" else p.side.raw,
                p.line.takeUnless { td || custom || p.market == HomePick.Market.MONEYLINE }, key,
                p.dateKey, p.startsAt?.toEpochMilli(), valid(p.price), quotedAt = quotedAt,
            )
        }

        fun from(item: AgentBetItem, feed: List<HomePick>, now: Instant): List<SavedPick> {
            if (item.result != AgentPick.PickResultStatus.PENDING) return emptyList()
            val tickets = when (item) {
                is AgentBetItem.Pick -> listOf(item.pick)
                is AgentBetItem.Parlay -> item.parlay.legs.map { leg ->
                    AgentPick(leg.id, "", leg.gameId, leg.sport, leg.matchup, leg.gameDate, leg.betType,
                        leg.pickSelection, leg.odds, result = leg.legResult, createdAt = item.parlay.createdAt,
                        period = leg.period, propPlayer = leg.propPlayer, propMarket = leg.propMarket,
                        propLine = leg.propLine, propDirection = leg.propDirection)
                }
            }
            return tickets.filter { it.result == AgentPick.PickResultStatus.PENDING && it.pickSelection.isNotBlank() }
                .mapNotNull { ticket(it, feed) }.filter { it.upcoming(now) }.distinctBy { it.id }
        }

        private fun ticket(p: AgentPick, feed: List<HomePick>): SavedPick? {
            val sport = GamesStore.Sport.entries.firstOrNull { it.name == p.sport.raw } ?: return null
            if (p.gameId.isBlank()) return null
            val game = HomeFeedStore.gameKey(sport, p.gameId)
            val rows = feed.filter { it.gameKey == game }
            val row = rows.firstOrNull()
            val sides = p.matchup.split(Regex("(?i)\\s+(?:@|at|vs\\.?)\\s+"))
            val away = row?.away ?: HomePick.Team(sides.first(), sides.first())
            val home = row?.home ?: HomePick.Team(sides.last(), sides.last())
            val type = when (val t = p.betType.lowercase().replace("_", " ")) {
                "ml" -> "moneyline"
                "runline", "run line" -> "spread"
                else -> t
            }
            val full = p.period.isNullOrBlank() || p.period.equals("full", true)
            val parsed = if (full) HomeFeedBuilder.parse(p.pickSelection, type, away, home, sport) else null
            val td = p.propMarket == "player_anytime_td"
            val direction = p.propDirection.orEmpty().lowercase()
            val propSide = when {
                td && direction != "no" && "under" !in direction -> "over"
                !td && p.propLine != null && "under" in direction -> "under"
                !td && p.propLine != null && "over" in direction -> "over"
                else -> null
            }
            val key = if (full && propSide != null && !p.propPlayer.isNullOrBlank() && !p.propMarket.isNullOrBlank())
                "${HomeFeedFormat.fold(p.propPlayer.orEmpty())}|${p.propMarket}" else null
            val saved = SavedPick(
                game, sport.label, p.pickSelection, p.matchup, if (key != null) "prop" else parsed?.market?.raw ?: "custom",
                if (key != null) requireNotNull(propSide) else parsed?.side?.raw ?: "custom",
                if (key != null && !td) p.propLine else parsed?.line, key, row?.dateKey ?: p.gameDate.take(10),
                row?.startsAt?.toEpochMilli(), parsePrice(p.odds), quotedAt = HomeFeedFormat.instant(p.createdAt)?.toEpochMilli(),
            )
            return rows.firstOrNull { from(it, null).id == saved.id && valid(it.price) != null }
                ?.let { from(it, null) } ?: saved
        }
    }
}

/** One leg per matchup. Same-game odds require a book's correlated quote. */
class WatchlistEstimate(val picks: List<SavedPick>) {
    private val counted = picks.filter { it.eligible && !it.excluded }.groupBy { it.game }.values.map { group ->
        group.firstOrNull { it.chosen } ?: group.reduce { a, b -> if (b.covers(a)) b else a }
    }
    val ids = counted.mapTo(mutableSetOf()) { it.id }
    private val decimal = counted.fold(1.0) { product, p ->
        val price = requireNotNull(p.price)
        product * (1.0 + if (price > 0) price / 100.0 else -100.0 / price)
    }
    val odds = if (ids.isEmpty()) null else
        (if (decimal >= 2) (decimal - 1) * 100 else -100 / (decimal - 1)).coerceIn(-1e9, 1e9).roundToInt()
    val chance: String get() = when {
        decimal > 1000 -> "under 0.1%"
        1 / decimal > .99 -> "over 99%"
        else -> String.format(Locale.US, if (decimal > 10) "%.1f%%" else "%.0f%%", 100 / decimal)
    }
    fun profit(wager: Int) = wager * (decimal - 1)

    fun share(wager: Int) = buildString {
        appendLine("WagerProof Watchlist")
        val (legs, other) = picks.partition { it.id in ids }
        fun entry(p: SavedPick) {
            append(p.title)
            p.price?.let { append(" (${HomeFeedFormat.price(it)})") }
            appendLine()
            appendLine("   ${p.matchup} · ${p.sport} · ${p.timeLabel}")
        }
        legs.forEachIndexed { i, p -> append("${i + 1}. "); entry(p) }
        odds?.let {
            appendLine("${if (legs.size == 1) "Odds" else "Combined odds"} ${HomeFeedFormat.price(it)} (estimate)")
            appendLine("${money(wager.toDouble())} to win ${money(profit(wager))} · $chance implied chance")
        }
        if (other.isNotEmpty()) {
            appendLine(if (legs.isEmpty()) "Saved picks" else "Also saved, excluded from the estimate")
            other.forEach { append("• "); entry(it) }
        }
        append("Estimates use saved prices. Check current prices at your sportsbook.")
    }

    companion object {
        val stops = listOf(1,2,5,10,15,20,25,30,40,50,75,100,150,200,250,300,400,500,750,1000)
        fun money(amount: Double) = NumberFormat.getCurrencyInstance(Locale.US).apply {
            if (amount >= 1000 || amount % 1 == 0.0) maximumFractionDigits = 0
        }.format(amount)
    }
}

fun List<SavedPick>.choose(pick: SavedPick, include: Boolean) = map {
    when {
        it.game != pick.game -> it
        !include -> it.copy(excluded = true, chosen = false)
        it.id == pick.id -> it.copy(excluded = false, chosen = true)
        else -> it.copy(chosen = false)
    }
}
