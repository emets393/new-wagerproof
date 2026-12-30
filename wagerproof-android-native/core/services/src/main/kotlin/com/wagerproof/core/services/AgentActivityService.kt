package com.wagerproof.core.services

import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * One row of `agent_generation_runs`, limited to the columns that are safe to
 * show an owner. Traces, model details and raw error text are never selected.
 */
@Serializable
data class AgentActivityLedgerRow(
    val id: String,
    @SerialName("created_at") val createdAt: String,
    @SerialName("started_at") val startedAt: String? = null,
    @SerialName("completed_at") val completedAt: String? = null,
    val status: String,
    @SerialName("generation_type") val generationType: String,
    @SerialName("run_scope") val runScope: String? = null,
    @SerialName("picks_generated") val picksGenerated: Int? = null,
    @SerialName("weak_slate") val weakSlate: Boolean? = null,
    @SerialName("no_games") val noGames: Boolean? = null,
    /** The server prefixes only app-open claims. Never display the raw key. */
    @SerialName("request_idempotency_key") val requestKey: String? = null,
    @SerialName("target_date") val targetDate: String? = null,
) {
    val startedOnAppOpen: Boolean
        get() = generationType == "auto" && requestKey?.startsWith("home-open:") == true
}

/**
 * Reads an agent's run history straight from the ledger. RLS allows a user's
 * own rows. Admins can read every row, so the owner filter is explicit rather
 * than left to RLS. iOS `AgentActivityService`.
 */
object AgentActivityService {
    private const val COLUMNS =
        "id, created_at, started_at, completed_at, status, generation_type, run_scope, " +
            "picks_generated, weak_slate, no_games, request_idempotency_key, target_date"

    /** The signed-in user's id, lowercased. Null when signed out. */
    suspend fun currentUserId(): String? {
        val auth = SupabaseClients.main.auth
        // A cold start can open an agent before the stored session is restored.
        runCatchingCancellable { auth.awaitInitialization() }
        return auth.currentUserOrNull()?.id?.lowercase()
    }

    /**
     * The manual budget uses the entire Eastern target day, independently of
     * Activity pagination. The enqueue RPC counts all engines, including test
     * runs, so Activity's `dry_run` filter does not apply here.
     */
    suspend fun fetchDailyRuns(agentId: String, ownerId: String, day: String): List<AgentActivityLedgerRow> =
        SupabaseClients.main.from("agent_generation_runs")
            .select(columns = Columns.raw("id, created_at, status, generation_type, run_scope, target_date")) {
                filter {
                    eq("avatar_id", agentId)
                    eq("user_id", ownerId)
                    eq("target_date", day)
                    eq("generation_type", "manual")
                    eq("run_scope", "daily")
                }
            }
            .decodeList()

    /**
     * Real (non-dry) runs, newest first.
     *
     * [through] is the oldest `created_at` already loaded. It is inclusive so
     * rows sharing one timestamp are never skipped at a page boundary; the
     * caller drops the repeated rows by id.
     */
    suspend fun fetchRuns(
        agentId: String,
        ownerId: String,
        through: String?,
        limit: Int,
    ): List<AgentActivityLedgerRow> =
        SupabaseClients.main.from("agent_generation_runs")
            .select(columns = Columns.raw(COLUMNS)) {
                filter {
                    eq("avatar_id", agentId)
                    eq("user_id", ownerId)
                    eq("dry_run", false)
                    if (through != null) lte("created_at", through)
                }
                order("created_at", Order.DESCENDING)
                order("id", Order.DESCENDING)
                limit(limit.toLong())
            }
            .decodeList()

    /** How many of the user's other agents are active. Backs the activation cap. */
    suspend fun activeAgentCount(userId: String, excluding: String): Int =
        SupabaseClients.main.from("avatar_profiles")
            .select(columns = Columns.raw("id")) {
                filter {
                    eq("user_id", userId)
                    eq("is_active", true)
                    neq("id", excluding)
                }
            }
            .decodeList<IdRow>()
            .size

    @Serializable
    private data class IdRow(val id: String)
}
