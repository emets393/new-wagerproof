package com.wagerproof.core.models

import com.wagerproof.core.models.AgentPick.PickResultStatus
import com.wagerproof.core.models.AgentPick.PickResultStatus.LOST
import com.wagerproof.core.models.AgentPick.PickResultStatus.PENDING
import com.wagerproof.core.models.AgentPick.PickResultStatus.PUSH
import com.wagerproof.core.models.AgentPick.PickResultStatus.WON
import java.time.LocalDate
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject

/** Same cases and dates as iOS `AgentMedalEvaluatorTests`. */
class AgentMedalEvaluatorTest {
    private val today = "2026-12-24"
    private var nextID = 0

    /** Day [offset] counted from 1 January 2025. */
    private fun day(offset: Int): String = LocalDate.of(2025, 1, 1).plusDays(offset.toLong()).toString()

    private fun pick(
        day: String,
        result: PickResultStatus,
        game: String? = null,
        sport: AgentSport = AgentSport.NFL,
        type: String = "spread",
        odds: String? = "+100",
        units: Double = 1.0,
        confidence: Int = 3,
        period: String? = null,
        created: String = "",
        player: String? = null,
        line: Double? = null,
    ): AgentBetItem {
        nextID += 1
        val id = nextID.toString().padStart(6, '0')
        return AgentBetItem.Pick(
            AgentPick(
                id = id, avatarId = "a", gameId = game ?: "g$id", sport = sport, gameDate = day, betType = type,
                pickSelection = "s$id", odds = odds, units = units, confidence = confidence, result = result,
                createdAt = created, period = period, propPlayer = player,
                propMarket = player?.let { "player_pass_yds" }, propLine = line, propDirection = player?.let { "over" },
            ),
        )
    }

    private fun parlay(
        day: String,
        result: PickResultStatus,
        legs: List<PickResultStatus>,
        sports: List<AgentSport> = listOf(AgentSport.NFL),
        scope: AgentParlayScope = AgentParlayScope.DAILY,
        count: Int = legs.size,
        settled: Double? = null,
    ): AgentBetItem {
        nextID += 1
        val id = "p$nextID"
        return AgentBetItem.Parlay(
            AgentParlay(
                id = id, avatarId = "a", legsCount = count, combinedOdds = "+600", result = result, targetDate = day,
                scope = scope,
                aiAuditPayload = settled?.let { buildJsonObject { put("settled_decimal", JsonPrimitive(it)) } },
                legs = legs.mapIndexed { index, leg ->
                    AgentParlayLeg("$id-$index", gameId = "g$index", sport = sports[index % sports.size], gameDate = day, legResult = leg)
                },
            ),
        )
    }

    private fun earned(items: List<AgentBetItem>, today: String = this.today) = AgentMedalEvaluator.earned(items, today)

    /** Repeats a pattern, [perDay] picks a day: "wwl" is two wins then a loss. */
    private fun run(
        pattern: String,
        count: Int,
        perDay: Int,
        from: Int = 0,
        make: (String, PickResultStatus) -> AgentBetItem = { day, result -> pick(day, result) },
    ): List<AgentBetItem> =
        List(count) { make(day(from + it / perDay), if (pattern[it % pattern.length] == 'w') WON else LOST) }

    // --- Foundation ---

    @Test
    fun `days worked count pushes, parlays and bad odds but not pending`() {
        val items = List(7) { pick(day(it), PUSH, odds = null) } + listOf(
            pick(day(6), WON), pick(day(7), PENDING), parlay(day(8), LOST, listOf(LOST, WON)), pick(day(9), LOST, odds = "EVEN"),
        )
        assertNull(earned(items)["agent.foundation.cornerstone"])
        assertEquals(day(12), earned(items + pick(day(12), WON))["agent.foundation.cornerstone"])
    }

    // --- Edge ---

    @Test
    fun `flint needs two checkpoints in a row`() {
        // 20% ROI. The first checkpoint is 100, the second is 150.
        val items = run("wwwll", 145, 5)
        assertNull(earned(items)["agent.edge.flint"])
        assertEquals(day(29), earned(items + run("wwwll", 5, 5, from = 29))["agent.edge.flint"])
    }

    @Test
    fun `a day that crosses two multiples is one checkpoint`() {
        assertNull(earned(run("wwwll", 95, 5) + run("wwwll", 60, 60, from = 40))["agent.edge.flint"])
    }

