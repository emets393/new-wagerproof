package com.wagerproof.core.stores

import com.wagerproof.core.models.AgentMedalUnlock
import com.wagerproof.core.models.AgentPick.PickResultStatus
import com.wagerproof.core.models.AgentSettledTicket
import com.wagerproof.core.services.AgentMedalException
import java.io.IOException
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield

/** Same cases as iOS `AgentResultsRecapStoreTests` and `AgentMedalCelebrationTests`. */
class AgentResultsRecapStoreTest {
    private class MemoryStorage : AgentResultsRecapStore.Storage {
        val values = mutableMapOf<String, String>()
        override fun read(key: String) = values[key]
        override fun write(key: String, value: String) { values[key] = value }
    }

    private val storage = MemoryStorage()
    private var clock = Instant.parse("2026-12-24T18:00:00Z").toEpochMilli()

    // The results server.
    private var tickets = emptyList<AgentSettledTicket>()
    private var fails = false
    private var gate: CompletableDeferred<Unit>? = null
    private var calls = 0
    private val marked = mutableListOf<Long>()

    // The medal ledger. An acknowledged award is never unseen again.
    private var unseen = emptyList<AgentMedalUnlock>()
    private var medalError: Exception? = null
    private var acknowledgementsFail = false
    private val acknowledged = mutableListOf<AgentMedalUnlock>()
    private var medalReads = 0

    private fun store(user: String? = "u1", local: List<AgentMedalUnlock> = emptyList()) = AgentResultsRecapStore(
        storage = storage,
        now = { clock },
        fetch = { _, _ ->
            calls += 1
            gate?.await()
            if (fails) throw IOException("offline")
            tickets
        },
        markSeen = { marked += it },
        medals = AgentResultsRecapStore.Medals(
            unseen = {
                medalReads += 1
                medalError?.let { throw it }
                unseen
            },
            local = { local },
            acknowledge = { unlocks ->
                if (acknowledgementsFail) throw IOException("offline")
                acknowledged += unlocks
                unseen = unseen - unlocks.toSet()
            },
            isKnown = { it != "agent.future.medal" },
        ),
        scope = CoroutineScope(Dispatchers.Unconfined),
    ).also { it.bind(user) }

    private fun ticket(id: String, result: PickResultStatus = PickResultStatus.WON, agent: String = "a") = AgentSettledTicket.of(
        AgentSettledTicket.Kind.PICK, id, agent, "", "", "nfl", "2026-12-23", "-110", null, 1.0, result, null, clock,
    )

    private fun medal(id: String, grade: Int = 1, agent: String = "a") = AgentMedalUnlock(agent, id, grade, "2026-12-24")

    private suspend fun AgentResultsRecapStore.comeBack(minutes: Int = 60, includesMedals: Boolean = true) {
        clock += minutes * 60_000L
        enteredBackground()
        check(listOf("A"), includesMedals)
    }

    /** Shows the pending recap, scrolls past every medal and closes it. */
    private fun AgentResultsRecapStore.showAll() {
        present(emptyMap())
        markMedalsSeen(assertNotNull(presented).recap.medals)
        dismiss()
    }

    // --- Results ---

    @Test
    fun `first use is quiet, then new results appear once`() = runBlocking {
        tickets = listOf(ticket("1"), ticket("2", PickResultStatus.LOST))
        val store = store()
        store.check(listOf("a"))
        assertNull(store.pending)

        tickets = tickets + ticket("3")
        store.comeBack()
        assertEquals(listOf("3"), store.pending?.settled?.map { it.ticketID })
        store.present(emptyMap())
        assertNull(store.pending)
        assertEquals("1–0", store.presented?.recap?.tally?.record)
        assertEquals(listOf(tickets.last().gradedAt), marked)
        store.dismiss()

        store.comeBack()
        assertNull(store.pending)
        val relaunched = store()
        relaunched.check(listOf("a"))
        assertNull(relaunched.pending)
    }

    @Test
    fun `an unshown recap survives a relaunch`() = runBlocking {
        val store = store()
        store.check(listOf("a"))
        tickets = listOf(ticket("1"))
        store.comeBack()
        assertNotNull(store.pending)
        val relaunched = store()
        relaunched.check(listOf("a"))
        assertEquals(1, relaunched.pending?.settled?.size)
    }

    @Test
    fun `only a return checks again, and not too often`() = runBlocking {
        val store = store()
        store.check(listOf("a"))
        clock += 3_600_000
        store.check(listOf("a"))
        assertEquals(1, calls)
        store.comeBack(minutes = 0)
        store.comeBack(minutes = 1)
        assertEquals(2, calls)
    }

    @Test
    fun `a failed read records nothing and retries`() = runBlocking {
        fails = true
        val store = store()
        store.check(listOf("a"))
        assertNull(storage.read(AgentResultsRecapStore.key("u1")))
        fails = false
        store.check(listOf("a"))
        assertNotNull(storage.read(AgentResultsRecapStore.key("u1")))
        Unit
    }

    @Test
    fun `accounts never share state or late responses`() = runBlocking {
        val store = store()
        store.check(listOf("a"))
        tickets = listOf(ticket("1"))
        store.comeBack()
        store.present(emptyMap())
        assertNotNull(store.presented)

        store.bind("u2")
        assertNull(store.presented)
        store.check(listOf("a"))
        assertNull(store.pending, "u2's first use must be quiet")

        store.bind("U1")
        tickets = listOf(ticket("1"), ticket("2"))
        val held = CompletableDeferred<Unit>()
        gate = held
        val before = calls
        val late = launch { store.check(listOf("a")) }
        while (calls == before) yield()
        // Leaving and coming back to the same account still drops the old answer.
        store.bind(null)
        store.bind("u1")
        held.complete(Unit)
        late.join()
        assertNull(store.pending)
        gate = null
        store.check(listOf("a"))
        assertEquals(listOf("2"), store.pending?.settled?.map { it.ticketID })
    }

