package com.wagerproof.core.models

import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * One ticket reduced to what grading needs. A parlay is one ticket with one
 * stake, never one per leg. LOCKSTEP with iOS `AgentGrade.swift`.
 */
data class AgentGradeTicket(
    val result: AgentPick.PickResultStatus,
    /** Units risked. */
    val stake: Double,
    /** `yyyy-MM-dd` game or target date. */
    val day: String,
    /**
     * Profit per unit on a win. Uses the same fallbacks as
     * [AgentBetItem.netUnitsContribution], so net units agree across the app.
     */
    val payout: Double,
    /** False when the payout is a fallback or the odds aren't valid American odds. */
    val isPriced: Boolean,
) {
    companion object {
        fun pick(result: AgentPick.PickResultStatus, stake: Double, odds: String?, day: String): AgentGradeTicket =
            quoted(result, stake, odds, day, fallback = 100.0 / 110.0)

        /**
         * [settledDecimal] is the grader's price after pushed legs drop out. It
         * is only above 1 on a won ticket.
         */
        fun parlay(
            result: AgentPick.PickResultStatus,
            stake: Double,
            combinedOdds: String?,
            settledDecimal: Double?,
            day: String,
        ): AgentGradeTicket =
            if (result == AgentPick.PickResultStatus.WON && settledDecimal != null &&
                settledDecimal.isFinite() && settledDecimal > 1
            ) {
                AgentGradeTicket(result, stake, day, payout = settledDecimal - 1, isPriced = true)
            } else {
                quoted(result, stake, combinedOdds, day, fallback = 1.0)
            }

        fun of(item: AgentBetItem): AgentGradeTicket = when (item) {
            is AgentBetItem.Pick -> pick(item.pick.result, item.pick.units, item.pick.odds, item.gameDate)
            is AgentBetItem.Parlay -> parlay(
                item.parlay.result, item.parlay.units, item.parlay.combinedOdds,
                item.parlay.settledDecimalOdds, item.gameDate,
            )
        }

        private fun quoted(
            result: AgentPick.PickResultStatus,
            stake: Double,
            odds: String?,
            day: String,
            fallback: Double,
        ): AgentGradeTicket {
            val multiplier = AgentBetItem.americanWinMultiplier(odds)
            // American odds are never between -100 and +100.
            val isAmerican = UnitsCalculation.parseOdds(odds)?.let { it !in -99..99 } ?: false
            return AgentGradeTicket(result, stake, day, payout = multiplier ?: fallback, isPriced = multiplier != null && isAmerican)
        }
    }
}

/**
 * Totals over an agent's tickets. The performance cache has net units but no
 * units risked and no odds, so ROI has to come from the tickets.
 */
class AgentGradeLedger(tickets: Iterable<AgentGradeTicket> = emptyList()) {
    var wins = 0; private set
    var losses = 0; private set
    var pushes = 0; private set
    var pending = 0; private set
    var net = 0.0; private set

    /** Stakes on won and lost tickets. A push returns its stake. */
    var risked = 0.0; private set
    var bestWin = 0.0; private set
    var lastResultDay: String? = null; private set

    // Decided tickets with a stake and a real price.
    private var priced = 0
    private var pricedWins = 0
    private var breakEvenSum = 0.0
    private var stakeSum = 0.0
    private var varianceSum = 0.0

    init {
        tickets.forEach(::add)
    }

