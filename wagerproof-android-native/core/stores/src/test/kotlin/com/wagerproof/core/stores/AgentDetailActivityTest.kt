package com.wagerproof.core.stores

import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentDetailSnapshot
import com.wagerproof.core.models.AgentGenerationRunSummary
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.serialization.WagerproofJson
import com.wagerproof.core.services.AgentActivityLedgerRow
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import java.time.Duration
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Same cases as iOS `AgentDetailActivityTests`. */
class AgentDetailActivityTest {
    private class Offline : Exception("Offline")

    /** Stands in for the ledger and the agent row. */
    private class Server {
        var rows: List<AgentActivityLedgerRow> = emptyList()
        var viewer: String? = "owner"
        var isActive = false
        var canView = true
        var otherActive = 0
        var error: Exception? = null
        var savesActive = true
        val requests = mutableListOf<Pair<String, String?>>()
        val activeWrites = mutableListOf<Boolean>()

        /** Set to hold the next ledger read until it completes. */
        var hold: CompletableDeferred<Unit>? = null
        var isHolding = false

        suspend fun runs(owner: String, through: String?, limit: Int): List<AgentActivityLedgerRow> {
            requests += owner to through
            val result = rows.filter { through == null || it.createdAt <= through }.take(limit)
            hold?.let {
                hold = null
                isHolding = true
                it.await()
            }
            error?.let { throw it }
            return result
        }

        fun store() = AgentDetailStore(
            "a",
            AgentDetailStore.Backend(
                viewerId = { viewer },
                snapshot = { id ->
                    AgentDetailSnapshot(
                        agent = Agent(id = id, userId = "OWNER", name = "Agent", createdAt = "", isActive = isActive),
                        canViewAgentPicks = canView,
                    )
                },
                runs = { _, owner, through, limit -> runs(owner, through, limit) },
                dailyRuns = { _, owner, _ -> runs(owner, null, Int.MAX_VALUE) },
                otherActiveAgents = { _, _ -> otherActive },
                setActive = { _, value ->
                    error?.let { throw it }
                    activeWrites += value
                    if (savesActive) isActive = value
                },
            ),
        )
    }

    /** Newest first, one run per hour across several days. Higher number = newer. */
    private fun rows(numbers: IntRange) = numbers.reversed().map { row("r$it", time(it)) }

    private fun time(number: Int) = "2026-12-%02dT%02d:00:00+00:00".format(1 + number / 24, number % 24)

    private fun row(
        id: String, at: String, status: String = "succeeded", picks: Int? = 2, noGames: Boolean? = false, type: String = "auto",
        scope: String = "daily", date: String? = null,
    ) = AgentActivityLedgerRow(
        id = id, createdAt = at, status = status, generationType = type, runScope = scope, picksGenerated = picks,
        weakSlate = false, noGames = noGames, targetDate = date,
    )

    private fun daily(
        id: String, type: String = "manual", status: String = "succeeded", scope: String = "daily", date: String = "2026-12-23",
    ) = row(id, "2026-12-24T04:00:00Z", status = status, picks = 0, type = type, scope = scope, date = date)

    private fun decode(json: String) = AgentActivityRun(WagerproofJson.decodeFromString(AgentActivityLedgerRow.serializer(), json))

    // Review state

    @Test
    fun reviewWaitsForEvidenceAndDoesNotTreatFailureAsEmpty(): Unit = runBlocking {
        val server = Server()
        val store = server.store()
        assertEquals(AgentDetailStore.DailyReviewState.Loading, store.dailyReviewState)
        store.refreshSnapshot()
        assertEquals(AgentDetailStore.DailyReviewState.Ready, store.dailyReviewState)
        server.canView = false
        store.refreshSnapshot()
        assertEquals(AgentDetailStore.DailyReviewState.Loading, store.dailyReviewState)
        val failed = AgentDetailStore("a", AgentDetailStore.Backend(snapshot = { throw Offline() }))
        failed.refreshSnapshot()
        assertEquals(AgentDetailStore.DailyReviewState.Unavailable, failed.dailyReviewState)
    }

