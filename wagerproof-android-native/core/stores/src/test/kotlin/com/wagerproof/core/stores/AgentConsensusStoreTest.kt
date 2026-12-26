package com.wagerproof.core.stores

import com.wagerproof.core.models.ConsensusAvatar
import com.wagerproof.core.models.GameAgentConsensus
import java.io.File
import kotlin.coroutines.ContinuationInterceptor
import kotlin.io.path.createTempDirectory
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield

class AgentConsensusStoreTest {
    private val sport = GamesStore.Sport.mlb
    private val d1 = "2026-07-01"
    private val d2 = "2026-07-02"
    private val d3 = "2026-07-03"
    private var now = 1_800_000_000_000L

    private fun row(id: String, date: String, agents: Int = 10) = GameAgentConsensus(
        gameId = id, gameDate = date, agents = agents, side = "Over 7.5", sideAgents = 8,
        marketAgentsRaw = 9, marketLabelRaw = "total", agreement = 0.89, threshold = 8, flagged = true,
        avatars = listOf(ConsensusAvatar("a1", "Sam", null, "#10b981")),
    )

    /** An RPC the test answers by hand, so overlap order is deterministic. */
    private class Rpc {
        class Request(val dates: List<String>) {
            val reply = CompletableDeferred<Map<String, GameAgentConsensus>>()
            fun answer(vararg rows: GameAgentConsensus) = reply.complete(rows.associateBy { it.gameId })
        }
        val requests = mutableListOf<Request>()
        suspend fun fetch(dates: List<String>) = Request(dates).also { requests += it }.reply.await()
    }

    private fun CoroutineScope.newStore(rpc: Rpc, directory: File? = null) = AgentConsensusStore(
        cacheDirectory = directory?.let { dir -> { dir } },
        context = coroutineContext[ContinuationInterceptor]!!,
        clock = { now },
        onError = { _, _ -> },
        fetch = { _, dates -> rpc.fetch(dates) },
    )

    private suspend fun until(condition: suspend () -> Boolean) = withTimeout(5_000) { while (!condition()) delay(1) }

    private suspend fun settle() = repeat(10) { yield() }

    @Test fun emptyAnswerIsLoadedAndHonorsTtl() = runBlocking {
        val rpc = Rpc()
        val store = newStore(rpc)
        assertEquals(LoadState.Idle, store.loadState(sport))
        val first = launch { store.refresh(sport, listOf(d1, d1, "", "TBD")) }
        until { rpc.requests.size == 1 }
        assertEquals(listOf(d1), rpc.requests[0].dates)
        assertTrue(store.isLoading(sport))
        assertFalse(store.isLoading(GamesStore.Sport.nfl))
        rpc.requests[0].answer()
        first.join()
        assertEquals(LoadState.Loaded, store.loadState(sport))

        now += 80_000
        assertEquals(10_000L, store.refreshDelayMillis(sport, listOf(d1)))
        now += 9_999
        store.refresh(sport, listOf(d1))
        assertEquals(1, rpc.requests.size)
        now += 1
        val second = launch { store.refresh(sport, listOf(d1)) }
        until { rpc.requests.size == 2 }
        assertEquals(LoadState.Refreshing, store.loadState(sport))
        assertFalse(store.isLoading(sport))
        rpc.requests[1].answer()
        second.join()
        store.close()
    }

    @Test fun failureKeepsRowsAndRetriesImmediately() = runBlocking {
        val rpc = Rpc()
        val store = newStore(rpc)
        val first = launch { store.refresh(sport, listOf(d1)) }
        until { rpc.requests.size == 1 }
        rpc.requests[0].answer(row("1", d1))
        first.join()

        val failing = launch { store.refresh(sport, listOf(d1), force = true) }
        until { rpc.requests.size == 2 }
        rpc.requests[1].reply.completeExceptionally(IllegalStateException("offline"))
        failing.join()
        assertIs<LoadState.Failed>(store.loadState(sport))
        assertEquals(10, store.consensus(sport, "1")?.agents)

        // Still inside the TTL of the first success, but the failure must not be cached.
        val retry = launch { store.refresh(sport, listOf(d1)) }
        until { rpc.requests.size == 3 }
        rpc.requests[2].answer(row("1", d1, agents = 12))
        retry.join()
        assertEquals(LoadState.Loaded, store.loadState(sport))
        assertEquals(12, store.consensus(sport, "1")?.agents)
        store.close()
    }

    @Test fun failedDateLeavingTheSlateStopsReportingFailure() = runBlocking {
        val rpc = Rpc()
        val store = newStore(rpc)
        val failing = launch { store.refresh(sport, listOf(d1)) }
        until { rpc.requests.size == 1 }
        rpc.requests[0].reply.completeExceptionally(IllegalStateException("offline"))
        failing.join()
        val next = launch { store.refresh(sport, listOf(d2)) }
        until { rpc.requests.size == 2 }
        rpc.requests[1].answer()
        next.join()
        assertEquals(LoadState.Loaded, store.loadState(sport))
        store.close()
    }

