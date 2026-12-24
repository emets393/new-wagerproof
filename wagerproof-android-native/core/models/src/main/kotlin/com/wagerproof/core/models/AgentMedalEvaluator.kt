package com.wagerproof.core.models

import com.wagerproof.core.models.AgentPick.PickResultStatus
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.max
import kotlin.math.sqrt

/**
 * Works out which agent medals a record has earned (catalogue version 1).
 * LOCKSTEP with iOS `AgentMedalEvaluator.swift` and the server's
 * `refresh_agent_medals`: change all three together.
 *
 * Pure replay: the same rows give the same answer in any order. Pass ONE
 * agent's whole history, pending rows included. A partial history gives wrong
 * ROI and units, and leaving out pending rows makes an unfinished day look final.
 *
 * Never returned, because bet history cannot prove them: Patience (needs run
 * logs) and the five Standing medals (need followers and ranking snapshots).
 * The server awards those, and its ledger wins whenever it can be reached.
 */
object AgentMedalEvaluator {
    /**
     * Catalogue medal id -> game day (`yyyy-MM-dd`) it was first earned. For a
     * graded medal this is the first grade reached, usually bronze.
     */
    fun earned(items: List<AgentBetItem>, today: String = easternToday()): Map<String, String> {
        val record = Record.of(items, today) ?: return emptyMap()
        val medals = mutableMapOf<String, String>()
        foundation(record, medals)
        edge(record, medals)
        treasury(record, medals)
        composure(record, medals)
        orbit(record, medals)
        range(record, medals)
        for ((id, grades) in graded(record)) medals[id] = grades.values.min()
        return medals
    }

    /**
     * Specialist and Market Craft only: medal id -> grade (1 bronze, 2 silver,
     * 3 gold) -> game day. Use the highest grade to choose the artwork.
     */
    fun earnedGrades(items: List<AgentBetItem>, today: String = easternToday()): Map<String, Map<Int, String>> =
        Record.of(items, today)?.let(::graded) ?: emptyMap()

    // --- Families ---

    /**
     * Distinct game days with a settled pick or parlay. Pushes and rows with
     * unusable odds count: the agent did the work.
     */
    private fun foundation(record: Record, medals: MutableMap<String, String>) {
        val days = record.rows.filter { it.item.result != PickResultStatus.PENDING }.map { it.day }.distinct().sorted()
        for ((slug, target) in listOf("cornerstone" to 10, "pillar" to 40, "archway" to 100, "institution" to 200, "monument" to 400)) {
            if (days.size >= target) medals["agent.foundation.$slug"] = days[target - 1].text
        }
    }

    private fun edge(record: Record, medals: MutableMap<String, String>) {
        for ((slug, bar) in listOf(
            "flint" to Bar(decided = 100, roi = 0.05, z = null),
            "chisel" to Bar(decided = 250, roi = 0.05, z = Z80),
            "razor" to Bar(decided = 500, roi = 0.05, z = Z90),
            "scalpel" to Bar(decided = 1_000, roi = 0.04, z = 1.6449),
            "lightcutter" to Bar(decided = 2_500, roi = 0.03, z = 1.96),
        )) {
            secondPass(record.finalDays, step = 50, bar = bar)?.let { medals["agent.edge.$slug"] = it }
        }
    }

