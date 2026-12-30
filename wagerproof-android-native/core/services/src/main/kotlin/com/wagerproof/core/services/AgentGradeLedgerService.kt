package com.wagerproof.core.services

import com.wagerproof.core.models.AgentGradeLedger
import com.wagerproof.core.models.AgentGradeTicket
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.serialization.FlexibleDoubleSerializer
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Stakes, odds and results for grading. Rows the viewer may not read are
 * missing, not an error, so the caller has to compare the totals with the
 * cached record.
 */
object AgentGradeLedgerService {
    private const val PICKS = "id, avatar_id, day:game_date, result, units, odds"

    /** One row per ticket. Do not join its legs. */
    private const val PARLAYS =
        "id, avatar_id, day:target_date, result, units, odds:combined_odds, settled:ai_audit_payload->settled_decimal"
    private val results = listOf("won", "lost", "push", "pending")

    /** Keyed by lowercase agent ID, with an entry for every valid ID. */
    suspend fun fetch(agentIDs: List<String>): Map<String, AgentGradeLedger> {
        val ids = AgentHistoryReader.serverIDs(agentIDs)
        if (ids.isEmpty()) return emptyMap()
        // Both reads must succeed. Half a history would be a wrong grade.
        val tickets = coroutineScope {
            val picks = async { read("avatar_picks", PICKS, ids) }
            val parlays = async { read("avatar_parlays", PARLAYS, ids) }
            picks.await().map { it.agentKey to it.pick } + parlays.await().map { it.agentKey to it.parlay }
        }.groupBy({ it.first }, { it.second })
        return ids.associateWith { AgentGradeLedger(tickets[it].orEmpty()) }
    }

    private suspend fun read(table: String, columns: String, ids: List<String>): List<AgentGradeRow> =
        AgentHistoryReader.read<AgentGradeRow>(table, columns, ids, { it.id }) { isIn("result", results) }
}

@Serializable
internal data class AgentGradeRow(
    val id: String,
    @SerialName("avatar_id") val avatarID: String,
    val day: String? = null,
    val result: AgentPick.PickResultStatus,
    @Serializable(with = FlexibleDoubleSerializer::class) val units: Double? = null,
    val odds: String? = null,
    @Serializable(with = FlexibleDoubleSerializer::class) val settled: Double? = null,
) {
    val agentKey: String get() = avatarID.lowercase()

    // A missing stake stays zero, so the ticket isn't graded as one unit.
    val pick: AgentGradeTicket get() = AgentGradeTicket.pick(result, units ?: 0.0, odds, day.orEmpty())
    val parlay: AgentGradeTicket get() = AgentGradeTicket.parlay(result, units ?: 0.0, odds, settled, day.orEmpty())
}
