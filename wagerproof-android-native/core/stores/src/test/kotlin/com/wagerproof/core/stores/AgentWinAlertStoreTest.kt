package com.wagerproof.core.stores

import com.wagerproof.core.services.AgentWinAlertServing
import com.wagerproof.core.services.AgentWinAlertSettings
import java.io.IOException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield

/** Same cases as iOS `AgentWinAlertStoreTests`, plus Android's own gate. */
class AgentWinAlertStoreTest {
    private class Service : AgentWinAlertServing {
        var settings = AgentWinAlertSettings(available = true, platforms = listOf("ios", "android"))
        var fails = false
        var gate: CompletableDeferred<Unit>? = null
        val writes = mutableListOf<Boolean>()

        override suspend fun fetch(): AgentWinAlertSettings = if (fails) throw IOException("offline") else settings
        override suspend fun setEnabled(enabled: Boolean): AgentWinAlertSettings {
            if (fails) throw IOException("offline")
            writes += enabled
            gate?.await()
            settings = settings.copy(enabled = enabled)
            return settings
        }
        override suspend fun markSeen(through: Long) = Unit
    }

    private val service = Service()
    private var blocked: AgentWinAlertStore.ChangeResult? = null
    private val store = AgentWinAlertStore(service) { blocked }

    @Test
    fun `hidden until the server can send to android`() = runBlocking {
        store.load(null)
        assertNull(store.isEnabled)
        service.settings = AgentWinAlertSettings(available = true, enabled = true)
        store.load("u1")
        assertNull(store.isEnabled, "iOS only")
        service.settings = AgentWinAlertSettings(available = false, platforms = listOf("android"))
        store.load("u2")
        assertNull(store.isEnabled)
        service.fails = true
        store.load("u3")
        assertNull(store.isEnabled)
        assertEquals(AgentWinAlertStore.ChangeResult.FAILED, store.setEnabled(true))
    }

    @Test
    fun `opting in needs permission and opting out does not`() = runBlocking {
        store.load("u1")
        assertEquals(false, store.isEnabled)
        for (reason in listOf(AgentWinAlertStore.ChangeResult.PERMISSION_DENIED, AgentWinAlertStore.ChangeResult.PUSH_DISABLED)) {
            blocked = reason
            assertEquals(reason, store.setEnabled(true))
            assertEquals(false, store.isEnabled)
        }
        blocked = null
        assertEquals(AgentWinAlertStore.ChangeResult.SAVED, store.setEnabled(true))
        assertEquals(true, store.isEnabled)
        blocked = AgentWinAlertStore.ChangeResult.PERMISSION_DENIED
        assertEquals(AgentWinAlertStore.ChangeResult.SAVED, store.setEnabled(false))
        assertEquals(listOf(true, false), service.writes)
    }

    @Test
    fun `a failed save restores the switch`() = runBlocking {
        store.load("u1")
        service.fails = true
        assertEquals(AgentWinAlertStore.ChangeResult.FAILED, store.setEnabled(true))
        assertEquals(false, store.isEnabled)
        assertFalse(store.isSaving)
    }

    @Test
    fun `leaving halfway restores the switch and another account inherits nothing`() = runBlocking {
        store.load("u1")
        service.gate = CompletableDeferred()
        val change = launch { store.setEnabled(true) }
        while (service.writes.isEmpty()) yield()
        assertEquals(true, store.isEnabled)
        change.cancelAndJoin()
        assertEquals(false, store.isEnabled)
        assertFalse(store.isSaving)
        service.fails = true
        store.load("u2")
        assertNull(store.isEnabled)
    }
}