    /** Grades are independent, and each is dated on its own. */
    private fun graded(record: Record): Map<String, Map<Int, String>> {
        val filters: List<Pair<String, (Position) -> Boolean>> = listOf(
            "specialist.gridiron" to { it.sport == AgentSport.NFL },
            "specialist.saturday" to { it.sport == AgentSport.CFB },
            "specialist.hardwood" to { it.sport == AgentSport.NBA },
            "specialist.bracket" to { it.sport == AgentSport.NCAAB },
            "specialist.nine-innings" to { it.sport == AgentSport.MLB },
            "craft.caliper" to { it.betType == "spread" && it.period == "full" },
            "craft.slingshot" to { it.betType == "moneyline" && it.odds >= 120 },
            "craft.barometer" to { (it.betType == "total" || it.betType == "team_total") && it.period == "full" },
            "craft.spotlight" to { it.betType == "prop" },
        )
        val bars = listOf(Bar(75, 0.03, null), Bar(200, 0.04, Z80), Bar(500, 0.04, Z90))
        val result = mutableMapOf<String, Map<Int, String>>()
        for ((slug, matches) in filters) {
            val days = record.finalDays(record.positions.filter(matches))
            val grades = mutableMapOf<Int, String>()
            bars.forEachIndexed { index, bar ->
                secondPass(days, step = 25, bar = bar)?.let { grades[index + 1] = it }
            }
            if (grades.isNotEmpty()) result["agent.$slug"] = grades
        }
        return result
    }

    private class Rung(val slug: String, val units: Double, val settled: Int, val limitsBiggestWin: Boolean = true)

    private val treasuryLadder = listOf(
        Rung("seedling", 5.0, 25, limitsBiggestWin = false),
        Rung("stack", 20.0, 75),
        Rung("bullion", 60.0, 200),
        Rung("strongbox", 125.0, 400),
        Rung("vault", 250.0, 1_000),
    )

    /**
     * Units banked, parlays included, from every row rather than positions so
     * the total matches the profile.
     */
    private fun treasury(record: Record, medals: MutableMap<String, String>) {
        var total = 0.0
        var settled = 0
        var biggestWin = 0.0
        val tickets = record.rows.mapNotNull(::ticket)
        for ((day, group) in record.finalGroups(tickets, day = { it.day }, isPending = { it.result == PickResultStatus.PENDING })) {
            for (ticket in group) {
                if (ticket.result == PickResultStatus.PENDING) continue
                total += ticket.net
                settled += 1
                biggestWin = max(biggestWin, ticket.net)
            }
            for (medal in treasuryLadder) {
                if (total >= medal.units - EPSILON && settled >= medal.settled &&
                    (!medal.limitsBiggestWin || biggestWin <= 0.35 * total + EPSILON)
                ) {
                    medals.putIfAbsent("agent.treasury.${medal.slug}", day.text)
                }
            }
        }
    }

    /** Active days, picks and units staked on the day after a result. */
    private class NextDay {
        var days = 0
        var picks = 0
        var units = 0.0
        val averageStake: Double get() = units / picks

        fun add(day: Day, staked: Double) {
            days += 1
            picks += day.decided.size
            units += staked
        }
    }

    private fun composure(record: Record, medals: MutableMap<String, String>) {
        val all = Ledger()
        val sure = Ledger()
        val unsure = Ledger()
        var peak = 0.0
        var worstDrawdown = 0.0
        var fellFar = false
        var previousDayNet = 0.0
        val afterLoss = NextDay()
        val afterWin = NextDay()

        for (day in record.finalDays) {
            if (day.decided.isEmpty()) continue
            for (position in day.decided) {
                all.add(position)
                // An out-of-range confidence is no evidence either way.
                if (position.confidence in 4..5) sure.add(position)
                if (position.confidence in 1..3) unsure.add(position)
            }
            val date = day.day.text
            val averageStake = all.staked / all.decided

            // Plumb Line and Rebound. The record starts at a high point of zero.
            if (all.net > peak + EPSILON) {
                if (fellFar && all.decided >= 50) medals.putIfAbsent("agent.composure.rebound", date)
                peak = all.net
                fellFar = false
            }
            val drawdown = peak - all.net
            worstDrawdown = max(worstDrawdown, drawdown)
            if (drawdown >= 10 * averageStake - EPSILON) fellFar = true
            if (all.decided >= 200 && all.net > EPSILON && worstDrawdown <= 10 * averageStake + EPSILON) {
                medals.putIfAbsent("agent.composure.plumb-line", date)
            }

            // Even Keel
            val units = day.decided.sumOf { it.units }
            if (previousDayNet < -EPSILON) {
                afterLoss.add(day, units)
            } else if (previousDayNet > EPSILON) {
                afterWin.add(day, units)
            }
            previousDayNet = day.net
            if (all.decided >= 100 && afterLoss.days >= 20 && afterWin.days >= 20 &&
                afterLoss.averageStake <= 1.05 * afterWin.averageStake + EPSILON
            ) {
                medals.putIfAbsent("agent.composure.even-keel", date)
            }

            // True Pitch
            if (sure.decided >= 75 && unsure.decided >= 75 && sure.roi > EPSILON && sure.roi >= unsure.roi + 0.05 - EPSILON) {
                medals.putIfAbsent("agent.composure.true-pitch", date)
            }
        }
    }

