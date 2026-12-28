package com.wagerproof.app.features.cfb

import androidx.compose.ui.graphics.Color
import com.wagerproof.app.features.gamecards.GameCardFormatting
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.CFBFlagConviction
import com.wagerproof.core.models.CFBPrediction
import com.wagerproof.core.models.CFBSignalDefinition
import com.wagerproof.core.models.CFBSlateFlag
import com.wagerproof.core.models.CFBTeamAssets
import com.wagerproof.core.models.FootballBlanketSignals
import com.wagerproof.core.models.SignalPerformance
import com.wagerproof.core.services.CFBSignalDefinitionsService
import com.wagerproof.core.services.SupabaseClients
import io.github.jan.supabase.postgrest.from
import java.time.LocalDate
import java.util.Locale
import kotlin.math.floor
import kotlin.math.roundToInt

// ============================================================================
// Bet-board model
// ============================================================================

/** One CFB market and the side the game row stores for it. Signals are matched against it. */
data class CFBMarketRow(
    val id: String,
    /** HOME, AWAY, OVER, UNDER, or a dash when nothing is stored. */
    val pick: String,
    val pickTeamName: String?,
)

fun buildMarketRows(game: CFBPrediction): List<CFBMarketRow> {
    fun side(id: String, raw: String?) = CFBMarketRow(id, normalizedHomeAway(raw.orEmpty()) ?: "—", teamName(game, raw))
    fun total(id: String, raw: String?, team: String? = null) = CFBMarketRow(id, pickDirection(raw) ?: "—", team)
    val winner = game.predictedScore?.let { if (it.home > it.away) "HOME" else if (it.away > it.home) "AWAY" else null }
    return listOf(
        side("spread", game.fgSpreadPick.takeIf { game.fgSpreadCapped != true }),
        total("total", game.fgTotalPick),
        total("tt-home", game.ttHomePick, game.homeTeam),
        total("tt-away", game.ttAwayPick, game.awayTeam),
        side("h1-spread", game.h1SpreadPick),
        total("h1-total", game.h1TotalPick),
        side("moneyline", winner),
        side("h1-ml", game.h1MlPick),
    )
}

// ============================================================================
// Signals
// ============================================================================

data class SignalBuckets(
    val supporting: List<CFBSlateFlag>,
    val contradicting: List<CFBSlateFlag>,
) {
    val isEmpty: Boolean get() = supporting.isEmpty() && contradicting.isEmpty()
}

fun signalBuckets(
    game: CFBPrediction,
    row: CFBMarketRow,
    defs: Map<String, CFBSignalDefinition>,
    pick: CFBSlatePickRow? = null,
): SignalBuckets {
    val effectiveRow = if (pick == null) row else row.copy(
        pick = pick.pickSide ?: pick.pickLabel ?: row.pick,
        pickTeamName = pick.pickTeam ?: row.pickTeamName,
    )
    // Game-detail chips come from picks.signal_keys + counter_signal_keys (joined to
    // defs), not flags. Counter keys carry the OPPOSITE side and always land in the
    // contradicting bucket — mirrors iOS `relevantSignals`.
    val keys = FootballBlanketSignals.displayKeys("cfb", pick?.signalKeys.orEmpty())
    val counterKeys = FootballBlanketSignals.displayKeys("cfb", pick?.counterSignalKeys.orEmpty())
        .filterNot { it in keys }
    fun pickFlag(key: String, side: String?): CFBSlateFlag {
        val definition = CFBSignalDefinitionsService.definition(key, defs)
        return CFBSlateFlag(
            id = "pick-${pick?.id ?: game.gameId}-${signalIdentity(key, definition, defs)}",
            gameId = game.gameId,
            source = key,
            market = pick?.normalizedCardGroup ?: marketKey(row.id),
            side = side ?: effectiveRow.pick,
            line = pick?.bestLine,
            price = pick?.bestOdds?.roundToInt(),
            edge = pick?.edge,
            conviction = pickConvictionForFlag(pick?.conviction),
            tier = if (pick?.hasPlay == false) "tracking" else "active",
            gradeLine = pick?.bestBookName ?: pick?.bestBook,
            mammoth = pick?.isMammoth,
            signalDefinition = definition,
        )
    }
    val signals = keys.map { pickFlag(it, pick?.pickSide) }
    val opposite = mapOf("HOME" to "AWAY", "AWAY" to "HOME", "OVER" to "UNDER", "UNDER" to "OVER")[
        pick?.pickSide?.uppercase(Locale.US),
    ]
    val counters = counterKeys.map { pickFlag(it, opposite) }
    return SignalBuckets(
        supporting = signals.filter { signalSupportsPick(it, effectiveRow, game) },
        contradicting = signals.filterNot { signalSupportsPick(it, effectiveRow, game) } + counters,
    )
}

