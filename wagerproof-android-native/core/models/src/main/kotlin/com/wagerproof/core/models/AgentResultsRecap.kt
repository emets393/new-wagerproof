package com.wagerproof.core.models

import java.time.ZoneOffset
import java.util.UUID
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlinx.serialization.Serializable

/**
 * One settled bet from one of the user's own agents. A parlay is one ticket
 * with one stake, never one per leg. LOCKSTEP with iOS `AgentResultsRecap.swift`.
 */
data class AgentSettledTicket(
    val kind: Kind,
    /** Lowercase. */
    val ticketID: String,
    /** Lowercase. */
    val agentID: String,
    val selection: String,
    val matchup: String,
    val sport: String,
    /** `yyyy-MM-dd` game or target date. */
    val day: String,
    val odds: String?,
    val stake: Double,
    val result: AgentPick.PickResultStatus,
    /** The grader's own words, such as "Bills 27, Chiefs 24". */
    val actualResult: String?,
    /** Epoch milliseconds. */
    val gradedAt: Long,
    val legs: List<Leg>,
    /**
     * Same formula and fallbacks as [AgentBetItem.netUnitsContribution], so the
     * recap agrees with the agent's own page.
     */
    val netUnits: Double,
    /** A win with no usable recorded price. Its payout is the app's fallback. */
    val isPriceEstimated: Boolean,
) {
    enum class Kind(val raw: String) { PICK("pick"), PARLAY("parlay") }

    data class Leg(val selection: String, val matchup: String, val result: AgentPick.PickResultStatus)

    /** Prefixed, because pick and parlay IDs come from different tables. */
    val id: String get() = "${kind.raw}_$ticketID"

    companion object {
        fun of(
            kind: Kind,
            ticketID: String,
            agentID: String,
            selection: String,
            matchup: String,
            sport: String,
            day: String,
            odds: String?,
            settledDecimal: Double? = null,
            stake: Double,
            result: AgentPick.PickResultStatus,
            actualResult: String?,
            gradedAt: Long,
            legs: List<Leg> = emptyList(),
        ): AgentSettledTicket {
            val isParlay = kind == Kind.PARLAY
            // The grader reprices a parlay when a leg pushes.
            val settled = settledDecimal?.takeIf { isParlay && it.isFinite() && it > 1 }?.minus(1)
            val payout = settled ?: AgentBetItem.americanWinMultiplier(odds)
            val won = result == AgentPick.PickResultStatus.WON
            return AgentSettledTicket(
                kind = kind,
                ticketID = ticketID.lowercase(),
                agentID = agentID.lowercase(),
                selection = selection,
                matchup = matchup,
                sport = sport,
                day = day.take(10),
                odds = odds,
                stake = stake,
                result = result,
                actualResult = actualResult,
                gradedAt = gradedAt,
                legs = legs,
                netUnits = when (result) {
                    AgentPick.PickResultStatus.WON -> stake * (payout ?: if (isParlay) 1.0 else 100.0 / 110.0)
                    AgentPick.PickResultStatus.LOST -> -stake
                    AgentPick.PickResultStatus.PUSH, AgentPick.PickResultStatus.PENDING -> 0.0
                },
                isPriceEstimated = won && payout == null,
            )
        }
    }
}