    private fun orbit(record: Record, medals: MutableMap<String, String>) {
        // One closed day is enough here; earlier open days do not matter.
        record.days.firstOrNull { day -> day.isClosed && day.decided.size >= 3 && day.decided.all { it.net > 0 } }
            ?.let { medals["agent.orbit.shooting-star"] = it.day.text }

        val active = record.finalDays.filter { it.decided.isNotEmpty() }
        active.windowed(5).firstOrNull { run -> run.all { it.net > EPSILON } && run.sumOf { it.decided.size } >= 10 }
            ?.let { medals["agent.orbit.crescent"] = it.last().day.text }

        // A month counts once it is over and nothing in it is still open. It is
        // dated on its last game day.
        var winningRun = 0
        var previousMonth: Int? = null
        for ((month, days) in record.days.groupBy { it.day.month }.toSortedMap()) {
            if (month >= record.today.month) break
            val ledger = Ledger()
            days.forEach { day -> day.decided.forEach(ledger::add) }
            if (previousMonth != month - 1) winningRun = 0
            previousMonth = month
            val last = days.lastOrNull { it.decided.isNotEmpty() }?.day?.text
            if (!days.all { it.isClosed } || ledger.decided < 20 || ledger.net <= EPSILON || last == null) {
                winningRun = 0
                continue
            }
            winningRun += 1
            if (ledger.roi >= 0.05 - EPSILON) medals.putIfAbsent("agent.orbit.full-moon", last)
            if (winningRun >= 3) medals.putIfAbsent("agent.orbit.constellation", last)
        }

        // Solar Year: a sliding window of 365 days, both ends included.
        val year = Ledger()
        var start = 0
        for (end in active.indices) {
            active[end].decided.forEach(year::add)
            while (active[end].day.number - active[start].day.number >= 365) {
                active[start].decided.forEach(year::remove)
                start += 1
            }
            val isProven = year.decided >= 300 && year.net > EPSILON && (year.lowerBound(Z80) ?: 0.0) > EPSILON
            if (isProven && active.subList(start, end + 1).map { it.day.month }.distinct().size >= 9) {
                medals["agent.orbit.solar-year"] = active[end].day.text
                break
            }
        }
    }

    private fun range(record: Record, medals: MutableMap<String, String>) {
        for (row in record.rows) {
            val ticket = (row.item as? AgentBetItem.Parlay)?.parlay ?: continue
            // Every leg must be present: a leg lost in decoding may have pushed.
            if (ticket.result != PickResultStatus.WON || ticket.legs.size < 3 || ticket.legs.size < ticket.legsCount ||
                ticket.legs.any { it.legResult != PickResultStatus.WON }
            ) {
                continue
            }
            val date = row.day.text
            medals.putIfAbsent("agent.range.interlock", date)
            if (ticket.legs.size >= 4) medals.putIfAbsent("agent.range.domino-run", date)
            if (ticket.isWeekly) medals.putIfAbsent("agent.range.long-haul", date)
            if (ticket.legs.map { it.sport }.distinct().size >= 2) medals.putIfAbsent("agent.range.passport", date)
        }

        val sports = mutableMapOf<AgentSport, Ledger>()
        for (day in record.finalDays) {
            for (position in day.decided) sports.getOrPut(position.sport, ::Ledger).add(position)
            if (sports.values.count { it.decided >= 75 && it.net > EPSILON } >= 3) {
                medals["agent.range.all-rounder"] = day.day.text
                break
            }
        }
    }