private fun signalIdentity(
    source: String,
    definition: CFBSignalDefinition?,
    defs: Map<String, CFBSignalDefinition>,
): String {
    val resolved = definition ?: CFBSignalDefinitionsService.definition(source, defs)
    return CFBSignalDefinitionsService.normalize(resolved?.sourceKey ?: source)
}

private fun pickConvictionForFlag(conviction: String?): String = when (conviction?.lowercase(Locale.US)) {
    "mammoth" -> "mammoth"
    "high" -> "T1"
    "med", "medium" -> "T2"
    "low", "lean" -> "T3"
    else -> conviction ?: "track"
}

fun cfbSlatePickForRow(
    game: CFBPrediction,
    row: CFBMarketRow,
    picks: List<CFBSlatePickRow>,
): CFBSlatePickRow? = picks.firstOrNull { pick ->
    when (row.id) {
        "spread" -> pick.normalizedCardGroup == "spread"
        "total" -> pick.normalizedCardGroup == "total"
        "tt-home" -> pick.normalizedCardGroup == "team_total" &&
            (pick.pickTeam == game.homeTeam || pick.cardGroup.orEmpty().contains("home", ignoreCase = true))
        "tt-away" -> pick.normalizedCardGroup == "team_total" &&
            (pick.pickTeam == game.awayTeam || pick.cardGroup.orEmpty().contains("away", ignoreCase = true))
        "h1-spread" -> pick.normalizedCardGroup == "h1_spread"
        "h1-total" -> pick.normalizedCardGroup == "h1_total"
        "moneyline" -> pick.normalizedCardGroup == "moneyline"
        "h1-ml" -> pick.normalizedCardGroup == "h1_ml"
        else -> false
    }
}

private fun marketKey(rowId: String): String = when (rowId) {
    "tt-home", "tt-away" -> "team_total"
    "h1-spread" -> "h1_spread"
    "h1-total" -> "h1_total"
    "h1-ml" -> "h1_ml"
    else -> rowId
}

private fun signalSupportsPick(flag: CFBSlateFlag, row: CFBMarketRow, game: CFBPrediction): Boolean {
    val pick = row.pick.uppercase(Locale.US)
    if (pick == "OVER" || pick == "UNDER") {
        normalizedOverUnder(flag.side)?.let { return it == pick }
        val hay = "${flag.side} ${flag.source} ${flag.signalDefinition?.displayName ?: ""}".uppercase(Locale.US)
        return hay.contains(pick)
    }
    val pickSide = pickSide(game, row)
    val flagSide = normalizedHomeAway(flag.side)
    if (pickSide != null && flagSide != null) return flagSide == pickSide

    if (row.id == "tt-home" || row.id == "tt-away") {
        val expected = if (row.id == "tt-home") "HOME" else "AWAY"
        normalizedHomeAway(flag.side)?.let { if (it != expected) return false }
        if (pick.contains("OVER") || pick.contains("UNDER")) {
            normalizedOverUnder(flag.side)?.let { return it == (if (pick.contains("OVER")) "OVER" else "UNDER") }
        }
        row.pickTeamName?.let { team ->
            val hay = "${flag.side} ${flag.source}".uppercase(Locale.US)
            return hay.contains(team.uppercase(Locale.US)) || hay.contains(CFBTeamAssets.abbr(team).uppercase(Locale.US))
        }
    }
    return true
}

private fun pickSide(game: CFBPrediction, row: CFBMarketRow): String? {
    if (row.pick == "HOME" || row.pick == "AWAY") return row.pick
    row.pickTeamName?.let {
        if (it == game.homeTeam) return "HOME"
        if (it == game.awayTeam) return "AWAY"
    }
    return teamSideMentioned(game, row.pick)
}

