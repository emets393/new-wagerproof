package com.wagerproof.core.models

import com.wagerproof.core.models.AgentPick.PickResultStatus
import com.wagerproof.core.models.AgentPick.PickResultStatus.LOST
import com.wagerproof.core.models.AgentPick.PickResultStatus.PENDING
import com.wagerproof.core.models.AgentPick.PickResultStatus.PUSH
import com.wagerproof.core.models.AgentPick.PickResultStatus.WON
import java.time.Instant
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject

/** Same cases and numbers as iOS `AgentGradeTests`. */
class AgentGradeTest {
    private val now = Instant.parse("2026-12-24T18:00:00Z").toEpochMilli()

    private fun tickets(
        result: PickResultStatus,
        count: Int,
        odds: String? = "-110",
        stake: Double = 1.0,
        day: String = "2026-12-20",
    ) = List(count) { AgentGradeTicket.pick(result, stake, odds, day) }

    private fun record(ledger: AgentGradeLedger) = AgentPerformance(
        avatarId = "a", totalPicks = ledger.settled, wins = ledger.wins, losses = ledger.losses,
        pushes = ledger.pushes, netUnits = ledger.net,
    )

    private fun status(ledger: AgentGradeLedger) = AgentGradeStatus.of(record(ledger), ledger, now)

    private fun grade(tickets: List<AgentGradeTicket>): AgentGrade =
        assertIs<AgentGradeStatus.Graded>(status(AgentGradeLedger(tickets))).grade

    private fun unrated(reason: AgentGradeStatus.Reason) = AgentGradeStatus.Unrated(reason)

    // --- Benchmarks ---

    @Test
    fun `fifty five percent at standard odds is strong`() {
        val grade = grade(tickets(WON, 55) + tickets(LOST, 45))
        assertEquals(90, grade.score)
        assertEquals(AgentGrade.Letter.A_MINUS, grade.letter)
        assertEquals(1.0, grade.confidence, 1e-9)
        assertNull(grade.cap)
    }

    @Test
    fun `coin flips lose to the vig`() {
        val grade = grade(tickets(WON, 50) + tickets(LOST, 50))
        assertEquals(65, grade.score)
        assertEquals(AgentGrade.Letter.D, grade.letter)
    }

    @Test
    fun `the curve never falls and stays in range`() {
        val points = (-120..120).map { AgentGrade.points(it / 2.0) }
        assertEquals(points.sorted(), points)
        assertEquals(0.0, points.first())
        assertEquals(100.0, points.last())
        assertEquals(75.0, AgentGrade.points(0.0))
        assertEquals(90.0, AgentGrade.points(5.0))
    }

    @Test
    fun `letter boundaries`() {
        val expected = listOf(
            100 to "A+", 97 to "A+", 96 to "A", 93 to "A", 92 to "A-", 90 to "A-", 89 to "B+", 83 to "B", 80 to "B-",
            77 to "C+", 73 to "C", 70 to "C-", 69 to "D+", 60 to "D-", 59 to "F", 0 to "F",
        )
        for ((score, letter) in expected) assertEquals(letter, AgentGrade.Letter.of(score).raw, "$score")
        assertEquals("B plus", AgentGrade.Letter.B_PLUS.spoken)
        assertEquals("A minus", AgentGrade.Letter.A_MINUS.spoken)
    }

    // --- Odds and stakes ---

    @Test
    fun `losing favorites cannot hide behind their win rate`() {
        // 62% wins at -200 needs 66.7%.
        val grade = grade(tickets(WON, 62, "-200") + tickets(LOST, 38, "-200"))
        assertTrue(grade.ledger.net < 0)
        assertTrue(assertNotNull(grade.ledger.adjustedWinRate) < 0.5)
        assertTrue(grade.score < 60)
    }

    @Test
    fun `underdogs are not punished for winning less than half`() {
        // 38% at +200 needs 33.3%.
        val grade = grade(tickets(WON, 114, "+200") + tickets(LOST, 186, "+200"))
        assertTrue(assertNotNull(grade.ledger.adjustedWinRate) > 0.55)
        assertTrue(grade.score >= 90)
    }