/** What settled since the user last looked. */
data class AgentResultsRecap(
    val id: String,
    /**
     * Newly settled, newest first. Corrections are kept apart so a changed
     * result is never counted twice.
     */
    val settled: List<AgentSettledTicket>,
    val corrections: List<Correction>,
    /** Epoch milliseconds. */
    val since: Long,
    val tally: Tally,
    /**
     * Agents with the most settled tickets first, then agents that only have a
     * new medal. Their groups have no tickets.
     */
    val groups: List<AgentGroup>,
    /**
     * Medals to celebrate. Some, such as followers and rankings, arrive without
     * a settled ticket.
     */
    val medals: List<AgentMedalUnlock>,
) {
    /** A result the user already saw that the grader has since changed. */
    data class Correction(
        val ticket: AgentSettledTicket,
        val previousResult: AgentPick.PickResultStatus,
        val previousNetUnits: Double,
    ) {
        val id: String get() = ticket.id
        val netUnitsChange: Double get() = ticket.netUnits - previousNetUnits
    }

    data class AgentGroup(val agentID: String, val tickets: List<AgentSettledTicket>) {
        val tally: Tally = Tally.of(tickets)
    }

    data class Tally(val wins: Int, val losses: Int, val pushes: Int, val netUnits: Double) {
        val settled: Int get() = wins + losses + pushes
        val record: String get() = "$wins–$losses" + if (pushes > 0) "–$pushes" else ""

        companion object {
            fun of(tickets: List<AgentSettledTicket>) = Tally(
                wins = tickets.count { it.result == AgentPick.PickResultStatus.WON },
                losses = tickets.count { it.result == AgentPick.PickResultStatus.LOST },
                pushes = tickets.count { it.result == AgentPick.PickResultStatus.PUSH },
                netUnits = tickets.sumOf { it.netUnits },
            )
        }
    }

    fun adding(new: List<AgentMedalUnlock>): AgentResultsRecap {
        val grouped = groups.map { it.agentID }.toSet()
        val added = (new.map { it.agentID }.toSet() - grouped).sorted().map { AgentGroup(it, emptyList()) }
        return copy(medals = medals + new, groups = groups + added)
    }

    fun medalsFor(agentID: String): List<AgentMedalUnlock> = medals.filter { it.agentID == agentID }

    val hasResults: Boolean get() = settled.isNotEmpty() || corrections.isNotEmpty()

    private val allTickets: List<AgentSettledTicket> get() = settled + corrections.map { it.ticket }

    val hasEstimatedPrice: Boolean get() = allTickets.any { it.isPriceEstimated }

    /** The newest grading time in this recap. */
    val latestGradedAt: Long get() = allTickets.maxOfOrNull { it.gradedAt } ?: since

    companion object {
        private val newestFirst = compareByDescending<AgentSettledTicket> { it.day }
            .thenByDescending { it.gradedAt }.thenByDescending { it.id }

        internal fun of(settled: List<AgentSettledTicket>, corrections: List<Correction>, since: Long): AgentResultsRecap {
            val sorted = settled.sortedWith(newestFirst)
            return AgentResultsRecap(
                id = UUID.randomUUID().toString(),
                settled = sorted,
                corrections = corrections.sortedWith(compareBy(newestFirst) { it.ticket }),
                since = since,
                tally = Tally.of(sorted),
                groups = sorted.groupBy { it.agentID }.map { AgentGroup(it.key, it.value) }
                    .sortedWith(compareByDescending<AgentGroup> { it.tickets.size }.thenBy { it.agentID }),
                medals = emptyList(),
            )
        }

        /** A recap for medals alone, when nothing has settled. */
        fun medalsOnly(medals: List<AgentMedalUnlock>, since: Long): AgentResultsRecap =
            of(emptyList(), emptyList(), since).adding(medals)
    }
}

/**
 * What one account has already seen on this device. It stores ticket IDs,
 * results and net units only, with no teams, selections or agent names.
 * Times are epoch milliseconds.
 */