    @Test
    fun reviewDistinguishesAQueuedClaimPassAndMissingTicket(): Unit = runBlocking {
        suspend fun store(snapshot: AgentDetailSnapshot) =
            AgentDetailStore("a", AgentDetailStore.Backend(snapshot = { snapshot })).also { it.refreshSnapshot() }

        // A historical review can outlive the tickets and the run summary.
        val checked = Agent(
            id = "a", userId = "owner", name = "Agent", createdAt = "",
            dailyGenerationCount = 1, lastGenerationDate = com.wagerproof.core.services.ServiceDates.todayET(),
        )
        val noSummary = store(AgentDetailSnapshot(agent = checked, canViewAgentPicks = true))
        assertEquals(AgentDetailStore.DailyReviewState.Reviewed, noSummary.dailyReviewState)

        val queued = store(AgentDetailSnapshot(activeGenerationRun = AgentGenerationRunSummary(id = "q", status = "queued")))
        assertEquals(AgentDetailStore.DailyReviewState.Running, queued.dailyReviewState)
        assertFalse(
            queued.runGeneration(AgentDetailStore.GenerationWindow.Day), "Never dispatch another run while waiting for a handle",
        )
        for ((picks, state) in listOf(0 to AgentDetailStore.DailyReviewState.Passed, 2 to AgentDetailStore.DailyReviewState.Reviewed)) {
            val done = AgentGenerationRunSummary(id = "done", picksGenerated = picks)
            assertEquals(state, store(AgentDetailSnapshot(todaysGenerationRun = done)).dailyReviewState)
        }
    }

    // Manual budget

    @Test
    fun budgetUsesManualDailyLedgerEvenWithEmptyLegacyCounters(): Unit = runBlocking {
        val server = Server()
        val store = server.store()
        val now = Instant.parse("2026-12-24T04:59:59Z")
        // Neither a full page of unrelated activity nor a repeat read of the same
        // job can hide or double-charge a manual pass with zero tickets.
        server.rows = rows(1..31) + listOf(
            daily("a"), daily("a"), daily("b"), daily("c", type = "auto"), daily("d", status = "failed_terminal"),
            daily("e", scope = "weekly"), daily("f", date = "2000-01-01"), daily("g", status = "canceled"),
        )
        store.loadActivity()
        assertEquals(30, store.activityRuns.size)
        store.refreshManualBalance(now)
        assertEquals(3, store.regenerationsRemaining(now = now))

        val midnight = now.plusSeconds(1)
        assertNull(store.regenerationsRemaining(now = midnight), "Yesterday's balance expires immediately")
        store.refreshManualBalance(midnight)
        assertEquals(5, store.regenerationsRemaining(now = midnight))
    }

    @Test
    fun manualReservationsReleaseOnTerminalFailureAndHideOnReadFailure(): Unit = runBlocking {
        val server = Server()
        val store = server.store()
        val now = Instant.parse("2026-12-23T15:00:00Z")
        store.refreshSnapshot()
        server.rows = listOf(daily("a", status = "processing"), daily("b", status = "queued"), daily("c", status = "failed_retryable"), daily("d"), daily("e"))
        store.refreshManualBalance(now)
        assertEquals(0, store.regenerationsRemaining(now = now))
        server.rows = listOf(daily("a", status = "failed_terminal"), daily("b"), daily("c"), daily("d"), daily("e"))
        store.refreshManualBalance(now)
        assertEquals(1, store.regenerationsRemaining(now = now))

        server.error = Offline()
        store.refreshManualBalance(now)
        assertNull(store.regenerationsRemaining(now = now))
    }

    @Test
    fun manualResetIsNextEasternMidnightAcrossDst() {
        val spring = Instant.parse("2026-03-08T05:00:00Z")
        val fall = Instant.parse("2026-11-01T04:00:00Z")
        assertEquals(Duration.ofHours(23), Duration.between(spring, AgentDetailStore.nextManualReset(spring)))
        assertEquals(Duration.ofHours(25), Duration.between(fall, AgentDetailStore.nextManualReset(fall)))
    }

    // Rows

