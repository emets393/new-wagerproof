package com.wagerproof.core.stores

import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentWithPerformance
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class AgentsIdentitySyncTest {
    private val agent = Agent(id = "agent-1", userId = "owner", name = "Scout", createdAt = "")
    private val pending = mutableMapOf<String, Int>()
    private val updates = mutableListOf<Pair<String, Int>>()
    private val notifications = mutableListOf<String>()
    private var offline = true
    private val shapes = PendingAgentShapes(
        readValue = pending::get,
        writeValue = { key, choice -> if (choice == null) pending.remove(key) else pending[key] = choice },
        update = { id, choice ->
            if (offline) error("Offline")
            updates += id to choice
        },
    )

    private fun store(fetch: suspend (String) -> List<AgentWithPerformance> = { listOf(AgentWithPerformance(agent)) }) =
        AgentsStore(shapes, fetch, Dispatchers.Unconfined) { notifications.add(it) }.apply { bind(agent.userId) }

    @Test
    fun offlineCreateRetriesOnlyShapeAfterRestartAndKeepsItDuringStaleReads() = runBlocking {
        val first = store()
        assertEquals(4, first.rememberCreated(agent, selected = 4).spriteIndex)
        assertEquals(4, first.agents.single().agent.spriteIndex)
        assertEquals(4, shapes.read(agent))
        assertTrue(notifications.isEmpty())
        first.close()

        offline = false
        val restored = store()
        restored.refresh()
        assertNull(shapes.read(agent))
        restored.refresh()
        assertEquals(4, restored.agents.single().agent.spriteIndex)
        assertEquals(listOf(agent.id to 4), updates)
        assertEquals(listOf(agent.userId), notifications)
        restored.close()
    }

    @Test
    fun acknowledgedUpdateClearsRetryWithoutWritingTheSameChoiceTwice() = runBlocking {
        val store = store { listOf(AgentWithPerformance(agent.copy(spriteIndexOverride = 2))) }
        store.rememberCreated(agent, selected = 2, retryNow = false)
        offline = false
        store.refresh()
        assertNull(shapes.read(agent))
        assertTrue(updates.isEmpty())
        store.close()
    }

    @Test
    fun ownerEditReplacesPendingChoiceAndSurvivesFailedRefresh() = runBlocking {
        val store = store { error("Offline") }
        store.rememberCreated(agent, selected = 1)
        val edited = agent.copy(name = "North", spriteIndexOverride = 7, avatarColor = "#ec4899")
        assertFalse(store.saveEdits(edited) { false })
        assertEquals(1, shapes.read(agent))
        assertTrue(store.saveEdits(edited) { true })
        store.refresh()
        assertNull(shapes.read(agent))
        assertEquals(edited, store.agents.single().agent)
        assertEquals(listOf(agent.userId), notifications)
        store.close()
    }

    @Test
    fun confirmedBuilderCreationTriggersASingleRefreshForTheCurrentOwner() {
        val store = store()
        store.rememberCreated(agent.copy(spriteIndexOverride = 5))
        assertEquals(5, store.agents.single().agent.spriteIndex)
        assertEquals(listOf(agent.userId), notifications)
        assertTrue(updates.isEmpty())
        store.close()
    }

    @Test
    fun accountChangeCannotWriteOrDisplayPreviousOwnersShape() = runBlocking {
        val store = store { owner -> listOf(AgentWithPerformance(agent.copy(userId = owner))) }
        store.rememberCreated(agent, selected = 6)
        store.bind("other")
        offline = false
        store.refresh()
        assertFalse(store.saveEdits(agent) { error("Wrong owner") })
        assertNull(store.agents.single().agent.spriteIndexOverride)
        assertTrue(updates.isEmpty())
        assertEquals(6, shapes.read(agent))
        assertTrue(notifications.isEmpty())
        store.close()
    }
}
