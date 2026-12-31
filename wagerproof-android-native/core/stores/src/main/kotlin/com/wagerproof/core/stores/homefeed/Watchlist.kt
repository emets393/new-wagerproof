package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.ParlayLeg
import com.wagerproof.core.models.ParlaySport
import com.wagerproof.core.models.ParlayTicket
import com.wagerproof.core.stores.GamesStore
import kotlinx.serialization.Serializable
import java.text.NumberFormat
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt

@Serializable
data class SavedTeam(val name: String, val abbr: String, val logo: String? = null) {
    companion object {
        fun of(team: HomePick.Team) = SavedTeam(team.name, team.abbr, team.logoUrl)
    }
}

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
    /** Saved as one item. Leg prices are references, never a joint quote. Older saves lack this field. */
    val sameGame: SameGameTicket? = null,
    val periodMarket: String? = null,
    /** For the team badges. Saves made before this field have none. */
    val away: SavedTeam? = null,
    val home: SavedTeam? = null,
) {
    val id: String get() = sameGame?.id(game) ?: when (market) {
        "custom" -> "$game|custom|${HomeFeedFormat.fold(title)}"
        else -> listOfNotNull(game, market, playerMarket, side, line?.let { if (it == 0.0) "0.0" else it.toString() }).joinToString("|")
    }
    // Alternatives compete within a market and period, not across the entire game.
    val selectionGroup: String get() {
        if (market == "prop") return "$game|prop|${playerMarket?.lowercase() ?: id}"
        val period = when {
            Regex("""\b(1h|h1|1st half|first half)\b""").containsMatchIn(title.lowercase()) -> "half"
            Regex("""\b(f5|1st 5|first 5)\b""").containsMatchIn(title.lowercase()) -> "five"
            else -> "full"
        }
        val kind = when (periodMarket ?: market) {
            "moneyline", "spread" -> "result"
            "total" -> "total"
            else -> if (period == "full") "custom" else if (side in listOf("over", "under")) "total" else "result"
        }
        return "$game|$period|$kind"
    }

    val eligible get() = sameGame == null && valid(price) != null && side != "undecided"

    fun upcoming(now: Instant): Boolean = start?.let { it > now.toEpochMilli() }
        // A ticket without a verified start leaves the active list on game day.
        ?: HomeFeedFormat.dateKey(now).let { today -> if (sameGame == null) date >= today else date > today }

    val timeLabel: String get() = start?.let { stamp.format(Instant.ofEpochMilli(it)) }
        ?: if (sameGame == null) date else "$date · Time TBD"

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

        /**
         * Saves a matchup ticket intact, or returns null when it is unsafe to save.
         * [legs] come from [sameGameLegs]. "custom" and "undecided" also keep it out
         * of estimates in app versions that predate grouped tickets.
         */
        fun sameGame(
            sport: GamesStore.Sport, gameId: String, date: String, time: String?,
            away: String, home: String, legs: List<SameGameLeg>, book: String? = null, now: Instant = Instant.now(),
            awayTeam: SavedTeam? = null, homeTeam: SavedTeam? = null,
        ): SavedPick? {
            val ticket = SameGameTicket.of(gameId, legs, book) ?: return null
            if (away.isBlank() || home.isBlank() || away.equals(home, ignoreCase = true)) return null
            val start = HomeFeedFormat.instant(time)
            val day = start?.let(HomeFeedFormat::dateKey) ?: date.take(10)
            // Without a verified start, a ticket for today may already be live.
            if (HomeFeedFormat.day(day) == null || start == null && day == HomeFeedFormat.dateKey(now)) return null
            return SavedPick(
                HomeFeedStore.gameKey(sport, gameId), sport.label, "Same Game Parlay", "$away @ $home", "custom", "undecided",
                null, null, day, start?.toEpochMilli(), null, sameGame = ticket, away = awayTeam, home = homeTeam,
            )
        }

        /**
         * A side or line from a matchup page, under the same id the feed gives it. A
         * [qualifier] such as "1H" or "Team total" keeps its own words, so it never
         * merges with a full-game bet.
         */
        fun matchup(
            sport: GamesStore.Sport, gameId: String, date: String, time: String?, away: String, home: String,
            market: HomePick.Market, side: HomePick.Side, line: Double?, title: String, odds: Int?, qualifier: String? = null,
            awayTeam: SavedTeam? = null, homeTeam: SavedTeam? = null,
        ): SavedPick? {
            val moneyline = market == HomePick.Market.MONEYLINE
            val start = HomeFeedFormat.instant(time)
            val day = start?.let(HomeFeedFormat::dateKey) ?: date.take(10)
            if (gameId.isBlank() || side == HomePick.Side.UNDECIDED || HomeFeedFormat.day(day) == null ||
                market == HomePick.Market.PROP || !moneyline && line?.isFinite() != true) return null
            val price = valid(odds)
            return SavedPick(
                HomeFeedStore.gameKey(sport, gameId), sport.label, listOfNotNull(qualifier, title).joinToString(" "), "$away @ $home",
                if (qualifier == null) market.raw else "custom", side.raw, line.takeUnless { moneyline }, null,
                day, start?.toEpochMilli(), price, quotedAt = price?.let { System.currentTimeMillis() },
                periodMarket = market.raw.takeIf { qualifier == "1st Half" || qualifier == "1H" },
                away = awayTeam, home = homeTeam,
            )
        }

        /**
         * One side of a player's market. [game] is `HomeFeedStore.propGame`, which
         * supplies the slate's own game id so the same bet saves once from any screen.
         */
        fun playerProp(
            sport: GamesStore.Sport, gameId: String, matchup: String, date: String, time: String?, player: String,
            market: String, label: String, side: HomePick.Side, line: Double?, odds: Int?, game: HomeFeedBuilder.PropGame? = null,
        ): SavedPick? {
            val touchdown = market == "player_anytime_td"
            val start = game?.startsAt ?: HomeFeedFormat.instant(time)
            val day = game?.dateKey ?: start?.let(HomeFeedFormat::dateKey) ?: date.take(10)
            if (gameId.isBlank() || player.isBlank() || market.isBlank() || HomeFeedFormat.day(day) == null ||
                side != HomePick.Side.OVER && side != HomePick.Side.UNDER || !touchdown && line?.isFinite() != true) return null
            val over = side == HomePick.Side.OVER
            val direction = if (touchdown) (if (over) "Yes" else "No") else
                "${if (over) "Over" else "Under"} ${HomeFeedFormat.number(requireNotNull(line))}"
            val price = valid(odds)
            return SavedPick(
                game?.gameKey ?: HomeFeedStore.gameKey(sport, gameId), sport.label, "$player · $label $direction", game?.matchup ?: matchup,
                "prop", side.raw, line.takeUnless { touchdown }, "${HomeFeedFormat.fold(player)}|$market",
                day, start?.toEpochMilli(), price, quotedAt = price?.let { System.currentTimeMillis() },
                away = game?.away?.let(SavedTeam::of), home = game?.home?.let(SavedTeam::of),
            )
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
                away = SavedTeam.of(p.away), home = SavedTeam.of(p.home),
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
            val selection = HomeFeedFormat.periodTitle(p.pickSelection, p.period)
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
            val parsed = if (full) HomeFeedBuilder.parse(selection, type, away, home, sport) else null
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
                game, sport.label, selection, p.matchup, if (key != null) "prop" else parsed?.market?.raw ?: "custom",
                if (key != null) requireNotNull(propSide) else parsed?.side?.raw ?: "custom",
                if (key != null && !td) p.propLine else parsed?.line, key, row?.dateKey ?: p.gameDate.take(10),
                row?.startsAt?.toEpochMilli(), parsePrice(p.odds), quotedAt = HomeFeedFormat.instant(p.createdAt)?.toEpochMilli(),
                away = SavedTeam.of(away), home = SavedTeam.of(home),
            )
            return rows.firstOrNull { from(it, null).id == saved.id && valid(it.price) != null }
                ?.let { from(it, null) } ?: saved
        }
    }
}