@Serializable
@ConsistentCopyVisibility
data class AgentResultsLedger internal constructor(
    internal val baselineAt: Long,
    internal val watermark: Long,
    internal val outcomes: Map<String, Outcome>,
) {
    @Serializable
    internal data class Outcome(val result: AgentPick.PickResultStatus, val net: Double, val gradedAt: Long)

    data class Reconciled(val recap: AgentResultsRecap?, val ledger: AgentResultsLedger)

    /**
     * Compares fresh rows with what was seen. The caller saves the returned
     * ledger only once the recap is on screen, or at once if there is none.
     */
    fun reconcile(tickets: List<AgentSettledTicket>, now: Long): Reconciled {
        val fresh = mutableListOf<AgentSettledTicket>()
        val corrections = mutableListOf<AgentResultsRecap.Correction>()
        val nextOutcomes = outcomes.toMutableMap()
        var nextWatermark = watermark
        val handled = mutableSetOf<String>()
        // Newest grading first, so a row read twice keeps its latest result.
        for (ticket in tickets.sortedByDescending { it.gradedAt }) {
            if (ticket.result == AgentPick.PickResultStatus.PENDING || !handled.add(ticket.id)) continue
            val seen = outcomes[ticket.id]
            if (seen != null) {
                if (seen.result != ticket.result || abs(seen.net - ticket.netUnits) >= 0.005) {
                    corrections += AgentResultsRecap.Correction(ticket, seen.result, seen.net)
                }
            } else if (!isHistorical(ticket)) {
                fresh += ticket
            }
            nextOutcomes[ticket.id] = outcome(ticket)
            nextWatermark = max(nextWatermark, ticket.gradedAt)
        }
        val next = AgentResultsLedger(baselineAt, nextWatermark, pruned(nextOutcomes))
        if (fresh.isEmpty() && corrections.isEmpty()) return Reconciled(null, next)
        return Reconciled(AgentResultsRecap.of(fresh, corrections, since = max(watermark, now - WINDOW)), next)
    }

    /**
     * A bulk regrade stamps old games with today's date. Those are recorded
     * quietly unless the user had already seen a different result.
     */
    private fun isHistorical(ticket: AgentSettledTicket): Boolean {
        val day = AgentGrade.parseDay(ticket.day)?.atStartOfDay(ZoneOffset.UTC)?.toInstant()?.toEpochMilli() ?: return false
        return day < baselineAt - BASELINE_GRACE || day < ticket.gradedAt - WINDOW
    }

    companion object {
        private const val DAY = 86_400_000L

        /**
         * The furthest back a recap ever looks. The first check records
         * everything in this window as seen, so it covers anything a later
         * check can read.
         */
        const val WINDOW = 30 * DAY

        /**
         * The grader stamps rows before it writes them, so a row can appear
         * behind one already read. Reread the overlap; [outcomes] removes repeats.
         */
        internal const val OVERLAP = 2 * DAY

        /** A game this much older than the first check is history, not news. */
        private const val BASELINE_GRACE = 14 * DAY
        internal const val MAXIMUM_OUTCOMES = 3_000

        /** The first check. Everything already settled counts as seen. */
        fun baseline(tickets: List<AgentSettledTicket>, now: Long): AgentResultsLedger = AgentResultsLedger(
            baselineAt = now,
            watermark = now,
            outcomes = pruned(
                tickets.filter { it.result != AgentPick.PickResultStatus.PENDING }.associate { it.id to outcome(it) },
            ),
        )

        /** Lower bound on `graded_at` for the next read. */
        fun readStart(ledger: AgentResultsLedger?, now: Long): Long {
            val floor = now - WINDOW
            if (ledger == null) return floor
            // `min` recovers from a device clock that was once set ahead.
            return max(floor, min(ledger.watermark, now) - OVERLAP)
        }

        private fun outcome(ticket: AgentSettledTicket) = Outcome(ticket.result, ticket.netUnits, ticket.gradedAt)

        private fun pruned(outcomes: Map<String, Outcome>): Map<String, Outcome> {
            if (outcomes.size <= MAXIMUM_OUTCOMES) return outcomes
            return outcomes.entries
                .sortedWith(compareByDescending<Map.Entry<String, Outcome>> { it.value.gradedAt }.thenByDescending { it.key })
                .take(MAXIMUM_OUTCOMES)
                .associate { it.key to it.value }
        }
    }
}
