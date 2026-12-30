package com.wagerproof.app.features.mlb

import com.wagerproof.app.features.gamecards.Matchup
import com.wagerproof.app.features.gamecards.MatchupCuts
import com.wagerproof.app.features.gamecards.MatchupPick
import com.wagerproof.app.features.gamecards.MatchupTeam
import com.wagerproof.core.models.MLBBucketAccuracy
import com.wagerproof.core.models.MLBF5Matchup
import com.wagerproof.core.models.MLBGame
import com.wagerproof.core.models.MLBGameTrends
import com.wagerproof.core.models.SportsbookGameOdds
import com.wagerproof.core.models.SportsbookMarket
import com.wagerproof.core.models.SportsbookMarketQuotes
import com.wagerproof.core.models.formatMLBSituation
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.MLBBucketHelper
import kotlin.math.abs
import kotlin.math.roundToInt

/** One market on the MLB page, with the book board its price came from. */
internal data class MLBMarket(
    val pick: MatchupPick,
    val isFirstFive: Boolean,
    /** The pipeline's own edge. The accuracy buckets were fit to it, not to today's price. */
    val storedEdge: Double?,
    val board: SportsbookMarketQuotes?,
)

/** One line of history under a market. */
internal data class MLBRecord(val label: String, val value: String)

internal fun mlbMatchup(game: MLBGame): Matchup {
    val away = game.awayTeamName ?: game.awayTeam ?: game.awayAbbr
    val home = game.homeTeamName ?: game.homeTeam ?: game.homeAbbr
    return Matchup(
        sport = GamesStore.Sport.mlb,
        gameId = game.gamePk.toString(),
        date = game.officialDate,
        time = game.gameTimeEt,
        away = MatchupTeam("mlb", away, game.awayAbbr, game.awayLogoUrl, mlbTeamColorPair(away.ifEmpty { game.awayAbbr })),
        home = MatchupTeam("mlb", home, game.homeAbbr, game.homeLogoUrl, mlbTeamColorPair(home.ifEmpty { game.homeAbbr })),
        winnerIsHome = Matchup.winner(null, null, homeChance = game.mlHomeWinProb ?: game.mlAwayWinProb?.let { 1 - it }),
    )
}

internal fun mlbMarkets(matchup: Matchup, game: MLBGame, odds: SportsbookGameOdds?, selectedBooks: Set<String>): List<MLBMarket> =
    listOf(false, true).flatMap { isFirstFive ->
        listOfNotNull(
            moneylineMarket(matchup, game, odds, selectedBooks, isFirstFive),
            totalMarket(matchup, game, odds, selectedBooks, isFirstFive),
        )
    }

private fun SportsbookGameOdds?.board(market: SportsbookMarket) = this?.quotes(market)?.takeIf { it.quotes.isNotEmpty() }

/** The side with the better stored edge, else the likelier winner. Web and iOS choose the same way. */
private fun moneylineMarket(
    matchup: Matchup, game: MLBGame, odds: SportsbookGameOdds?, selectedBooks: Set<String>, isFirstFive: Boolean,
): MLBMarket? {
    val homeChance = if (isFirstFive) game.f5HomeWinProb else game.mlHomeWinProb
    val awayChance = if (isFirstFive) game.f5AwayWinProb else game.mlAwayWinProb
    val homeEdge = if (isFirstFive) game.f5HomeMlEdgePct else game.homeMlEdgePct
    val awayEdge = if (isFirstFive) game.f5AwayMlEdgePct else game.awayMlEdgePct
    val isHome = when {
        homeEdge != null && awayEdge != null -> homeEdge >= awayEdge
        homeChance != null && awayChance != null -> homeChance >= awayChance
        else -> return null
    }
    if ((if (isHome) homeChance else awayChance)?.isFinite() != true) return null
    val board = odds.board(if (isFirstFive) SportsbookMarket.FirstFiveMoneyline(isHome) else SportsbookMarket.Moneyline(isHome))
    val posted = if (isFirstFive) { if (isHome) game.f5HomeMl else game.f5AwayMl } else { if (isHome) game.homeMl else game.awayMl }
    val price = board?.preferred(selectedBooks)?.price?.takeIf { abs(it) >= 100 } ?: posted
    val pick = matchup.moneyline(
        if (isFirstFive) "f5-moneyline" else "moneyline", if (isFirstFive) "1st 5 Moneyline" else "Moneyline",
        homeChance, homePrice = price, awayPrice = price, cuts = MatchupCuts.mlb.moneyline,
        pickHome = isHome, awayChance = awayChance, qualifier = if (isFirstFive) "1st 5" else null,
    ) ?: return null
    return MLBMarket(pick, isFirstFive, if (isHome) homeEdge else awayEdge, board)
}

