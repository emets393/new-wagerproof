package com.wagerproof.core.stores

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentMedalUnlock
import com.wagerproof.core.models.AgentResultsLedger
import com.wagerproof.core.models.AgentResultsRecap
import com.wagerproof.core.models.AgentSettledTicket
import com.wagerproof.core.services.AgentMedalException
import com.wagerproof.core.services.AgentMedalHistory
import com.wagerproof.core.services.AgentMedalService
import com.wagerproof.core.services.AgentResultsService
import com.wagerproof.core.services.AgentWinAlertService
import com.wagerproof.core.services.runCatchingCancellable
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json

/**
 * Decides when the return recap has something to say. State is per account and
 * per device. A recap counts as seen once it's on screen, so skipping it never
 * brings it back.
 *
 * New medals ride along. The server decides what's new and remembers what was
 * shown, so a medal is acknowledged only once its own row has been on screen.
 *
 * Keep one instance for the process, not one per composition: a rotation isn't
 * a return to the app. Use it on the main thread.
 */
@Stable
class AgentResultsRecapStore(
    private val storage: Storage = PrefsStorage,
    private val now: () -> Long = System::currentTimeMillis,
    /** Agent IDs and the earliest grading time, in epoch milliseconds. */
    private val fetch: suspend (List<String>, Long) -> List<AgentSettledTicket> = AgentResultsService::fetchSettled,
    private val markSeen: suspend (Long) -> Unit = AgentWinAlertService::markSeen,
    private val medals: Medals = Medals(),
    /** Outlives the sheet, so closing it can't drop an acknowledgement. */
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main),
) {
    /** How to read, work out and acknowledge medals. */
    class Medals(
        internal val unseen: suspend () -> List<AgentMedalUnlock> = AgentMedalService::unseen,
        /** Used only while the server has no medal ledger. */
        internal val local: suspend (AgentResultsRecap) -> List<AgentMedalUnlock> = AgentMedalHistory::newMedals,
        internal val acknowledge: suspend (List<AgentMedalUnlock>) -> Unit = AgentMedalService::acknowledge,
        /** Medals the app can't draw yet are neither shown nor acknowledged. */
        internal val isKnown: (String) -> Boolean = { true },
    )

    interface Storage {
        fun read(key: String): String?
        fun write(key: String, value: String)
    }

    private object PrefsStorage : Storage {
        override fun read(key: String): String? = StorePrefs.standard.getString(key, null)
        override fun write(key: String, value: String) = StorePrefs.standard.edit { putString(key, value) }
    }

    /** The open recap, with agents copied so a roster refresh can't change it. */
    data class Presentation(
        val recap: AgentResultsRecap,
        /** Keyed by lowercase agent ID. */
        val agents: Map<String, Agent>,
    )

    private sealed interface MedalRead {
        class Server(val unlocks: List<AgentMedalUnlock>) : MedalRead
        data object NotDeployed : MedalRead
        data object Unavailable : MedalRead
    }

    /** Ready to present, and not shown yet. */
    var pending by mutableStateOf<AgentResultsRecap?>(null)
        private set

    /** On screen now. Kept here so it survives a configuration change. */
    var presented by mutableStateOf<Presentation?>(null)
        private set

    /** Medals in the latest recap, which are the only ones that can be acknowledged. */
    private var offeredMedals = emptySet<AgentMedalUnlock>()
    private var userId: String? = null

    /** Goes up on every account change, so a late answer can't reach the next account. */
    private var generation = 0
    private var pendingLedger: AgentResultsLedger? = null
    private var lastCheckedAt: Long? = null

    /**
     * True on launch and after each trip to the background. Results that arrive
     * mid-session wait for the next return.
     */
    private var isReturning = true
    private var isChecking = false

    /** Clears the previous account at once, including an unshown recap. */
    fun bind(userId: String?) {
        val normalized = userId?.lowercase()
        if (normalized == this.userId) return
        this.userId = normalized
        generation += 1
        pending = null
        presented = null
        pendingLedger = null
        offeredMedals = emptySet()
        lastCheckedAt = null
        isReturning = true
        isChecking = false
    }

    fun enteredBackground() {
        isReturning = true
    }

    /**
     * [agentIDs] must be the loaded roster of agents this user owns. Leave
     * medals out when the user's plan doesn't include agent results.
     */
    suspend fun check(agentIDs: List<String>, includesMedals: Boolean = true) {
        val uid = userId ?: return
        if (!isReturning || isChecking) return
        val started = now()
        // A range, so a clock that was moved back doesn't block checks.
        lastCheckedAt?.let { if (started - it in 0 until MINIMUM_INTERVAL_MILLIS) return }
        val checking = generation
        isChecking = true
        try {
            check(uid, agentIDs, includesMedals, started, checking)
        } finally {
            if (generation == checking) isChecking = false
        }
    }

    private suspend fun check(uid: String, agentIDs: List<String>, includesMedals: Boolean, started: Long, checking: Int) {
        val ledger = load(uid)
        val (tickets, medalRead) = coroutineScope {
            val medalRead = async { if (includesMedals) readMedals() else MedalRead.Unavailable }
            val tickets = runCatchingCancellable { fetch(agentIDs, AgentResultsLedger.readStart(ledger, started)) }.getOrNull()
            if (tickets == null) {
                medalRead.cancel()
                null
            } else {
                tickets to medalRead.await()
            }
        } ?: return // Nothing is recorded, so the next return tries again.

        val owned = agentIDs.map { it.lowercase() }.toSet()
        // First use records what's already settled and says nothing about it.
        val outcome = ledger?.reconcile(tickets.filter { it.agentID in owned }, started)
            ?: AgentResultsLedger.Reconciled(null, AgentResultsLedger.baseline(tickets, started))
        val earned = when (medalRead) {
            is MedalRead.Server -> medalRead.unlocks
            MedalRead.NotDeployed -> outcome.recap?.let { medals.local(it) }.orEmpty()
            MedalRead.Unavailable -> emptyList() // Still unseen on the server, so a later return has them.
        }
        currentCoroutineContext().ensureActive()
        if (generation != checking) return
        lastCheckedAt = started
        isReturning = false

        // This device may have shown a medal before the server had a ledger, or
        // before an acknowledgement got through. Settle those without a replay.
        val shown = shownMedals(uid)
        val (repeats, new) = earned.toSet()
            .filter { it.agentID in owned && medals.isKnown(it.achievementID) }
            .sortedWith(compareBy({ it.agentID }, { it.achievementID }, { it.grade }))
            .partition { (shown[medalKey(it)] ?: 0) >= it.grade }
        if (medalRead is MedalRead.Server) acknowledge(repeats)
        offeredMedals = new.toSet()

        if (outcome.recap != null) {
            pending = outcome.recap?.adding(new)
            pendingLedger = outcome.ledger
        } else {
            pending = if (new.isEmpty()) null else AgentResultsRecap.medalsOnly(new, started)
            pendingLedger = null
            if (outcome.ledger != ledger) save(outcome.ledger, uid)
        }
    }

    private suspend fun readMedals(): MedalRead =
        runCatchingCancellable { MedalRead.Server(medals.unseen()) }.getOrElse {
            if (it is AgentMedalException.NotDeployed) MedalRead.NotDeployed else MedalRead.Unavailable
        }

    /** Puts the pending recap on screen. From here it counts as seen. */
    fun present(agents: Map<String, Agent>) {
        val uid = userId ?: return
        val recap = pending ?: return
        presented = Presentation(recap, agents)
        pendingLedger?.let { save(it, uid) }
        pending = null
        pendingLedger = null
        if (recap.hasResults) scope.launch { runCatchingCancellable { markSeen(recap.latestGradedAt) } }
    }

    fun dismiss() {
        presented = null
    }

    /**
     * Call when these medals' rows are on screen. Medals the user never
     * scrolled to stay unseen and come back on a later return.
     */
    fun markMedalsSeen(unlocks: List<AgentMedalUnlock>) {
        val uid = userId ?: return
        val seen = offeredMedals.intersect(unlocks.toSet())
        if (seen.isEmpty()) return
        offeredMedals = offeredMedals - seen
        val shown = shownMedals(uid).toMutableMap()
        for (unlock in seen) shown[medalKey(unlock)] = maxOf(shown[medalKey(unlock)] ?: 0, unlock.grade)
        storage.write(medalsKey(uid), Json.encodeToString(shownSerializer, shown))
        acknowledge(seen.toList())
    }

    /**
     * A failure needs no retry here: the server returns the medal again, and the
     * next check acknowledges it without showing it.
     */
    private fun acknowledge(unlocks: List<AgentMedalUnlock>) {
        if (unlocks.isNotEmpty()) scope.launch { runCatchingCancellable { medals.acknowledge(unlocks) } }
    }

    // --- Storage ---

    /** Agent and medal to the highest grade shown on this device. */
    private fun shownMedals(uid: String): Map<String, Int> =
        storage.read(medalsKey(uid))?.let { runCatching { Json.decodeFromString(shownSerializer, it) }.getOrNull() }.orEmpty()

    /** Unreadable data counts as first use, which stays quiet. */
    private fun load(uid: String): AgentResultsLedger? =
        storage.read(key(uid))?.let { runCatching { Json.decodeFromString(AgentResultsLedger.serializer(), it) }.getOrNull() }

    private fun save(ledger: AgentResultsLedger, uid: String) =
        storage.write(key(uid), Json.encodeToString(AgentResultsLedger.serializer(), ledger))

    companion object {
        /** Grading runs a few times a day, so quick app switches needn't ask again. */
        private const val MINIMUM_INTERVAL_MILLIS = 10 * 60_000L
        private val shownSerializer = MapSerializer(String.serializer(), Int.serializer())

        internal fun key(userId: String) = "agentResultsRecap.v1.$userId"
        internal fun medalsKey(userId: String) = "agentMedals.shown.v1.$userId"
        private fun medalKey(unlock: AgentMedalUnlock) = "${unlock.agentID}|${unlock.achievementID}"
    }
}
