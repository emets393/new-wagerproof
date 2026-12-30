package com.wagerproof.core.services

import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSettledTicket
import com.wagerproof.core.models.serialization.FlexibleDoubleSerializer
import java.time.Instant
import java.time.OffsetDateTime
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException

/**
 * Settled tickets for the return recap. Pass only the IDs of agents this user
 * owns, because public agents' rows can be readable too.
 */
object AgentResultsService {
    // Ordinary agent payloads carry large audit JSON. Read only what's shown.
    private const val PICKS =
        "id, avatar_id, sport, matchup, day:game_date, selection:pick_selection, odds, units, result, actual_result, graded_at"
    private const val PARLAYS =
        "id, avatar_id, sport, legs_count, day:target_date, odds:combined_odds, units, result, actual_result, graded_at, " +
            "settled:ai_audit_payload->settled_decimal, legs:avatar_parlay_legs(pick_selection, matchup, leg_result)"
    private val results = listOf("won", "lost", "push")

    /** [since] is epoch milliseconds. */
    suspend fun fetchSettled(agentIDs: List<String>, since: Long): List<AgentSettledTicket> {
        val ids = AgentHistoryReader.serverIDs(agentIDs)
        if (ids.isEmpty()) return emptyList()
        // Both reads must succeed. Half a night's results would be a wrong total.
        return coroutineScope {
            val picks = async { read("avatar_picks", PICKS, ids, since) }
            val parlays = async { read("avatar_parlays", PARLAYS, ids, since) }
            picks.await().mapNotNull { it.ticket(AgentSettledTicket.Kind.PICK) } +
                parlays.await().mapNotNull { it.ticket(AgentSettledTicket.Kind.PARLAY) }
        }
    }

    private suspend fun read(table: String, columns: String, ids: List<String>, since: Long): List<AgentSettledRow> =
        AgentHistoryReader.read<AgentSettledRow>(table, columns, ids, { it.id }) {
            isIn("result", results)
            gte("graded_at", Instant.ofEpochMilli(since).toString())
        }
}

@Serializable
internal data class AgentSettledRow(
    val id: String,
    @SerialName("avatar_id") val agentID: String,
    val sport: String? = null,
    val matchup: String? = null,
    val day: String? = null,
    val selection: String? = null,
    val odds: String? = null,
    @Serializable(with = FlexibleDoubleSerializer::class) val units: Double? = null,
    val result: AgentPick.PickResultStatus,
    @SerialName("actual_result") val actualResult: String? = null,
    @SerialName("graded_at") val gradedAt: String? = null,
    @SerialName("legs_count") val legsCount: Int? = null,
    @Serializable(with = FlexibleDoubleSerializer::class) val settled: Double? = null,
    val legs: List<Leg>? = null,
) {
    @Serializable
    data class Leg(
        @SerialName("pick_selection") val selection: String? = null,
        val matchup: String? = null,
        @SerialName("leg_result") val result: AgentPick.PickResultStatus? = null,
    )

    /**
     * Null for a row that hasn't settled. A settled row without a stake fails
     * the whole read instead of quietly changing the totals.
     */
    fun ticket(kind: AgentSettledTicket.Kind): AgentSettledTicket? {
        val stake = units ?: throw SerializationException("Missing stake")
        val settledAt = gradedAt?.let(::timestamp) ?: return null
        if (result == AgentPick.PickResultStatus.PENDING) return null
        val legs = legs.orEmpty()
        return AgentSettledTicket.of(
            kind = kind,
            ticketID = id,
            agentID = agentID,
            selection = if (kind == AgentSettledTicket.Kind.PARLAY) "${legsCount ?: legs.size}-leg parlay" else selection.orEmpty(),
            matchup = matchup.orEmpty(),
            sport = sport.orEmpty(),
            day = day.orEmpty(),
            odds = odds,
            settledDecimal = settled,
            stake = stake,
            result = result,
            actualResult = actualResult,
            gradedAt = settledAt,
            legs = legs.map {
                AgentSettledTicket.Leg(it.selection ?: "Leg", it.matchup.orEmpty(), it.result ?: AgentPick.PickResultStatus.PENDING)
            },
        )
    }

    companion object {
        /** Postgres sends zero to six fraction digits, sometimes with a space for the `T`. */
        fun timestamp(value: String): Long? =
            runCatching { OffsetDateTime.parse(value.replace(' ', 'T')).toInstant().toEpochMilli() }.getOrNull()
    }
}
