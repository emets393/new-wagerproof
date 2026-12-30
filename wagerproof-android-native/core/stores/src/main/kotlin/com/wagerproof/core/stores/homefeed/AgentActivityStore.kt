package com.wagerproof.core.stores.homefeed

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.services.AgentHomeOpenService
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.time.Instant

/**
 * Which of the user's agents are working right now. Two real sources feed it:
 * the daily jobs `agent-home-open` reports, and any run an agent page is already
 * following (`AgentDetailStore`). The thinking bubble on the Agents tab and the
 * Home status line both read [activeIds]. iOS `AgentActivityStore`.
 */
@Stable
class AgentActivityStore(
    private val call: suspend (statusOnly: Boolean) -> List<String> = AgentHomeOpenService::call,
    private val pause: suspend () -> Unit = { delay(POLL_MS) },
) {
    var serverActiveIds by mutableStateOf<Set<String>>(emptySet()); private set
    var followedRunIds by mutableStateOf<Set<String>>(emptySet()); private set

    /** Bumps whenever a run ends. Home reloads the agent picks on each change. */
    var finishedRuns by mutableStateOf(0); private set

    val activeIds: Set<String> get() = serverActiveIds + followedRunIds
    val isActive: Boolean get() = serverActiveIds.isNotEmpty() || followedRunIds.isNotEmpty()

    private var request = 0L
    private var openedKey: String? = null
    private var userId: String? = null

    /**
     * Reports an app open, then follows the live jobs until they finish.
     *
     * The open is sent once per account per Eastern date in this process, so
     * coming back from the background only reads status. Pass null when the
     * account is signed out, gated or on fixtures: nothing is sent. Every
     * failure, including an endpoint that is not deployed, ends quietly.
     */
    suspend fun appOpened(userId: String?, now: Instant = Instant.now()) {
        val session = ++request
        if (this.userId != userId) {
            this.userId = userId
            serverActiveIds = emptySet()
        }
        if (userId == null) return
        val key = "$userId|${HomeFeedFormat.dateKey(now)}"
        try {
            val active = call(openedKey == key)
            currentCoroutineContext().ensureActive()
            if (session != request) return
            openedKey = key
            update(active, userId)
            var polls = 0
            while (serverActiveIds.isNotEmpty() && polls < MAX_POLLS) {
                pause()
                currentCoroutineContext().ensureActive()
                if (session != request) return
                val ids = call(true)
                currentCoroutineContext().ensureActive()
                if (session != request) return
                update(ids, userId)
                polls++
            }
            // Expiry and transient failures must also refresh the feed. A job may
            // have written its tickets between the last poll and the outage.
            update(emptyList(), userId)
        } catch (cancellation: CancellationException) {
            // Backgrounded. The next foreground reads status again.
            throw cancellation
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            if (session == request) update(emptyList(), userId)
        }
    }

    private fun update(ids: List<String>, forUser: String) {
        if (userId != forUser) return
        val next = ids.mapTo(LinkedHashSet()) { it.lowercase() }
        val finished = serverActiveIds.any { it !in next }
        serverActiveIds = next
        if (finished) finishedRuns++
    }

    /** An agent page started or stopped following one of its own runs. */
    fun setFollowing(isRunning: Boolean, agentId: String) {
        val id = agentId.lowercase()
        if (isRunning) {
            followedRunIds = followedRunIds + id
        } else if (id in followedRunIds) {
            followedRunIds = followedRunIds - id
            finishedRuns++
        }
    }

    companion object {
        /** Shared because agent pages report the runs they follow into it. */
        val shared = AgentActivityStore()
        internal const val POLL_MS = 20_000L

        /**
         * Ten minutes. Longer than a run takes; a job that outlives it stops the
         * bubble instead of leaving it on forever.
         */
        internal const val MAX_POLLS = 30
    }
}