/** One leg of a same-game ticket, with the price it showed when saved. */
@Serializable
data class SameGameLeg(
    val gameId: String,
    val market: String,
    /** away, home, over or under. */
    val side: String,
    val title: String,
    val odds: Int,
    val line: Double? = null,
    val playerId: String? = null,
) {
    internal val marketKey get() = market.trim().lowercase(Locale.US)
    internal val playerKey get() = playerId?.trim()?.lowercase(Locale.US).orEmpty()

    /**
     * The exact line counts, never the price or wording. Length prefixes let
     * source ids contain punctuation.
     */
    internal val identity: String get() =
        listOf(marketKey, playerKey, side, line?.let { if (it == 0.0) "0" else it.toString() }.orEmpty())
            .joinToString("") { "${it.length}:$it" }
}

/** Build with [of], which refuses duplicate, contradictory and incomplete legs. */
@Serializable
data class SameGameTicket(val legs: List<SameGameLeg>, val book: String? = null) {
    fun id(game: String): String = "$game|sgp|" + legs.map { it.identity }.sorted().joinToString("|")

    companion object {
        private val teams = setOf("away", "home")
        private val directions = setOf("over", "under")

        fun of(gameId: String, legs: List<SameGameLeg>, book: String? = null): SameGameTicket? {
            if (gameId.isBlank() || legs.size !in 2..4) return null
            // Opposite and alternate lines on one market for one subject are not distinct legs.
            if (legs.distinctBy { it.marketKey to it.playerKey }.size != legs.size) return null
            var backed: String? = null
            for (leg in legs) {
                if (leg.gameId != gameId || leg.title.isBlank() || leg.market.isBlank() ||
                    SavedPick.valid(leg.odds) == null || leg.line?.isFinite() == false) return null
                when (val key = leg.marketKey) {
                    "moneyline", "f5_moneyline", "spread", "f5_spread" -> {
                        if (leg.playerId != null || leg.side !in teams || (backed ?: leg.side) != leg.side ||
                            key.endsWith("moneyline") != (leg.line == null)) return null
                        backed = leg.side
                    }
                    "total", "f5_total" ->
                        if (leg.playerId != null || leg.side !in directions || (leg.line ?: 0.0) <= 0) return null
                    else ->
                        if (leg.playerKey.isEmpty() || leg.side !in directions ||
                            leg.line == null && key != "player_anytime_td") return null
                }
            }
            return SameGameTicket(legs, book?.takeIf { it.isNotBlank() })
        }
    }
}

