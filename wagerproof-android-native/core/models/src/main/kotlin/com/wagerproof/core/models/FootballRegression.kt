package com.wagerproof.core.models

/** Weekly NFL and college football regression report. Port of iOS `FootballRegression`. */
data class FootballRegressionReport(
    val sport: String, val season: Int, val week: Int, val narrative: String?, val games: Int,
    val families: Map<String, Int>, val comingSoon: List<ComingSoon>, val modelRecord: List<ModelRecord>,
    val digestDate: String?, val digest: List<DigestEntry>,
) {
    data class ComingSoon(val emoji: String, val label: String, val note: String)
    data class ModelRecord(val label: String, val wins: Int, val losses: Int, val pushes: Int, val roiUnits: Double?)
    data class DigestEntry(val isNew: Boolean, val title: String)

    val topFamilies: List<String>
        get() = families.entries.sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key }).take(6).map { it.key }
}

data class FootballStoryline(
    val id: Int, val family: String, val matchup: String?, val title: String, val body: String, val full: String?, val source: String?,
)

data class FootballSignalRow(
    val key: String, val n: Int, val wins: Int, val losses: Int, val pushes: Int, val hitRate: Double?, val roi: Double?,
)

data class FootballSignalDef(val name: String?, val oneLiner: String?, val definition: String?)

data class FootballUpcomingFlag(val pick: String, val game: String?, val kickoff: String?, val started: Boolean)

data class FootballRecordSplit(
    val market: String, val scope: String, val scopeKey: String,
    val wins: Int, val losses: Int, val pushes: Int, val roiUnits: Double?, val roiN: Int,
) {
    val roiPercent: Double? get() = roiUnits?.takeIf { roiN > 0 }?.let { it / roiN * 100 }
}

data class FootballRegressionPayload(
    val report: FootballRegressionReport,
    val storylines: List<FootballStoryline>,
    val signals: List<FootballSignalRow>,
    val definitions: Map<String, FootballSignalDef>,
    val upcoming: Map<String, List<FootballUpcomingFlag>>,
    val splits: List<FootballRecordSplit>,
    /** Splits are for signed-in accounts only, so "no session" is not a failed load. */
    val signedIn: Boolean,
    /** At least one section could not be read. */
    val incomplete: Boolean,
) {
    val storyGroups: List<Pair<String, List<FootballStoryline>>>
        get() {
            val groups = storylines.groupBy { it.family }
            return (FootballRegressionCopy.familyOrder + groups.keys).distinct().mapNotNull { key -> groups[key]?.let { key to it } }
        }
}

object FootballRegressionCopy {
    data class Family(val label: String, val emoji: String, val color: Long)
    data class EdgeMeta(val buckets: List<String>, val unit: String, val note: String)

    val familyOrder = listOf(
        "matchups", "storylines", "confluence", "injuries", "signals", "coaching", "player_tendencies",
        "redzone_roles", "line_movement", "ref_trends", "coach_trends", "coach", "luck", "situational", "roster",
    )
    val marketOrder = listOf("fg_spread", "fg_total", "fg_ml", "tt", "h1_spread", "h1_total", "h1_ml")

    fun family(key: String): Family = when (key) {
        "matchups" -> Family("Featured Matchup", "🔎", 0xFF6366F1)
        "injuries" -> Family("Injuries", "🏥", 0xFFEF4444)
        "signals" -> Family("Signal", "🎯", 0xFF10B981)
        "line_movement" -> Family("Line Movement", "📈", 0xFF0EA5E9)
        "ref_trends" -> Family("Referee", "🦓", 0xFFF59E0B)
        "coach", "coach_trends", "coaching" -> Family("Coach", "🧠", 0xFF8B5CF6)
        "confluence" -> Family("Ref + Coach", "⚡", 0xFFEAB308)
        "luck" -> Family("Regression", "🎲", 0xFFD946EF)
        "situational" -> Family("Situational", "📅", 0xFF14B8A6)
        "roster" -> Family("Roster", "👥", 0xFFF97316)
        "storylines" -> Family("Storylines", "📖", 0xFFF43F5E)
        "player_tendencies" -> Family("Player Tendencies", "📈", 0xFF06B6D4)
        "redzone_roles" -> Family("Goal-Line Roles", "🥅", 0xFF84CC16)
        else -> Family("Storyline", "📌", 0xFF94A3B8)
    }

    fun marketLabel(key: String): String = when (key) {
        "fg_spread" -> "Spread"
        "fg_total" -> "Total"
        "fg_ml" -> "ML"
        "tt" -> "Team total"
        "h1_spread" -> "1H spread"
        "h1_total" -> "1H total"
        "h1_ml" -> "1H ML"
        else -> key
    }

    /** Markets in their fixed order, then anything new the server adds. */
    fun orderedMarkets(present: Collection<String>): List<String> =
        marketOrder.filter { it in present } + (present.toSet() - marketOrder.toSet()).sorted()

    fun resolvedMarket(selected: String, present: Collection<String>): String =
        if (selected in present) selected else orderedMarkets(present).firstOrNull() ?: selected

    fun edge(market: String): EdgeMeta {
        if (market == "fg_ml") {
            return EdgeMeta(listOf("0-5", "5-10", "10-20", "20+"), "pp",
                "How far the model's win probability sat from a coin flip, in percentage points.")
        }
        val buckets = listOf("0-3", "3-6", "6-10", "10+")
        return EdgeMeta(buckets, "pts", when {
            market == "h1_ml" -> "How big the model's predicted first-half margin was."
            "total" in market || market == "tt" -> "How many points the model's projected total was off the closing number."
            else -> "How many points the model's own line was off the closing spread."
        })
    }

    fun record(wins: Int, losses: Int, pushes: Int): String = if (pushes > 0) "$wins-$losses-$pushes" else "$wins-$losses"

    /** Team filter plus order. The best return comes first and teams without one last. */
    fun teamRows(rows: List<FootballRecordSplit>, market: String, query: String): List<FootballRecordSplit> {
        val needle = query.trim().lowercase()
        return rows.filter { it.market == market && (needle.isEmpty() || needle in it.scopeKey.lowercase()) }
            .sortedByDescending { it.roiUnits ?: Double.NEGATIVE_INFINITY }
    }
}