    @Test
    fun ledgerRowsMapToRuns() {
        val opened = decode(
            """{"id":"1","created_at":"2026-12-22T10:00:00Z","status":"succeeded",
               "generation_type":"auto","request_idempotency_key":"home-open:2026-12-22"}""",
        )
        assertTrue(opened.startedOnAppOpen)
        val weekly = decode(
            """{"id":"1","created_at":"2026-12-22T10:00:00+00:00","started_at":"2026-12-22T10:00:05+00:00",
               "completed_at":"2026-12-22T10:02:00+00:00","status":"succeeded","generation_type":"manual",
               "run_scope":"weekly","picks_generated":0,"weak_slate":true,"no_games":false}""",
        )
        assertEquals(
            AgentActivityRun(
                id = "1", startedAt = "2026-12-22T10:00:05+00:00", finishedAt = "2026-12-22T10:02:00+00:00", status = "succeeded",
                generationType = "manual", isWeekly = true, picksGenerated = 0, note = "The slate was too weak to pick from.",
            ),
            weekly,
        )
        val queued = AgentActivityRun(row("1", "2026-12-22T10:00:00+00:00", status = "queued", picks = null))
        assertEquals("2026-12-22T10:00:00+00:00", queued.startedAt)
        assertNull(queued.picksGenerated)
        assertNull(AgentActivityRun(row("2", "", status = "failed_terminal", noGames = true)).note)
    }

    // Paging

    @Test
    fun pagesAcrossDaysWithoutRepeats(): Unit = runBlocking {
        val server = Server().apply { rows = rows(1..70) }
        val store = server.store()
        store.loadActivity()
        assertEquals(30, store.activityRuns.size)
        assertTrue(store.hasMoreActivity)
        while (store.hasMoreActivity) store.loadActivity(older = true)
        assertEquals((70 downTo 1).map { "r$it" }, store.activityRuns.map { it.id })
        assertEquals(LoadState.Loaded, store.activityLoadState)
        assertTrue(server.requests.all { it.first == "owner" })
        val count = server.requests.size
        store.loadActivity(older = true)
        assertEquals(count, server.requests.size, "Nothing is requested once every row is loaded")
    }

    @Test
    fun rowsSharingATimestampAtThePageEdgeAreKept(): Unit = runBlocking {
        val all = rows(1..40).toMutableList()
        // Index 29 ends page one. Index 30 has the same time.
        all[30] = row("twin", all[29].createdAt)
        val store = Server().apply { rows = all }.store()
        store.loadActivity()
        store.loadActivity(older = true)
        assertEquals(all.map { it.id }, store.activityRuns.map { it.id })
        assertFalse(store.hasMoreActivity)
    }

    @Test
    fun entirePageSharingOneTimestampStillAdvances(): Unit = runBlocking {
        val all = (1..65).map { row("batch-$it", time(10)) } + rows(1..9)
        val store = Server().apply { rows = all }.store()
        store.loadActivity()
        repeat(2) { store.loadActivity(older = true) }
        assertEquals(all.map { it.id }, store.activityRuns.map { it.id })
        assertFalse(store.hasMoreActivity)
    }

    @Test
    fun refreshUpdatesTheTopAndKeepsOlderPages(): Unit = runBlocking {
        val server = Server().apply { rows = rows(1..70) }
        val store = server.store()
        store.loadActivity()
        store.loadActivity(older = true)
        val loaded = store.activityRuns.size
        server.rows = rows(1..71)
        store.loadActivity()
        assertEquals("r71", store.activityRuns.first().id)
        assertEquals(loaded + 1, store.activityRuns.distinctBy { it.id }.size)
        assertEquals(loaded + 1, store.activityRuns.size)
        assertTrue(store.hasMoreActivity)
    }

    @Test
    fun refreshThatLeavesAGapRestartsPaging(): Unit = runBlocking {
        val server = Server().apply { rows = rows(1..40) }
        val store = server.store()
        store.loadActivity()
        store.loadActivity(older = true)
        assertFalse(store.hasMoreActivity)
        server.rows = rows(1..100)
        store.loadActivity()
        assertEquals(30, store.activityRuns.size)
        assertTrue(store.hasMoreActivity)
    }

    // Failure, overlap and reset

