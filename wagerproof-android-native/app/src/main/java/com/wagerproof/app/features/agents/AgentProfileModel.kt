package com.wagerproof.app.features.agents

import androidx.compose.ui.graphics.Color
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.stores.AgentDetailStore
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToLong

/**
 * Game dates follow the snapshot's Eastern cutoff. Run times and the day
 * headings above those times use the viewer's calendar together.
 */
internal class AgentDay(private val zone: ZoneId, private val now: () -> Instant = Instant::now) {
    private val todayDate: LocalDate get() = now().atZone(zone).toLocalDate()
    val today: String get() = todayDate.toString()

    fun key(instant: Instant): String = instant.atZone(zone).toLocalDate().toString()
    fun key(daysAgo: Int): String = todayDate.minusDays(daysAgo.toLong()).toString()
    fun date(key: String): LocalDate? = runCatching { LocalDate.parse(key.take(10)) }.getOrNull()

    /** "Today", "Yesterday", "Tomorrow", then "Sun, Dec 20". */
    fun label(key: String): String {
        val date = date(key) ?: return key
        val today = todayDate
        return when (date) {
            today -> "Today"
            today.minusDays(1) -> "Yesterday"
            today.plusDays(1) -> "Tomorrow"
            else -> date.format(if (date.year == today.year) weekday else weekdayYear)
        }
    }

    fun short(key: String): String = date(key)?.format(monthDay) ?: key

    /** The year is only worth showing on an older date. */
    fun dated(key: String): String {
        val date = date(key) ?: return key
        return date.format(if (date.year == todayDate.year) monthDay else monthDayYear)
    }

    companion object {
        val slate = AgentDay(ZoneId.of("America/New_York"))
        /** Read each time, so a changed phone time zone is picked up. */
        val local: AgentDay get() = AgentDay(ZoneId.systemDefault())

        private val weekday = DateTimeFormatter.ofPattern("EEE, MMM d", Locale.US)
        private val weekdayYear = DateTimeFormatter.ofPattern("EEE, MMM d, yyyy", Locale.US)
        private val monthDay = DateTimeFormatter.ofPattern("MMM d", Locale.US)
        private val monthDayYear = DateTimeFormatter.ofPattern("MMM d, yyyy", Locale.US)
        private val fraction = Regex("\\.\\d+")
        private val shortOffset = Regex("([+-]\\d{2})$")

        /** Postgres sends zero to six fractional digits, and sometimes "+00" for the zone. */
        fun instant(raw: String?): Instant? {
            if (raw.isNullOrBlank()) return null
            val whole = raw.trim().replace(fraction, "").replaceFirst(' ', 'T')
            val text = if ('T' in whole) whole.replace(shortOffset, "$1:00") else return null
            return runCatching { OffsetDateTime.parse(text).toInstant() }.getOrNull()
        }
    }
}

/** Record and units for any set of tickets. A parlay counts once. */
internal class AgentTally(items: List<AgentBetItem>) {
    var wins = 0; private set
    var losses = 0; private set
    var pushes = 0; private set
    var pending = 0; private set
    var net = 0.0; private set
    /** Stakes on won and lost tickets. A push returns its stake. */
    var risked = 0.0; private set

    init {
        for (item in items) {
            when (item.result) {
                AgentPick.PickResultStatus.WON -> { wins++; risked += item.units }
                AgentPick.PickResultStatus.LOST -> { losses++; risked += item.units }
                AgentPick.PickResultStatus.PUSH -> pushes++
                AgentPick.PickResultStatus.PENDING -> pending++
            }
            net += item.netUnitsContribution
        }
    }

    val graded: Int get() = wins + losses + pushes
    val record: String get() = "$wins–$losses" + if (pushes > 0) "–$pushes" else ""
    val winShare: Double? get() = if (wins + losses > 0) wins.toDouble() / (wins + losses) else null

