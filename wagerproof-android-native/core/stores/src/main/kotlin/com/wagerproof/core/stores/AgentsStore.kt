package com.wagerproof.core.stores

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentParlay
import com.wagerproof.core.models.AgentWithPerformance
import com.wagerproof.core.models.TopAgentPickFeedRow
import com.wagerproof.core.services.AgentAuthorizedActionsService
import com.wagerproof.core.services.AgentPicksService
import com.wagerproof.core.services.AgentService
import com.wagerproof.core.services.runCatchingCancellable
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * `AgentsStore` is the source of truth for the My Agents inner tab on the
 * agents hub. Ports the React-Query trio in
 * `wagerproof-mobile/hooks/useAgents.ts` (useUserAgents + useUpdateAgent +
 * useDeleteAgent) into a single observable.
 *
 * State model:
 *   - `loadState` mirrors RN's `isLoading`/`error` pair (sum type instead).
 *   - `agents` is sorted by `net_units` descending (best-first), matching
 *     the `sortedAgents` memo in `agents/index.tsx:215-218`.
 *   - The `userId` is set via `bind(userId:)` once `AuthStore` resolves; the
 *     store no-ops every refresh until then so we never make an unscoped
 *     query against the user's RLS-protected rows.
 *
 * FIDELITY-WAIVER #070: The Top Agent Picks inner tab is hosted on this
 * store too — it fetches the cross-agent RPC feed lazily on first activation.
 */