private fun teamSideMentioned(game: CFBPrediction, value: String): String? {
    val upper = value.uppercase(Locale.US)
    if (upper.contains(game.homeTeam.uppercase(Locale.US)) || upper.contains(CFBTeamAssets.abbr(game.homeTeam).uppercase(Locale.US))) return "HOME"
    if (upper.contains(game.awayTeam.uppercase(Locale.US)) || upper.contains(CFBTeamAssets.abbr(game.awayTeam).uppercase(Locale.US))) return "AWAY"
    return null
}

private fun normalizedHomeAway(value: String): String? {
    val u = value.uppercase(Locale.US)
    return when { u.contains("HOME") -> "HOME"; u.contains("AWAY") -> "AWAY"; else -> null }
}

private fun normalizedOverUnder(value: String): String? {
    val u = value.uppercase(Locale.US)
    return when { u.contains("UNDER") -> "UNDER"; u.contains("OVER") -> "OVER"; else -> null }
}

fun signalPerformanceFor(
    flag: CFBSlateFlag,
    defs: Map<String, CFBSignalDefinition>,
    perfByKey: Map<String, SignalPerformance>,
): SignalPerformance? {
    val def = flag.signalDefinition ?: CFBSignalDefinitionsService.definition(flag.source, defs)
    def?.signalKey?.let { perfByKey[it]?.let { row -> return row } }
    def?.sourceKey?.let { perfByKey[it]?.let { row -> return row } }
    return perfByKey[flag.source]
}

fun tierColor(tier: CFBFlagConviction): Color = when (tier) {
    CFBFlagConviction.MAMMOTH -> Color(0xFFF97316)
    CFBFlagConviction.T1 -> Color(0xFFFACC15)
    CFBFlagConviction.T2 -> Color(0xFF94A3B8)
    CFBFlagConviction.T3 -> Color(0xFFCD7F32)
    CFBFlagConviction.TRACK -> AppColors.appTextSecondary
}

fun marketLabel(raw: String): String = when (raw.lowercase(Locale.US)) {
    "spread" -> "Spread"
    "total" -> "Total"
    "team_total" -> "Team Total"
    "h1_spread" -> "1H Spread"
    "h1_total" -> "1H Total"
    "h1_ml" -> "1H ML"
    else -> raw.replace("_", " ").replaceFirstChar { it.uppercase() }
}

// ============================================================================
// Team trends
// ============================================================================

data class TrendMetric(val label: String, val value: String, val chips: List<String>, val tint: Color)

fun trendMetric(rowId: String, trend: CFBTeamTrendRow?): TrendMetric {
    if (trend == null) return TrendMetric(trendMetricLabel(rowId), "—", emptyList(), AppColors.appTextMuted)
    return when (rowId) {
        "spread" -> TrendMetric("ATS", recordPct(trend.atsW, trend.atsL, trend.atsP, trend.atsPct), trend.last5Ats, trendTint(trend.atsPct))
        "total" -> TrendMetric("O/U", ouPct(trend.ouO, trend.ouU, trend.ouP, trend.overPct), trend.last5Ou, trendTint(trend.overPct))
        "tt-home", "tt-away" -> TrendMetric("TT Over", "${trend.ttO}-${trend.ttU} ${pctText(trend.ttOverPct)}", trend.last5Logs.mapNotNull { it.tt }, trendTint(trend.ttOverPct))
        "h1-spread" -> TrendMetric("1H ATS", recordPct(trend.h1AtsW, trend.h1AtsL, trend.h1AtsP, trend.h1AtsPct), trend.last5Logs.mapNotNull { it.h1Ats }, trendTint(trend.h1AtsPct))
        "h1-total" -> TrendMetric("1H O/U", "${trend.h1OuO}-${trend.h1OuU} ${pctText(trend.h1OverPct)}", trend.last5Logs.mapNotNull { it.h1Ou }, trendTint(trend.h1OverPct))
        else -> TrendMetric("SU", trend.suRecord, trend.last5Su, AppColors.appTextPrimary)
    }
}

private fun trendMetricLabel(rowId: String): String = when (rowId) {
    "spread" -> "ATS"; "total" -> "O/U"; "tt-home", "tt-away" -> "TT Over"
    "h1-spread" -> "1H ATS"; "h1-total" -> "1H O/U"; else -> "SU"
}