    // --- Checkpoints ---

    private const val Z80 = 0.8416
    private const val Z90 = 1.2816

    /** Absorbs rounding in long sums, so exactly 5% passes and exactly zero does not. */
    private const val EPSILON = 1e-9

    private class Bar(val decided: Int, val roi: Double, val z: Double?)

    /**
     * Judges the full record at the end of each day that crosses a multiple of
     * [step], and returns the day of the second pass in a row. A day that
     * crosses several multiples is one checkpoint.
     */
    private fun secondPass(days: List<Day>, step: Int, bar: Bar): String? {
        val ledger = Ledger()
        var passes = 0
        for (day in days) {
            val before = ledger.decided / step
            day.decided.forEach(ledger::add)
            if (ledger.decided / step <= before || ledger.decided < bar.decided) continue
            var passed = ledger.roi >= bar.roi - EPSILON
            if (bar.z != null) passed = passed && (ledger.lowerBound(bar.z) ?: 0.0) > EPSILON
            passes = if (passed) passes + 1 else 0
            if (passes == 2) return day.day.text
        }
        return null
    }

    /**
     * Running totals. Results are grouped by game for the confidence
     * calculation, because picks on one game tend to win and lose together.
     * Keeping the sums of squares makes each check constant time.
     */
    private class Ledger {
        private class Game(val count: Int, val net: Double, val staked: Double)

        var decided = 0; private set
        var net = 0.0; private set
        var staked = 0.0; private set
        private val games = mutableMapOf<String, Game>()
        private var netSquares = 0.0
        private var products = 0.0
        private var stakedSquares = 0.0

        val roi: Double get() = if (staked > 0) net / staked else 0.0

        fun add(position: Position) = apply(position, 1)
        fun remove(position: Position) = apply(position, -1)

        private fun apply(position: Position, sign: Int) {
            val old = games[position.game] ?: Game(0, 0.0, 0.0)
            val netChange = sign * position.net
            val stakedChange = sign * position.units
            val new = Game(old.count + sign, old.net + netChange, old.staked + stakedChange)
            if (new.count == 0) games.remove(position.game) else games[position.game] = new
            netSquares += new.net * new.net - old.net * old.net
            products += new.net * new.staked - old.net * old.staked
            stakedSquares += new.staked * new.staked - old.staked * old.staked
            decided += sign
            net += netChange
            staked += stakedChange
        }

        /**
         * One-sided lower bound on ROI. Null under 30 games, where no
         * confidence rule may pass.
         */
        fun lowerBound(z: Double): Double? {
            if (games.size < 30 || staked <= 0) return null
            val count = games.size.toDouble()
            val squares = max(0.0, netSquares - 2 * roi * products + roi * roi * stakedSquares)
            return roi - z * sqrt(count / (count - 1) * squares) / staked
        }
    }

    // --- Record ---

    /** A calendar day. [number] counts days and [month] counts months, for windows and runs. */
    private data class GameDay(val text: String, val number: Long, val month: Int) : Comparable<GameDay> {
        override fun compareTo(other: GameDay) = number.compareTo(other.number)

        companion object {
            private val format = Regex("""\d{4}-\d{2}-\d{2}""")

            fun of(raw: String): GameDay? {
                val text = raw.take(10)
                if (!format.matches(text)) return null
                val date = AgentGrade.parseDay(text)?.takeIf { it.year > 0 } ?: return null
                return GameDay(text, date.toEpochDay(), date.year * 12 + date.monthValue - 1)
            }
        }
    }