    companion object {
        fun units(value: Double): String {
            val hundredths = if (value.isFinite()) (value * 100).roundToLong() else 0L
            if (hundredths == 0L) return "0.00u"
            return (if (hundredths > 0) "+" else "−") + String.format(Locale.US, "%.2fu", abs(hundredths) / 100.0)
        }

        fun tint(value: Double): Color = when {
            value > 0 -> AppColors.appWin
            value < 0 -> AppColors.appLoss
            else -> AppColors.appTextPrimary
        }

        /**
         * Every loaded ticket once. The snapshot's copies go first because it
         * refreshes more often than the full history.
         */
        fun items(store: AgentDetailStore): List<AgentBetItem> {
            val picks = store.todaysPicks + store.performancePicks + store.pickHistory
            val parlays = store.todaysParlays + store.weeklyParlays + store.performanceParlays + store.parlayHistory
            return unique(
                picks.map { AgentBetItem.Pick(it) } + parlays.map { AgentBetItem.Parlay(it) },
                store.locallyDeletedItemIds,
            )
        }

        fun unique(items: List<AgentBetItem>, deleted: Set<String> = emptySet()): List<AgentBetItem> {
            val seen = HashSet<String>()
            return items.filter { it.id !in deleted && seen.add(it.id) }
        }

        val chronological = compareBy<AgentBetItem>({ it.gameDate }, { it.createdAt }, { it.id })
    }
}

/** Market groups for feed marks and the Performance breakdown. */
internal enum class AgentMarket(val label: String, private val unit: String?) {
    Spread("Spread", "spread"), Moneyline("Moneyline", "moneyline"), Total("Total", "total"),
    TeamTotal("Team total", "team total"), Prop("Player props", "player prop"),
    Parlay("Parlays", null), Other("Other", "other pick");

    companion object {
        fun of(pick: AgentPick): AgentMarket {
            val bet = pick.betType.lowercase().replace('_', ' ')
            return when {
                pick.propMarket != null || "prop" in bet -> Prop
                "moneyline" in bet || bet == "ml" -> Moneyline
                "spread" in bet || "run line" in bet || "runline" in bet -> Spread
                "team total" in bet -> TeamTotal
                "total" in bet || "over" in bet || "under" in bet -> Total
                else -> Other
            }
        }

        fun of(item: AgentBetItem): AgentMarket = when (item) {
            is AgentBetItem.Pick -> of(item.pick)
            is AgentBetItem.Parlay -> Parlay
        }

        /** "1 spread, 2 totals". Null when there are no straight picks. */
        fun breakdown(items: List<AgentBetItem>): String? {
            val counts = items.groupingBy(::of).eachCount()
            return entries.mapNotNull { market -> market.unit?.let { plural(counts[market] ?: 0, it) } }
                .takeIf { it.isNotEmpty() }?.joinToString(", ")
        }
    }
}

internal fun plural(count: Int, one: String, many: String = "${one}s"): String? =
    if (count <= 0) null else "$count ${if (count == 1) one else many}"

/** One of the six days before today, in Eastern slate dates. */
internal data class AgentPastDay(val key: String, val items: List<AgentBetItem>) {
    val summary: String?
        get() {
            val tally = AgentTally(items)
            return if (items.isEmpty()) "No picks" else if (tally.graded == 0) "${tally.pending} pending" else null
        }
}

internal fun agentPastDays(
    items: List<AgentBetItem>,
    live: Set<String>,
    createdAt: String?,
    day: AgentDay = AgentDay.slate,
): List<AgentPastDay> {
    val byDay = items.filter { it.id !in live }.groupBy { it.gameDate }
    // An agent has no quiet days before it existed.
    val created = AgentDay.instant(createdAt)?.let(day::key)
    return (1..6).mapNotNull { offset ->
        val key = day.key(daysAgo = offset)
        val rows = byDay[key].orEmpty().sortedWith(AgentTally.chronological)
        if (rows.isEmpty() && created != null && key < created) null else AgentPastDay(key, rows)
    }
}

/** Record and units over the whole week. Tickets for a later day are left out. */
internal fun agentWeekTally(live: List<AgentBetItem>, past: List<AgentPastDay>, today: String): AgentTally =
    AgentTally(past.flatMap { it.items } + live.filter { it.gameDate <= today })

/** The date a row names, when it differs from the day it sits under. */
internal fun ticketDate(item: AgentBetItem, day: String?, showDates: Boolean, slate: AgentDay = AgentDay.slate): String? {
    if (item.gameDate.isEmpty() || !(showDates || (day != null && day != item.gameDate))) return null
    val label = slate.label(item.gameDate)
    return if (!showDates && item is AgentBetItem.Parlay && item.parlay.isWeekly) "Through $label" else label
}
