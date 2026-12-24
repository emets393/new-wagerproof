package com.wagerproof.core.services

import com.wagerproof.core.models.AgentMedalUnlock
import io.github.jan.supabase.postgrest.exception.PostgrestRestException
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.rpc
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

sealed class AgentMedalException(message: String, cause: Throwable? = null) : Exception(message, cause) {
    /** The database doesn't have the medal functions yet. */
    class NotDeployed(cause: Throwable? = null) : AgentMedalException("Agent medals aren't on the server", cause)

    /** The server refused this viewer. Never work around it with local data. */
    class Denied(cause: Throwable? = null) : AgentMedalException("This account can't see these medals", cause)
}

/**
 * The server's medal ledger. It returns unlocked medals only, so a viewer never
 * receives the picks, runs, followers or rankings behind them.
 */
object AgentMedalService {
    suspend fun medals(agentID: String): List<AgentMedalUnlock> {
        if (!AgentHistoryReader.isServerID(agentID)) throw AgentMedalException.NotDeployed()
        return reading {
            SupabaseClients.main.postgrest
                .rpc("get_agent_medals", buildJsonObject { put("p_avatar_id", agentID.lowercase()) })
                .decodeList<AgentMedalRow>()
                .mapNotNull { it.unlock(agentID) }
        }
    }

    /** Medals on the signed-in user's own agents that no device has shown yet. */
    suspend fun unseen(): List<AgentMedalUnlock> = reading {
        SupabaseClients.main.postgrest.rpc("get_unseen_agent_medals")
            .decodeList<AgentMedalRow>()
            .mapNotNull { it.unlock() }
    }

    /** Also covers lower grades of the same medal. */
    suspend fun acknowledge(unlocks: List<AgentMedalUnlock>) {
        if (unlocks.isEmpty()) return
        reading { SupabaseClients.main.postgrest.rpc("ack_agent_medals", acknowledgement(unlocks)) }
    }

    internal fun acknowledgement(unlocks: List<AgentMedalUnlock>): JsonObject = buildJsonObject {
        putJsonArray("p_awards") {
            for (unlock in unlocks) {
                addJsonObject {
                    put("avatar_id", unlock.agentID)
                    put("achievement_id", unlock.achievementID)
                    put("grade", unlock.grade)
                }
            }
        }
    }

    private inline fun <T> reading(work: () -> T): T = try {
        work()
    } catch (error: PostgrestRestException) {
        throw classify(error.code, error) ?: error
    }

    internal fun classify(code: String?, cause: Throwable? = null): AgentMedalException? = when (code) {
        // Missing from PostgREST's schema cache, or from Postgres itself.
        "PGRST202", "42883" -> AgentMedalException.NotDeployed(cause)
        "42501" -> AgentMedalException.Denied(cause)
        else -> null
    }
}

@Serializable
internal data class AgentMedalRow(
    @SerialName("avatar_id") val avatarID: String? = null,
    @SerialName("achievement_id") val achievementID: String,
    val grade: Int,
    @SerialName("earned_on") val earnedOn: String,
) {
    /** `get_agent_medals` leaves out the agent, since the caller named it. */
    fun unlock(agentID: String? = null): AgentMedalUnlock? =
        (avatarID ?: agentID)?.let { AgentMedalUnlock.of(it, achievementID, grade, earnedOn) }
}