    private class Row(val item: AgentBetItem, val day: GameDay)

    /** One opinion. Near-duplicate picks collapse into a single position. */
    private class Position(pick: AgentPick, val day: GameDay, val odds: Int) {
        val game = gameKey(pick, day)
        val sport = pick.sport
        val betType = pick.betType.lowercase()
        val period = period(pick)
        val units = pick.units
        val confidence = pick.confidence
        val isDecided = pick.result == PickResultStatus.WON || pick.result == PickResultStatus.LOST
        val isPending = pick.result == PickResultStatus.PENDING
        val net = net(pick.result, pick.units, multiplier(odds))
    }

    /** One staked row for Treasury. */
    private class Ticket(val day: GameDay, val result: PickResultStatus, val net: Double)

    /** Null when the row has no usable price. */
    private fun ticket(row: Row): Ticket? {
        val item = row.item
        if (!item.units.isFinite() || item.units <= 0) return null
        val payout = when (item) {
            is AgentBetItem.Pick -> multiplier(usableOdds(item.pick.odds) ?: return null)
            is AgentBetItem.Parlay -> {
                // DESIGN-NOTE: the grader writes `settled_decimal` 0 for a loss
                // and 1 for a push, so "must be above 1.0" can only be asked of a
                // win. Applying it to every ticket would drop all parlay losses.
                if (item.result == PickResultStatus.WON) {
                    val settled = item.parlay.settledDecimalOdds?.takeIf { it.isFinite() && it > 1 }?.minus(1)
                    // Long parlays pass +10000, so only the lower limit applies.
                    settled ?: multiplier(americanOdds(item.parlay.combinedOdds) ?: return null)
                } else {
                    0.0
                }
            }
        }
        return Ticket(row.day, item.result, net(item.result, item.units, payout))
    }

    private class Day(val day: GameDay, val decided: List<Position>, val isClosed: Boolean) {
        val net: Double get() = decided.sumOf { it.net }
    }

    private class Record(
        val today: GameDay,
        /** Oldest first, one per ticket. */
        val rows: List<Row>,
    ) {
        val positions: List<Position> = positions(rows)

        /** Every day with a position on it, open days included. */
        val days: List<Day> = days(positions)

        /** [days] up to the first open one. */
        val finalDays: List<Day> = days.takeWhile { it.isClosed }

        fun finalDays(positions: List<Position>): List<Day> = days(positions).takeWhile { it.isClosed }

        /**
         * Day groups up to the first open day. Running totals stop there: a late
         * grade could still change everything after it, and a medal should not
         * appear and then vanish. The wait is 7 days at most.
         */
        fun <T> finalGroups(values: List<T>, day: (T) -> GameDay, isPending: (T) -> Boolean): List<Pair<GameDay, List<T>>> =
            values.groupBy(day).toSortedMap().toList().takeWhile { (key, group) -> isClosed(key, group.any(isPending)) }

        private fun days(positions: List<Position>): List<Day> =
            positions.groupBy { it.day }.toSortedMap().map { (day, group) ->
                Day(day, group.filter { it.isDecided }, isClosed(day, group.any { it.isPending }))
            }

        private fun isClosed(day: GameDay, hasPending: Boolean) = !hasPending || today.number - day.number >= 7

        companion object {
            private val newestVersion = compareBy<AgentBetItem>(
                { if (it.result == PickResultStatus.PENDING) 0 else 1 },
                { gradedAt(it) },
                { it.result.raw },
            )

            fun of(items: List<AgentBetItem>, today: String): Record? {
                val end = GameDay.of(today) ?: return null
                // A feed can hold the same ticket twice; keep the graded, newest copy.
                val unique = mutableMapOf<String, AgentBetItem>()
                for (item in items) {
                    val kept = unique[item.id]
                    if (kept == null || newestVersion.compare(kept, item) < 0) unique[item.id] = item
                }
                val rows = unique.values
                    .mapNotNull { item -> GameDay.of(item.gameDate)?.let { Row(item, it) } }
                    .filter { it.day <= end }
                    .sortedWith(compareBy({ it.day.number }, { it.item.createdAt }, { it.item.id }))
                return Record(end, rows)
            }

            private fun gradedAt(item: AgentBetItem): String = when (item) {
                is AgentBetItem.Pick -> item.pick.gradedAt
                is AgentBetItem.Parlay -> item.parlay.gradedAt
            }.orEmpty()
        }
    }

