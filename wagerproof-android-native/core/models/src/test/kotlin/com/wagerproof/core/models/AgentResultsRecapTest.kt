package com.wagerproof.core.models

import com.wagerproof.core.models.AgentPick.PickResultStatus
import com.wagerproof.core.models.AgentPick.PickResultStatus.LOST
import com.wagerproof.core.models.AgentPick.PickResultStatus.PENDING
import com.wagerproof.core.models.AgentPick.PickResultStatus.PUSH
import com.wagerproof.core.models.AgentPick.PickResultStatus.WON
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json

/** Same cases as iOS `AgentResultsRecapTests`. */
class AgentResultsRecapTest {
    private val hour = 3_600_000L
    private val day = 24 * hour
    private val now = Instant.parse("2026-12-24T18:00:00Z").toEpochMilli()

    private fun ticket(
        id: String,
        result: PickResultStatus,
        odds: String? = "-110",
        stake: Double = 1.0,
        agent: String = "a",
        day: String = "2026-12-23",
        gradedAt: Long = now - hour,
        kind: AgentSettledTicket.Kind = AgentSettledTicket.Kind.PICK,
        settled: Double? = null,
    ) = AgentSettledTicket.of(
        kind, id, agent, "Bills -1.5", "KC @ BUF", "nfl", day, odds, settled, stake, result, null, gradedAt,
    )

    private fun ledger(seen: List<AgentSettledTicket> = emptyList(), daysAgo: Int = 1) =
        AgentResultsLedger.baseline(seen, now - daysAgo * day)

    private fun AgentResultsLedger.recap(vararg tickets: AgentSettledTicket) = reconcile(tickets.toList(), now).recap

    private fun pick(id: Int, day: String, result: PickResultStatus) = AgentBetItem.Pick(
        AgentPick("$id", "a", "g$id", gameDate = day, betType = "spread", odds = "-110", result = result),
    )

    private fun medal(agent: String, id: String = "agent.standing.beacon") = AgentMedalUnlock.of(agent, id, 1, "2026-12-24")

    @Test
    fun `totals use recorded prices and count a parlay once`() {
        val recap = assertNotNull(
            ledger().recap(
                ticket("1", WON, odds = "+150", stake = 2.0), ticket("2", LOST, stake = 1.5), ticket("3", PUSH),
                ticket("4", WON, odds = "+900", kind = AgentSettledTicket.Kind.PARLAY, settled = 3.5), ticket("5", PENDING),
            ),
        )
        assertEquals("2–1–1", recap.tally.record)
        assertEquals(3 - 1.5 + 2.5, recap.tally.netUnits, 1e-9)
        assertFalse(recap.hasEstimatedPrice)
    }

    @Test
    fun `net units match the agent page`() {
        for ((odds, result) in listOf("-110" to WON, "+150" to WON, "junk" to WON, "-200" to LOST, "+100" to PUSH)) {
            val pick = AgentBetItem.Pick(AgentPick("1", "a", "g", odds = odds, units = 1.5, result = result))
            val row = ticket("1", result, odds = odds, stake = 1.5)
            assertEquals(pick.netUnitsContribution, row.netUnits, 1e-9)
            assertEquals(odds == "junk", row.isPriceEstimated)
        }
        assertEquals(2.0, ticket("1", WON, odds = null, stake = 2.0, kind = AgentSettledTicket.Kind.PARLAY).netUnits)
    }

    @Test
    fun `seen results never repeat`() {
        val seen = ticket("1", WON)
        val first = ledger().reconcile(listOf(seen), now)
        assertEquals(1, first.recap?.settled?.size)
        val second = first.ledger.reconcile(listOf(seen), now)
        assertNull(second.recap)
        assertEquals(first.ledger, second.ledger)
        // A pick and a parlay with the same ID are different tickets.
        assertEquals(1, first.ledger.recap(ticket("1", WON, kind = AgentSettledTicket.Kind.PARLAY))?.settled?.size)
    }

    @Test
    fun `corrections stay out of the totals`() {
        val old = now - 40 * hour
        val start = ledger(listOf(ticket("1", PUSH, gradedAt = old), ticket("2", WON, gradedAt = old)))
        val result = start.reconcile(listOf(ticket("1", WON), ticket("2", WON), ticket("3", LOST)), now)
        val recap = assertNotNull(result.recap)
        assertEquals("0–1", recap.tally.record)
        assertEquals(listOf(PUSH), recap.corrections.map { it.previousResult })
        assertEquals(100.0 / 110.0, recap.corrections.first().netUnitsChange, 1e-9)
        assertNull(result.ledger.recap(ticket("1", WON)))
        // The same result at a different price is a correction too.
        assertEquals(1, result.ledger.recap(ticket("2", WON, odds = "+120"))?.corrections?.size)
    }

    @Test
    fun `late rows behind the newest are still found`() {
        val first = ledger().reconcile(listOf(ticket("1", WON)), now).ledger
        assertTrue(AgentResultsLedger.readStart(first, now) < now - 26 * hour)
        val recap = first.recap(ticket("1", WON), ticket("2", LOST, gradedAt = now - 2 * hour))
        assertEquals(listOf("2"), recap?.settled?.map { it.ticketID })
    }

