package com.wagerproof.app.features.cfb

import com.wagerproof.app.features.gamecards.saved
import com.wagerproof.app.features.gamecards.CFBTeamColors
import com.wagerproof.app.features.gamecards.LeanCuts
import com.wagerproof.app.features.gamecards.Matchup
import com.wagerproof.app.features.gamecards.MatchupLean
import com.wagerproof.app.features.gamecards.MatchupMarket
import com.wagerproof.app.features.gamecards.MatchupPick
import com.wagerproof.app.features.gamecards.MatchupTeam
import com.wagerproof.app.features.games.GameConsensusKey
import com.wagerproof.core.models.CFBPrediction
import com.wagerproof.core.models.CFBTeamAssets
import com.wagerproof.core.models.SportsbookCatalog
import com.wagerproof.core.models.SportsbookGameOdds
import com.wagerproof.core.models.SportsbookMarket
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.SameGameLeg
import com.wagerproof.core.stores.homefeed.SavedPick
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

/** One market on the CFB page, with the board row and slate pick its signals come from. */
internal data class CFBMarket(val pick: MatchupPick, val row: CFBMarketRow, val slate: CFBSlatePickRow?, val tier: Int) {
    val isHalf: Boolean get() = row.id.startsWith("h1-")
    val isTeamTotal: Boolean get() = row.id.startsWith("tt-")
}

internal fun cfbMatchup(game: CFBPrediction): Matchup {
    fun team(name: String, rank: Int?) = MatchupTeam(
        "cfb", name, CFBTeamAssets.abbr(name).takeIf { it.length > 1 } ?: name.take(3).uppercase(Locale.US), CFBTeamAssets.logo(name), CFBTeamColors.colorPair(name), rank,
    )
    return Matchup(
        sport = GamesStore.Sport.cfb,
        gameId = GameConsensusKey.of(game),
        date = game.gameDate,
        time = game.kickoff ?: game.gameTime,
        away = team(game.awayTeam, game.awayRank),
        home = team(game.homeTeam, game.homeRank),
        winnerIsHome = Matchup.winner(game.predictedScore?.away, game.predictedScore?.home),
    )
}

internal fun cfbMarkets(matchup: Matchup, game: CFBPrediction, picks: List<CFBSlatePickRow>): List<CFBMarket> {
    val order = listOf("spread", "total", "moneyline", "tt-away", "tt-home", "h1-spread", "h1-total", "h1-ml")
    return buildMarketRows(game).sortedBy { order.indexOf(it.id) }.mapNotNull { row ->
        val slate = cfbSlatePickForRow(game, row, picks)
        val tier = cfbTier(game, row.id, slate)
        val pick = when (row.id) {
            "spread", "h1-spread" -> spreadPick(matchup, game, row.id, slate, tier)
            "moneyline", "h1-ml" -> moneylinePick(matchup, game, row.id, slate, tier)
            else -> totalPick(matchup, game, row.id, slate, tier)
        } ?: return@mapNotNull null
        val isMammoth = tier == 3 && slate != null && cfbIsMammoth(slate)
        CFBMarket(if (isMammoth) pick.copy(note = "Rare 5-unit mammoth spot") else pick, row, slate, tier)
    }
}

/**
 * Slate picks store the line and fair spread for the PICKED side, the game row
 * for the HOME side. Everything leaves here home-side.
 */
private fun spreadPick(matchup: Matchup, game: CFBPrediction, id: String, slate: CFBSlatePickRow?, tier: Int): MatchupPick? {
    val isFull = id == "spread"
    val pickHome = slate?.isHome(game)
    val gameHome = isHomeSide(if (isFull) game.fgSpreadPick else game.h1SpreadPick)
    val writtenHome = pickHome ?: gameHome ?: slate?.let { numbersAreHome(game, isFull, it) }
    fun home(value: Double?) = if (value == null || writtenHome == null) null else if (writtenHome) value else -value

    val close = if (isFull) game.fgSpreadClose ?: game.homeSpread else game.h1SpreadClose
    val gameFair = if (isFull) game.fgPredMargin?.let { -it } ?: game.fgPredSpread else game.h1PredMargin?.let { -it }
    val pickFair = home(slate?.modelLine)
    val line = (if (isFull) home(slate?.vegasLine) ?: close else close ?: home(slate?.vegasLine)) ?: home(slate?.bestLine)
    val fair = if (isFull) pickFair ?: gameFair else gameFair ?: pickFair
    // A book price belongs to one side at one line; anything else would misquote it.
    val odds = if (slate == null || pickHome == null || line == null) null else when (line) {
        home(slate.vegasLine) -> slate.vegasPrice ?: slate.bestOdds?.takeIf { slate.bestLine == slate.vegasLine }
        home(slate.bestLine) -> slate.bestOdds
        else -> null
    }
    val projected = if (line != null && fair != null) fair <= line else null
    return matchup.spread(
        id, if (isFull) "Spread" else "1st Half Spread", line, fair, LeanCuts.none,
        pickHome = pickHome ?: gameHome ?: projected ?: writtenHome,
        odds = odds.american(), qualifier = if (isFull) null else "1st Half", lean = published(tier),
        note = if (isFull && game.fgSpreadCapped == true) "The model is off-market here, so there’s no official play." else null,
    )
}

