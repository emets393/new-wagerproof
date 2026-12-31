package com.wagerproof.core.services

import com.wagerproof.core.models.FootballRecordSplit
import com.wagerproof.core.models.FootballRegressionCopy
import com.wagerproof.core.models.FootballRegressionPayload
import com.wagerproof.core.models.FootballRegressionReport
import com.wagerproof.core.models.FootballSignalDef
import com.wagerproof.core.models.FootballSignalRow
import com.wagerproof.core.models.FootballStoryline
import com.wagerproof.core.models.FootballUpcomingFlag
import com.wagerproof.core.models.serialization.WagerproofJson
import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.time.Instant
import java.time.OffsetDateTime
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

/** The weekly football report and everything it drills into. Port of iOS `FootballRegressionService`. */
object FootballReportService {
    /** Null when no report has been published yet. Throws only when the report itself can't be read. */
    suspend fun load(sport: String): FootballRegressionPayload? = coroutineScope {
        require(sport == "nfl" || sport == "cfb")
        val db = SupabaseClients.cfb
        val row = db.from("football_regression_reports").select(Columns.list("sport", "season", "week", "narrative", "changelog", "summary")) {
            filter { eq("sport", sport) }
            order("season", Order.DESCENDING)
            order("week", Order.DESCENDING)
            limit(1)
        }.decodeList<JsonObject>().firstOrNull() ?: return@coroutineScope null
        val report = report(row)
        val incomplete = AtomicBoolean(false)
        suspend fun rows(block: suspend () -> List<JsonObject>): List<JsonObject> = try {
            block()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            incomplete.set(true)
            emptyList()
        }
        fun seasonRows(table: String, vararg columns: String) = async {
            rows { db.from(table).select(Columns.list(*columns)) { filter { eq("season", report.season) } }.decodeList() }
        }

        val stories = async {
            rows {
                db.from("football_regression_storylines").select(Columns.list("id", "family", "matchup", "title", "body", "rank", "status", "data")) {
                    filter { eq("sport", sport); eq("season", report.season); eq("week", report.week) }
                    order("rank", Order.ASCENDING)
                }.decodeList()
            }
        }
        val signals = async {
            rows {
                db.from("signal_performance").select(Columns.list("signal_key", "n", "wins", "losses", "pushes", "hit_rate", "roi")) {
                    filter { eq("sport", sport); eq("season", report.season) }
                }.decodeList()
            }
        }
        val definitions = async {
            rows { db.from("${sport}_signal_defs").select(Columns.list("signal_key", "display_name", "one_liner", "definition")).decodeList() }
        }
        val flags = seasonRows("${sport}_slate_flags", "signal_key", "game", "market", "side", "game_id", "bet_team", "bet_line", "line")
        val games = seasonRows("${sport}_slate_games", "game_id", "kickoff", "final_home", "home_team", "away_team")
        val token = EdgeFunctions.accessTokenOrNull()
        // Server-only table: the function checks the session before it reads it.
        val splits = async {
            if (token == null) emptyList() else rows {
                val response = EdgeFunctions.post("football-model-record", """{"sport":"$sport"}""", token)
                check(response.isSuccess) { "football-model-record ${response.status}" }
                (WagerproofJson.parseToJsonElement(response.body) as? JsonObject)?.objects("rows").orEmpty()
            }
        }
        FootballRegressionPayload(
            report = report,
            storylines = storylines(stories.await()),
            signals = signals(signals.await()),
            definitions = definitions.await().mapNotNull { def ->
                val key = def.text("signal_key") ?: return@mapNotNull null
                key to FootballSignalDef(def.text("display_name"), def.text("one_liner"), def.text("definition"))
            }.toMap(),
            upcoming = upcoming(flags.await(), games.await(), Instant.now()),
            splits = splits(splits.await()),
            signedIn = token != null,
            incomplete = incomplete.get(),
        )
    }

    internal fun report(row: JsonObject): FootballRegressionReport {
        val summary = row["summary"] as? JsonObject
        val changelog = (row["changelog"] as? JsonArray)?.firstOrNull() as? JsonObject
        return FootballRegressionReport(
            sport = row.text("sport").orEmpty(),
            season = requireNotNull(row.int("season")), week = requireNotNull(row.int("week")),
            narrative = row.text("narrative"),
            games = summary?.int("games") ?: 0,
            families = (summary?.get("families") as? JsonObject).orEmpty().mapNotNull { (key, value) -> value.number()?.toInt()?.let { key to it } }.toMap(),
            comingSoon = summary?.objects("coming_soon").orEmpty().mapNotNull { item ->
                item.text("label")?.let { FootballRegressionReport.ComingSoon(item.text("emoji") ?: "📌", it, item.text("note").orEmpty()) }
            },
            modelRecord = summary?.objects("model_record").orEmpty().mapNotNull { item ->
                val market = item.text("market") ?: return@mapNotNull null
                val wins = item.int("wins") ?: 0
                val losses = item.int("losses") ?: 0
                val pushes = item.int("pushes") ?: 0
                if (wins + losses + pushes <= 0) return@mapNotNull null
                FootballRegressionReport.ModelRecord(
                    item.text("label") ?: FootballRegressionCopy.marketLabel(market), wins, losses, pushes, item["roi_units"].number(),
                )
            },
            digestDate = changelog?.text("date"),
            digest = changelog?.objects("entries").orEmpty().mapNotNull { entry ->
                val type = entry.text("type")
                val title = entry.text("title")?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                if (type != "new" && type != "updated") null else FootballRegressionReport.DigestEntry(type == "new", title)
            },
        )
    }