    @Test
    fun `a bulk regrade of old games is quiet`() {
        val old = ticket("1", WON, day = "2026-10-01")
        val result = ledger().reconcile(listOf(old), now)
        assertNull(result.recap)
        assertNotNull(result.ledger.outcomes[old.id])
        // Older than the grading by more than a month, long after first use.
        assertNull(ledger(daysAgo = 200).recap(old))
        // A game from just before first use that settles late is still news.
        assertNotNull(ledger().recap(ticket("2", WON, day = "2026-12-18")))
    }

    @Test
    fun `reads never go past a month or trust a future clock`() {
        val floor = now - AgentResultsLedger.WINDOW
        assertEquals(floor, AgentResultsLedger.readStart(null, now))
        assertEquals(floor, AgentResultsLedger.readStart(ledger(daysAgo = 90), now))
        assertEquals(now - AgentResultsLedger.OVERLAP, AgentResultsLedger.readStart(ledger(daysAgo = -300), now))
    }

    @Test
    fun `groups and saved data are stable`() {
        val tickets = listOf(ticket("1", WON, agent = "b"), ticket("2", WON, agent = "a"), ticket("3", LOST, agent = "b"))
        val result = ledger().reconcile(tickets, now)
        assertEquals(listOf("b", "a"), result.recap?.groups?.map { it.agentID })
        val text = Json.encodeToString(AgentResultsLedger.serializer(), result.ledger)
        assertEquals(result.ledger, Json.decodeFromString(AgentResultsLedger.serializer(), text))
        assertFalse("Bills" in text || "BUF" in text)
    }

    @Test
    fun `the seen list is bounded`() {
        val many = List(AgentResultsLedger.MAXIMUM_OUTCOMES + 10) { ticket("$it", LOST, gradedAt = now - it * 36_000L) }
        val kept = AgentResultsLedger.baseline(many, now).outcomes
        assertEquals(AgentResultsLedger.MAXIMUM_OUTCOMES, kept.size)
        assertNotNull(kept["pick_0"])
    }

    // --- Medals ---

    @Test
    fun `the fallback only celebrates new milestones`() {
        val history = (1..11).map { pick(it, "2026-12-${it + 12}", PUSH) }
        val first = assertNotNull(ledger().recap(ticket("10", PUSH)))
        val earned = AgentMedalUnlocks.newAwards(first, mapOf("a" to history.take(10)))
        assertEquals(
            AgentMedalUnlock("a", "agent.foundation.cornerstone", 1, "2026-12-22"),
            earned.first { it.achievementID == "agent.foundation.cornerstone" },
        )
        val later = assertNotNull(ledger().recap(ticket("11", PUSH)))
        assertTrue(AgentMedalUnlocks.newAwards(later, mapOf("a" to history)).isEmpty())
        assertTrue(AgentMedalUnlocks.newAwards(first, mapOf("b" to history)).isEmpty())
    }

    @Test
    fun `the last win closes a perfect day`() {
        val clock = System.currentTimeMillis()
        val today = LocalDate.now(ZoneId.of("America/New_York")).toString()
        val history = (1..4).map { pick(it, today, WON) }
        val last = ticket("4", WON, day = today, gradedAt = clock)
        val recap = assertNotNull(AgentResultsLedger.baseline(emptyList(), clock - 2 * hour).reconcile(listOf(last), clock).recap)
        val awards = AgentMedalUnlocks.newAwards(recap, mapOf("a" to history))
        assertEquals(today, awards.first { it.achievementID == "agent.orbit.shooting-star" }.earnedOn)
    }

    @Test
    fun `medals join their agent or stand alone`() {
        val results = assertNotNull(ledger().recap(ticket("1", WON, agent = "b")))
        val both = results.adding(listOf(medal("b"), medal("C"), medal("a")))
        assertEquals(results.id, both.id)
        assertEquals(listOf("b", "a", "c"), both.groups.map { it.agentID })
        assertEquals(listOf(1, 0, 0), both.groups.map { it.tickets.size })
        assertEquals(listOf(medal("c")), both.medalsFor("c"))
        assertEquals(results.tally, both.tally)

        val alone = AgentResultsRecap.medalsOnly(listOf(medal("a")), now)
        assertFalse(alone.hasResults)
        assertEquals(listOf("a"), alone.groups.map { it.agentID })
        assertEquals(0, alone.tally.settled)
    }

    @Test
    fun `server rows show the best grade and fixed finishes have none`() {
        fun row(id: String, grade: Int, day: String) = AgentMedalUnlock.of("a", id, grade, day)
        val best = AgentMedalAward.best(
            listOf(
                row("agent.specialist.gridiron", 2, "2026-11-01"), row("agent.specialist.gridiron", 1, "2026-10-01"),
                row("agent.craft.caliper", 9, "2026-10-01"), row("agent.composure.patience", 1, "2026-12-01T09:00"),
            ),
        )
        assertEquals(
            mapOf(
                "agent.specialist.gridiron" to AgentMedalAward("2026-11-01", 2),
                "agent.craft.caliper" to AgentMedalAward("2026-10-01", 3),
                "agent.composure.patience" to AgentMedalAward("2026-12-01", null),
            ),
            best,
        )
    }
}
