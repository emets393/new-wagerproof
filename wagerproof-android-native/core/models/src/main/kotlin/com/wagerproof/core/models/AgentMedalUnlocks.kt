package com.wagerproof.core.models

/**
 * One row of the server's medal ledger. Medals with a fixed finish are grade 1.
 * Specialist and Market Craft have a row for each grade reached.
 *
 * These are AGENT medals. [Achievement] is the separate account-level set.
 */
data class AgentMedalUnlock(
    /** Lowercase. */
    val agentID: String,
    val achievementID: String,
    val grade: Int,
    /** `yyyy-MM-dd`. */
    val earnedOn: String,
) {
    companion object {
        /** Normalizes an ID and a timestamp from the server. */
        fun of(agentID: String, achievementID: String, grade: Int, earnedOn: String) =
            AgentMedalUnlock(agentID.lowercase(), achievementID, grade, earnedOn.take(10))
    }
}

data class AgentMedalAward(
    /** `yyyy-MM-dd`. */
    val date: String,
    /** Multi-grade medals show the highest grade reached. Other medals have a fixed finish. */
    val grade: Int?,
) {
    companion object {
        /** The best grade of each medal. Pass one agent's rows. */
        fun best(unlocks: List<AgentMedalUnlock>): Map<String, AgentMedalAward> {
            val best = mutableMapOf<String, AgentMedalUnlock>()
            for (unlock in unlocks) {
                val kept = best[unlock.achievementID]
                // A higher grade wins. For the same grade, keep the earlier day.
                val isBetter = kept == null || unlock.grade > kept.grade ||
                    (unlock.grade == kept.grade && unlock.earnedOn < kept.earnedOn)
                if (isBetter) best[unlock.achievementID] = unlock
            }
            return best.mapValues { (id, unlock) ->
                AgentMedalAward(unlock.earnedOn, if (isGraded(id)) unlock.grade.coerceIn(1, 3) else null)
            }
        }

        fun earned(items: List<AgentBetItem>): Map<String, AgentMedalAward> {
            val awards = AgentMedalEvaluator.earned(items).mapValues { AgentMedalAward(it.value, null) }.toMutableMap()
            if (awards.keys.any(::isGraded)) {
                for ((id, grades) in AgentMedalEvaluator.earnedGrades(items)) {
                    grades.maxByOrNull { it.key }?.let { awards[id] = AgentMedalAward(it.value, it.key) }
                }
            }
            return awards
        }

        private fun isGraded(id: String) = id.startsWith("agent.specialist.") || id.startsWith("agent.craft.")
    }
}

/**
 * Fallback for a server without the medal ledger. Compares the same history
 * either side of the recap. A new installation must never celebrate old
 * achievements just because the app first saw them today.
 */
object AgentMedalUnlocks {
    /** [histories] is keyed by lowercase agent ID. */
    fun newAwards(recap: AgentResultsRecap, histories: Map<String, List<AgentBetItem>>): List<AgentMedalUnlock> =
        recap.groups.flatMap { group ->
            val history = histories[group.agentID] ?: return@flatMap emptyList()
            val fresh = group.tickets.map { it.id }.toSet()
            // A pending fourth ticket keeps a three-win day open. Dropping the
            // ticket would incorrectly put Shooting Star in the prior awards.
            if (history.none { it.id.lowercase() in fresh }) return@flatMap emptyList()
            val current = AgentMedalAward.earned(history)
            if (current.isEmpty()) return@flatMap emptyList()
            val previous = AgentMedalAward.earned(history.map { if (it.id.lowercase() in fresh) pending(it) else it })
            current.filter { (id, award) ->
                val prior = previous[id]
                prior == null || (award.grade ?: 0) > (prior.grade ?: 0)
            }.map { (id, award) -> AgentMedalUnlock.of(group.agentID, id, award.grade ?: 1, award.date) }
        }

    private fun pending(item: AgentBetItem): AgentBetItem = when (item) {
        is AgentBetItem.Pick ->
            AgentBetItem.Pick(item.pick.copy(result = AgentPick.PickResultStatus.PENDING, gradedAt = null))
        is AgentBetItem.Parlay ->
            AgentBetItem.Parlay(item.parlay.copy(result = AgentPick.PickResultStatus.PENDING, gradedAt = null))
    }
}