    // --- Positions ---

    /** One position per opinion. Selection never looks at the result. */
    private fun positions(rows: List<Row>): List<Position> {
        val chosen = mutableMapOf<List<String>, Pair<AgentPick, Position>>()
        for (row in rows) {
            val pick = (row.item as? AgentBetItem.Pick)?.pick ?: continue
            val odds = usableOdds(pick.odds) ?: continue
            if (!pick.units.isFinite() || pick.units <= 0) continue
            val game = gameKey(pick, row.day)
            val betType = pick.betType.lowercase()
            val key = when (betType) {
                "spread", "moneyline" -> listOf(game, period(pick), "sides")
                "total", "team_total" -> listOf(game, period(pick), "scoring")
                "prop" -> {
                    val player = pick.propPlayer
                    val market = pick.propMarket
                    val direction = pick.propDirection
                    if (player != null && market != null && direction != null) {
                        listOf(game, "prop", player.lowercase(), market.lowercase(), direction.lowercase())
                    } else {
                        // Without the structured columns only the wording can match.
                        listOf(game, "prop", pick.pickSelection.lowercase())
                    }
                }
                else -> listOf(game, period(pick), betType)
            }
            val kept = chosen[key]?.first
            if (kept == null || isPreferred(pick, kept, isProp = betType == "prop")) {
                chosen[key] = pick to Position(pick, row.day, odds)
            }
        }
        return chosen.values.map { it.second }
    }

    /**
     * Sides and totals keep the biggest stake, then confidence. Props keep the
     * earliest, since the same prop at a moved line is one opinion.
     */
    private fun isPreferred(pick: AgentPick, kept: AgentPick, isProp: Boolean): Boolean {
        if (!isProp) {
            if (pick.units != kept.units) return pick.units > kept.units
            if (pick.confidence != kept.confidence) return pick.confidence > kept.confidence
        }
        return compareValuesBy(pick, kept, { it.createdAt }, { it.id }) < 0
    }

    /**
     * The day is part of the key because some stored game ids are only
     * `away_home`, which repeats every time those teams meet.
     */
    private fun gameKey(pick: AgentPick, day: GameDay): String = "${pick.sport.raw}|${day.text}|${pick.gameId}"

    /** Rows written before periods existed are full-game picks. */
    private fun period(pick: AgentPick): String = pick.period?.lowercase() ?: "full"

    // --- Odds ---

    /** A whole integer with an optional sign, 100 or longer either way. */
    private fun americanOdds(text: String?): Int? = text?.trim()?.toIntOrNull()?.takeIf { it >= 100 || it <= -100 }

    private fun usableOdds(text: String?): Int? = americanOdds(text)?.takeIf { it in -10_000..10_000 }

    private fun multiplier(odds: Int): Double = if (odds > 0) odds / 100.0 else -100.0 / odds

    private fun net(result: PickResultStatus, units: Double, multiplier: Double): Double = when (result) {
        PickResultStatus.WON -> units * multiplier
        PickResultStatus.LOST -> -units
        PickResultStatus.PUSH, PickResultStatus.PENDING -> 0.0
    }

    /** Game dates are Eastern, wherever the phone is. */
    private fun easternToday(): String = LocalDate.now(ZoneId.of("America/New_York")).toString()
}