    @Test
    fun failedOlderPageKeepsRowsAndCanRetry(): Unit = runBlocking {
        val server = Server().apply { rows = rows(1..40) }
        val store = server.store()
        store.loadActivity()
        server.error = Offline()
        store.loadActivity(older = true)
        assertEquals(LoadState.Failed("Offline"), store.activityLoadState)
        assertEquals(30, store.activityRuns.size)
        assertTrue(store.hasMoreActivity)
        server.error = null
        store.loadActivity(older = true)
        assertEquals(40, store.activityRuns.size)
        assertEquals(LoadState.Loaded, store.activityLoadState)
    }

    @Test
    fun newestRequestWinsOverASlowerEarlierOne(): Unit = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val server = Server().apply { rows = rows(1..3); hold = gate }
        val store = server.store()
        val slow = launch { store.loadActivity() }
        while (!server.isHolding) yield()
        assertEquals(LoadState.Loading, store.activityLoadState)
        server.rows = rows(1..4)
        store.loadActivity()
        gate.complete(Unit)
        slow.join()
        assertEquals("r4", store.activityRuns.first().id)
        assertEquals(LoadState.Loaded, store.activityLoadState)
    }

    @Test
    fun cancelledLoadIsNotAFailure(): Unit = runBlocking {
        val server = Server().apply { rows = rows(1..3); hold = CompletableDeferred() }
        val store = server.store()
        val job = launch { store.loadActivity() }
        while (!server.isHolding) yield()
        job.cancel()
        job.join()
        assertEquals(LoadState.Idle, store.activityLoadState)
        assertTrue(store.activityRuns.isEmpty())
    }

    @Test
    fun anotherAccountOrSignOutClearsTheRuns(): Unit = runBlocking {
        for (viewer in listOf("someone-else", null)) {
            val server = Server().apply { rows = rows(1..40) }
            val store = server.store()
            store.loadActivity()
            assertTrue(store.activityRuns.isNotEmpty())
            server.viewer = viewer
            store.loadActivity(older = true)
            assertTrue(store.activityRuns.isEmpty())
            assertFalse(store.hasMoreActivity)
            assertIs<LoadState.Failed>(store.activityLoadState)
            assertEquals(1, server.requests.size, "The ledger is not read for a viewer who is not the owner")
        }
    }

    @Test
    fun noLedgerReadWhenTheServerDeniesAccess(): Unit = runBlocking {
        val server = Server().apply { canView = false }
        val store = server.store()
        store.loadActivity()
        assertTrue(server.requests.isEmpty())
        assertIs<LoadState.Failed>(store.activityLoadState)
    }

    // Activation

    @Test
    fun activationRefreshesTheSnapshot(): Unit = runBlocking {
        val store = Server().apply { otherActive = 9 }.store()
        store.refreshSnapshot()
        assertTrue(store.setActive(true))
        assertEquals(true, store.snapshot?.agent?.isActive)
        assertNull(store.lastActivationError)
    }

    @Test
    fun capBlocksActivationButNeverPausing(): Unit = runBlocking {
        val server = Server().apply { otherActive = 10 }
        val store = server.store()
        store.refreshSnapshot()
        assertFalse(store.setActive(true))
        assertNotNull(store.lastActivationError)
        server.isActive = true
        store.refreshSnapshot()
        assertTrue(store.setActive(false))
        assertEquals(listOf(false), server.activeWrites)
    }

    @Test
    fun failedOrIgnoredWriteReturnsFalse(): Unit = runBlocking {
        val server = Server()
        val store = server.store()
        store.refreshSnapshot()
        server.error = Offline()
        assertFalse(store.setActive(true))
        assertEquals("Offline", store.lastActivationError)
        server.error = null
        server.savesActive = false
        assertFalse(store.setActive(true))
        assertEquals(false, store.snapshot?.agent?.isActive)
        assertNotNull(store.lastActivationError)
    }

    // Deletion

    @Test
    fun aSettledTicketIsNeverDeleted(): Unit = runBlocking {
        val won = AgentPick(id = "1", avatarId = "a", gameId = "g", result = AgentPick.PickResultStatus.WON)
        val store = Server().store()
        assertFalse(store.deleteBetItem(AgentBetItem.Pick(won)))
        assertTrue(store.locallyDeletedItemIds.isEmpty())
    }
}