    private fun add(ticket: AgentGradeTicket) {
        when (ticket.result) {
            AgentPick.PickResultStatus.PENDING -> { pending += 1; return }
            AgentPick.PickResultStatus.PUSH -> pushes += 1
            AgentPick.PickResultStatus.WON -> wins += 1
            AgentPick.PickResultStatus.LOST -> losses += 1
        }
        val day = ticket.day.take(10)
        if (day.length == 10) lastResultDay = maxOf(lastResultDay ?: day, day)
        if (ticket.result == AgentPick.PickResultStatus.PUSH || !ticket.stake.isFinite() || ticket.stake <= 0) return

        val won = ticket.result == AgentPick.PickResultStatus.WON
        val profit = if (won) ticket.stake * ticket.payout else -ticket.stake
        net += profit
        risked += ticket.stake
        bestWin = max(bestWin, profit)

        if (!ticket.isPriced) return
        priced += 1
        if (won) pricedWins += 1
        breakEvenSum += 1 / (1 + ticket.payout)
        stakeSum += ticket.stake
        // A fair bet paying b per unit has variance b. Longshots are noisier than
        // a -110 bet, so they count for less. Favorites never count for more.
        varianceSum += ticket.stake * ticket.stake * max(1.0, ticket.payout / AgentGrade.STANDARD_PAYOUT)
    }

    val decided: Int get() = wins + losses
    val settled: Int get() = decided + pushes
    val winRate: Double? get() = if (decided > 0) wins.toDouble() / decided else null

    /** Stake-weighted return on investment, as a fraction. */
    val roi: Double? get() = if (risked > 0) net / risked else null

    /** Average win rate this agent's prices require. */
    val breakEven: Double? get() = if (priced > 0) breakEvenSum / priced else null
    val pricedShare: Double get() = if (decided > 0) priced.toDouble() / decided else 0.0

    /**
     * The win rate this edge would be at -110. 60% on -200 favorites is worth
     * about 46%. 38% on +200 underdogs is worth about 57%.
     */
    val adjustedWinRate: Double?
        get() = breakEven?.let { pricedWins.toDouble() / priced - it + AgentGrade.STANDARD_BREAK_EVEN }

    /**
     * How many equal -110 bets carry the same evidence. Uneven stakes and long
     * odds both bring it below the number of decided tickets.
     */
    val effectiveSample: Double get() = if (varianceSum > 0) stakeSum * stakeSum / varianceSum else 0.0
}

/**
 * A letter for an agent's settled record. The iOS `docs/agent-grades.md` has the
 * reasoning behind each constant. It describes past results, not future ones.
 */
