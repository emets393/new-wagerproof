package com.wagerproof.core.services

import com.wagerproof.core.models.AgentSport
import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.temporal.TemporalAdjusters
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/** A missing board and a board with zero qualifying picks are different states. */
data class SwarmLeague(
    val sport: AgentSport,
    val games: Int? = null,
    val props: Int? = null,
    val gamePicks: Int? = null,
    val propPicks: Int? = null,
    val updated: Instant? = null,
    val partial: Boolean = true,
    val gamesByDay: Map<String, Int> = emptyMap(),
    val propsByMarket: Map<String, Int> = emptyMap(),
    val gameBreakdown: Map<String, Int> = emptyMap(),
    val propBreakdown: Map<String, Int> = emptyMap(),
    val gameUpdate: Instant? = null,
    val propUpdate: Instant? = null,
)

data class SwarmReport(val leagues: List<SwarmLeague>) {
    val games = total(leagues.mapNotNull { it.games })
    val props = total(leagues.mapNotNull { it.props })
    val gamePicks = total(leagues.mapNotNull { it.gamePicks })
    val propPicks = total(leagues.mapNotNull { it.propPicks })
    val shortlisted = total(listOfNotNull(gamePicks, propPicks))

    fun headline(): String = when {
        games == null -> "Agent Swarm research is unavailable"
        games == 0 -> "No upcoming games to research"
        shortlisted == null -> "Agent Swarm research isn’t posted yet"
        shortlisted == 0 -> "Agent Swarm has nothing shortlisted"
        shortlisted == 1 -> "Agent Swarm shortlisted 1 pick"
        else -> "Agent Swarm shortlisted ${"%,d".format(shortlisted)} picks"
    }

    fun summary(name: String): String = when {
        games == 0 -> "There are no upcoming games in $name’s sports right now."
        shortlisted == null -> "$name can still check the games and prices available."
        shortlisted == 0 -> "WagerProof’s models flagged no plays on the remaining games. $name can still look for one."
        else -> {
            val parts = listOfNotNull(
                gamePicks?.takeIf { it > 0 }?.let { if (it == 1) "1 game pick" else "$it game picks" },
                propPicks?.takeIf { it > 0 }?.let { if (it == 1) "1 player prop" else "$it player props" },
            )
            "WagerProof’s models flagged ${parts.joinToString(" and ")} for $name to review."
        }
    }

    // A newer source must never make an older board look up to date.
    val asOf = leagues.mapNotNull { it.updated }.minOrNull()
    val partial = leagues.any { it.partial }

    private fun total(values: List<Int>) = values.takeIf { it.isNotEmpty() }?.sum()
}

private typealias Rows = List<JsonObject>
private fun JsonObject.value(key: String) = (get(key) as? JsonPrimitive)?.contentOrNull
private val eastern = ZoneId.of("America/New_York")
private fun instant(value: String?) = value?.let {
    runCatching { Instant.parse(it) }.getOrNull()
        ?: runCatching { LocalDateTime.parse(it).atZone(eastern).toInstant() }.getOrNull()
}

/**
 * Reads published sports research only. This must never invoke the agent worker or use
 * other users' agents as evidence. Sports share an in-memory five-minute cache.
 */
object AgentSwarmService {
    private class Cache {
        val mutex = Mutex()
        var report: SwarmLeague? = null
        var expires: Instant = Instant.MIN
    }
    private val cache = AgentSport.entries.associateWith { Cache() }

    suspend fun load(sports: List<AgentSport>, refresh: Boolean = false): SwarmReport = withContext(Dispatchers.IO) {
        val now = Instant.now()
        SwarmReport(sports.distinct().map { sport ->
            async {
                val slot = cache.getValue(sport)
                slot.mutex.withLock {
                    if (!refresh && now < slot.expires) slot.report?.let { return@withLock it }
                    val result = runCatchingCancellable { league(sport, now) }.getOrElse { SwarmLeague(sport) }
                    if (!result.partial) {
                        slot.report = result
                        val midnight = now.atZone(eastern).toLocalDate().plusDays(1).atStartOfDay(eastern).toInstant()
                        slot.expires = minOf(now.plusSeconds(300), midnight)
                    }
                    result
                }
            }
        }.awaitAll())
    }

    /** The NFL board regularly exceeds PostgREST's 1000-row limit. */
    private suspend fun rows(
        table: String, columns: String, vararg filters: Pair<String, String>, page: Boolean = false,
    ): Rows {
        val all = mutableListOf<JsonObject>()
        do {
            val offset = all.size.toLong()
            val batch = SupabaseClients.cfb.from(table).select(Columns.raw(columns)) {
                filter { for ((key, value) in filters) eq(key, value) }
                if (page) {
                    order("id", Order.ASCENDING)
                    range(offset, offset + 999L)
                }
            }.decodeList<JsonObject>()
            all.addAll(batch)
        } while (page && batch.size == 1000)
        return all
    }