@Stable
class AgentsStore internal constructor(
    private val shapes: PendingAgentShapes,
    private val fetchAgents: suspend (String) -> List<AgentWithPerformance> = AgentService::fetchUserAgents,
    dispatcher: CoroutineDispatcher = Dispatchers.Main.immediate,
    private val onIdentityUpdated: suspend (String) -> Unit = {},
) {
    constructor(onIdentityUpdated: suspend (String) -> Unit = {}) : this(
        PendingAgentShapes(), onIdentityUpdated = onIdentityUpdated,
    )

    /** Inner-tab selector for the agents hub. */
    enum class InnerTab(val raw: String, val label: String) {
        MyAgents("myAgents", "My Agents"),
        Leaderboard("leaderboard", "Leaderboard"),
        TopPicks("topPicks", "Top Picks"),
    }

    private val scope = CoroutineScope(SupervisorJob() + dispatcher)

    // MARK: - State

    var agents by mutableStateOf<List<AgentWithPerformance>>(emptyList()); private set
    var loadState by mutableStateOf<LoadState>(LoadState.Idle); private set
    var topPicks by mutableStateOf<List<TopAgentPickFeedRow>>(emptyList()); private set
    var topPicksLoadState by mutableStateOf<LoadState>(LoadState.Idle); private set
    var lastRefreshedAt by mutableStateOf<Long?>(null); private set

    /**
     * Open parlay tickets of the owned agents. Singles come from `HomeFeedStore`;
     * these live in their own table. Held here so the rows keep their height when
     * the screen is rebuilt after a detail page.
     */
    var parlays by mutableStateOf<List<AgentParlay>>(emptyList()); private set

    var activeTab by mutableStateOf(InnerTab.MyAgents)

    var userId by mutableStateOf<String?>(null); private set

    val isLoading: Boolean get() = loadState.isLoading

    val lastError: String? get() = loadState.errorMessage

    // MARK: - Lifecycle

    /**
     * Set the active user. Called by the view from `.task` once it can read
     * `AuthStore.phase`. Resets state when the user changes.
     */
    fun bind(userId: String?) {
        if (userId == this.userId) return
        // Another account starts on its own roster, not the tab the last one left open.
        if (this.userId != null) activeTab = InnerTab.MyAgents
        this.userId = userId
        lastRefreshedAt = null
        agents = emptyList()
        parlays = emptyList()
        topPicks = emptyList()
        loadState = LoadState.Idle
        topPicksLoadState = LoadState.Idle
    }

    /**
     * Pull-to-refresh / first-load. Re-fetches `avatar_profiles` for the
     * active user. Mirrors `useUserAgents.refetch`.
     */
    suspend fun refresh() {
        val uid = userId
        if (uid == null) {
            // No user yet — leave state idle so the view shows skeleton.
            loadState = LoadState.Idle
            return
        }
        loadState = LoadState.Loading
        try {
            val remote = fetchAgents(uid)
            if (uid != userId) return
            val cached = agents.associate { it.id to it.agent.spriteIndexOverride }
            val fetched = remote.map { row ->
                val pending = shapes.read(row.agent)
                if (pending != null) savePendingShape(row.agent, pending)
                // A roster read started before update_agent can finish after it.
                val shape = pending ?: row.agent.spriteIndexOverride ?: cached[row.id] ?: return@map row
                if (row.agent.spriteIndexOverride == shape) row
                else row.copy(agent = row.agent.copy(spriteIndexOverride = shape))
            }
            // Sort best-first by net_units; agents without performance sink to
            // the bottom (-inf treatment matches RN's sortedAgents memo).
            agents = fetched.sortedByDescending { it.performance?.netUnits ?: Double.NEGATIVE_INFINITY }
            loadState = LoadState.Loaded
            lastRefreshedAt = System.currentTimeMillis()
        } catch (cancellation: CancellationException) {
            if (uid == userId) loadState = LoadState.Idle
            throw cancellation
        } catch (t: Throwable) {
            if (uid == userId) loadState = LoadState.Failed(message(t))
        }
    }

    /**
     * One request for the whole roster. Every owned agent is asked, because the
     * list projection leaves out `personality_params`: a filter on parlay settings
     * would read defaults and find nobody. A failed read keeps what is on screen.
     */
    suspend fun refreshParlays() {
        val uid = userId ?: return
        val ids = agents.map { it.id }
        if (ids.isEmpty()) {
            parlays = emptyList()
            return
        }
        val loaded = runCatchingCancellable { AgentPicksService.fetchUpcomingParlaysFeed(ids, limit = 200) }.getOrNull() ?: return
        if (uid == userId) parlays = loaded
    }

    /**
     * Lazy fetch for the Top Agent Picks inner tab. Idempotent — only runs
     * once per session unless `forceRefresh` is true.
     */
    suspend fun refreshTopPicks(forceRefresh: Boolean = false) {
        if (!forceRefresh && topPicksLoadState is LoadState.Loaded) return
        topPicksLoadState = LoadState.Loading
        try {
            topPicks = AgentPicksService.fetchTopAgentPicksFeed(
                filterMode = "top10",
                viewerUserId = userId,
                limit = 50,
            )
            topPicksLoadState = LoadState.Loaded
        } catch (cancellation: CancellationException) {
            topPicksLoadState = LoadState.Idle
            throw cancellation
        } catch (t: Throwable) {
            topPicksLoadState = LoadState.Failed(message(t))
        }
    }

    // create_agent omits sprite_index. Persist only the small follow-up update so a
    // process death or a slow connection never needs another create request.
    private val shapeWrite = Mutex()

    fun rememberCreated(agent: Agent, selected: Int? = null, retryNow: Boolean = true): Agent {
        val pending = selected?.takeIf { it in 0..7 && it != agent.spriteIndexOverride }
        val display = if (pending == null) agent else agent.copy(spriteIndexOverride = pending)
        shapes.store(agent, pending)
        cacheAgent(display)
        if (pending == null) notifyIdentityUpdated(agent)
        else if (retryNow) savePendingShape(agent, pending)
        return display
    }

    private fun notifyIdentityUpdated(agent: Agent) {
        val owner = userId?.takeIf { it.equals(agent.userId, true) } ?: return
        scope.launch { runCatchingCancellable { onIdentityUpdated(owner) } }
    }

    private fun cacheAgent(agent: Agent) {
        if (!userId.equals(agent.userId, ignoreCase = true)) return
        if (agents.none { it.id == agent.id }) {
            agents = agents + AgentWithPerformance(agent)
        } else {
            agents = agents.map { if (it.id == agent.id) it.copy(agent = agent) else it }
        }
    }

    /** An explicit owner edit must win over any outstanding post-create write. */
    suspend fun saveEdits(agent: Agent, save: suspend () -> Boolean): Boolean = shapeWrite.withLock {
        if (!userId.equals(agent.userId, true) || !save()) return@withLock false
        shapes.store(agent, null)
        cacheAgent(agent)
        notifyIdentityUpdated(agent)
        true
    }

    private fun savePendingShape(agent: Agent, shape: Int) {
        scope.launch {
            shapeWrite.withLock {
                if (shapes.read(agent) != shape || !userId.equals(agent.userId, true)) return@withLock
                try {
                    if (agent.spriteIndexOverride != shape) shapes.update(agent.id, shape)
                    if (shapes.read(agent) == shape) {
                        shapes.store(agent, null)
                        notifyIdentityUpdated(agent)
                    }
                } catch (canceled: CancellationException) {
                    throw canceled
                } catch (_: Exception) {
                    // Retry the same idempotent update on the next successful roster refresh.
                }
            }
        }
    }

    // MARK: - Mutations

    /**
     * Optimistically delete an agent locally, then call the service. If the
     * service throws we restore the pre-mutation snapshot.
     */
    suspend fun delete(agentId: String): Boolean {
        val snapshot = agents
        agents = agents.filterNot { it.id == agentId }
        return try {
            AgentService.delete(agentId = agentId)
            snapshot.firstOrNull { it.id == agentId }?.agent?.let { shapes.store(it, null) }
            true
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            agents = snapshot
            loadState = LoadState.Failed(message(t))
            false
        }
    }

    /** Flip `is_active` (autopilot pause). Optimistic — restore on failure. */
    suspend fun setActive(agentId: String, isActive: Boolean): Boolean {
        val snapshot = agents
        agents = agents.map {
            if (it.id == agentId) it.copy(agent = it.agent.copy(isActive = isActive)) else it
        }
        return try {
            AgentService.setActive(agentId = agentId, isActive = isActive)
            true
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            agents = snapshot
            false
        }
    }

    /** Flip `auto_generate` (autopilot on/off). Same optimistic pattern. */
    suspend fun setAutoGenerate(agentId: String, autoGenerate: Boolean): Boolean {
        val snapshot = agents
        agents = agents.map {
            if (it.id == agentId) it.copy(agent = it.agent.copy(autoGenerate = autoGenerate)) else it
        }
        return try {
            AgentService.setAutoGenerate(agentId = agentId, autoGenerate = autoGenerate)
            true
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            agents = snapshot
            false
        }
    }

    /** Toggle `is_public`. Same optimistic pattern. */
    suspend fun setPublic(agentId: String, isPublic: Boolean): Boolean {
        val snapshot = agents
        agents = agents.map {
            if (it.id == agentId) it.copy(agent = it.agent.copy(isPublic = isPublic)) else it
        }
        return try {
            AgentService.setPublic(agentId = agentId, isPublic = isPublic)
            true
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (t: Throwable) {
            agents = snapshot
            false
        }
    }

    // MARK: - Derived

    val totalCount: Int get() = agents.size
    val activeCount: Int get() = agents.count { it.agent.isActive }
    val hasAgents: Boolean get() = agents.isNotEmpty()

    // MARK: - Lifecycle teardown

    fun close() = scope.cancel()

    // MARK: - Debug

    fun debugSet(agents: List<AgentWithPerformance>, state: LoadState = LoadState.Loaded) {
        this.agents = agents
        this.loadState = state
        this.lastRefreshedAt = if (state is LoadState.Loaded) System.currentTimeMillis() else null
    }

    // MARK: - Helpers

    private fun message(t: Throwable): String =
        t.message?.takeIf { it.isNotEmpty() } ?: "Unknown error"
}

/** Persist the choice across process death, scoped to both the active account and the agent. */
internal class PendingAgentShapes(
    private val readValue: (String) -> Int? = { key -> StorePrefs.standard.getInt(key, -1) },
    private val writeValue: (String, Int?) -> Unit = { key, shape ->
        StorePrefs.standard.edit {
            if (shape == null) remove(key) else putInt(key, shape)
        }
    },
    val update: suspend (String, Int) -> Unit = { id, shape ->
        AgentAuthorizedActionsService.updateAgent(id, buildJsonObject { put("sprite_index", shape) })
    },
) {
    private fun key(agent: Agent) = "agent-shape.${agent.userId.lowercase()}.${agent.id}"
    fun read(agent: Agent): Int? = readValue(key(agent))?.takeIf { it in 0..7 }
    fun store(agent: Agent, shape: Int?) = writeValue(key(agent), shape)
}
