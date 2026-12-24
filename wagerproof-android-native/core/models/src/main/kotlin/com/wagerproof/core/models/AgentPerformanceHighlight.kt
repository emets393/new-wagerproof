package com.wagerproof.core.models

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/**
 * Historical results from the same graded tickets as the performance curve.
 * Each highlight owns its exact tickets so a drill-down cannot pull in other
 * bets placed on the same day as the beginning or end of a streak.
 * Port of iOS `AgentPerformanceHighlight`.
 */
data class AgentPerformanceHighlight(
    val kind: Kind,
    val start: String,
    val end: String,
    val items: List<AgentBetItem>,
) {
    enum class Kind(val days: Int?, val minimumDecisions: Int, val minimumActiveDays: Int) {
        WEEK(7, 5, 3), MONTH(30, 12, 6), STREAK(null, 3, 1)
    }

    private class Ticket(val item: AgentBetItem, val day: Int, val net: Double, val known: Boolean)

    companion object {
        private val eastern = ZoneId.of("America/New_York")
        private val order = compareBy<AgentBetItem>({ it.gameDate }, { it.createdAt }, { it.id })

        /**
         * Game dates are Eastern slate labels, including a parlay's target date.
         * Pending tickets do not count. A push neither extends nor breaks a streak.
         */
        fun history(
            items: List<AgentBetItem>,
            sport: AgentSport? = null,
            now: Instant = Instant.now(),
        ): List<AgentPerformanceHighlight> {
            val graded = items
                .filter { it.result != AgentPick.PickResultStatus.PENDING && (sport == null || it.sportForFilter == sport) }
                .distinctBy { it.id }
                .sortedWith(order)
            if (graded.size < Kind.STREAK.minimumDecisions) return emptyList()

            val today = now.atZone(eastern).toLocalDate()
            // Skipping a malformed result could join wins across an unknown loss.
            val dates = graded.map { it.gameDate }.distinct().associateWith { label ->
                runCatching { LocalDate.parse(label) }.getOrNull()?.takeIf { it <= today } ?: return emptyList()
            }
            val first = dates.getValue(graded.first().gameDate)
            val tickets = graded.map { item ->
                val net = item.netUnitsContribution
                // Don't promote a return calculated from the chart's fallback odds.
                val known = item.result == AgentPick.PickResultStatus.PUSH ||
                    (item.units.isFinite() && item.units > 0 && net.isFinite() &&
                        (item.result != AgentPick.PickResultStatus.WON || AgentGradeTicket.of(item).isPriced))
                Ticket(item, ChronoUnit.DAYS.between(first, dates.getValue(item.gameDate)).toInt(), if (known) net else 0.0, known)
            }
            return listOfNotNull(window(Kind.WEEK, tickets, first), window(Kind.MONTH, tickets, first), streak(tickets))
        }

        /**
         * Consider every complete window within the history, including quiet days.
         * Both edges advance only forwards. Ties at display precision favor a
         * larger sample, then the most recent dates.
         */
        private fun window(kind: Kind, tickets: List<Ticket>, first: LocalDate): AgentPerformanceHighlight? {
            val length = kind.days ?: return null
            val last = tickets.last().day
            if (last < length - 1) return null
            var lower = 0
            var upper = 0
            var decisions = 0
            var missing = 0
            var net = 0.0
            val active = mutableMapOf<Int, Int>()
            var best: Best? = null
            fun include(ticket: Ticket, delta: Int) {
                if (ticket.item.result == AgentPick.PickResultStatus.PUSH) return
                net += ticket.net * delta
                if (!ticket.known) missing += delta
                decisions += delta
                val count = (active[ticket.day] ?: 0) + delta
                if (count == 0) active.remove(ticket.day) else active[ticket.day] = count
            }
            for (start in 0..(last - length + 1)) {
                while (lower < upper && tickets[lower].day < start) include(tickets[lower++], -1)
                while (upper < tickets.size && tickets[upper].day < start + length) include(tickets[upper++], 1)
                val score = Math.round(net * 100)
                if (missing != 0 || decisions < kind.minimumDecisions || active.size < kind.minimumActiveDays || score <= 0) continue
                val previous = best
                if (previous != null && (score < previous.score || (score == previous.score && decisions < previous.decisions))) continue
                best = Best(score, decisions, start, lower, upper)
            }
            return best?.let { found ->
                AgentPerformanceHighlight(
                    kind = kind,
                    start = first.plusDays(found.start.toLong()).toString(),
                    end = first.plusDays(found.start + length - 1L).toString(),
                    items = tickets.subList(found.from, found.to).map { it.item },
                )
            }
        }

        private class Best(val score: Long, val decisions: Int, val start: Int, val from: Int, val to: Int)

        private fun streak(tickets: List<Ticket>): AgentPerformanceHighlight? {
            var start = 0
            var wins = 0
            var net = 0.0
            var bestWins = 0
            var bestNet = 0.0
            var best: IntRange? = null
            tickets.forEachIndexed { index, ticket ->
                if (ticket.item.result == AgentPick.PickResultStatus.PUSH) return@forEachIndexed
                if (ticket.item.result != AgentPick.PickResultStatus.WON || !ticket.known) {
                    wins = 0
                    net = 0.0
                    return@forEachIndexed
                }
                if (wins == 0) start = index
                wins += 1
                net += ticket.net
                if (wins < Kind.STREAK.minimumDecisions) return@forEachIndexed
                if (best != null && (wins < bestWins || (wins == bestWins && net < bestNet))) return@forEachIndexed
                bestWins = wins
                bestNet = net
                best = start..index
            }
            return best?.let { range ->
                AgentPerformanceHighlight(
                    Kind.STREAK, tickets[range.first].item.gameDate, tickets[range.last].item.gameDate,
                    tickets.slice(range).map { it.item },
                )
            }
        }
    }
}