private fun moneylinePick(matchup: Matchup, game: CFBPrediction, id: String, slate: CFBSlatePickRow?, tier: Int): MatchupPick? {
    val isHalf = id == "h1-ml"
    val storedHome = slate?.isHome(game)
    val isHome = (if (isHalf) storedHome ?: isHomeSide(game.h1MlPick)
    // Full game always shows the projected winner. It is context, never an official pick.
    else matchup.winnerIsHome ?: storedHome ?: game.fgHomeWinProb?.let { it >= 0.5 }) ?: return null
    val usesPick = storedHome == isHome
    val posted = when {
        isHalf -> if (isHome) game.h1MlHomeClose else game.h1MlAwayClose
        isHome -> game.fgMlHomeClose ?: game.homeMl
        else -> game.fgMlAwayClose ?: game.awayMl
    }
    val price = (if (usesPick) slate?.vegasPrice.american() ?: slate?.bestOdds.american() else null) ?: posted
    val chance = slate?.modelLine?.takeIf { usesPick && it > 0 && it < 1 }
        ?: if (isHalf) null else game.fgHomeWinProb?.let { if (isHome) it else 1 - it }
    return matchup.moneyline(
        id, if (isHalf) "1st Half Moneyline" else "Moneyline", chance?.let { if (isHome) it else 1 - it },
        homePrice = price.takeIf { isHome }, awayPrice = price.takeIf { !isHome }, cuts = LeanCuts.none,
        pickHome = isHome, qualifier = if (isHalf) "1st Half" else null, lean = published(tier),
    )
}

private fun totalPick(matchup: Matchup, game: CFBPrediction, id: String, slate: CFBSlatePickRow?, tier: Int): MatchupPick? {
    val teamHome = when (id) { "tt-home" -> true; "tt-away" -> false; else -> null }
    val score = game.predictedScore
    val close: Double?
    val model: Double?
    val stored: String?
    when (id) {
        "total" -> { close = game.fgTotalClose ?: game.overLine; model = slate?.modelLine ?: game.fgPredTotal; stored = game.fgTotalPick }
        "h1-total" -> { close = game.h1TotalClose; model = slate?.modelLine ?: game.h1PredTotal; stored = game.h1TotalPick }
        "tt-home" -> { close = game.ttHomeClose; model = slate?.modelLine ?: game.ttHomePred ?: score?.home; stored = game.ttHomePick }
        else -> { close = game.ttAwayClose; model = slate?.modelLine ?: game.ttAwayPred ?: score?.away; stored = game.ttAwayPick }
    }
    val line = slate?.vegasLine ?: close ?: slate?.bestLine
    val pickSide = pickDirection(slate?.pickSide) ?: pickDirection(slate?.pickLabel)
    val direction = pickSide ?: pickDirection(stored)
    val odds = if (slate == null || pickSide == null || line == null) null else when (line) {
        slate.vegasLine -> slate.vegasPrice ?: slate.bestOdds?.takeIf { slate.bestLine == line }
        slate.bestLine -> slate.bestOdds
        else -> null
    }
    val abbr = teamHome?.let { matchup.team(it).abbr }
    return matchup.total(
        id, when { abbr != null -> "$abbr Team Total"; id == "h1-total" -> "1st Half Total"; else -> "Total" },
        line, model, LeanCuts.none, pickOver = direction?.let { it == "OVER" }, odds = odds.american(),
        qualifier = when { abbr != null -> "$abbr total"; id == "h1-total" -> "1st Half"; else -> null }, lean = published(tier),
    )
}

private fun published(tier: Int) = if (tier > 0) MatchupLean.entries[tier] else null

/** 0 when there is no official play, else 1–3 in [MatchupLean] order. */
internal fun cfbTier(game: CFBPrediction, id: String, slate: CFBSlatePickRow?): Int {
    if (id == "moneyline" || id == "spread" && game.fgSpreadCapped == true) return 0
    if (slate == null) {
        val stored = when (id) {
            "spread" -> game.fgSpreadPick
            "total" -> game.fgTotalPick
            "tt-home" -> game.ttHomePick
            "tt-away" -> game.ttAwayPick
            "h1-spread" -> game.h1SpreadPick
            "h1-total" -> game.h1TotalPick
            else -> game.h1MlPick
        }
        return if (stored.isNullOrBlank()) 0 else 1
    }
    if (slate.hasPlay == false || slate.displayOnly == true) return 0
    if (cfbIsMammoth(slate)) return 3
    return when (slate.conviction?.lowercase(Locale.US)) {
        "high" -> 3
        "med", "medium" -> 2
        "low" -> 1
        else -> if (slate.hasPlay == true) 1 else 0
    }
}

