package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.stores.GamesStore
import java.text.Normalizer
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.round

/**
 * One row in the Home feed. Every field comes from a loaded slate or from one of
 * the signed-in user's own agent picks. A missing number stays null and the row
 * simply shows less; nothing here is ever filled with a placeholder.
 *
 * Port of iOS `HomePick`. Keep the two in step.
 */
data class HomePick(
    val id: String,
    val sport: GamesStore.Sport,
    /**
     * Join key `avatar_picks.game_id` uses. Always a game on the loaded slate, so
     * every row has a matchup page to open.
     */
    val gameId: String,
    val away: Team,
    val home: Team,
    val market: Market,
    val side: Side,
    val line: Double?,
    val title: String,
    val price: Int?,
    val startsAt: Instant?,
    /** `yyyy-MM-dd` in Eastern Time. */
    val dateKey: String,
    val timeLabel: String,
    /** 0..1. How far the pick sits from the market, on that market's own scale. */
    val strength: Double,
    val reasons: List<Reason>,
    val agents: List<AgentRef> = emptyList(),
    val prop: Prop? = null,
) {
    enum class Kind { GAME, PROP }
    enum class Market(val raw: String) { SPREAD("spread"), MONEYLINE("moneyline"), TOTAL("total"), PROP("prop") }
    enum class Side(val raw: String) {
        AWAY("away"), HOME("home"), OVER("over"), UNDER("under"),

        /**
         * A posted prop whose record leans neither way. It is there to browse, so
         * the row names the line and claims no side.
         */
        UNDECIDED("undecided"),
    }
    data class Team(val name: String, val abbr: String, val logoUrl: String? = null)

    /** A short fact: [highlight] is the green figure, [detail] is what it is measured against. */
    data class Reason(val highlight: String, val detail: String) {
        val spoken: String get() = "$highlight, $detail"
    }

    /** One of the user's own agents that made exactly this pick. */
    data class AgentRef(val id: String, val name: String, val color: String, val spriteIndex: Int,
        val confidence: Int? = null, val rationale: String? = null,
        val insights: List<AgentInsight> = emptyList(), val streak: Int = 0,
        /** The user's other agents on the exact opposite side of this market. */
        val opponents: List<Peer> = emptyList(),
        internal val factors: List<String> = emptyList(), internal val explanation: String = "",
    ) {
        val peer: Peer get() = Peer(id, name, color, spriteIndex)
    }

    data class Peer(val id: String, val name: String, val color: String, val spriteIndex: Int)

    data class Prop(
        val playerId: String,
        val playerName: String,
        val marketKey: String,
        val marketLabel: String,
        /** Row id on the NBA board, which has no per-player page to look up. */
        val sourceRowId: String? = null,
        /** The board published a signal on this market. */
        val hasSignal: Boolean = false,
        val team: Team? = null,
        val headshotUrl: String? = null,
    )

    val kind: Kind get() = if (prop == null) Kind.GAME else Kind.PROP
    /** A full-strength game signal is distinct from a perfect prop hit rate. */
    val hasMassiveSignal: Boolean get() = prop == null && strength >= 1.0
    val matchup: String get() = "${away.abbr} @ ${home.abbr}"
    val gameKey: String get() = HomeFeedStore.gameKey(sport, gameId)

    val accessibilityText: String
        get() = buildList {
            add(title)
            price?.let { add("odds ${HomeFeedFormat.price(it)}") }
            add("${away.name} at ${home.name}")
            if (timeLabel.isNotEmpty()) add(timeLabel)
            reasons.forEach { add(it.spoken) }
            if (hasMassiveSignal && agents.isNotEmpty()) add("Full-strength model signal")
            if (agents.isNotEmpty()) add("Picked by ${agents.joinToString { it.name }}")
        }.joinToString(". ")

    /** Adds a fact only while there is room. Never displaces an existing one. */
    internal fun withReason(reason: Reason): HomePick =
        if (reasons.size >= MAX_REASONS || reason in reasons) this else copy(reasons = reasons + reason)

    companion object {
        const val MAX_REASONS = 4
    }
}

/**
 * Everything the user can narrow the feed by. One value drives both the Picks
 * list and the Matchups list so a pill means the same thing in either view.
 */