    @Test
    fun `a failed checkpoint resets the run`() {
        // 100 passes, 150 fails, 200 and 250 pass.
        val items = run("wwwll", 100, 10) + run("l", 50, 10, from = 10) + run("w", 100, 10, from = 15)
        assertEquals(day(24), earned(items)["agent.edge.flint"])
    }

    @Test
    fun `confidence is measured by game`() {
        // The same 300 results: 300 separate games, then only 25.
        assertNotNull(earned(run("wwwll", 300, 10))["agent.edge.chisel"])
        var index = 0
        val grouped = run("wwwll", 300, 12) { date, result ->
            index += 1
            pick(date, result, game = "g", type = "prop", player = "player $index")
        }
        assertNotNull(earned(grouped)["agent.edge.flint"])
        assertNull(earned(grouped)["agent.edge.chisel"])
    }

    @Test
    fun `a pending pick holds its day open for seven days`() {
        // Day 29 brings the second checkpoint.
        fun flint(open: Int, today: Int) =
            earned(run("wwwll", 150, 5) + pick(day(open), PENDING), today = day(today))["agent.edge.flint"]
        assertNull(flint(open = 29, today = 35))
        assertEquals(day(29), flint(open = 29, today = 36))
        // An earlier open day also holds back everything after it.
        assertNull(flint(open = 25, today = 31))
        assertEquals(day(29), flint(open = 25, today = 32))
    }

    // --- Positions and odds ---

    @Test
    fun `spread and moneyline on one game are one position`() {
        // The lower stake is dropped even though it won.
        fun star(kept: PickResultStatus, dropped: PickResultStatus) = earned(
            listOf(
                pick(day(0), WON), pick(day(0), WON), pick(day(0), kept, game = "x", units = 2.0),
                pick(day(0), dropped, game = "x", type = "moneyline"),
            ),
        )["agent.orbit.shooting-star"]
        assertEquals(day(0), star(WON, LOST))
        assertNull(star(LOST, WON))
        // Two positions are not three.
        val two = listOf(pick(day(0), WON), pick(day(0), WON, game = "x"), pick(day(0), WON, game = "x", type = "moneyline"))
        assertNull(earned(two)["agent.orbit.shooting-star"])
    }

    @Test
    fun `the same prop at a moved line keeps the earliest`() {
        fun prop(result: PickResultStatus, units: Double, hour: String, line: Double) = pick(
            day(0), result, game = "x", type = "prop", units = units, created = "2025-01-01T$hour", player = "Josh Allen", line = line,
        )
        fun star(first: PickResultStatus, second: PickResultStatus) = earned(
            listOf(pick(day(0), WON), pick(day(0), WON), prop(second, 5.0, "12", 260.5), prop(first, 1.0, "09", 250.5)),
        )["agent.orbit.shooting-star"]
        assertEquals(day(0), star(WON, LOST))
        assertNull(star(LOST, WON))
    }

    @Test
    fun `unusable odds never count toward performance`() {
        for (odds in listOf(null, "EVEN", "-50", "1.91", "+99", "10001", "")) {
            assertNull(earned(List(3) { pick(day(0), WON, odds = odds) })["agent.orbit.shooting-star"], "$odds")
        }
        assertNotNull(earned(List(3) { pick(day(0), WON, odds = "-110") })["agent.orbit.shooting-star"])
    }

    // --- Treasury ---

    @Test
    fun `seedling needs units and tickets together`() {
        assertNull(earned(run("w", 24, 6))["agent.treasury.seedling"])
        assertEquals(day(4), earned(run("w", 25, 5))["agent.treasury.seedling"])
    }

    @Test
    fun `parlay losses count even though the grader stores zero for them`() {
        // +25 from picks, then 21 parlay losses on the same day.
        val wins = run("w", 25, 25)
        val losses = List(21) { parlay(day(0), LOST, listOf(LOST, WON), settled = 0.0) }
        assertNull(earned(wins + losses)["agent.treasury.seedling"])
        assertNotNull(earned(wins)["agent.treasury.seedling"])
    }

    @Test
    fun `one huge win cannot carry the stack`() {
        val base = run("wl", 74, 2)
        val items = base + parlay(day(40), WON, listOf(WON, WON), settled = 31.0)
        assertEquals(day(40), earned(items)["agent.treasury.seedling"])
        assertNull(earned(items)["agent.treasury.stack"])
        assertNotNull(earned(base + run("w", 20, 20, from = 40))["agent.treasury.stack"])
    }