    @Test fun widerCallersFetchOnlyNewDatesAndKeepTheOverlap() = runBlocking {
        val rpc = Rpc()
        val store = newStore(rpc)
        val narrow = launch { store.refresh(sport, listOf(d1, d2)) }
        until { rpc.requests.size == 1 }
        val duplicate = launch { store.ensureLoaded(sport, d2) }
        val wide = launch { store.refresh(sport, listOf(d2, d3)) }
        until { rpc.requests.size == 2 }
        settle()
        assertEquals(listOf(listOf(d1, d2), listOf(d3)), rpc.requests.map { it.dates })

        // The wider call lands FIRST; the narrow one must merge, not replace.
        rpc.requests[1].answer(row("3", d3))
        until { store.consensus(sport, "3") != null }
        assertFalse(store.isLoading(sport, d3))
        assertTrue(store.isLoading(sport, d2))
        rpc.requests[0].answer(row("1", d1), row("2", d2))
        listOf(narrow, duplicate, wide).forEach { it.join() }
        assertEquals(setOf("1", "2", "3"), store.bySport[sport]?.keys)
        assertEquals(2, rpc.requests.size)
        store.close()
    }

    @Test fun refreshRemovesGamesThatLostTheirPicksOnFetchedDatesOnly() = runBlocking {
        val rpc = Rpc()
        val store = newStore(rpc)
        val first = launch { store.refresh(sport, listOf(d1, d2)) }
        until { rpc.requests.size == 1 }
        rpc.requests[0].answer(row("1", d1), row("2", d2))
        first.join()
        val second = launch { store.refresh(sport, listOf(d1), force = true) }
        until { rpc.requests.size == 2 }
        rpc.requests[1].answer()
        second.join()
        assertEquals(setOf("2"), store.bySport[sport]?.keys)
        store.close()
    }

    @Test fun forcedCallersGoBackToTheServerOnceTogether() = runBlocking {
        val rpc = Rpc()
        val store = newStore(rpc)
        val initial = launch { store.refresh(sport, listOf(d1)) }
        until { rpc.requests.size == 1 }
        val forced = List(2) { launch { store.refresh(sport, listOf(d1), force = true) } }
        settle()
        assertEquals(1, rpc.requests.size)
        rpc.requests[0].answer(row("1", d1))
        until { rpc.requests.size == 2 }
        settle()
        rpc.requests[1].answer(row("1", d1, agents = 20))
        (forced + initial).forEach { it.join() }
        assertEquals(2, rpc.requests.size)
        assertEquals(20, store.consensus(sport, "1")?.agents)
        store.close()
    }

    @Test fun cancelledCallerLeavesTheSharedFetchRunning() = runBlocking {
        val rpc = Rpc()
        val store = newStore(rpc)
        val leaving = launch { store.refresh(sport, listOf(d1)) }
        until { rpc.requests.size == 1 }
        leaving.cancelAndJoin()
        assertTrue(store.isLoading(sport))
        val returning = launch { store.refresh(sport, listOf(d1)) }
        settle()
        rpc.requests[0].answer(row("1", d1))
        returning.join()
        assertEquals(1, rpc.requests.size)
        assertEquals(LoadState.Loaded, store.loadState(sport))
        store.close()
    }

    @Test fun restoredRowsShowAtOnceAndAreAlwaysRevalidated() = runBlocking {
        val dir = createTempDirectory().toFile()
        try {
            val cache = AgentConsensusSnapshotCache { dir }
            // One second old: well inside the 90s TTL, which must not apply to disk rows.
            cache.write(sport, AgentConsensusSnapshot(mapOf(d1 to now - 1_000, d2 to now - 1_000), listOf(row("1", d1))))
            val rpc = Rpc()
            val store = newStore(rpc, dir)
            val load = launch { store.refresh(sport, listOf(d1)) }
            until { rpc.requests.size == 1 }
            assertEquals(10, store.consensus(sport, "1")?.agents)
            assertEquals(LoadState.Refreshing, store.loadState(sport))
            rpc.requests[0].answer(row("1", d1, agents = 30))
            load.join()
            until { cache.read(sport, now)?.rows?.singleOrNull()?.agents == 30 }
            // d2 was not refetched, so the rewrite must keep its original age.
            assertEquals(mapOf(d1 to now, d2 to now - 1_000), cache.read(sport, now)?.savedByDate)
            store.close()
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun snapshotExpiresPerDateAndToleratesCorruption() = runBlocking {
        val dir = createTempDirectory().toFile()
        try {
            val cache = AgentConsensusSnapshotCache { dir }
            val value = AgentConsensusSnapshot(
                mapOf(d1 to now, d2 to now + 60_000), listOf(row("1", d1), row("2", d2)),
            )
            cache.write(sport, value)
            assertEquals(value, cache.read(sport, now + 60_000))
            assertNull(cache.read(GamesStore.Sport.nfl, now))
            val later = cache.read(sport, now + 900_000)
            assertEquals(setOf(d2), later?.savedByDate?.keys)
            assertEquals(listOf("2"), later?.rows?.map { it.gameId })
            assertNull(cache.read(sport, now + 960_000))
            assertNull(cache.read(sport, now - 1))
            dir.listFiles()!!.single().writeText("bad")
            assertNull(cache.read(sport, now))
        } finally {
            dir.deleteRecursively()
        }
    }
}
