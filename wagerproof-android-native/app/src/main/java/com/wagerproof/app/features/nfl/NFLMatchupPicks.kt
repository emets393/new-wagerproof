package com.wagerproof.app.features.nfl

import com.wagerproof.app.features.gamecards.LeanCuts
import com.wagerproof.app.features.gamecards.Matchup
import com.wagerproof.app.features.gamecards.MatchupLean
import com.wagerproof.app.features.gamecards.MatchupPick
import com.wagerproof.app.features.gamecards.MatchupTeam
import com.wagerproof.app.features.games.GameConsensusKey
import com.wagerproof.core.models.NFLPrediction
import com.wagerproof.core.models.NFLPropPlayer
import com.wagerproof.core.models.NFLTeamAssets
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

/** One market on the NFL page plus the slate row its signals and books hang on. */
internal data class NFLMarket(val pick: MatchupPick, val row: NFLSlatePickRow) {
    val group: String get() = row.cardGroup.orEmpty()
    val isHalf: Boolean get() = group.startsWith("h1_")
    val isTeamTotal: Boolean get() = group == "team_total"
}

internal fun nflMatchup(game: NFLPrediction): Matchup {
    fun team(name: String, abbr: String?) = MatchupTeam(
        "nfl", name, abbr ?: NFLTeamAssets.abbr(name), NFLTeamAssets.logo(name), NFLTeamColors.colorPair(name),
    )
    return Matchup(
        sport = GamesStore.Sport.nfl,
        gameId = GameConsensusKey.of(game),
        date = game.gameDate,
        time = game.kickoff ?: game.gameTime,
        away = team(game.awayTeam, game.awayAb),
        home = team(game.homeTeam, game.homeAb),
        winnerIsHome = Matchup.winner(game.predictedScore?.away, game.predictedScore?.home),
    )
}

private val marketOrder = listOf("spread", "total", "moneyline", "team_total", "h1_spread", "h1_total", "h1_ml")

internal fun nflMarkets(matchup: Matchup, game: NFLPrediction, rows: List<NFLSlatePickRow>): List<NFLMarket> {
    val filled = nflProjectionRows(matchup, game, rows)
    val used = mutableSetOf<String>()
    return marketOrder.flatMap { group ->
        filled.filter { it.cardGroup == group }.sortedWith(
            compareBy<NFLSlatePickRow> { if (group == "team_total" && matchup.isHome(it) == true) 1 else 0 }
                .thenBy { it.sortOrder ?: 0 },
        )
    }.mapNotNull { row ->
        val pick = nflPick(matchup, game, row) ?: return@mapNotNull null
        // Section keys must be unique or the page's list crashes.
        var id = pick.id
        var copy = 2
        while (!used.add(id)) id = "${pick.id}-${copy++}"
        NFLMarket(pick.copy(id = id), row)
    }
}

private fun nflPick(matchup: Matchup, game: NFLPrediction, row: NFLSlatePickRow): MatchupPick? {
    val group = row.cardGroup ?: return null
    val isHalf = group.startsWith("h1_")
    val prefix = if (isHalf) "1st Half " else ""
    val qualifier = if (isHalf) "1st Half" else null
    val isHome = matchup.isHome(row)
    val model = row.projection
    val published = nflTier(row).takeIf { it > 0 }?.let { MatchupLean.entries[it] }
    val posted = (row.vegasLine ?: row.bestLine)?.takeIf { it.isFinite() }
    fun odds(line: Double?) = row.vegasPrice.american() ?: row.bestOdds?.takeIf { row.bestLine == line }.american()

    return when (group) {
        "spread", "h1_spread" -> {
            val home = isHome ?: return null
            // Slate rows quote the PICKED team's spread; the builder takes home spreads.
            val sign = if (home) 1 else -1
            matchup.spread(
                group, "${prefix}Spread", posted?.let { it * sign }, model?.let { it * sign }, LeanCuts.none,
                pickHome = home, odds = odds(posted), qualifier = qualifier, lean = published,
            )
        }
        "moneyline", "h1_ml" -> {
            val home = isHome ?: return null
            val price = row.vegasPrice.american() ?: row.bestOdds.american()
            matchup.moneyline(
                group, "${prefix}Moneyline", model?.let { if (home) it else 1 - it },
                homePrice = price.takeIf { home }, awayPrice = price.takeIf { !home }, cuts = LeanCuts.none,
                pickHome = home, qualifier = qualifier, lean = published,
            )
        }
        else -> {
            val isTeam = group == "team_total"
            if (isTeam && isHome == null) return null
            val abbr = if (isTeam) matchup.team(isHome == true).abbr else null
            val close = when {
                !isTeam -> null
                isHome == true -> game.ttHomeClose
                else -> game.ttAwayClose
            }
            matchup.total(
                id = if (abbr == null) group else "team_total-$abbr",
                label = if (abbr == null) "${prefix}Total" else "$abbr Team Total",
                market = close ?: posted, model = model, cuts = LeanCuts.none, pickOver = nflDirection(row)?.let { it == "OVER" },
                odds = odds(close ?: posted), qualifier = if (abbr == null) qualifier else "$abbr total", lean = published,
            )
        }
    }
}