data class AgentGrade(
    val score: Int,
    val letter: Letter,
    val ledger: AgentGradeLedger,
    val returnPoints: Double,
    val unitPoints: Double,
    val winPoints: Double,
    /** 0–1. How much of the raw score counts. */
    val confidence: Double,
    val cap: Cap?,
    /** The newest result is more than [STALE_AFTER_DAYS] old. */
    val isStale: Boolean,
) {
    enum class Letter(val raw: String, val minimumScore: Int) {
        A_PLUS("A+", 97), A("A", 93), A_MINUS("A-", 90),
        B_PLUS("B+", 87), B("B", 83), B_MINUS("B-", 80),
        C_PLUS("C+", 77), C("C", 73), C_MINUS("C-", 70),
        D_PLUS("D+", 67), D("D", 63), D_MINUS("D-", 60),
        F("F", 0);

        /** With a real minus sign, which lines up better than a hyphen. */
        val display: String get() = raw.replace("-", "−")

        /** Screen readers skip a trailing "-", so say it. */
        val spoken: String get() = raw.replace("+", " plus").replace("-", " minus")

        companion object {
            fun of(score: Int): Letter = entries.firstOrNull { score >= it.minimumScore } ?: F
        }
    }

    enum class Cap {
        /** Net units are below zero. */
        LOSING,

        /** Without its best win, the agent has no profit. */
        ONE_TICKET,
    }

    val explanation: String
        get() {
            val rate = percent(ledger.winRate ?: 0.0)
            val needed = percent(ledger.breakEven ?: STANDARD_BREAK_EVEN)
            val risked = String.format(Locale.US, "%.1f", ledger.risked)
            val text = "${units(ledger.net)} on ${risked}u risked, a ${signed(ledger.roi ?: 0.0)} return. " +
                "Wins $rate and needs $needed at its odds."
            return note?.let { "$text $it" } ?: text
        }

    /** The most important limit on this score, if there is one. */
    val note: String?
        get() = when {
            cap == Cap.LOSING -> "Capped at C− because it has lost units."
            cap == Cap.ONE_TICKET -> "Capped at C+ because one win accounts for all the profit."
            isStale -> "No results in the last $STALE_AFTER_DAYS days."
            confidence < 0.995 -> "Held closer to C− until there are more results."
            else -> null
        }

    companion object {
        const val STANDARD_PAYOUT = 100.0 / 110.0
        const val STANDARD_BREAK_EVEN = 110.0 / 210.0

        /** The app's platform statistics use the same floor. */
        const val MINIMUM_DECIDED = 20

        /** Equal -110 bets needed before the score counts in full. */
        const val FULL_SAMPLE = 100.0
        const val MINIMUM_PRICED_SHARE = 0.9
        const val STALE_AFTER_DAYS = 60
        private const val NEUTRAL = 70.0
        private const val LOSING_CAP = 72.0
        private const val ONE_TICKET_CAP = 79.0

        /**
         * Points for a return in percent. At -110, winning 55% returns +5% and
         * winning half returns -4.5%.
         */
        private val curve = listOf(
            -25.0 to 0.0, -10.0 to 50.0, -4.5 to 65.0, 0.0 to 75.0, 5.0 to 90.0, 12.0 to 100.0,
        )

        internal fun of(ledger: AgentGradeLedger, now: Long): AgentGrade? {
            val roi = ledger.roi ?: return null
            val adjusted = ledger.adjustedWinRate ?: return null
            val returnPoints = points(roi * 100)
            // Net units use the same scale: +5u earns what a +5% return earns.
            val unitPoints = points(ledger.net)
            val winPoints = points((adjusted * (1 + STANDARD_PAYOUT) - 1) * 100)
            val confidence = min(1.0, sqrt(ledger.effectiveSample / FULL_SAMPLE))

            val raw = 0.45 * returnPoints + 0.25 * unitPoints + 0.30 * winPoints
            val weighted = NEUTRAL + (raw - NEUTRAL) * confidence
            // Ignore floating-point dust around break-even.
            val limit = when {
                ledger.net < -0.005 -> Cap.LOSING to LOSING_CAP
                ledger.net > 0.005 && ledger.net - ledger.bestWin <= 0.005 -> Cap.ONE_TICKET to ONE_TICKET_CAP
                else -> null
            }
            val score = halfAwayFromZero(min(weighted, limit?.second ?: 100.0)).toInt()
            return AgentGrade(
                score = score,
                letter = Letter.of(score),
                ledger = ledger,
                returnPoints = returnPoints,
                unitPoints = unitPoints,
                winPoints = winPoints,
                confidence = confidence,
                cap = limit?.takeIf { weighted > it.second }?.first,
                isStale = (daysSince(ledger.lastResultDay, now) ?: 0) > STALE_AFTER_DAYS,
            )
        }

        internal fun points(value: Double): Double {
            // Not `value <= first`, so NaN also ends up at zero.
            if (!(value > curve.first().first)) return 0.0
            for ((low, high) in curve.zipWithNext()) {
                if (value <= high.first) {
                    return low.second + (value - low.first) / (high.first - low.first) * (high.second - low.second)
                }
            }
            return curve.last().second
        }

        fun units(value: Double): String {
            val rounded = halfAwayFromZero(value * 10) / 10
            return sign(rounded) + String.format(Locale.US, "%.1fu", abs(rounded))
        }

        fun signed(fraction: Double): String {
            val rounded = halfAwayFromZero(fraction * 1000) / 10
            return sign(rounded) + String.format(Locale.US, "%.1f%%", abs(rounded))
        }

        fun percent(fraction: Double): String = String.format(Locale.US, "%.1f%%", fraction * 100)

        private fun sign(value: Double): String = if (value < 0) "−" else if (value > 0) "+" else ""

        /** Swift's `.rounded()`. Kotlin's `round` goes to the even neighbour. */
        private fun halfAwayFromZero(value: Double): Double =
            if (value < 0) -floor(-value + 0.5) else floor(value + 0.5)

        private fun daysSince(day: String?, now: Long): Long? {
            val date = parseDay(day) ?: return null
            return ChronoUnit.DAYS.between(date.atStartOfDay(ZoneOffset.UTC).toInstant(), Instant.ofEpochMilli(now))
        }

        internal fun parseDay(day: String?): LocalDate? {
            val parts = day.orEmpty().split("-").mapNotNull { it.toIntOrNull() }
            if (parts.size != 3) return null
            return try {
                LocalDate.of(parts[0], parts[1], parts[2])
            } catch (_: DateTimeException) {
                null
            }
        }
    }
}