    internal fun storylines(rows: List<JsonObject>): List<FootballStoryline> = rows.mapNotNull { row ->
        if (row.text("status") == "resolved") return@mapNotNull null
        val data = row["data"] as? JsonObject
        FootballStoryline(
            row.int("id") ?: 0, row.text("family") ?: "storylines", row.text("matchup"), row.text("title") ?: return@mapNotNull null,
            row.text("body").orEmpty(), data?.text("full"), data?.text("source"),
        )
    }

    /** Best return first, as the iOS table shows them. */
    internal fun signals(rows: List<JsonObject>): List<FootballSignalRow> = rows.mapNotNull { row ->
        val n = row.int("n")?.takeIf { it > 0 } ?: return@mapNotNull null
        FootballSignalRow(
            row.text("signal_key") ?: return@mapNotNull null, n, row.int("wins") ?: 0, row.int("losses") ?: 0, row.int("pushes") ?: 0,
            row["hit_rate"].number(), row["roi"].number(),
        )
    }.sortedWith(compareByDescending<FootballSignalRow> { it.roi ?: Double.NEGATIVE_INFINITY }.thenByDescending { it.n })

    internal fun splits(rows: List<JsonObject>): List<FootballRecordSplit> = rows.mapNotNull { row ->
        FootballRecordSplit(
            row.text("market") ?: return@mapNotNull null, row.text("scope") ?: return@mapNotNull null, row.text("scope_key").orEmpty(),
            row.int("wins") ?: 0, row.int("losses") ?: 0, row.int("pushes") ?: 0, row["roi_units"].number(), row.int("roi_n") ?: 0,
        )
    }

    /** Flags on games without a final score, by signal, soonest first. */
    internal fun upcoming(flags: List<JsonObject>, games: List<JsonObject>, now: Instant): Map<String, List<FootballUpcomingFlag>> {
        val byId = games.mapNotNull { game -> game.text("game_id")?.let { it to game } }.toMap()
        return flags.mapNotNull { flag ->
            val key = flag.text("signal_key")?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val game = byId[flag.text("game_id")] ?: return@mapNotNull null
            if (game["final_home"].let { it != null && it != JsonNull }) return@mapNotNull null
            val kickoff = game.text("kickoff")
            val started = kickoff?.let { runCatching { OffsetDateTime.parse(it.replace(' ', 'T')).toInstant() }.getOrNull() }?.let { it <= now } ?: false
            key to FootballUpcomingFlag(pickLabel(flag, game.text("home_team"), game.text("away_team")), flag.text("game"), kickoff, started)
        }.groupBy({ it.first }, { it.second }).mapValues { (_, list) -> list.sortedBy { it.kickoff.orEmpty() } }
    }

    internal fun pickLabel(flag: JsonObject, home: String?, away: String?): String {
        val side = flag.text("side")?.trim().orEmpty()
        if (side.any(Char::isDigit)) return side
        val upper = side.uppercase()
        val isAway = upper.startsWith("AWAY")
        val team = flag.text("bet_team") ?: if (upper.startsWith("HOME")) home else if (isAway) away else null
        val betLine = flag["bet_line"].number()
        val line = flag["line"].number()
        val market = flag.text("market").orEmpty()
        val half = if (market.startsWith("h1_")) " 1H" else ""
        return when (market.removePrefix("h1_")) {
            "spread" -> {
                val signed = betLine ?: if (isAway) line?.let { -it } else line
                when {
                    team == null -> side.ifEmpty { "—" }
                    signed == null -> "$team$half"
                    else -> "$team$half " + (if (signed > 0) "+" else "") + String.format(Locale.US, "%.1f", signed)
                }
            }
            "total" -> {
                val direction = if ("OVER" in upper) "OVER" else if ("UNDER" in upper) "UNDER" else side
                val number = (line ?: betLine)?.let { if (it % 1 == 0.0) "${it.toInt()}" else String.format(Locale.US, "%.1f", it) }
                listOfNotNull("$direction$half", number).joinToString(" ")
            }
            "ml" -> team?.let { "$it$half ML" } ?: "$side$half"
            else -> side.ifEmpty { "—" }
        }
    }

    private fun JsonObject.text(name: String): String? = (get(name) as? JsonPrimitive)?.contentOrNull
    // PostgREST can send numeric columns as strings.
    private fun JsonElement?.number(): Double? = (this as? JsonPrimitive)?.contentOrNull?.toDoubleOrNull()?.takeIf { it.isFinite() }
    private fun JsonObject.int(name: String): Int? = get(name).number()?.toInt()
    private fun JsonObject.objects(name: String): List<JsonObject> = (get(name) as? JsonArray).orEmpty().filterIsInstance<JsonObject>()
}
