package com.wagerproof.core.stores

import com.wagerproof.core.models.AgentGrade
import com.wagerproof.core.models.AgentGradeLedger
import com.wagerproof.core.models.AgentGradeStatus
import com.wagerproof.core.models.AgentGradeTicket
import com.wagerproof.core.models.AgentPerformance
import com.wagerproof.core.models.AgentPick.PickResultStatus
import java.io.IOException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield

/** Same cases as iOS `AgentGradeStoreTests`. */
class AgentGradeStoreTest {
    private val ledgers = mutableMapOf<String, AgentGradeLedger>()
    private val calls = mutableListOf<List<String>>()
    private var fails = false
    private var gate: CompletableDeferred<Unit>? = null
    private var clock = 1_800_000_000_000L

    private fun CoroutineScope.store() = AgentGradeStore(this, delayMillis = 0, now = { clock }) { ids ->
        calls += ids
        gate?.await()
        if (fails) throw IOException("offline")
        ids.associateWith { ledgers[it] ?: AgentGradeLedger() }
    }

    private fun serve(id: String, wins: Int, losses: Int) {
        fun tickets(result: PickResultStatus, count: Int) = List(count) { AgentGradeTicket.pick(result, 1.0, "-110", "2026-12-20") }
        ledgers[id] = AgentGradeLedger(tickets(PickResultStatus.WON, wins) + tickets(PickResultStatus.LOST, losses))
    }

    private fun record(id: String, wins: Int, losses: Int) =
        AgentPerformance(id, totalPicks = wins + losses, wins = wins, losses = losses)

    private suspend fun AgentGradeStore.read(performance: AgentPerformance) {
        request(performance)
        worker?.join()
    }

    private fun AgentGradeStore.grade(performance: AgentPerformance): AgentGrade =
        assertIs<AgentGradeStatus.Graded>(status(performance)).grade

    private fun unrated(reason: AgentGradeStatus.Reason) = AgentGradeStatus.Unrated(reason)

    @Test
    fun `rows share one read and match ids in any case`() = runBlocking {
        serve("a", 55, 45)
        serve("b", 50, 50)
        val store = store()
        store.request(record("A", 55, 45))
        store.request(record("a", 55, 45))
        store.request(record("b", 50, 50))
        assertEquals(AgentGradeStatus.Loading, store.status(record("a", 55, 45)))
        store.worker?.join()
        assertEquals(listOf(listOf("a", "b")), calls)
        assertEquals(AgentGrade.Letter.A_MINUS, store.grade(record("A", 55, 45)).letter)
        store.request(record("a", 55, 45))
        assertNull(store.worker)
    }

    @Test
    fun `a long list is read in batches`() = runBlocking {
        val store = store()
        repeat(65) { store.request(record("agent$it", 30, 20)) }
        store.worker?.join()
        assertEquals(listOf(30, 30, 5), calls.map { it.size })
    }

    @Test
    fun `switching accounts clears grades and cancels reads in flight`() = runBlocking {
        val row = record("a", 55, 45)
        serve("a", 55, 45)
        val store = store()
        store.bind("owner")
        store.read(row)
        store.grade(row)
        store.bind("OWNER")
        store.grade(row)
        store.bind("viewer")
        assertEquals(AgentGradeStatus.Loading, store.status(row))

        val held = CompletableDeferred<Unit>()
        gate = held
        store.request(row)
        val old = assertNotNull(store.worker)
        while (calls.size < 2) yield()
        store.bind(null)
        held.complete(Unit)
        old.join()
        assertEquals(AgentGradeStatus.Loading, store.status(row))
        assertNull(store.worker)
    }

    @Test
    fun `short records never reach the network`() = runBlocking {
        val store = store()
        store.request(record("a", 10, 9))
        store.request(null)
        assertNull(store.worker)
        assertEquals(unrated(AgentGradeStatus.Reason.SmallSample(19)), store.status(record("a", 10, 9)))
    }

    @Test
    fun `a new result reloads without flashing unrated`() = runBlocking {
        serve("a", 20, 20)
        val store = store()
        store.read(record("a", 20, 20))
        serve("a", 21, 20)
        store.request(record("a", 21, 20))
        assertEquals(AgentGradeStatus.Loading, store.status(record("a", 21, 20)))
        store.worker?.join()
        assertEquals(21, store.grade(record("a", 21, 20)).ledger.wins)
    }

    @Test
    fun `denied history is unrated and retries after a minute`() = runBlocking {
        val store = store()
        val performance = record("a", 30, 20)
        store.read(performance)
        assertEquals(unrated(AgentGradeStatus.Reason.IncompleteHistory), store.status(performance))
        store.request(performance)
        assertNull(store.worker)
        clock += 61_000
        serve("a", 30, 20)
        store.read(performance)
        assertEquals(30, store.grade(performance).ledger.wins)
    }

    @Test
    fun `a failed read is not a grade`() = runBlocking {
        fails = true
        val store = store()
        val performance = record("a", 30, 20)
        store.read(performance)
        assertEquals(unrated(AgentGradeStatus.Reason.Unavailable), store.status(performance))
        assertNull(store.worker)
    }
}