sealed interface AgentGradeStatus {
    data object Loading : AgentGradeStatus
    data class Graded(val grade: AgentGrade) : AgentGradeStatus
    data class Unrated(val reason: Reason) : AgentGradeStatus

    sealed interface Reason {
        data object NoRecord : Reason
        data class SmallSample(val decided: Int) : Reason

        /**
         * Fewer settled tickets were readable than the record counts, because of
         * access, a deletion or a result that hasn't synced.
         */
        data object IncompleteHistory : Reason
        data object MissingPrices : Reason
        data object Unavailable : Reason
    }

    /** Short TalkBack label for the stamp. */
    val spoken: String
        get() = when (this) {
            Loading -> "Grade loading"
            is Graded -> "Grade ${grade.letter.spoken}, ${grade.score} out of 100"
            is Unrated -> "Not rated"
        }

    /** One or two sentences, shown in the score details and read by TalkBack. */
    val explanation: String
        get() = when (this) {
            Loading -> "Reading settled picks."
            is Graded -> grade.explanation
            is Unrated -> when (reason) {
                Reason.NoRecord -> "Grades start after ${AgentGrade.MINIMUM_DECIDED} wins and losses."
                is Reason.SmallSample ->
                    "${reason.decided} of ${AgentGrade.MINIMUM_DECIDED} wins and losses needed for a grade."
                Reason.IncompleteHistory -> "The full pick history isn’t available, so this record can’t be graded."
                Reason.MissingPrices -> "Too many picks have no odds or stake to grade this record."
                Reason.Unavailable -> "Couldn’t load the pick history. The grade will try again later."
            }
        }

    companion object {
        /**
         * Grades only when the tickets cover the whole cached record. The tickets
         * can be ahead of the cache right after a result, and then they win.
         */
        fun of(
            performance: AgentPerformance?,
            ledger: AgentGradeLedger?,
            now: Long = System.currentTimeMillis(),
        ): AgentGradeStatus {
            if (performance == null) return Unrated(Reason.NoRecord)
            val recorded = performance.wins + performance.losses
            if (ledger == null) {
                // A short record is settled without reading any tickets.
                return when {
                    recorded >= AgentGrade.MINIMUM_DECIDED -> Loading
                    recorded == 0 -> Unrated(Reason.NoRecord)
                    else -> Unrated(Reason.SmallSample(recorded))
                }
            }
            return when {
                ledger.settled < recorded + performance.pushes -> Unrated(Reason.IncompleteHistory)
                ledger.decided == 0 -> Unrated(Reason.NoRecord)
                ledger.decided < AgentGrade.MINIMUM_DECIDED -> Unrated(Reason.SmallSample(ledger.decided))
                ledger.pricedShare < AgentGrade.MINIMUM_PRICED_SHARE -> Unrated(Reason.MissingPrices)
                else -> AgentGrade.of(ledger, now)?.let(::Graded) ?: Unrated(Reason.MissingPrices)
            }
        }
    }
}