    @Test
    fun `rows from other agents are ignored`() = runBlocking {
        val store = store()
        store.check(listOf("a"))
        tickets = listOf(ticket("1", agent = "someone-else"))
        store.comeBack()
        assertNull(store.pending)
    }

    @Test
    fun `damaged state stays quiet`() = runBlocking {
        storage.write(AgentResultsRecapStore.key("u1"), "nope")
        tickets = listOf(ticket("1"))
        val store = store()
        store.check(listOf("a"))
        assertNull(store.pending)
    }

    // --- Medals ---

    @Test
    fun `a medal shows with no settled ticket and only once`() = runBlocking {
        unseen = listOf(medal("agent.standing.beacon"))
        val store = store()
        store.check(listOf("A"))
        val recap = assertNotNull(store.pending)
        assertFalse(recap.hasResults)
        assertEquals(listOf(medal("agent.standing.beacon")), recap.medals)
        store.showAll()
        assertEquals(recap.medals, acknowledged)
        store.comeBack()
        assertNull(store.pending)
        assertEquals(emptyList(), marked, "no results were shown")
    }

    @Test
    fun `only medals that were on screen are acknowledged`() = runBlocking {
        unseen = listOf(medal("agent.standing.beacon"), medal("agent.composure.patience"))
        val store = store()
        store.check(listOf("a"))
        store.present(emptyMap())
        store.markMedalsSeen(listOf(medal("agent.standing.beacon"), medal("agent.edge.flint")))
        store.dismiss()
        assertEquals(listOf(medal("agent.standing.beacon")), acknowledged)
        store.comeBack()
        assertEquals(listOf(medal("agent.composure.patience")), store.pending?.medals)
    }

    @Test
    fun `a failed acknowledgement retries without a replay`() = runBlocking {
        unseen = listOf(medal("agent.standing.beacon"))
        acknowledgementsFail = true
        val store = store()
        store.check(listOf("a"))
        store.showAll()
        assertEquals(emptyList(), acknowledged)

        acknowledgementsFail = false
        val relaunched = store()
        relaunched.check(listOf("a"))
        assertNull(relaunched.pending)
        assertEquals(listOf(medal("agent.standing.beacon")), acknowledged)
    }

    @Test
    fun `an upgrade shows but grades already shown do not`() = runBlocking {
        unseen = listOf(medal("agent.specialist.gridiron", 1), medal("agent.specialist.gridiron", 2))
        val store = store()
        store.check(listOf("a"))
        store.showAll()
        unseen = listOf(medal("agent.specialist.gridiron", 1), medal("agent.specialist.gridiron", 3))
        store.comeBack()
        assertEquals(listOf(medal("agent.specialist.gridiron", 3)), store.pending?.medals)
    }

    /**
     * Before the migration the device works medals out. Afterwards the server
     * lists the same ones, which must not be celebrated again.
     */
    @Test
    fun `medals shown before the server ledger are not repeated`() = runBlocking {
        medalError = AgentMedalException.NotDeployed()
        val store = store(local = listOf(medal("agent.specialist.gridiron", 2)))
        store.check(listOf("a"))
        assertNull(store.pending, "first use stays quiet")
        tickets = listOf(ticket("1"))
        store.comeBack()
        assertEquals(listOf(medal("agent.specialist.gridiron", 2)), store.pending?.medals)
        store.showAll()

        acknowledged.clear()
        medalError = null
        val backfilled = listOf(medal("agent.specialist.gridiron", 1), medal("agent.specialist.gridiron", 2))
        unseen = backfilled
        store.comeBack()
        assertNull(store.pending)
        assertEquals(backfilled, acknowledged)
    }

    /** The server still holds the medal, so a local guess would show it twice. */
    @Test
    fun `an outage shows results without local medals`() = runBlocking {
        val store = store(local = listOf(medal("agent.edge.flint")))
        store.check(listOf("a"))
        medalError = IOException("offline")
        tickets = listOf(ticket("1"))
        store.comeBack()
        assertEquals(1, store.pending?.settled?.size)
        assertEquals(emptyList(), store.pending?.medals)
        medalError = null
        unseen = listOf(medal("agent.edge.flint"))
        store.comeBack()
        assertEquals(listOf(medal("agent.edge.flint")), store.pending?.medals)
    }

    @Test
    fun `other agents, unknown medals and restricted plans show nothing`() = runBlocking {
        unseen = listOf(medal("agent.standing.beacon", agent = "someone-else"), medal("agent.future.medal"))
        val store = store()
        store.check(listOf("a"))
        assertNull(store.pending)

        unseen = listOf(medal("agent.standing.beacon"))
        val reads = medalReads
        store.comeBack(includesMedals = false)
        assertNull(store.pending)
        assertEquals(reads, medalReads)
        assertEquals(emptyList(), acknowledged)
    }

    @Test
    fun `switching accounts drops unshown medals`() = runBlocking {
        unseen = listOf(medal("agent.standing.beacon"))
        val store = store()
        store.check(listOf("a"))
        val medals = assertNotNull(store.pending).medals
        store.bind("u2")
        assertNull(store.pending)
        store.markMedalsSeen(medals)
        assertNull(storage.read(AgentResultsRecapStore.medalsKey("u2")))
    }
}