private fun cfbIsMammoth(pick: CFBSlatePickRow) = pick.isMammoth == true ||
    pick.conviction.equals("mammoth", ignoreCase = true) || pick.recommendation?.contains("mammoth", ignoreCase = true) == true

private fun CFBSlatePickRow.isHome(game: CFBPrediction): Boolean? = isHomeSide(pickSide) ?: when (pickTeam) {
    game.homeTeam -> true
    game.awayTeam -> false
    else -> null
}

private fun isHomeSide(raw: String?): Boolean? = when {
    raw == null -> null
    raw.contains("HOME", ignoreCase = true) -> true
    raw.contains("AWAY", ignoreCase = true) -> false
    else -> null
}

/** A pick with no side still has signed numbers; the game's home-side values say whose they are. */
private fun numbersAreHome(game: CFBPrediction, isFull: Boolean, slate: CFBSlatePickRow): Boolean {
    fun closerToHome(value: Double?, home: Double?): Boolean? =
        if (value == null || home == null || abs(home) < 0.05) null else abs(value - home) <= abs(value + home)
    return closerToHome(slate.modelLine, if (isFull) game.fgPredSpread else game.h1PredMargin?.let { -it })
        ?: closerToHome(slate.vegasLine, if (isFull) game.fgSpreadClose else game.h1SpreadClose)
        ?: true
}

private fun Double?.american(): Int? = this?.takeIf { it.isFinite() && abs(it) >= 100 }?.roundToInt()

// MARK: - Same-game parlay

internal data class CFBParlay(val book: String, val legs: List<Leg>) {
    data class Leg(val market: CFBMarket, val title: String, val line: Double, val price: Int) {
        val decimal: Double get() = if (price > 0) 1 + price / 100.0 else 1 + 100.0 / -price
    }

    val decimal: Double get() = legs.fold(1.0) { total, leg -> total * leg.decimal }
    val american: Int get() = (if (decimal >= 2) 100 * (decimal - 1) else -100 / (decimal - 1)).roundToInt()

    fun saved(matchup: Matchup): SavedPick? = SavedPick.sameGame(
        matchup.sport, matchup.gameId, matchup.date, matchup.time, matchup.away.abbr, matchup.home.abbr,
        awayTeam = matchup.away.saved(), homeTeam = matchup.home.saved(), legs =
        legs.map { leg ->
            val pick = leg.market.pick
            val side = when {
                pick.market == MatchupMarket.TOTAL -> if (pick.isOver == true) "over" else "under"
                pick.isHome == true -> "home"
                else -> "away"
            }
            SameGameLeg(matchup.gameId, leg.market.row.id, side, leg.title, leg.price, leg.line)
        },
        book = book,
    )
}

/**
 * Spread plus total, only when both are official plays and one book posts both.
 * Mixing books would quote a ticket nobody can place.
 */
internal fun cfbParlay(markets: List<CFBMarket>, odds: SportsbookGameOdds?, selectedBooks: Set<String>): CFBParlay? {
    val plays = markets.filter { (it.row.id == "spread" || it.row.id == "total") && it.tier > 0 }
    if (plays.size != 2 || odds == null) return null
    val boards = plays.map { market ->
        val pick = market.pick
        market to odds.quotes(
            if (pick.market == MatchupMarket.SPREAD) SportsbookMarket.Spread(pick.isHome ?: return null)
            else SportsbookMarket.Total(pick.isOver ?: return null),
        )
    }
    fun ticket(book: String): CFBParlay? {
        val legs = boards.mapNotNull { (market, board) ->
            val quote = board.quote(book)
            val line = quote?.line?.takeIf { it.isFinite() } ?: return@mapNotNull null
            val price = SavedPick.valid(quote?.price) ?: return@mapNotNull null
            val pick = market.pick
            val title = when (pick.market) {
                MatchupMarket.SPREAD -> "${if (pick.isHome == true) pick.homeAbbr else pick.awayAbbr} ${HomeFeedFormat.spread(line)}"
                else -> "${if (pick.isOver == true) "Over" else "Under"} ${HomeFeedFormat.number(line)}"
            }
            CFBParlay.Leg(market, title, line, price)
        }
        return if (legs.size == 2) CFBParlay(SportsbookCatalog.name(book), legs) else null
    }
    val books = boards.first().second.quotes.map { it.bookKey }
    fun best(keys: List<String>) = keys.mapNotNull(::ticket).maxByOrNull { it.decimal }
    return best(books.filter { it in selectedBooks }) ?: best(books)
}
