package com.wagerproof.core.services

import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import io.github.jan.supabase.postgrest.query.filter.PostgrestFilterBuilder
import java.util.UUID

/**
 * Reads every matching pick or parlay of some agents, a page at a time.
 *
 * Runs under the caller's RLS: owners can read their own rows, and other public
 * agents' rows need Pro. Denied rows are missing, not an error.
 */
internal object AgentHistoryReader {
    const val PAGE = 500

    /** Lowercase and unique. Preview agents have other IDs and don't exist on the server. */
    fun serverIDs(agentIDs: Collection<String>): List<String> =
        agentIDs.filter(::isServerID).map { it.lowercase() }.distinct().sorted()

    // UUID.fromString also accepts short groups, so check the length too.
    fun isServerID(id: String): Boolean = id.length == 36 && runCatching { UUID.fromString(id) }.isSuccess

    suspend inline fun <reified T : Any> read(
        table: String,
        columns: String,
        ids: List<String>,
        crossinline id: (T) -> String,
        crossinline matching: PostgrestFilterBuilder.() -> Unit = {},
    ): List<T> = allPages(id) { after ->
        SupabaseClients.main.from(table).select(Columns.raw(columns)) {
            filter {
                isIn("avatar_id", ids)
                matching()
                if (after != null) gt("id", after)
            }
            order("id", Order.ASCENDING)
            limit(PAGE.toLong())
        }.decodeList<T>()
    }

    /** A unique cursor keeps page boundaries stable as rows settle. Offsets would not. */
    inline fun <T> allPages(id: (T) -> String, fetch: (after: String?) -> List<T>): List<T> {
        val rows = mutableListOf<T>()
        while (true) {
            val page = fetch(rows.lastOrNull()?.let(id))
            rows += page
            if (page.size < PAGE) return rows
        }
    }
}