/**
 * The displayed ticket's legs, or null when any leg cannot be stated exactly.
 * Lines and directions come from the engine, never from abbreviated labels.
 * [sourceId] is the engine's `gameKey`; [gameId] is the slate id the save uses.
 */
fun ParlayTicket.sameGameLegs(gameId: String, sourceId: String, awayCode: String, homeCode: String): List<SameGameLeg>? {
    val sport = sports.singleOrNull() ?: return null
    if (sourceId.isBlank()) return null
    return legs.map { leg ->
        if (leg.gameKey != sourceId || leg.sport != sport) return null
        if (leg.kind == ParlayLeg.Kind.PROP) {
            val player = leg.propPlayerId ?: return null
            val side = if (leg.propOver ?: return null) "over" else "under"
            return@map SameGameLeg(gameId, leg.marketKey, side, "${leg.subject} · ${leg.betText}", leg.odds, leg.propLine, player)
        }
        // NFL team legs are priced at assumed juice, so only MLB prices are real quotes.
        if (sport != ParlaySport.MLB) return null
        val prefix = if (leg.marketKey.startsWith("f5_")) "f5_" else ""
        val (market, side) = when (val key = leg.marketKey.removePrefix("f5_")) {
            "ml", "rl" -> (if (key == "ml") "moneyline" else "spread") to when {
                leg.backedTeamAbbr.equals(homeCode, ignoreCase = true) -> "home"
                leg.backedTeamAbbr.equals(awayCode, ignoreCase = true) -> "away"
                else -> return null
            }
            "ou" -> "total" to (leg.totalsSide ?: return null)
            else -> return null
        }
        SameGameLeg(gameId, prefix + market, side, leg.betText, leg.odds, leg.teamLine)
    }
}

/**
 * Selection is separate from pricing. Two counted picks from one game have no combined
 * price here, because only a sportsbook can price that correlation.
 * [quotedIds] are picks saved without a price that a sportsbook now quotes.
 */