    internal fun footballWeek(rows: Rows, now: Instant): Rows {
        val upcoming = rows.mapNotNull { row ->
            instant(row.value("start"))?.takeIf { it > now }?.let { row to it }
        }
        // Anchor to the first open Tuesday–Monday window, even when bowls share a week ID.
        val end = upcoming.minOfOrNull { it.second }?.atZone(eastern)?.toLocalDate()
            ?.with(TemporalAdjusters.next(DayOfWeek.TUESDAY))?.atStartOfDay(eastern)?.toInstant()
            ?: return emptyList()
        return upcoming.filter { it.second < end }.map { it.first }
    }

    private suspend fun league(sport: AgentSport, now: Instant): SwarmLeague = coroutineScope {
        val day = now.atZone(eastern).toLocalDate().toString()
        val games = when (sport) {
            AgentSport.NFL, AgentSport.CFB -> footballWeek(
                SupabaseClients.cfb.from("${sport.raw}_slate_feed")
                    .select(Columns.raw("game:game_id,season,week,start:kickoff")) {
                        filter { gt("kickoff", now.toString()) }
                        order("kickoff", Order.ASCENDING)
                        limit(300)
                    }.decodeList<JsonObject>(), now,
            )
            AgentSport.NBA -> rows("nba_input_values_view", "game:game_id,start:tipoff_time_et", "game_date" to day)
            AgentSport.NCAAB -> rows("v_cbb_input_values", "game:game_id,start:start_utc", "game_date_et" to day)
            AgentSport.MLB -> rows("mlb_games_today",
                "game:game_pk,start:game_time_et,completed:is_completed,postponed:is_postponed", "official_date" to day)
        }
        if (games.isEmpty()) return@coroutineScope SwarmLeague(sport, games = 0, partial = false)
        suspend fun weeks(table: String, columns: String): Rows = games.mapNotNull { row ->
            val season = row.value("season") ?: return@mapNotNull null
            val week = row.value("week") ?: return@mapNotNull null
            season to week
        }.distinct().flatMap { (season, week) ->
            rows(table, columns, "season" to season, "week" to week, page = true)
        }
        val picks = async {
            runCatchingCancellable {
                when (sport) {
                    AgentSport.NFL, AgentSport.CFB -> weeks("${sport.raw}_slate_picks",
                        "game:game_id,market:bet_type,recommendation,has_play,display_only,updated:created_at")
                    AgentSport.NBA, AgentSport.NCAAB -> rows("${sport.raw}_slate_flags",
                        "game:game_id,market,side,tier,updated:updated_at", "game_date" to day)
                    AgentSport.MLB -> rows("mlb_regression_report", "suggested_picks,generated_at", "report_date" to day)
                        .flatMap { report ->
                            (report["suggested_picks"] as? JsonArray)?.filterIsInstance<JsonObject>().orEmpty().map { pick ->
                                JsonObject(mapOf("game" to pick["game_pk"], "market" to pick["bet_type"],
                                    "tier" to pick["perfect_storm_tier"], "updated" to report["generated_at"])
                                    .mapNotNull { (k, v) -> v?.let { k to it } }.toMap())
                            }
                        }
                }
            }.getOrNull()
        }
        val props = async {
            runCatchingCancellable {
                when (sport) {
                    AgentSport.NFL -> weeks("nfl_slate_props",
                        "game:game_id,player:player_id,market,tier:rank_tier,rank:rank_pos,updated:created_at")
                    AgentSport.NBA -> rows("nba_slate_props",
                        "game:game_id,player:athlete_id,market,market_label,flags,status:report_status,start:commence_time,updated:updated_at",
                        "game_date" to day, page = true)
                    AgentSport.MLB -> rows("mlb_player_props", "game:game_pk,player:player_id,market,updated:updated_at",
                        "official_date" to day, page = true) + rows("mlb_player_prop_picks",
                        "game:game_pk,player:player_id,market,market_label,tier,start:game_time,updated:last_updated_at", "report_date" to day)
                    AgentSport.CFB, AgentSport.NCAAB -> emptyList()
                }
            }.getOrNull()
        }
        val sides = if (sport == AgentSport.NBA) runCatchingCancellable {
            rows("nba_prop_defs", "signal_key,bet_direction").associate { it.value("signal_key").orEmpty() to it.value("bet_direction") }
        }.getOrNull() else emptyMap()
        summarize(sport, now, games, picks.await(), props.await(), sides.orEmpty())
            .let { if (sides == null) it.copy(partial = true) else it }
    }

