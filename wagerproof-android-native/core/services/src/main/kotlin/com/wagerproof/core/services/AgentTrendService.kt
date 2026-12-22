package com.wagerproof.core.services

import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import java.time.LocalDate
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

data class AgentDay(val wins: Int = 0, val losses: Int = 0)

data class AgentForm(val days: List<AgentDay>, val spriteIndex: Int? = null)

/** Shared weekly closes for native rows and Agent Monitor. No decisions means no line. */
fun weeklyAgentCloses(days: List<AgentDay>): List<Int> =
    if (days.none { it.wins + it.losses > 0 }) emptyList()
    else days.runningFold(0) { total, day -> total + day.wins - day.losses }

/**
 * Compact seven-day form for the Agents hub. The lifetime performance cache
 * has no dates. Read just the settled decisions, with the same RLS and local
 * slate dates as AgentPicksService. A parlay counts as one ticket, never a leg.
 */
object AgentTrendService {
    const val DAYS = 7
    private const val ID_BATCH = 25
    private const val PAGE = 500L

    @Serializable
    internal data class Decision(
        @SerialName("avatar_id") val agentId: String,
        val day: String,
        val result: String,
    )

    @Serializable
    private data class Profile(val id: String, @SerialName("sprite_index") val sprite: Int? = null)

    /** Emit the first visible batch before fetching the remainder of a long leaderboard. */
    fun batches(
        ids: Set<String>, today: LocalDate, publicIds: Set<String> = emptySet(),
    ): Flow<Map<String, AgentForm>> = flow {
        val first = today.minusDays(DAYS - 1L)
        for (batch in ids.chunked(ID_BATCH)) {
            val forms = coroutineScope {
                val profiles = async { readSprites(batch.filter { it in publicIds }) }
                // A failed source makes this batch incomplete. Leave the charts
                // unavailable instead of displaying partial totals as the record.
                val trends = runCatchingCancellable {
                    coroutineScope {
                        val singles = async { read("avatar_picks", "game_date", batch, first, today) }
                        val parlays = async { read("avatar_parlays", "target_date", batch, first, today) }
                        group(singles.await() + parlays.await(), today)
                    }
                }.getOrDefault(emptyMap())
                val sprites = profiles.await()
                batch.associateWith { id -> AgentForm(trends[id].orEmpty(), sprites[id]) }
            }
            emit(forms)
        }
    }

    /** Leaderboard, public feed and followed projections omit the selected character. */
    internal suspend fun readSprites(ids: List<String>): Map<String, Int?> {
        if (ids.isEmpty()) return emptyMap()
        return runCatchingCancellable {
            SupabaseClients.main.from("avatar_profiles")
                .select(Columns.raw("id,sprite_index")) { filter { isIn("id", ids) } }
                .decodeList<Profile>()
                .associate { it.id to it.sprite?.takeIf { index -> index in 0..7 } }
        }.getOrDefault(emptyMap())
    }

    private suspend fun read(
        table: String, dateColumn: String, ids: List<String>, first: LocalDate, today: LocalDate,
    ): List<Decision> {
        val decisions = mutableListOf<Decision>()
        while (true) {
            val offset = decisions.size.toLong()
            val page = SupabaseClients.main.from(table)
                .select(Columns.raw("avatar_id,day:$dateColumn,result")) {
                    filter {
                        isIn("avatar_id", ids)
                        isIn("result", listOf("won", "lost"))
                        gte(dateColumn, first.toString())
                        lte(dateColumn, today.toString())
                    }
                    order("id", Order.ASCENDING)
                    range(offset, offset + PAGE - 1)
                }.decodeList<Decision>()
            decisions.addAll(page)
            if (page.size < PAGE) return decisions
        }
    }

    /** Sparse days stay empty. Missing agents have no visible graded history. */
    internal fun group(rows: List<Decision>, today: LocalDate): Map<String, List<AgentDay>> {
        val dates = List(DAYS) { today.minusDays(DAYS - 1L - it).toString() }
        val byAgent = mutableMapOf<String, MutableList<AgentDay>>()
        for (row in rows) {
            val index = dates.indexOf(row.day)
            if (index < 0 || (row.result != "won" && row.result != "lost")) continue
            val days = byAgent.getOrPut(row.agentId) { MutableList(DAYS) { AgentDay() } }
            val day = days[index]
            days[index] = if (row.result == "won") day.copy(wins = day.wins + 1) else day.copy(losses = day.losses + 1)
        }
        return byAgent
    }
}