class WatchlistEstimate(val picks: List<SavedPick>, quotedIds: Set<String> = emptySet()) {
    val selectable: Set<String> = picks.filter { it.eligible || it.id in quotedIds }.mapTo(mutableSetOf()) { it.id }
    private val counted = picks.filter { it.id in selectable && !it.excluded }.groupBy { it.selectionGroup }.values.map { group ->
        group.firstOrNull { it.chosen } ?: group.reduce { a, b -> if (b.covers(a)) b else a }
    }
    val ids = counted.mapTo(mutableSetOf()) { it.id }
    val sameGame = counted.distinctBy { it.game }.size < counted.size
    private val decimal: Double? = counted.mapNotNull { SavedPick.valid(it.price) }
        .takeIf { !sameGame && it.isNotEmpty() && it.size == counted.size }
        ?.fold(1.0) { product, price -> product * (1.0 + if (price > 0) price / 100.0 else -100.0 / price) }
    val odds: Int? = decimal?.let { (if (it >= 2) (it - 1) * 100 else -100 / (it - 1)).coerceIn(-1e9, 1e9).roundToInt() }
    val chance: String get() = when {
        decimal == null -> "—"
        decimal > 1000 -> "under 0.1%"
        1 / decimal > .99 -> "over 99%"
        else -> String.format(Locale.US, if (decimal > 10) "%.1f%%" else "%.0f%%", 100 / decimal)
    }
    fun profit(wager: Int): Double? = decimal?.let { wager * (it - 1) }

    /** [lineChanges] is each pick's current line at the chosen book, where it differs from the saved one. */
    fun share(wager: Int, priceSource: String = "saved prices", lineChanges: Map<String, String> = emptyMap()) = buildString {
        appendLine("WagerProof Watchlist")
        val (legs, other) = picks.partition { it.id in ids }
        fun entry(p: SavedPick) {
            append(p.title)
            lineChanges[p.id]?.let { append(" → now $it") }
            p.price?.let { append(" (${HomeFeedFormat.price(it)})") }
            appendLine()
            appendLine("   ${p.matchup} · ${p.sport} · ${p.timeLabel}")
            p.sameGame?.let { ticket ->
                ticket.legs.forEach { appendLine("   • ${it.title} (${HomeFeedFormat.price(it.odds)})") }
                appendLine("   Individual prices${ticket.book?.let { " at $it" }.orEmpty()}. No combined quote.")
            }
        }
        if (legs.isNotEmpty()) appendLine()
        legs.forEachIndexed { i, p -> append("${i + 1}. "); entry(p) }
        val profit = profit(wager)
        if (odds != null && profit != null) {
            appendLine()
            appendLine("${if (legs.size == 1) "Odds" else "Combined odds"}: ${HomeFeedFormat.price(odds)} (estimate)")
            appendLine("${money(wager.toDouble())} to win ${money(profit)}")
            appendLine("Implied chance: $chance")
        } else if (legs.isNotEmpty()) {
            appendLine()
            appendLine("Check the sportsbook for eligibility and combined odds.")
        }
        if (other.isNotEmpty()) {
            appendLine()
            appendLine(if (legs.isEmpty()) "Saved picks:" else if (odds == null) "Also saved:" else "Also saved, not in these odds:")
            other.forEach { append("• "); entry(it) }
        }
        if (legs.isEmpty()) append("\nCheck current prices at your sportsbook.")
        else if (odds != null) append("\nWorked out from $priceSource. Not a sportsbook quote or a prediction. Check current prices at your sportsbook.")
    }.trimEnd()

    companion object {
        val stops = listOf(1,2,5,10,15,20,25,30,40,50,75,100,150,200,250,300,400,500,750,1000)
        fun money(amount: Double) = NumberFormat.getCurrencyInstance(Locale.US).apply {
            if (amount >= 1000 || amount % 1 == 0.0) maximumFractionDigits = 0
        }.format(amount)
    }
}

fun List<SavedPick>.choose(pick: SavedPick, include: Boolean) = map {
    when {
        it.selectionGroup != pick.selectionGroup || it.sameGame != null -> it
        !include -> it.copy(excluded = true, chosen = false)
        it.id == pick.id -> it.copy(excluded = false, chosen = true)
        else -> it.copy(chosen = false)
    }
}