    @Test
    fun `return uses stakes, not ticket counts`() {
        // Wins more than it loses, but the losses are the big bets.
        val badSizing = grade(tickets(WON, 58, stake = 1.0) + tickets(LOST, 42, stake = 3.0))
        assertEquals(184.0, badSizing.ledger.risked, 1e-9)
        assertEquals((58 / 1.1 - 126) / 184, assertNotNull(badSizing.ledger.roi), 1e-9)
        assertTrue(badSizing.score < 60)
        val goodSizing = grade(tickets(WON, 58, stake = 3.0) + tickets(LOST, 42, stake = 1.0))
        assertTrue(goodSizing.score > 90)
    }

    @Test
    fun `a losing agent is capped`() {
        // A good win rate with slightly negative units, from one large loss.
        val grade = grade(tickets(WON, 56) + tickets(LOST, 43) + tickets(LOST, 1, stake = 8.0))
        assertTrue(grade.ledger.net < 0)
        assertEquals(AgentGrade.Cap.LOSING, grade.cap)
        assertEquals(72, grade.score)
    }

    // --- Samples and volatility ---

    @Test
    fun `small samples are not rated`() {
        val ledger = AgentGradeLedger(tickets(WON, 19) + tickets(PUSH, 30) + tickets(PENDING, 9))
        assertEquals(unrated(AgentGradeStatus.Reason.SmallSample(19)), status(ledger))
    }

    @Test
    fun `a short hot streak scores below a long record`() {
        val short = grade(tickets(WON, 14) + tickets(LOST, 6))
        val long = grade(tickets(WON, 140) + tickets(LOST, 60))
        assertTrue(short.score < 85)
        assertEquals(100, long.score)
        assertEquals(sqrt(0.2), short.confidence, 1e-9)
    }

    @Test
    fun `longshots need more results`() {
        val longshots = AgentGradeLedger(tickets(WON, 25, "+400") + tickets(LOST, 75, "+400"))
        assertEquals(100 * (1 / 1.1) / 4, longshots.effectiveSample, 1e-9)
        val favorites = AgentGradeLedger(tickets(WON, 75, "-300") + tickets(LOST, 25, "-300"))
        assertEquals(100.0, favorites.effectiveSample, 1e-9)
    }

    @Test
    fun `one big bet shrinks the effective sample`() {
        val ledger = AgentGradeLedger(tickets(WON, 10) + tickets(LOST, 10) + tickets(WON, 1, stake = 5.0))
        assertEquals(625.0 / 45, ledger.effectiveSample, 1e-9)
    }

    @Test
    fun `one longshot cannot carry a record`() {
        val jackpot = AgentGradeTicket.parlay(WON, 1.0, "+2500", null, "2026-12-20")
        val grade = grade(tickets(WON, 50) + tickets(LOST, 49) + jackpot)
        assertTrue(grade.ledger.net > 0)
        assertEquals(AgentGrade.Cap.ONE_TICKET, grade.cap)
        assertEquals(79, grade.score)
    }

    // --- Results and inputs ---

    @Test
    fun `pushes and pending tickets change nothing`() {
        val decided = tickets(WON, 55) + tickets(LOST, 45)
        val mixed = grade(decided + tickets(PUSH, 40, stake = 5.0) + tickets(PENDING, 12, stake = 5.0))
        assertEquals(grade(decided).score, mixed.score)
        assertEquals(100.0, mixed.ledger.risked, 1e-9)
        assertEquals(40, mixed.ledger.pushes)
        assertEquals(12, mixed.ledger.pending)
    }

    @Test
    fun `partial history is not graded`() {
        val ledger = AgentGradeLedger(tickets(WON, 30) + tickets(LOST, 20))
        val cached = record(ledger)
        val ahead = cached.copy(losses = cached.losses + 1)
        val incomplete = unrated(AgentGradeStatus.Reason.IncompleteHistory)
        assertEquals(incomplete, AgentGradeStatus.of(ahead, ledger, now))
        // Denied rows arrive as an empty list.
        assertEquals(incomplete, AgentGradeStatus.of(ahead, AgentGradeLedger(), now))
        // Tickets newer than the cache are still graded.
        assertIs<AgentGradeStatus.Graded>(AgentGradeStatus.of(cached.copy(losses = cached.losses - 1), ledger, now))
    }