/** 0 when the model published no play, else 1–3 in [MatchupLean] order. */
internal fun nflTier(row: NFLSlatePickRow): Int {
    val conviction = row.conviction?.lowercase(Locale.US)
    return when {
        row.displayOnly == true -> 0
        row.isMammoth == true || conviction == "mammoth" || row.recommendation?.contains("mammoth", ignoreCase = true) == true -> 3
        row.hasPlay != true -> 0
        conviction == "high" -> 3
        conviction == "med" || conviction == "medium" -> 2
        else -> 1
    }
}

internal fun nflDirection(row: NFLSlatePickRow): String? {
    val side = (row.pickSide ?: row.pickLabel ?: "").uppercase(Locale.US)
    return when {
        side.contains("UNDER") -> "UNDER"
        side.contains("OVER") -> "OVER"
        else -> null
    }
}

private val NFLSlatePickRow.projection: Double? get() = (modelLine ?: modelNumber)?.takeIf { it.isFinite() }

private fun Double?.american(): Int? = this?.takeIf { it.isFinite() && abs(it) >= 100 }?.roundToInt()

private fun Matchup.isHome(row: NFLSlatePickRow): Boolean? {
    val team = row.pickTeam?.takeIf { it.isNotBlank() }
    if (team != null) {
        fun MatchupTeam.matches() =
            name.equals(team, true) || abbr.equals(team, true) || NFLTeamAssets.abbr(team).equals(abbr, true)
        if (home.matches()) return true
        if (away.matches()) return false
    }
    return when (row.pickSide?.uppercase(Locale.US)) {
        "HOME" -> true
        "AWAY" -> false
        else -> null
    }
}

/**
 * Every market the model has a number for, whether or not the pipeline wrote a
 * play for it. A published play is left alone. Anything else is rebuilt from the
 * game's own projection against the current line and marked display-only, so a
 * number never reads as a recommendation. Mirrors iOS `projectionRows`.
 */
