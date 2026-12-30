package com.wagerproof.core.services

import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.rpc
import java.time.Instant
import java.time.ZoneId
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * The account's preference for grouped win alerts. The server sends them; see
 * `.claude/docs/agents/26_RESULTS_RECAP_AND_WIN_ALERTS.md`.
 */
@Serializable
data class AgentWinAlertSettings(
    /** False until the sender is switched on. */
    val available: Boolean = false,
    val enabled: Boolean = false,
    /**
     * Platforms the sender can deliver to, such as `["ios", "android"]`.
     * Missing on servers without `20261224190000_agent_win_alerts_android.sql`,
     * which only send to iOS even when [available] is true. The setting stays
     * hidden there, so nobody opts in to alerts that can't arrive.
     */
    val platforms: List<String> = emptyList(),
) {
    /** Whether this device can receive alerts, so whether to show the setting. */
    val isOfferedHere: Boolean get() = available && "android" in platforms
}

interface AgentWinAlertServing {
    suspend fun fetch(): AgentWinAlertSettings
    suspend fun setEnabled(enabled: Boolean): AgentWinAlertSettings

    /**
     * Wins graded up to this time were shown in the app, so don't alert for
     * them. Also keeps the account's quiet hours in the device's time zone.
     */
    suspend fun markSeen(through: Long)
}

object AgentWinAlertService : AgentWinAlertServing {
    override suspend fun fetch(): AgentWinAlertSettings =
        SupabaseClients.main.postgrest.rpc("get_agent_win_alerts").decodeAs()

    override suspend fun setEnabled(enabled: Boolean): AgentWinAlertSettings =
        SupabaseClients.main.postgrest.rpc(
            "set_agent_win_alerts",
            buildJsonObject {
                put("p_enabled", enabled)
                put("p_timezone", ZoneId.systemDefault().id)
            },
        ).decodeAs()

    override suspend fun markSeen(through: Long) {
        SupabaseClients.main.postgrest.rpc(
            "mark_agent_results_seen",
            buildJsonObject {
                // Round up: a stored microsecond must not land just past the marker.
                put("p_through", Instant.ofEpochMilli(through + 1).toString())
                put("p_timezone", ZoneId.systemDefault().id)
            },
        )
    }
}
