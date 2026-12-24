package com.wagerproof.core.stores

import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentMedalAward
import com.wagerproof.core.models.AgentMedalUnlock
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.services.AgentMedalException
import java.io.IOException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield

/** Same cases as iOS `AgentMedalStoreTests`. */
class AgentMedalStoreTest {
    private var answer: suspend () -> List<AgentMedalUnlock> = { emptyList() }
    private val store = AgentMedalStore { answer() }

    private fun medal(id: String) = AgentMedalUnlock("a", id, 1, "2026-12-24")

    private val history: List<AgentBetItem> = (1..10).map {
        AgentBetItem.Pick(
            AgentPick(
                "$it", "a", "g$it", gameDate = "2026-11-${it.toString().padStart(2, '0')}", betType = "spread",
                odds = "-110", result = AgentPick.PickResultStatus.PUSH,
            ),
        )
    }

    @Test
    fun `the server decides and survives a dropped connection`() = runBlocking {
        answer = { listOf(medal("agent.composure.patience")) }
        store.load("A", history)
        val expected = AgentMedalStore.Shelf(mapOf("agent.composure.patience" to AgentMedalAward("2026-12-24", null)), true)
        assertEquals(expected, store.shelf("a"))
        answer = { throw IOException("offline") }
        store.load("a", history)
        assertEquals(expected, store.shelf("a"))
    }

    @Test
    fun `history stands in before the migration but never for a refusal`() = runBlocking {
        answer = { throw AgentMedalException.NotDeployed() }
        store.load("a", history)
        val local = assertNotNull(store.shelf("a"))
        assertEquals(false, local.isComplete)
        assertNotNull(local.awards["agent.foundation.cornerstone"])
        answer = { throw AgentMedalException.Denied() }
        store.load("a", history)
        assertEquals(AgentMedalStore.Shelf(emptyMap(), isComplete = true), store.shelf("a"))
    }

    @Test
    fun `another account inherits nothing`() = runBlocking {
        val held = CompletableDeferred<Unit>()
        answer = { listOf(medal("agent.standing.beacon")) }
        store.bind("U1")
        store.load("a", emptyList())
        store.bind("u1")
        assertNotNull(store.shelf("a"))

        // An answer for the first account arrives after the switch.
        var asked = false
        answer = { asked = true; held.await(); listOf(medal("agent.standing.beacon")) }
        val late = launch { store.load("a", emptyList()) }
        while (!asked) yield()
        store.bind("u2")
        assertNull(store.shelf("a"))
        held.complete(Unit)
        late.join()
        assertNull(store.shelf("a"))
    }
}