private fun recordPct(w: Int, l: Int, p: Int, pct: Double?): String {
    val record = if (p > 0) "$w-$l-$p" else "$w-$l"
    return "$record ${pctText(pct)}"
}

private fun ouPct(o: Int, u: Int, p: Int, pct: Double?): String {
    val record = if (p > 0) "$o-$u-$p" else "$o-$u"
    return "$record ${pctText(pct)}"
}

private fun pctText(pct: Double?): String = pct?.let { "${it.roundToInt()}%" } ?: "—"

private fun trendTint(pct: Double?): Color = when {
    pct == null -> AppColors.appTextSecondary
    pct >= 55 -> Color(0xFF22C55E)
    pct <= 45 -> Color(0xFFEF4444)
    else -> AppColors.appTextSecondary
}

fun trendChipColor(value: String): Color = when (value.uppercase(Locale.US)) {
    "W", "O" -> Color(0xFF22C55E)
    "L", "U" -> Color(0xFFEF4444)
    else -> AppColors.appTextMuted
}

fun marginColor(value: Double?): Color = when {
    value == null -> AppColors.appTextMuted
    value > 0 -> Color(0xFF22C55E)
    value < 0 -> Color(0xFFEF4444)
    else -> AppColors.appTextMuted
}

// ============================================================================
// Trend detail
// ============================================================================

data class TrendDetailSelection(val team: String, val rowId: String, val trend: CFBTeamTrendRow) {
    val id: String get() = "$team-$rowId"
}

data class TrendDetailGameRow(
    val date: String,
    val opponent: String,
    val locationMarker: String,
    val line: String,
    val result: String,
    val margin: Double? = null,
    val extra: String? = null,
) {
    val id: String get() = "$date-$opponent-$line"
}

fun trendDetailTitle(rowId: String): String = when (rowId) {
    "spread" -> "ATS this season"
    "total" -> "O/U this season"
    "tt-home", "tt-away" -> "Team Total this season"
    "h1-spread" -> "1H ATS this season"
    "h1-total" -> "1H O/U this season"
    else -> "Moneyline this season"
}

fun trendDetailRows(sel: TrendDetailSelection): List<TrendDetailGameRow> = sel.trend.gameLog.mapNotNull { log ->
    val opp = log.opp ?: return@mapNotNull null
    val date = trendDateText(log.date, log.week)
    val marker = trendLocationMarker(log)
    when (sel.rowId) {
        "spread" -> {
            val spread = log.spread ?: return@mapNotNull null
            val result = log.ats ?: return@mapNotNull null
            TrendDetailGameRow(date, opp, marker, GameCardFormatting.formatSpread(spread), result, log.coverMargin)
        }
        "total" -> {
            val total = log.total ?: return@mapNotNull null
            val result = log.ou ?: return@mapNotNull null
            TrendDetailGameRow(date, opp, marker, num(total), result, log.ouMargin, log.totalPoints?.toString())
        }
        "tt-home", "tt-away" -> {
            val line = log.ttLine ?: return@mapNotNull null
            val result = log.tt ?: return@mapNotNull null
            TrendDetailGameRow(date, opp, marker, num(line), result, log.ttMargin, log.teamPts?.toString())
        }
        "h1-spread" -> {
            val spread = log.h1Spread ?: return@mapNotNull null
            val result = log.h1Ats ?: return@mapNotNull null
            TrendDetailGameRow(date, opp, marker, GameCardFormatting.formatSpread(spread), result, log.h1CoverMargin)
        }
        "h1-total" -> {
            val total = log.h1Total ?: return@mapNotNull null
            val result = log.h1Ou ?: return@mapNotNull null
            TrendDetailGameRow(date, opp, marker, num(total), result, log.h1OuMargin)
        }
        else -> {
            val result = log.su ?: return@mapNotNull null
            val score = "${log.ptsFor?.toString() ?: "—"}-${log.ptsAgainst?.toString() ?: "—"}"
            TrendDetailGameRow(date, opp, marker, score, result)
        }
    }
}

private fun trendLocationMarker(log: CFBTeamTrendGameLog): String = when {
    log.neutralSite == true -> "(n)"
    log.isHome == false -> "@"
    else -> ""
}

