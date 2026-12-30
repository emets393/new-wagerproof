package com.wagerproof.core.services

import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentMedalUnlock
import com.wagerproof.core.models.AgentMedalUnlocks
import com.wagerproof.core.models.AgentParlay
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentResultsRecap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext

/**
 * Fallback for a server without the medal ledger, which otherwise needs no
 * history on the device. The recap only needs history for agents whose tickets
 * just settled. Leaves out the reasoning payloads, which dwarf the grading data.
 */
object AgentMedalHistory {
    private const val PICKS =
        "id,avatar_id,game_id,sport,game_date,bet_type,pick_selection,odds,units,confidence,result,created_at," +
            "period,prop_player,prop_market,prop_direction"
    private const val PARLAYS =
        "id,avatar_id,sport,legs_count,combined_odds,units,result,target_date,scope,created_at,ai_audit_payload," +
            "legs:avatar_parlay_legs(id,sport,game_id,game_date,leg_result)"

    /** Medals this recap's own tickets completed. Empty if the read fails. */
    suspend fun newMedals(recap: AgentResultsRecap): List<AgentMedalUnlock> = runCatchingCancellable {
        val histories = load(recap.groups.map { it.agentID })
        withContext(Dispatchers.Default) { AgentMedalUnlocks.newAwards(recap, histories) }
    }.getOrDefault(emptyList())

    /** Keyed by lowercase agent ID. */
    internal suspend fun load(agentIDs: List<String>): Map<String, List<AgentBetItem>> {
        val ids = AgentHistoryReader.serverIDs(agentIDs)
        if (ids.isEmpty()) return emptyMap()
        return coroutineScope {
            val picks = async { AgentHistoryReader.read<AgentPick>("avatar_picks", PICKS, ids, { it.id }) }
            val parlays = async { AgentHistoryReader.read<AgentParlay>("avatar_parlays", PARLAYS, ids, { it.id }) }
            val items = picks.await().map { it.avatarId to AgentBetItem.Pick(it) } +
                parlays.await().map { it.avatarId to AgentBetItem.Parlay(it) }
            items.groupBy({ it.first.lowercase() }, { it.second })
        }
    }
}