internal fun nflProjectionRows(matchup: Matchup, game: NFLPrediction, source: List<NFLSlatePickRow>): List<NFLSlatePickRow> {
    val result = source.toMutableList()
    val score = game.predictedScore

    fun fill(key: String, model: Double?, line: Double?, home: Boolean? = null) {
        val index = result.indexOfFirst { it.cardGroup == key && (home == null || matchup.isHome(it) == home) }
        val row = result.getOrNull(index)
        val reported = row?.projection
        if (row != null && nflTier(row) > 0 && reported != null) return
        var value = reported ?: model?.takeIf { it.isFinite() } ?: return
        val isHalf = key.startsWith("h1_")
        val wasHome = row?.let { matchup.isHome(it) } ?: true
        var market = line
        var price: Double? = null
        var team: String? = null
        val side: String?
        when (key) {
            "moneyline", "h1_ml" -> {
                if (reported != null && !wasHome) value = 1 - value
                if (value !in 0.0..1.0) return
                var homePrice = (if (isHalf) game.h1MlHomeClose else game.fgMlHomeClose ?: game.homeMl)
                var awayPrice = (if (isHalf) game.h1MlAwayClose else game.fgMlAwayClose ?: game.awayMl)
                (row?.vegasPrice.american() ?: row?.bestOdds.american())?.let { if (wasHome) homePrice = it else awayPrice = it }
                // The better price wins; without one, the likelier winner.
                val homeEdge = homePrice?.takeIf { abs(it) >= 100 }?.let { value - Matchup.impliedChance(it) }
                val awayEdge = awayPrice?.takeIf { abs(it) >= 100 }?.let { 1 - value - Matchup.impliedChance(it) }
                val takeHome = when {
                    homeEdge != null && homeEdge > EPSILON -> true
                    awayEdge != null && awayEdge > EPSILON -> false
                    else -> value >= 0.5
                }
                price = (if (takeHome) homePrice else awayPrice)?.toDouble()
                if (!takeHome) value = 1 - value
                team = if (takeHome) game.homeTeam else game.awayTeam
                side = if (takeHome) "HOME" else "AWAY"
            }
            "spread", "h1_spread" -> {
                if (reported != null && !wasHome) value = -value
                (row?.vegasLine ?: row?.bestLine?.takeIf { line == null })?.let { market = if (wasHome) it else -it }
                val takeHome = value <= (market ?: 0.0)
                if (!takeHome) {
                    value = -value
                    market = market?.let { -it }
                }
                team = if (takeHome) game.homeTeam else game.awayTeam
                side = if (takeHome) "HOME" else "AWAY"
            }
            else -> {
                if (home != null) team = if (home) game.homeTeam else game.awayTeam
                market = market ?: row?.vegasLine ?: row?.bestLine
                side = market?.takeIf { abs(value - it) >= EPSILON }?.let { if (value > it) "OVER" else "UNDER" }
            }
        }
        // Signals and book prices belong to a side, so they survive only when the side did.
        val sameSide = side != null && row != null && when (side) {
            "HOME", "AWAY" -> matchup.isHome(row) == (side == "HOME")
            else -> nflDirection(row) == side
        }
        val base = row?.takeIf { sameSide } ?: NFLSlatePickRow(id = row?.id, gameId = row?.gameId, sortOrder = row?.sortOrder)
        val projected = base.copy(
            cardGroup = key, pickSide = side, pickTeam = team, pickLabel = null,
            modelNumber = value, modelLine = null, vegasLine = market,
            vegasPrice = price ?: row?.vegasPrice?.takeIf { sameSide },
            conviction = null, recommendation = null, isMammoth = false, hasPlay = false, displayOnly = true,
        )
        if (index >= 0) result[index] = projected else result += projected
    }

    fill("spread", game.fgPredMargin?.let { -it } ?: game.fgPredSpread ?: score?.let { it.away - it.home }, game.fgSpreadClose ?: game.homeSpread)
    fill("total", game.predTotal ?: score?.let { it.home + it.away }, game.fgTotalClose ?: game.overLine)
    fill("moneyline", game.homeAwayMlProb, null)
    fill("team_total", game.ttAwayPred ?: score?.away, game.ttAwayClose, home = false)
    fill("team_total", game.ttHomePred ?: score?.home, game.ttHomeClose, home = true)
    fill("h1_spread", game.h1PredMargin?.let { -it }, game.h1SpreadClose)
    fill("h1_total", game.h1PredTotal, game.h1TotalClose)
    fill("h1_ml", game.h1HomeWinProb, null)
    return result
}

private const val EPSILON = 1e-7

/**
 * Props rows for exactly this game. Prediction and props ids can differ, so an
 * alias counts only when teams and the Eastern date leave one candidate; two
 * meetings in the same feed must never share a parlay.
 */
internal fun nflPropsForGame(players: List<NFLPropPlayer>, matchup: Matchup): Pair<String, List<NFLPropPlayer>>? {
    fun abbr(raw: String?) = raw?.takeIf { it.isNotBlank() }?.let { NFLTeamAssets.abbr(it).uppercase(Locale.US) }
    val teams = setOf(abbr(matchup.away.abbr), abbr(matchup.home.abbr))
    val day = HomeFeedFormat.instant(matchup.time)?.let(HomeFeedFormat::dateKey) ?: matchup.date.take(10)
    val matches = players.filter { player ->
        val team = abbr(player.team)
        val opponent = abbr(player.opponent)
        if (team == null || opponent == null || team == opponent || setOf(team, opponent) != teams || player.gameId.isBlank()) return@filter false
        val date = HomeFeedFormat.instant(player.kickoff)?.let(HomeFeedFormat::dateKey) ?: player.gameDate.take(10)
        if (date.isEmpty()) player.gameId == matchup.gameId else date == day
    }
    val ids = matches.map { it.gameId }.toSet()
    val id = if (matchup.gameId in ids) matchup.gameId else ids.singleOrNull() ?: return null
    return id to matches.filter { it.gameId == id }
}