    // --- Composure ---

    @Test
    fun `rebound and plumb line`() {
        val steady = run("wwl", 201, 3)
        assertEquals(day(66), earned(steady)["agent.composure.plumb-line"])
        assertNull(earned(steady)["agent.composure.rebound"])

        // +20, down 10, then above the old high.
        val fall = run("w", 40, 20) + run("l", 10, 10, from = 2)
        assertNull(earned(fall + run("w", 10, 10, from = 3))["agent.composure.rebound"])
        assertEquals(day(3), earned(fall + run("w", 11, 11, from = 3))["agent.composure.rebound"])
        // A fall deeper than 10 stakes rules out Plumb Line for the record so far.
        val deep = run("l", 11, 11) + run("w", 200, 20, from = 1)
        assertNull(earned(deep)["agent.composure.plumb-line"])
    }

    @Test
    fun `even keel compares stakes after losses and wins`() {
        // Win day, loss day, win day... A win day always follows a loss.
        fun keel(chase: Double) = earned(
            List(60) { index ->
                val won = index % 2 == 0
                List(2) { pick(day(index), if (won) WON else LOST, units = if (won) chase else 1.0) }
            }.flatten(),
        )["agent.composure.even-keel"]
        assertEquals(day(49), keel(1.05))
        assertNull(keel(1.1))
    }

    @Test
    fun `true pitch compares confidence groups`() {
        fun pitch(sure: String, unsure: String) = earned(
            run(sure, 75, 5) { day, result -> pick(day, result, confidence = 4) } +
                run(unsure, 75, 5) { day, result -> pick(day, result, confidence = 2) },
        )["agent.composure.true-pitch"]
        assertEquals(day(14), pitch("wwwll", "wwlll"))
        assertNull(pitch("wwwll", "wwwll"))
        assertNull(pitch("wwlll", "l"), "beating the other group is not enough without a profit")
    }

    // --- Orbit ---

    @Test
    fun `shooting star ignores pushes and waits for pending`() {
        val wins = List(3) { pick(day(0), WON) }
        fun star(extra: AgentBetItem, today: String = this.today) = earned(wins + extra, today)["agent.orbit.shooting-star"]
        assertEquals(day(0), star(pick(day(0), PUSH)))
        assertNull(star(pick(day(0), LOST)))
        assertNull(star(pick(day(0), PENDING), today = day(1)))
        assertNotNull(star(pick(day(0), PENDING), today = day(7)))
    }

    @Test
    fun `crescent skips empty days and breaks on a losing day`() {
        assertEquals(day(4), earned(run("w", 10, 2) + pick(day(2), PUSH))["agent.orbit.crescent"])
        val gap = run("w", 4, 2) + pick(day(3), PUSH) + run("w", 6, 2, from = 5)
        assertEquals(day(7), earned(gap)["agent.orbit.crescent"])
        assertNull(earned(run("w", 9, 2))["agent.orbit.crescent"])
        val broken = run("w", 8, 2) + run("l", 2, 2, from = 4) + run("w", 2, 2, from = 5)
        assertNull(earned(broken)["agent.orbit.crescent"])
    }

    @Test
    fun `months must be finished and consecutive across a year end`() {
        fun month(prefix: String) =
            List(20) { pick("$prefix-${(it + 1).toString().padStart(2, '0')}", if (it % 5 < 3) WON else LOST) }
        val winter = month("2025-11") + month("2025-12") + month("2026-01")
        val medals = earned(winter)
        assertEquals("2025-11-20", medals["agent.orbit.full-moon"])
        assertEquals("2026-01-20", medals["agent.orbit.constellation"])
        assertNull(earned(winter, today = "2026-01-31")["agent.orbit.constellation"])
        assertNull(earned(month("2025-11"), today = "2025-11-30")["agent.orbit.full-moon"])
        assertNull(earned(month("2025-10") + month("2025-12") + month("2026-01"))["agent.orbit.constellation"])
    }