data class HomeFeedFilter(
    val kind: HomePick.Kind? = null,
    val sport: GamesStore.Sport? = null,
    val market: MarketFilter? = null,
    /** 0 = any, 1 = picked by one of my agents, 2 = two or more agree. */
    val minimumAgents: Int = 0,
    /** Only props the board published a signal for. */
    val signalsOnly: Boolean = false,
    val query: String = "",
    val sort: Sort = Sort.FOR_YOU,
) {
    enum class Sort(val label: String) {
        FOR_YOU("For you"), MOST_AGENTS("Most agents first"), STARTING_SOON("Starting soon")
    }

    /** A market pill. Props are keyed by the board's own market key. */
    sealed interface MarketFilter {
        data class Game(val market: HomePick.Market) : MarketFilter
        data class Prop(val key: String) : MarketFilter
    }

    val normalizedQuery: String get() = HomeFeedFormat.fold(query)
    val hasPill: Boolean get() = kind != null || sport != null || market != null || minimumAgents > 0 || signalsOnly
    val isNarrowed: Boolean get() = hasPill || normalizedQuery.isNotEmpty()

    /** True when something other than the league or the search text is set. */
    val needsMatchingPick: Boolean get() = kind != null || market != null || minimumAgents > 0 || signalsOnly

    /**
     * True when the list should include every posted prop, not only the ones with a
     * clear lean: while browsing props, or searching for a player.
     */
    val browsesProps: Boolean
        get() = kind != HomePick.Kind.GAME && minimumAgents == 0 && market !is MarketFilter.Game &&
            (kind == HomePick.Kind.PROP || market != null || signalsOnly || normalizedQuery.isNotEmpty())

    internal val propMarketKey: String? get() = (market as? MarketFilter.Prop)?.key

    /**
     * Pill taps. Tapping an active pill turns it off, and filters that only make
     * sense for the other kind go with it.
     */
    fun toggled(new: HomePick.Kind): HomeFeedFilter {
        val next = new.takeIf { kind != new }
        return copy(kind = next, market = null, signalsOnly = signalsOnly && next == HomePick.Kind.PROP)
    }

    fun toggled(new: MarketFilter): HomeFeedFilter {
        val next = new.takeIf { market != new }
        return if (new is MarketFilter.Prop) copy(market = next, kind = HomePick.Kind.PROP)
        else copy(market = next, kind = next?.let { HomePick.Kind.GAME }, signalsOnly = false)
    }

    fun accepts(pick: HomePick): Boolean {
        if (kind != null && pick.kind != kind) return false
        if (sport != null && pick.sport != sport) return false
        if (pick.agents.size < minimumAgents) return false
        if (signalsOnly && pick.prop?.hasSignal != true) return false
        when (market) {
            is MarketFilter.Game -> if (pick.kind != HomePick.Kind.GAME || pick.market != market.market) return false
            is MarketFilter.Prop -> if (pick.prop?.marketKey != market.key) return false
            null -> Unit
        }
        val needle = normalizedQuery
        return needle.isEmpty() || needle in HomeFeedFormat.fold(haystack(pick))
    }

    private fun haystack(pick: HomePick): String = (
        listOf(
            pick.title, pick.away.name, pick.away.abbr, pick.home.name, pick.home.abbr, pick.sport.label,
            pick.prop?.playerName, pick.prop?.marketLabel,
        ) + pick.agents.map { it.name }
        ).filterNotNull().joinToString(" ")
}

/**
 * What a link to player props asks for: `wagerproof://props`, a WagerBot prop card,
 * or any other former route to the props page. All of them land on Home with Props
 * selected, narrowed by whatever the link names.
 */
data class HomePropsLink(
    val sport: String? = null,
    val player: String? = null,
    val market: String? = null,
    /** WagerBot's id for a prop. It carries the board's player id and market. */
    val propId: String? = null,
) {
    companion object {
        fun of(sport: String? = null, player: String? = null, market: String? = null, propId: String? = null): HomePropsLink {
            fun clean(text: String?) = text?.trim()?.takeIf { it.isNotEmpty() }
            return HomePropsLink(clean(sport)?.lowercase(), clean(player), clean(market), clean(propId))
        }
    }
}

object HomeFeedRanking {
    /**
     * "For you" is a sum of three visible facts, so the order can be explained:
     * up to 45 points for the user's own agents (15 each), up to 40 for how far
     * the pick is from the market, and up to 20 for how soon the game starts.
     */
    fun score(pick: HomePick, now: Instant): Double =
        min(pick.agents.size, 3) * 15.0 + pick.strength * 40 + startScore(pick, now)

    internal fun startScore(pick: HomePick, now: Instant): Double {
        val start = pick.startsAt ?: return if (pick.dateKey == HomeFeedFormat.dateKey(now)) 14.0 else 0.0
        val hours = (start.epochSecond - now.epochSecond) / 3600.0
        return when {
            hours <= 6 -> 20.0
            hours <= 24 -> 14.0
            hours <= 48 -> 7.0
            else -> 0.0
        }
    }