private fun totalMarket(
    matchup: Matchup, game: MLBGame, odds: SportsbookGameOdds?, selectedBooks: Set<String>, isFirstFive: Boolean,
): MLBMarket? {
    val edge = if (isFirstFive) game.f5OuEdge else game.ouEdge
    val isOver = if (isFirstFive) edge?.let { it >= 0 } else when (game.ouDirection?.trim()?.uppercase()) {
        "OVER" -> true
        "UNDER" -> false
        else -> null
    }
    if (isOver == null) return null
    val board = odds.board(if (isFirstFive) SportsbookMarket.FirstFiveTotal(isOver) else SportsbookMarket.Total(isOver))
    val quote = board?.preferred(selectedBooks)
    val posted = if (isFirstFive) game.f5TotalLine else game.totalLine
    val line = quote?.line ?: posted
    val fair = if (isFirstFive) game.f5FairTotal else game.ouFairTotal
    val gap = if (line != null && fair != null) (if (isOver) fair - line else line - fair) else null
    val pick = matchup.total(
        if (isFirstFive) "f5-total" else "total", if (isFirstFive) "1st 5 Total" else "Total",
        line, fair, MatchupCuts.mlb.total, pickOver = isOver,
        // A price without its own line would describe a different bet.
        odds = quote?.price?.takeIf { quote.line != null }, qualifier = if (isFirstFive) "1st 5" else null,
        note = if (gap != null && gap <= 0) "This line has already moved past the projection." else null,
    ) ?: return null
    return MLBMarket(pick, isFirstFive, edge, board)
}

/** How WagerProof and both teams have done in this spot. */
internal fun mlbRecords(
    market: MLBMarket, accuracy: MLBBucketAccuracy?, trends: MLBGameTrends?, splits: MLBF5Matchup?, matchup: Matchup,
): List<MLBRecord> {
    val pick = market.pick
    val isTotal = pick.isOver != null
    val bucket = market.storedEdge?.let {
        MLBBucketHelper.lookup(
            accuracy, (if (market.isFirstFive) "f5_" else "full_") + if (isTotal) "ou" else "ml", it,
            side = pick.isHome?.let { home -> if (home) "home" else "away" },
            direction = pick.isOver?.let { over -> if (over) "OVER" else "UNDER" },
        )
    }?.let { MLBRecord("WagerProof at this edge", "${it.record} · ${it.winPct.roundToInt()}%") }

    val teams = if (market.isFirstFive) {
        listOf(matchup.away to splits?.awaySplit, matchup.home to splits?.homeSplit).mapNotNull { (team, split) ->
            if (split == null || split.games <= 0) return@mapNotNull null
            val place = if (split.homeAway == "home") "at home" else "away"
            MLBRecord("${team.abbr} $place vs ${split.oppSpHand}HP", if (isTotal) "${split.f5OuRecord} O/U" else split.f5Record)
        }
    } else {
        listOf(matchup.away to trends?.awayTeam, matchup.home to trends?.homeTeam).flatMap { (team, row) ->
            if (row == null) return@flatMap emptyList()
            listOf(
                (if (row.teamSide == "home") "at home" else "on the road") to (if (isTotal) row.overPctHomeAway else row.winPctHomeAway),
                row.favDogSituation?.let { "as ${formatMLBSituation(it).lowercase()}" } to (if (isTotal) row.overPctFavDog else row.winPctFavDog),
            ).mapNotNull { (label, value) ->
                if (label == null || value == null || !value.isFinite()) return@mapNotNull null
                // The feed mixes 0–1 fractions and whole percentages.
                val percent = if (value > 0 && value < 1) value * 100 else value
                MLBRecord("${team.abbr} $label", "${percent.roundToInt()}% ${if (isTotal) "over" else "wins"}")
            }
        }
    }
    return listOfNotNull(bucket) + teams
}