    @Test
    fun `solar year needs nine months inside the window`() {
        // One pick a day at 20% ROI: 300 decided by day 299, in October.
        assertEquals(day(299), earned(run("wwwll", 340, 1))["agent.orbit.solar-year"])
        assertNull(earned(run("wwwll", 340, 2))["agent.orbit.solar-year"], "six months")
        assertNull(earned(run("wl", 340, 1))["agent.orbit.solar-year"])
        // 300 picks in total, never 300 in any 365 days.
        val sparse = List(300) { pick(day(it * 2), if (it % 5 < 3) WON else LOST) }
        assertNull(earned(sparse)["agent.orbit.solar-year"])
    }

    // --- Specialist and Market Craft ---

    @Test
    fun `grades unlock separately and the medal keeps the first date`() {
        val items = run("wwwll", 550, 5) { day, result -> pick(day, result, sport = AgentSport.MLB, type = "total", period = "f5") }
        val grades = AgentMedalEvaluator.earnedGrades(items, today)
        // Second checkpoints fall at 100, 225 and 525 decided picks. Market
        // Craft totals need full games, so nothing else is graded.
        assertEquals(mapOf("agent.specialist.nine-innings" to mapOf(1 to day(19), 2 to day(44), 3 to day(104))), grades)
        assertEquals(day(19), earned(items)["agent.specialist.nine-innings"])
        assertEquals(AgentMedalAward(day(104), 3), AgentMedalAward.earned(items)["agent.specialist.nine-innings"])
    }

    @Test
    fun `slingshot only counts moneylines at plus 120 or longer`() {
        fun slingshot(odds: String, type: String = "moneyline") =
            earned(run("wl", 100, 5) { day, result -> pick(day, result, type = type, odds = odds) })["agent.craft.slingshot"]
        assertEquals(day(19), slingshot("+120"))
        assertNull(slingshot("+119"))
        assertNull(slingshot("+120", "spread"))
    }

    // --- Range ---

    @Test
    fun `parlay medals need every leg to win`() {
        assertEquals(mapOf("agent.range.interlock" to day(0)), earned(listOf(parlay(day(0), WON, List(3) { WON }))))
        val weekly = parlay(day(0), WON, List(4) { WON }, listOf(AgentSport.NFL, AgentSport.NBA), AgentParlayScope.WEEKLY)
        assertEquals(
            setOf("agent.range.interlock", "agent.range.domino-run", "agent.range.long-haul", "agent.range.passport"),
            earned(listOf(weekly)).keys,
        )
        // Paid, but one leg pushed. Then a leg that is missing from the payload.
        assertEquals(emptyMap(), earned(listOf(parlay(day(0), WON, listOf(WON, WON, WON, PUSH)))))
        assertEquals(emptyMap(), earned(listOf(parlay(day(0), WON, List(3) { WON }, count = 4))))
        assertEquals(emptyMap(), earned(listOf(parlay(day(0), WON, List(2) { WON }))))
    }

    @Test
    fun `all rounder needs three profitable sports`() {
        fun sport(sport: AgentSport, pattern: String = "wwwll") =
            run(pattern, 75, 5) { day, result -> pick(day, result, sport = sport) }
        val two = sport(AgentSport.NFL) + sport(AgentSport.MLB)
        assertEquals(day(14), earned(two + sport(AgentSport.CFB))["agent.range.all-rounder"])
        assertNull(earned(two + sport(AgentSport.CFB, "lw"))["agent.range.all-rounder"])
    }

    // --- The whole record ---

    @Test
    fun `order and repeated rows do not matter and a losing run removes nothing`() {
        val items = run("wwwll", 400, 4) + parlay(day(3), WON, List(3) { WON })
        val expected = earned(items)
        assertTrue(expected.size > 8)
        assertEquals(expected, earned(items.reversed() + items))
        val after = earned(items + run("l", 300, 4, from = 120))
        for ((id, date) in expected) assertEquals(date, after[id], id)
    }

    @Test
    fun `nothing is awarded without proof`() {
        assertEquals(emptyMap(), earned(emptyList()))
        assertEquals(emptyMap(), earned(List(5) { pick("bad date", WON) }))
        assertEquals(emptyMap(), earned(List(5) { pick("2027-01-01", WON) }), "future days")
        val ids = earned(run("wwwll", 3_000, 6) { day, result -> pick(day, result, confidence = 5) }).keys
        assertTrue("agent.edge.lightcutter" in ids)
        assertFalse(ids.any { it.startsWith("agent.standing.") || it == "agent.composure.patience" })
    }
}