    @Test
    fun `missing records and tickets`() {
        fun status(wins: Int, losses: Int) = AgentGradeStatus.of(AgentPerformance("a", wins = wins, losses = losses), null)
        assertEquals(unrated(AgentGradeStatus.Reason.NoRecord), AgentGradeStatus.of(null, null))
        assertEquals(unrated(AgentGradeStatus.Reason.NoRecord), status(0, 0))
        assertEquals(unrated(AgentGradeStatus.Reason.SmallSample(7)), status(4, 3))
        assertEquals(AgentGradeStatus.Loading, status(14, 13))
    }

    @Test
    fun `missing prices and stakes`() {
        grade(tickets(WON, 27) + tickets(LOST, 20) + tickets(LOST, 3, null))
        val bad = listOf(
            tickets(LOST, 6, null), tickets(LOST, 6, "even"), tickets(LOST, 6, "-0"), tickets(LOST, 6, "+50"),
            tickets(LOST, 6, stake = 0.0), tickets(LOST, 6, stake = Double.NaN),
        )
        for (rows in bad) {
            val ledger = AgentGradeLedger(tickets(WON, 26) + tickets(LOST, 18) + rows)
            assertEquals(50, ledger.decided)
            assertTrue(ledger.net.isFinite())
            assertEquals(unrated(AgentGradeStatus.Reason.MissingPrices), status(ledger))
        }
    }

    @Test
    fun `old results are marked stale`() {
        fun isStale(newest: String, oldest: String) =
            grade(tickets(WON, 55, day = newest) + tickets(LOST, 45, day = oldest)).isStale
        assertFalse(isStale("2026-10-25", "2026-09-01"))
        assertTrue(isStale("2026-10-24", "2026-09-01"))
        assertFalse(isStale("", ""))
    }

    // --- Parity with the unit math used elsewhere ---

    @Test
    fun `net units match the shared formula`() {
        for (result in PickResultStatus.entries) {
            for (odds in listOf("-110", "+150", "-250", "120", "pk", null)) {
                val pick = AgentBetItem.Pick(
                    AgentPick("1", "a", "g", gameDate = "2026-12-20", odds = odds, units = 2.5, result = result),
                )
                assertEquals(pick.netUnitsContribution, AgentGradeLedger(listOf(AgentGradeTicket.of(pick))).net, 1e-9)
                for (settled in listOf(null, 0.0, 1.0, 3.64)) {
                    val parlay = AgentBetItem.Parlay(
                        AgentParlay(
                            "1", "a", legsCount = 2, combinedOdds = odds, units = 1.5, result = result,
                            targetDate = "2026-12-20",
                            aiAuditPayload = settled?.let { buildJsonObject { put("settled_decimal", JsonPrimitive(it)) } },
                        ),
                    )
                    assertEquals(parlay.netUnitsContribution, AgentGradeLedger(listOf(AgentGradeTicket.of(parlay))).net, 1e-9)
                }
            }
        }
    }

    // --- Copy ---

    @Test
    fun `the explanation names the return, the needed rate and the limit`() {
        val strong = grade(tickets(WON, 55) + tickets(LOST, 45))
        assertEquals("+5.0u on 100.0u risked, a +5.0% return. Wins 55.0% and needs 52.4% at its odds.", strong.explanation)
        assertEquals("Grade A minus, 90 out of 100", AgentGradeStatus.Graded(strong).spoken)
        val short = grade(tickets(WON, 14) + tickets(LOST, 6))
        assertTrue(short.explanation.endsWith("Held closer to C− until there are more results."))
        assertEquals(
            "7 of 20 wins and losses needed for a grade.",
            unrated(AgentGradeStatus.Reason.SmallSample(7)).explanation,
        )
    }
}