    internal fun summarize(
        sport: AgentSport, now: Instant, games: Rows, picks: Rows?, props: Rows?, sides: Map<String, String?> = emptyMap(),
    ): SwarmLeague {
        val open = games.filter { row ->
            row.value("completed") != "true" && row.value("postponed") != "true" &&
                instant(row.value("start"))?.let { it > now } != false
        }.mapNotNull { it.value("game") }.toSet()
        // A game market can carry many signals. Team totals are separate by side.
        fun board(source: Rows?, prop: Boolean) = source.orEmpty().filter {
            it.value("game") in open && !it.value("market").isNullOrBlank() &&
                (!prop || it.value("player") != null) && instant(it.value("start"))?.let { t -> t > now } != false
        }.groupBy { row ->
            Triple(row.value("game"), row.value("market"), when {
                prop -> row.value("player")
                row.value("market") == "team_total" -> row.value("side")
                else -> null
            })
        }
        val gameBoard = board(picks, false)
        val propBoard = board(props, true)
        fun selected(row: JsonObject): Boolean = when (sport) {
            AgentSport.NFL, AgentSport.CFB -> row.value("has_play") == "true" && row.value("display_only") == "false" &&
                !row.value("recommendation").orEmpty().trim().equals("no bet", true)
            AgentSport.NBA, AgentSport.NCAAB -> row.value("tier") == "active"
            AgentSport.MLB -> row.value("tier") != "watch"
        }
        fun flagged(row: JsonObject): Boolean = when (sport) {
            AgentSport.NFL -> row.value("tier") == "A-validated" && row.value("rank") != null
            AgentSport.NBA -> row.value("status")?.trim()?.lowercase() !in listOf("out", "doubtful") &&
                (row["flags"] as? JsonArray).orEmpty().mapNotNull { flag ->
                    val key = (flag as? JsonPrimitive)?.contentOrNull ?: return@mapNotNull null
                    when (sides[key]?.lowercase()) {
                        "over", "o" -> "over"
                        "under", "u" -> "under"
                        else -> key.substringAfterLast('_', "").takeIf { it == "over" || it == "under" }
                    }
                }.toSet().size == 1
            AgentSport.MLB -> row.value("tier") in listOf("elite", "strong", "lean")
            AgentSport.CFB, AgentSport.NCAAB -> false
        }
        fun latest(group: Collection<Rows>) = group.asSequence().flatten()
            .mapNotNull { it.value("updated") }.maxOrNull()?.let(::instant)
        val gameUpdate = latest(gameBoard.values)
        val propUpdate = latest(propBoard.values)
        val selectedGames = gameBoard.values.filter { it.any(::selected) }
        val selectedProps = propBoard.values.filter { it.any(::flagged) }
        val dayFormatter = java.time.format.DateTimeFormatter.ofPattern("EEE, MMM d").withZone(eastern)
        val byDay = games.filter { it.value("game") in open }.distinctBy { it.value("game") }
            .map { instant(it.value("start")) }.sortedBy { it ?: Instant.MAX }
            .groupingBy { it?.let(dayFormatter::format) ?: "Start time pending" }.eachCount()
        fun breakdown(groups: Collection<Rows>): Map<String, Int> = groups.groupingBy { group ->
            val key = group.first().value("market").orEmpty()
            group.firstNotNullOfOrNull { it.value("market_label") } ?: when (key) {
                "full_ou", "total" -> "Totals"
                "full_ml", "moneyline" -> "Moneylines"
                "spread" -> "Spreads"
                "team_total", "team_total_home", "team_total_away" -> "Team totals"
                "player_anytime_td" -> "Anytime touchdowns"
                "player_pass_yds" -> "Passing yards"
                "player_rush_yds" -> "Rushing yards"
                "player_reception_yds" -> "Receiving yards"
                "player_pass_tds" -> "Passing touchdowns"
                else -> key.removePrefix("player_").replace("h1_", "first half ").replace("f5_", "first five ")
                    .replace('_', ' ').replaceFirstChar { it.uppercase() }
            }
        }.eachCount().toList().sortedByDescending { it.second }.toMap()
        return SwarmLeague(
            sport = sport, games = open.size, props = propBoard.size.takeIf { it > 0 },
            gamePicks = selectedGames.size.takeIf { gameBoard.isNotEmpty() },
            propPicks = selectedProps.size.takeIf { propBoard.isNotEmpty() },
            updated = listOfNotNull(gameUpdate, propUpdate).minOrNull(),
            partial = picks == null || props == null, gamesByDay = byDay,
            propsByMarket = breakdown(propBoard.values),
            gameBreakdown = breakdown(selectedGames), propBreakdown = breakdown(selectedProps),
            gameUpdate = gameUpdate, propUpdate = propUpdate,
        )
    }
}
