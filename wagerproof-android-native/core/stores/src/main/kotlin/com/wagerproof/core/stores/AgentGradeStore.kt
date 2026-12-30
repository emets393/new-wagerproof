package com.wagerproof.core.stores

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.models.AgentGrade
import com.wagerproof.core.models.AgentGradeLedger
import com.wagerproof.core.models.AgentGradeStatus
import com.wagerproof.core.models.AgentPerformance
import com.wagerproof.core.services.AgentGradeLedgerService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch

/**
 * Ticket totals behind the grade stamps. The roster, search and detail screens
 * share one copy, so an agent has the same grade everywhere. Use it on the main
 * thread.
 */
@Stable
class AgentGradeStore(
    // Not `Main.immediate`: the worker has to start after `request` returns.
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main),
    private val delayMillis: Long = 100,
    private val now: () -> Long = System::currentTimeMillis,
    private val fetch: suspend (List<String>) -> Map<String, AgentGradeLedger> = AgentGradeLedgerService::fetch,
) {
    private class Attempt(val performance: AgentPerformance, val at: Long)

    private var ledgers by mutableStateOf(emptyMap<String, AgentGradeLedger>())
    private var failed by mutableStateOf(emptySet<String>())
    private var loading by mutableStateOf(emptySet<String>())
    private var viewer: String? = null
    private val attempts = mutableMapOf<String, Attempt>()
    private val queue = ArrayDeque<String>()
    internal var worker: Job? = null
        private set

    /**
     * History is permissioned. Never let the next account inherit either the
     * cached totals or an in-flight read from the previous session.
     */
    fun bind(userID: String?) {
        val normalized = userID?.lowercase()
        if (normalized == viewer) return
        viewer = normalized
        worker?.cancel()
        worker = null
        queue.clear()
        attempts.clear()
        loading = emptySet()
        failed = emptySet()
        ledgers = emptyMap()
    }

    /** The debug screenshot host can exercise the real grade without an account. */
    fun debugSet(agentID: String, tickets: List<com.wagerproof.core.models.AgentGradeTicket>) {
        if (!com.wagerproof.core.services.BuildFlags.isDebugBuild || !agentID.startsWith("visual-")) return
        ledgers = ledgers + (agentID.lowercase() to AgentGradeLedger(tickets))
    }

    fun status(performance: AgentPerformance?): AgentGradeStatus {
        if (performance == null) return AgentGradeStatus.of(null, null)
        val key = performance.avatarId.lowercase()
        val status = AgentGradeStatus.of(performance, ledgers[key], now())
        return when {
            // Don't call the history incomplete while a newer copy is on its way.
            status == incomplete && key in loading -> AgentGradeStatus.Loading
            status == AgentGradeStatus.Loading && key in failed && key !in loading ->
                AgentGradeStatus.Unrated(AgentGradeStatus.Reason.Unavailable)
            else -> status
        }
    }

    /**
     * Reads an agent's tickets unless the loaded ones already match its record.
     * Rows on screen together are sent as one request.
     */
    fun request(performance: AgentPerformance?) {
        if (performance == null || performance.wins + performance.losses < AgentGrade.MINIMUM_DECIDED) return
        val key = performance.avatarId.lowercase()
        if (com.wagerproof.core.services.BuildFlags.isDebugBuild && key.startsWith("visual-")) return
        if (key in loading || matches(ledgers[key], performance)) return
        val last = attempts[key]
        if (last != null && last.performance == performance && now() - last.at < RETRY_AFTER_MILLIS) return
        attempts[key] = Attempt(performance, now())
        loading = loading + key
        queue += key
        if (worker == null) worker = scope.launch { drain() }
    }

    private fun matches(ledger: AgentGradeLedger?, performance: AgentPerformance): Boolean {
        if (ledger == null) return false
        // Some screens carry an older or shorter record. Newer tickets satisfy those.
        if (ledger.settled > performance.wins + performance.losses + performance.pushes) return true
        return ledger.wins == performance.wins && ledger.losses == performance.losses && ledger.pushes == performance.pushes
    }

    private suspend fun drain() {
        // Let the rest of the visible rows join the first batch.
        delay(delayMillis)
        while (queue.isNotEmpty()) {
            val batch = List(minOf(BATCH, queue.size)) { queue.removeFirst() }
            val fresh = try {
                fetch(batch)
            } catch (_: Exception) {
                emptyMap()
            }
            // After an account change, stop before writing anything.
            currentCoroutineContext().ensureActive()
            ledgers = ledgers + fresh
            failed = failed - batch.filter { it in fresh }.toSet() + batch.filter { it !in fresh }
            loading = loading - batch.toSet()
        }
        worker = null
    }

    companion object {
        /** One copy for the whole app. Bind it to the signed-in user. */
        val shared by lazy { AgentGradeStore() }

        private const val BATCH = 30

        /** How long to wait before reading an unchanged record again after a failed or partial read. */
        private const val RETRY_AFTER_MILLIS = 60_000L
        private val incomplete = AgentGradeStatus.Unrated(AgentGradeStatus.Reason.IncompleteHistory)
    }
}