private fun trendDateText(raw: String?, week: Int?): String {
    if (!raw.isNullOrEmpty()) {
        val n = raw.take(10)
        if (n.length == 10) return "${n.substring(5, 7)}/${n.substring(8)}"
        return raw
    }
    return week?.let { "W$it" } ?: "—"
}

// ============================================================================
// Data loading
// ============================================================================

/** Bowl games run into January, so the season year turns over in March. */
fun currentFootballSeason(today: LocalDate = LocalDate.now()): Int = if (today.monthValue >= 3) today.year else today.year - 1

/** `cfb_team_trends` for both teams in the game's own season. */
suspend fun loadTeamTrends(game: CFBPrediction): Map<String, CFBTeamTrendRow> = runCatching {
    SupabaseClients.cfb
        .from("cfb_team_trends")
        .select {
            filter {
                eq("season", game.season ?: currentFootballSeason())
                isIn("team_name", listOf(game.awayTeam, game.homeTeam))
            }
        }
        .decodeList<CFBTeamTrendRow>()
        .associateBy { it.teamName }
}.getOrDefault(emptyMap())

// ============================================================================
// Formatting helpers
// ============================================================================

fun num(value: Double?): String = value?.let { String.format(Locale.US, "%.1f", it) } ?: "—"
fun fmt1(value: Double): String = String.format(Locale.US, "%.1f", value)
fun signed(value: Double): String = if (value >= 0) "+${num(value)}" else num(value)

fun fmtHalf(value: Double?): String {
    val rounded = GameCardFormatting.roundToNearestHalf(value) ?: return "—"
    return if (floor(rounded) == rounded) rounded.toInt().toString() else String.format(Locale.US, "%.1f", rounded)
}

fun pickDirection(raw: String?): String? {
    val u = (raw ?: "").uppercase(Locale.US)
    return when { u.contains("UNDER") -> "UNDER"; u.contains("OVER") -> "OVER"; else -> null }
}

private fun teamName(game: CFBPrediction, side: String?): String? {
    val u = (side ?: "").uppercase(Locale.US)
    return when { u.contains("HOME") -> game.homeTeam; u.contains("AWAY") -> game.awayTeam; else -> null }
}

// ============================================================================
// Weather / hero helpers
// ============================================================================

/** Returns (text, systemImage, tint) for the weather condition chip. */
fun weatherCondition(game: CFBPrediction): Triple<String, String, Color>? {
    val key = (game.wxIcon ?: game.icon ?: "").lowercase(Locale.US)
    fun t(text: String, icon: String, hex: Long) = Triple(text, icon, Color(hex))
    return when {
        key.contains("indoor") || key.contains("dome") -> t("Indoor", "building.2.fill", 0xFFA78BFA)
        key.contains("thunder") || key.contains("storm") -> t("Storms", "cloud.bolt.rain.fill", 0xFFFACC15)
        key.contains("rain") || key.contains("shower") -> t("Rain", "cloud.rain.fill", 0xFF38BDF8)
        key.contains("snow") || key.contains("sleet") -> t("Snow", "cloud.snow.fill", 0xFFBAE6FD)
        key.contains("fog") || key.contains("mist") -> t("Fog", "cloud.fog.fill", 0xFF94A3B8)
        key.contains("wind") -> t("Windy", "wind", 0xFF60A5FA)
        key.contains("cold") -> t("Cold", "thermometer.snowflake", 0xFF93C5FD)
        key.contains("hot") -> t("Hot", "thermometer.sun.fill", 0xFFFB923C)
        key.contains("partly") -> t("Partly", "cloud.sun.fill", 0xFFFBBF24)
        key.contains("cloud") || key.contains("overcast") -> t("Cloudy", "cloud.fill", 0xFFCBD5E1)
        key.contains("clear") || key.contains("sun") -> t("Clear", "sun.max.fill", 0xFFFACC15)
        else -> {
            val summary = game.wxSummary?.trim().takeUnless { it.isNullOrEmpty() } ?: return null
            val short = summary.replace("°F", "°").split("·").first().trim()
            t(short, "cloud.sun.fill", 0xFFFBBF24)
        }
    }
}

fun tempTint(temp: Double): Color = when {
    temp <= 38 -> Color(0xFF60A5FA)
    temp >= 82 -> Color(0xFFF97316)
    else -> Color(0xFF22C55E)
}