    /**
     * Points taken off each further pick from a game already listed above, so
     * one busy game cannot fill the first screen. It reorders; it never hides.
     */
    internal const val REPEATED_GAME_PENALTY = 12.0

    fun sorted(picks: List<HomePick>, sort: HomeFeedFilter.Sort, now: Instant): List<HomePick> {
        val scores = picks.associate { it.id to score(it, now) }
        val byScore = compareByDescending<HomePick> { scores.getValue(it.id) }.thenBy { startKey(it) }.thenBy { it.id }
        val base = when (sort) {
            HomeFeedFilter.Sort.FOR_YOU -> picks.sortedWith(byScore)
            HomeFeedFilter.Sort.MOST_AGENTS -> picks.sortedWith(compareByDescending<HomePick> { it.agents.size }.then(byScore))
            HomeFeedFilter.Sort.STARTING_SOON -> picks.sortedWith(compareBy<HomePick> { startKey(it) }.then(byScore))
        }
        if (sort != HomeFeedFilter.Sort.FOR_YOU) return base
        val seen = HashMap<String, Int>()
        return base.map { pick ->
            val earlier = seen[pick.gameKey] ?: 0
            seen[pick.gameKey] = earlier + 1
            pick to scores.getValue(pick.id) - earlier * REPEATED_GAME_PENALTY
        }.sortedByDescending { it.second }.map { it.first } // stable: ties keep the order above
    }

    private fun startKey(pick: HomePick): Instant =
        pick.startsAt ?: HomeFeedFormat.day(pick.dateKey)?.atStartOfDay(HomeFeedFormat.EASTERN)?.toInstant() ?: Instant.MAX
}

object HomeFeedFormat {
    private val FIRST_HALF = Regex("""\b(1h|h1|first half|1st half)\b""", RegexOption.IGNORE_CASE)

    /** Keep an agent's structured half in both the displayed selection and its Watchlist identity. */
    fun periodTitle(title: String, period: String?): String =
        if (period?.lowercase() !in setOf("1h", "h1") || FIRST_HALF.containsMatchIn(title)) title else "$title 1H"

    /** True when a manual or an autopilot review finished on this Eastern date. */
    fun checked(agent: com.wagerproof.core.models.Agent, day: String): Boolean =
        listOfNotNull(instant(agent.lastGeneratedAt), instant(agent.lastAutoGeneratedAt)).maxOrNull()?.let(::dateKey) == day

    val EASTERN: ZoneId = ZoneId.of("America/New_York")
    private val TIME = DateTimeFormatter.ofPattern("h:mm a", Locale.US)
    private val WEEKDAY = DateTimeFormatter.ofPattern("EEE, MMM d", Locale.US)
    private val MARKS = Regex("\\p{Mn}+")

    fun price(value: Int): String = if (value > 0) "+$value" else "−${abs(value)}"

    /** `-3.5` → `−3.5`, `3` → `+3`, `0` → `PK`. */
    fun spread(value: Double): String = if (value == 0.0) "PK" else (if (value > 0) "+" else "−") + number(abs(value))

    fun number(value: Double): String {
        val rounded = round(value * 10) / 10
        return if (rounded == round(rounded)) rounded.toLong().toString() else String.format(Locale.US, "%.1f", rounded)
    }

    fun percent(value: Double): String = "${round(value * 100).toInt()}%"

    fun fold(text: String): String =
        Normalizer.normalize(text, Normalizer.Form.NFD).replace(MARKS, "").lowercase(Locale.US).trim()

    fun dateKey(instant: Instant): String = instant.atZone(EASTERN).toLocalDate().toString()

    fun day(key: String): LocalDate? = runCatching { LocalDate.parse(key) }.getOrNull()

    /**
     * An exact start time. Strings without a zone return null, because guessing
     * one could mark a game as started when it has not.
     */
    fun instant(raw: String?): Instant? {
        if (raw.isNullOrBlank()) return null
        return runCatching { OffsetDateTime.parse(raw.trim().replaceFirst(' ', 'T')).toInstant() }.getOrNull()
    }

    fun timeLabel(start: Instant, now: Instant): String {
        val local = start.atZone(EASTERN)
        val time = "${TIME.format(local)} ET"
        return if (dateKey(start) == dateKey(now)) time else "${WEEKDAY.format(local)} $time"
    }

    fun dayLabel(key: String, now: Instant): String =
        if (key == dateKey(now)) "Today" else day(key)?.let(WEEKDAY::format).orEmpty()
}
