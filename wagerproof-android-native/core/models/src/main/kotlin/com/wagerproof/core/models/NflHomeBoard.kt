package com.wagerproof.core.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlin.math.abs

/** The board chooses one Spotlight market or one unanimous lean per player. */
data class NflBoardSide(val market: String, val over: Boolean, val spotlight: Boolean, val factors: Int?)

@Serializable
data class NflSpotlight(
    @SerialName("player_id") val playerId: String,
    @SerialName("player_name") val playerName: String? = null,
    val season: Int,
    val week: Int,
    val market: String,
    @SerialName("market_label") val label: String? = null,
    val side: String? = null,
    val line: Double? = null,
    @SerialName("n_for") val factors: Int? = null,
    val result: String? = null,
    val units: Double? = null,
    @SerialName("actual_value") val actual: Double? = null,
) {
    val graded get() = result?.lowercase() in setOf("win", "loss", "push")
    fun boardSide(): NflBoardSide? = when (side?.lowercase()) {
        "over", "under" -> NflBoardSide(market, side.equals("over", true), true, factors)
        else -> null
    }
}

@Serializable
data class NflCheatEntry(
    @SerialName("table_key") val tableKey: String? = null,
    val team: String? = null,
    val opponent: String? = null,
    val headline: String? = null,
    val player: JsonElement? = null,
    val metrics: JsonElement? = null,
    val side: String? = null,
) {
    val playerName get() = player.asObj?.get("name").asString
    fun comparisons(): List<Triple<String, Double, Double>> = metrics.asObj.orEmpty().mapNotNull { (key, raw) ->
        val cell = raw.asObj ?: return@mapNotNull null
        Triple(key, cell["actual"].asDouble ?: return@mapNotNull null, cell["league"].asDouble ?: return@mapNotNull null)
    }
}

/** Same thresholds and direction votes as NflPropLean on iOS. Missing context never votes. */
object NflBoardLean {
    private val stats = mapOf(
        "player_reception_yds" to "rec_yds", "player_receptions" to "receptions",
        "player_rush_yds" to "rush_yds", "player_rush_attempts" to "rush_att",
        "player_pass_yds" to "pass_yds", "player_pass_tds" to "pass_td",
        "player_pass_attempts" to "pass_att", "player_pass_completions" to "completions",
    )

    fun best(page: NFLPropPlayerPage, baseline: JsonElement?, cards: JsonElement?): NflBoardSide? =
        page.markets.mapNotNull { market ->
            if (!market.isPosted) return@mapNotNull null
            val stat = stats[market.key] ?: return@mapNotNull null
            val line = market.line ?: return@mapNotNull null
            val votes = mutableListOf<Boolean>()
            fun vote(value: Double?, reference: Double?, dead: Double = .03) {
                if (value == null || reference == null || reference == 0.0) return
                val gap = value / reference - 1
                if (abs(gap) >= dead) votes.add(gap > 0)
            }
            val projected = when (val point = page.projection[market.key]) {
                is NFLPropProjection.Point -> point.value
                is NFLPropProjection.Rate -> point.scoreRate
                null -> null
            }
            vote(projected, line, .04)
            vote(baseline.asObj?.get(stat).asDouble, line, .04)
            val blobs = cards.asObj
            val matchup = blobs?.get("matchup").asObj
            val position = matchup?.get("vs_position").asObj
            vote(position?.get("${stat}_actual").asDouble, position?.get("${stat}_league").asDouble)
            fun weighted(rows: Iterable<Pair<Double?, JsonObject?>>, actual: String, league: String) {
                var value = 0.0
                var reference = 0.0
                for ((weight, row) in rows) {
                    if (weight == null || weight <= 0) continue
                    val a = row?.get(actual).asDouble ?: continue
                    val l = row?.get(league).asDouble ?: continue
                    value += weight * a
                    reference += weight * l
                }
                vote(value, reference)
            }
            if (stat == "rec_yds" || stat == "receptions") {
                val role = blobs?.get("role").asObj
                val alignment = matchup?.get("vs_alignment").asObj
                weighted(listOf("wide", "slot", "inline", "backfield").map {
                    role?.get("align_${it}_share").asDouble to alignment?.get(it).asObj
                }, "yds_actual", "yds_league")
                weighted(blobs?.get("routes").asArr.orEmpty().map {
                    it.asObj?.get("routes").asDouble to it.asObj
                }, "def_yards_per_route_actual", "def_yards_per_route_league")
            } else if (stat != "pass_td") {
                val blob = if (stat.startsWith("rush")) "run_concept" else "throw_depth"
                weighted(blobs?.get(blob).asObj?.get("by").asObj.orEmpty().values.map {
                    it.asObj?.get("attempts").asDouble to it.asObj
                }, "def_yards_per_attempt", "def_yards_per_attempt_league")
            }
            if (votes.size < 4 || votes.distinct().size != 1) return@mapNotNull null
            NflBoardSide(market.key, votes.first(), false, votes.size)
        }.maxByOrNull { it.factors ?: 0 }
}
