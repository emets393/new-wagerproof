package com.wagerproof.core.services

import com.wagerproof.core.models.AgentMedalUnlock
import com.wagerproof.core.models.AgentPick.PickResultStatus
import com.wagerproof.core.models.AgentSettledTicket
import com.wagerproof.core.models.serialization.WagerproofJson
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.SerializationException

/** Wire formats behind agent grades, medals, the results recap and win alerts. */
class AgentRecordServicesTest {
    private val agent = "11111111-2222-3333-4444-55555555555A"

    // --- Paging ---

    @Test
    fun `pages follow the last id until a short page`() {
        val table = List(1_203) { it.toString().padStart(6, '0') }
        val cursors = mutableListOf<String?>()
        val rows = AgentHistoryReader.allPages<String>({ it }) { after ->
            cursors += after
            table.filter { after == null || it > after }.take(AgentHistoryReader.PAGE)
        }
        assertEquals(table, rows)
        assertEquals(listOf(null, "000499", "000999"), cursors)
    }

    @Test
    fun `only server agents are requested, once each`() {
        assertEquals(
            listOf(agent.lowercase()),
            AgentHistoryReader.serverIDs(listOf(agent, agent.lowercase(), "preview-1", "1-2-3-4-5", "")),
        )
    }

    // --- Grades ---

    @Test
    fun `grade rows decode numbers, strings and repriced parlays`() {
        val rows = WagerproofJson.decodeFromString<List<AgentGradeRow>>(
            """
            [{"id":"1","avatar_id":"A","day":"2026-12-20","result":"won","units":1.5,"odds":"-110"},
             {"id":"2","avatar_id":"a","day":"2026-12-20","result":"lost","units":"2.0","odds":null},
             {"id":"3","avatar_id":"a","day":"2026-12-20","result":"won","units":1,"odds":"+600","settled":3.64},
             {"id":"4","avatar_id":"a","day":null,"result":"lost","units":null,"odds":"-110","settled":null}]
            """,
        )
        assertEquals("a", rows[0].agentKey)
        assertEquals(1.5, rows[0].pick.stake)
        assertTrue(rows[0].pick.isPriced)
        assertEquals(2.0, rows[1].pick.stake)
        assertFalse(rows[1].pick.isPriced)
        assertEquals(2.64, rows[2].parlay.payout, 1e-9)
        assertEquals(0.0, rows[3].pick.stake)
    }

    // --- Results ---

    @Test
    fun `settled rows decode exactly and reject a missing stake`() {
        val base = """"id":"P1","avatar_id":"A","sport":"nfl","matchup":"KC @ BUF","day":"2026-12-23","result":"won",
            "actual_result":"Bills 27, Chiefs 24""""
        val parlay = WagerproofJson.decodeFromString<AgentSettledRow>(
            """{$base,"units":"2.0","odds":"+900","settled":"3.5","legs_count":3,"graded_at":"2026-12-24T07:00:03.123456+00:00",
            "legs":[{"pick_selection":"Bills ML","matchup":"KC @ BUF","leg_result":"won"}]}""",
        )
        val ticket = assertNotNull(parlay.ticket(AgentSettledTicket.Kind.PARLAY))
        assertEquals("parlay_p1", ticket.id)
        assertEquals("a", ticket.agentID)
        assertEquals("3-leg parlay", ticket.selection)
        assertEquals(5.0, ticket.netUnits)
        assertEquals(listOf(PickResultStatus.WON), ticket.legs.map { it.result })
        assertEquals(Instant.parse("2026-12-24T07:00:03.123Z").toEpochMilli(), ticket.gradedAt)
        assertFailsWith<SerializationException> {
            WagerproofJson.decodeFromString<AgentSettledRow>("{$base}").ticket(AgentSettledTicket.Kind.PICK)
        }
        assertNull(WagerproofJson.decodeFromString<AgentSettledRow>("""{$base,"units":1}""").ticket(AgentSettledTicket.Kind.PICK))
    }

    @Test
    fun `timestamps read with any number of fraction digits`() {
        val whole = Instant.parse("2026-12-24T07:00:03Z").toEpochMilli()
        assertEquals(whole, AgentSettledRow.timestamp("2026-12-24T07:00:03+00:00"))
        assertEquals(whole + 100, AgentSettledRow.timestamp("2026-12-24 07:00:03.1+00:00"))
        assertEquals(whole, AgentSettledRow.timestamp("2026-12-24T02:00:03-05:00"))
        assertNull(AgentSettledRow.timestamp("yesterday"))
    }

    // --- Medals ---

    @Test
    fun `medal rows and acknowledgements match the contract`() {
        val rows = WagerproofJson.decodeFromString<List<AgentMedalRow>>(
            """
            [{"avatar_id":"ABC","achievement_id":"agent.standing.beacon","grade":1,"earned_on":"2026-12-24"},
             {"achievement_id":"agent.craft.caliper","grade":3,"earned_on":"2026-12-01"}]
            """,
        )
        assertEquals(AgentMedalUnlock("abc", "agent.standing.beacon", 1, "2026-12-24"), rows[0].unlock())
        assertNull(rows[1].unlock())
        assertEquals("abc", rows[1].unlock("ABC")?.agentID)
        assertEquals(
            """{"p_awards":[{"avatar_id":"a","achievement_id":"agent.craft.caliper","grade":3}]}""",
            AgentMedalService.acknowledgement(listOf(AgentMedalUnlock("a", "agent.craft.caliper", 3, "2026-12-01"))).toString(),
        )
    }

    @Test
    fun `medal errors are told apart`() {
        assertIs<AgentMedalException.NotDeployed>(AgentMedalService.classify("PGRST202"))
        assertIs<AgentMedalException.NotDeployed>(AgentMedalService.classify("42883"))
        assertIs<AgentMedalException.Denied>(AgentMedalService.classify("42501"))
        assertNull(AgentMedalService.classify("57014"))
        assertNull(AgentMedalService.classify(null))
    }

    // --- Win alerts ---

    @Test
    fun `win alerts stay hidden until the server can reach android`() {
        fun offered(json: String) = WagerproofJson.decodeFromString<AgentWinAlertSettings>(json).isOfferedHere
        // Today's response, which only covers iOS.
        assertFalse(offered("""{"available":true,"enabled":true}"""))
        assertFalse(offered("""{"available":true,"enabled":false,"platforms":["ios"]}"""))
        assertFalse(offered("""{"available":false,"enabled":false,"platforms":["ios","android"]}"""))
        assertTrue(offered("""{"available":true,"enabled":false,"platforms":["ios","android"]}"""))
    }
}
