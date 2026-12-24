package com.wagerproof.core.stores

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentMedalAward
import com.wagerproof.core.models.AgentMedalUnlock
import com.wagerproof.core.services.AgentMedalException
import com.wagerproof.core.services.AgentMedalService
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

/**
 * Medals on an agent's Performance tab. The server's ledger decides. Until it
 * can be read, the medals that bet history can prove stand in for it.
 *
 * [AchievementsStore] is the separate set of account medals.
 */
@Stable
class AgentMedalStore(
    private val fetch: suspend (String) -> List<AgentMedalUnlock> = AgentMedalService::medals,
) {
    data class Shelf(
        /** Keyed by catalogue medal ID. */
        val awards: Map<String, AgentMedalAward>,
        /**
         * False when worked out on the device, which can't prove Patience or the
         * Standing medals.
         */
        val isComplete: Boolean,
    )

    private var shelves by mutableStateOf(emptyMap<String, Shelf>())
    private var viewer: String? = null
    private var generation = 0

    /** What a viewer may see depends on the account, so nothing carries over. */
    fun bind(userID: String?) {
        val normalized = userID?.lowercase()
        if (normalized == viewer) return
        viewer = normalized
        generation += 1
        shelves = emptyMap()
    }

    fun shelf(agentID: String): Shelf? = shelves[agentID.lowercase()]

    /** [items] is the history this viewer has already loaded. */
    suspend fun load(agentID: String, items: List<AgentBetItem>) {
        val key = agentID.lowercase()
        if (com.wagerproof.core.services.BuildFlags.isDebugBuild && key.startsWith("visual-")) {
            shelves = shelves + (key to Shelf(AgentMedalAward.earned(items), isComplete = false))
            return
        }
        val started = generation
        val shelf = try {
            Shelf(AgentMedalAward.best(fetch(key)), isComplete = true)
        } catch (_: AgentMedalException.Denied) {
            Shelf(emptyMap(), isComplete = true)
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            // A dropped connection doesn't undo what the server already said.
            if (generation != started || shelves[key]?.isComplete == true) return
            Shelf(withContext(Dispatchers.Default) { AgentMedalAward.earned(items) }, isComplete = false)
        }
        currentCoroutineContext().ensureActive()
        if (generation == started) shelves = shelves + (key to shelf)
    }

    companion object {
        /** One copy for the whole app. Bind it to the signed-in user. */
        val shared by lazy { AgentMedalStore() }
    }
}
