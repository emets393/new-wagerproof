package com.wagerproof.core.services

import com.wagerproof.core.models.serialization.WagerproofJson
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Client for the `agent-home-open` edge function. iOS `AgentHomeOpenService`.
 *
 * A normal call tells the server the app was opened. The server starts at most
 * one daily check per active agent per Eastern date, skips agents that run on a
 * schedule or were already checked, and never spends a manual check. A
 * `status_only` call reads the same live jobs without starting anything.
 */
object AgentHomeOpenService {
    @Serializable
    private data class Response(@SerialName("active_avatar_ids") val activeAvatarIds: List<String>)

    /** Returns the ids of the user's agents with a live daily job. Throws on any failure. */
    suspend fun call(statusOnly: Boolean): List<String> {
        val token = EdgeFunctions.requireAccessToken()
        val body = if (statusOnly) """{"status_only":true}""" else "{}"
        val response = EdgeFunctions.post("agent-home-open", body, token)
        check(response.isSuccess) { "agent-home-open failed (${response.status})" }
        return decode(response.body)
    }

    internal fun decode(body: String): List<String> =
        WagerproofJson.decodeFromString(Response.serializer(), body).activeAvatarIds
}
