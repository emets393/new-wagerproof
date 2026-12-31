package com.wagerproof.core.services

import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.query.Columns
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.*

data class FinalStat(val id: String, val name: String, val market: String, val value: Double?, val void: Boolean)
data class GameFinal(val home: Int, val away: Int, val partialHome: Int? = null, val partialAway: Int? = null,
                     val stats: List<FinalStat> = emptyList())

/** Only settled result tables. Never substitute a live score or the closing handicap. */
object WatchlistResults {
    private fun JsonObject.text(key: String) = get(key)?.jsonPrimitive?.contentOrNull
    private fun JsonObject.int(key: String) = text(key)?.toIntOrNull()
    private fun JsonObject.number(key: String) = text(key)?.toDoubleOrNull()?.takeIf { it.isFinite() }

    private suspend fun <T> optional(block: suspend () -> T): T? = try {
        block()
    } catch (cancel: CancellationException) {
        throw cancel
    } catch (_: Exception) {
        null // leave unresolved games pending for the next refresh
    }

    suspend fun load(games: Map<String, Boolean>): Map<String, GameFinal> {
        val results = mutableMapOf<String, GameFinal>()
        for ((sport, keys) in games.keys.groupBy { it.substringBefore('|') }) {
            val baseball = sport == "mlb"
            val table = when (sport) {
                "mlb" -> "mlb_training_snapshots"
                "nfl", "cfb" -> "football_game_results"
                "ncaab", "nba" -> "all_game_results"
                else -> continue
            }
            val fields = if (baseball) listOf("game_pk","runs_scored","runs_allowed","f5_runs_scored","f5_runs_allowed","result_filled_at")
                else listOf("game_id","home_score","away_score","h1_home_score","h1_away_score")
            for (batch in keys.chunked(40)) {
                val ids = batch.map { it.substringAfter('|').uppercase() }
                val rows = optional {
                    SupabaseClients.cfb.from(table).select(Columns.list(*fields.toTypedArray())) {
                        filter {
                            if (baseball) eq("home_away", "home") else eq("league", sport.uppercase())
                            isIn(fields.first(), ids)
                        }
                    }.decodeList<JsonObject>()
                } ?: continue
                for (row in rows) {
                    if (baseball && row.text("result_filled_at") == null) continue
                    val id = row.text(fields[0]) ?: continue
                    val key = "$sport|${id.lowercase()}"
                    val home = row.int(fields[1]) ?: continue
                    val away = row.int(fields[2]) ?: continue
                    val stats = if (games[key] == true) optional { stats(sport, id) }.orEmpty() else emptyList()
                    results[key] = GameFinal(home, away, row.int(fields[3]), row.int(fields[4]), stats)
                }
            }
        }
        return results
    }

    private suspend fun stats(sport: String, id: String): List<FinalStat> {
        val db = SupabaseClients.cfb
        if (sport == "nfl") {
            val slate = db.from("nfl_slate_props").select(Columns.list("season","week","player_id","player_name","market")) {
                filter { eq("game_id", id) }
            }.decodeList<JsonObject>()
            val season = slate.firstOrNull()?.int("season") ?: return emptyList()
            val week = slate.first().int("week") ?: return emptyList()
            val ids = slate.mapNotNull { it.text("player_id") }.distinct()
            if (ids.isEmpty()) return emptyList()
            val logs = db.from("nfl_player_game_logs").select(Columns.list("player_id","pass_yds","pass_tds","rush_yds","rec_yds","receptions","anytime_td")) {
                filter { eq("season", season); eq("week", week); isIn("player_id", ids) }
            }.decodeList<JsonObject>().groupBy { it.text("player_id") }
            return slate.mapNotNull { row ->
                val player = row.text("player_id") ?: return@mapNotNull null
                val log = logs[player]?.singleOrNull() ?: return@mapNotNull null
                val market = row.text("market") ?: return@mapNotNull null
                val value = when (market) {
                    "player_anytime_td" -> log["anytime_td"]?.jsonPrimitive?.booleanOrNull?.let { if (it) 1.0 else 0.0 }
                    "player_reception_yds" -> log.number("rec_yds")
                    "player_pass_yds", "player_pass_tds", "player_rush_yds", "player_receptions" -> log.number(market.removePrefix("player_"))
                    else -> null
                } ?: return@mapNotNull null
                FinalStat(player, row.text("player_name").orEmpty(), market, value, false)
            }
        }
        if (sport !in listOf("mlb","nba")) return emptyList()
        val nba = sport == "nba"
        val player = if (nba) "athlete_id" else "player_id"
        return db.from(if (nba) "nba_slate_props" else "mlb_player_prop_grades")
            .select(Columns.list(player,"player_name","market","actual_value","result")) {
                filter { eq(if (nba) "game_id" else "game_pk", id) }
            }.decodeList<JsonObject>().mapNotNull { row ->
                val result = row.text("result") ?: return@mapNotNull null
                FinalStat(row.text(player) ?: return@mapNotNull null, row.text("player_name").orEmpty(),
                    row.text("market") ?: return@mapNotNull null, row.number("actual_value"), result == "void")
            }
    }
}
