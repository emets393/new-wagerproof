package com.wagerproof.app.features.gamecards

import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.HomeFeedBuilder
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.HomePick
import com.wagerproof.core.stores.homefeed.SavedPick
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.round

/** One team as every matchup widget draws it. */
data class MatchupTeam(
    val sport: String,
    val name: String,
    val abbr: String,
    val logoURL: String?,
    val colors: TeamColorPair,
    val rank: Int? = null,
) {
    /** "Celtics", or the full school name. What a pick is called; [abbr] is for tight columns. */
    val shortName: String
        get() = GamesStore.Sport.entries.firstOrNull { it.name == sport }?.let { HomeFeedBuilder.nickname(name, it) } ?: name.ifBlank { abbr }
}

enum class MatchupMarket { SPREAD, TOTAL, MONEYLINE }

/** Bars drawn for the size of the model's gap. It measures disagreement, not certainty. */
enum class MatchupLean(val label: String) {
    SLIM("Slim"), LIGHT("Light"), MEDIUM("Medium"), STRONG("Strong");

    companion object {
        fun of(gap: Double?, cuts: LeanCuts): MatchupLean = when {
            gap == null || !gap.isFinite() -> SLIM
            gap >= cuts.strong -> STRONG
            gap >= cuts.medium -> MEDIUM
            gap >= cuts.light -> LIGHT
            else -> SLIM
        }
    }
}

data class LeanCuts(val light: Double, val medium: Double, val strong: Double) {
    fun scaled(by: Double) = LeanCuts(light * by, medium * by, strong * by)

    companion object {
        /** CFB leans come from the published play. Without one, no gap may read as a lean. */
        val none = LeanCuts(Double.POSITIVE_INFINITY, Double.POSITIVE_INFINITY, Double.POSITIVE_INFINITY)
    }
}

/** Per-league gap sizes, copied from the iOS sheets so both apps grade a pick alike. */
data class MatchupCuts(val spread: LeanCuts, val total: LeanCuts, val moneyline: LeanCuts) {
    companion object {
        private val football = LeanCuts(3.0, 5.5, 8.0)
        val nfl = MatchupCuts(LeanCuts(1.0, 3.0, 5.0), LeanCuts(3.0, 5.0, 7.0), football)
        val cfb = nfl
        val nba = MatchupCuts(LeanCuts(2.0, 3.0, 4.0), LeanCuts(4.0, 6.5, 9.0), football)
        val nbaHalf = MatchupCuts(LeanCuts(1.0, 1.5, 2.0), LeanCuts(2.0, 3.25, 4.5), football)
        val ncaab = MatchupCuts(LeanCuts(2.0, 3.5, 5.0), LeanCuts(3.5, 5.75, 8.0), football)
        val ncaabHalf = MatchupCuts(ncaab.spread.scaled(0.5), ncaab.total.scaled(0.5), football)
        val mlb = MatchupCuts(LeanCuts(0.5, 1.0, 1.5), LeanCuts(0.5, 1.0, 1.5), LeanCuts(2.0, 4.0, 7.0))
    }
}

/** The rail's window. [market] and [model] are the marker positions, 0 = left end. */
data class MatchupRailGeometry(
    val market: Float,
    val model: Float,
    val startLabel: String,
    val midLabel: String,
    val endLabel: String,
)

/**
 * One market on a matchup page: the side the model takes and the two numbers
 * behind it. Recommended Plays, the market section and the save gesture all read
 * the same instance, so they cannot name different sides or lines.
 */
data class MatchupPick(
    /** Also the section key that Recommended Plays scrolls to. */
    val id: String,
    val label: String,
    val market: MatchupMarket,
    val title: String,
    val isHome: Boolean? = null,
    val isOver: Boolean? = null,
    /**
     * Rail units. Spreads use the HOME margin so away always sits on the left,
     * totals use points, moneylines use the picked side's win chance in percent.
     */
    val railMarket: Double? = null,
    val railModel: Double? = null,
    val marketText: String,
    val modelText: String,
    val lean: MatchupLean = MatchupLean.SLIM,
    val verdict: String = lean.label,
    val note: String? = null,
    val awayAbbr: String = "",
    val homeAbbr: String = "",
    val saved: SavedPick? = null,
    val isTracking: Boolean = false,
) {
    /** A number the model publishes but never bets: shown, not recommended or saved. */
    fun tracking() = copy(isTracking = true, saved = null)

    val rail: MatchupRailGeometry?
        get() {
            val marketValue = railMarket?.takeIf { it.isFinite() } ?: return null
            val modelValue = railModel?.takeIf { it.isFinite() } ?: return null
            val mid = when (market) {
                MatchupMarket.SPREAD -> 0.0
                MatchupMarket.MONEYLINE -> 50.0
                MatchupMarket.TOTAL -> round((marketValue + modelValue) / 10) * 5
            }
            val distance = max(abs(marketValue - mid), abs(modelValue - mid))
            val radius = when (market) {
                MatchupMarket.SPREAD -> max(6.0, ceil(distance + 2))
                MatchupMarket.MONEYLINE -> if (distance > 30) 50.0 else 30.0
                MatchupMarket.TOTAL -> max(10.0, ceil((distance + 1) / 5) * 5)
            }
            fun at(value: Double) = ((value - (mid - radius)) / (2 * radius)).coerceIn(0.0, 1.0).toFloat()
            fun text(value: Double) = HomeFeedFormat.number(value)
            return when (market) {
                MatchupMarket.SPREAD -> MatchupRailGeometry(
                    at(marketValue), at(modelValue), "$awayAbbr by ${text(radius)}", "Tie", "$homeAbbr by ${text(radius)}",
                )
                MatchupMarket.MONEYLINE -> MatchupRailGeometry(
                    at(marketValue), at(modelValue), "${text(mid - radius)}%", "50%", "${text(mid + radius)}%",
                )
                MatchupMarket.TOTAL -> MatchupRailGeometry(
                    at(marketValue), at(modelValue), text(mid - radius), text(mid), text(mid + radius),
                )
            }
        }
}

/**
 * The game every widget on the page belongs to. [gameId] must be the id
 * HomeFeedBuilder gives the game, or the same bet saves twice.
 */
data class Matchup(
    val sport: GamesStore.Sport,
    val gameId: String,
    val date: String,
    val time: String?,
    val away: MatchupTeam,
    val home: MatchupTeam,
    /** Null when the model has no side or projects a tie. */
    val winnerIsHome: Boolean? = null,
) {
    fun team(isHome: Boolean) = if (isHome) home else away

    private fun save(
        market: HomePick.Market, side: HomePick.Side, line: Double?, title: String, odds: Int?, qualifier: String?,
    ) = SavedPick.matchup(sport, gameId, date, time, away.abbr, home.abbr, market, side, line, title, odds, qualifier, away.saved(), home.saved())

    /**
     * [homeMarket] and [homeModel] are HOME spreads (−3.5 means home lays 3.5).
     * [pickHome] is the side the pipeline published; without it the side comes
     * from the numbers, then from [homeCoverChance].
     */
    fun spread(
        id: String, label: String, homeMarket: Double?, homeModel: Double?, cuts: LeanCuts,
        pickHome: Boolean? = null, homeCoverChance: Double? = null, odds: Int? = null, qualifier: String? = null,
        lean: MatchupLean? = null, note: String? = null,
    ): MatchupPick? {
        val market = homeMarket?.takeIf { it.isFinite() }
        val model = homeModel?.takeIf { it.isFinite() }
        val chance = homeCoverChance?.takeIf { it in 0.0..1.0 }
        val isHome = pickHome
            ?: (if (market != null && model != null) model <= market else null)
            ?: chance?.let { it >= 0.5 }
            ?: return null
        val sign = if (isHome) 1 else -1
        val gap = if (market != null && model != null) (market - model) * sign
        else chance?.let { ((if (isHome) it else 1 - it) - 0.5) * 20 }
        val team = team(isHome)
        val line = market?.let { it * sign }
        val resolved = lean ?: MatchupLean.of(gap, cuts)
        val title = listOfNotNull(team.shortName, line?.let(HomeFeedFormat::spread)).joinToString(" ")
        return MatchupPick(
            id = id, label = label, market = MatchupMarket.SPREAD, title = title, isHome = isHome,
            railMarket = market?.let { -it }, railModel = model?.let { -it },
            marketText = line?.let(HomeFeedFormat::spread) ?: "—",
            modelText = model?.let { HomeFeedFormat.spread(it * sign) }
                ?: chance?.let { HomeFeedFormat.percent(if (isHome) it else 1 - it) } ?: "—",
            lean = resolved, verdict = verdict(resolved, gap, lean != null), note = note,
            awayAbbr = away.abbr, homeAbbr = home.abbr,
            saved = line?.let {
                save(HomePick.Market.SPREAD, if (isHome) HomePick.Side.HOME else HomePick.Side.AWAY, it, title, odds, qualifier)
            },
        )
    }

    fun total(
        id: String, label: String, market: Double?, model: Double?, cuts: LeanCuts,
        pickOver: Boolean? = null, overChance: Double? = null, odds: Int? = null, qualifier: String? = null,
        lean: MatchupLean? = null, note: String? = null,
    ): MatchupPick? {
        val line = market?.takeIf { it.isFinite() && it > 0 }
        val projection = model?.takeIf { it.isFinite() }
        val chance = overChance?.takeIf { it in 0.0..1.0 }
        val isOver = pickOver
            ?: (if (line != null && projection != null && projection != line) projection > line else null)
            ?: chance?.let { it >= 0.5 }
            // The number is still worth showing, but there is no side to bet.
            ?: return projection?.let {
                MatchupPick(
                    id = id, label = label, market = MatchupMarket.TOTAL,
                    title = line?.let { "Even at ${HomeFeedFormat.number(it)}" } ?: "${HomeFeedFormat.number(projection)} projected",
                    railMarket = line, railModel = projection,
                    marketText = line?.let(HomeFeedFormat::number) ?: "—", modelText = HomeFeedFormat.number(projection),
                    verdict = if (line == null) "No line" else "Even", note = note,
                    awayAbbr = away.abbr, homeAbbr = home.abbr, isTracking = true,
                )
            }
        val gap = if (line != null && projection != null) (projection - line) * (if (isOver) 1 else -1)
        else chance?.let { ((if (isOver) it else 1 - it) - 0.5) * 20 }
        val resolved = lean ?: MatchupLean.of(gap, cuts)
        val title = listOfNotNull(if (isOver) "Over" else "Under", line?.let(HomeFeedFormat::number)).joinToString(" ")
        return MatchupPick(
            id = id, label = label, market = MatchupMarket.TOTAL, title = title, isOver = isOver,
            railMarket = line, railModel = projection,
            marketText = line?.let(HomeFeedFormat::number) ?: "—",
            modelText = projection?.let(HomeFeedFormat::number)
                ?: chance?.let { HomeFeedFormat.percent(if (isOver) it else 1 - it) } ?: "—",
            lean = resolved, verdict = verdict(resolved, gap, lean != null), note = note,
            awayAbbr = away.abbr, homeAbbr = home.abbr,
            saved = line?.let {
                save(HomePick.Market.TOTAL, if (isOver) HomePick.Side.OVER else HomePick.Side.UNDER, it, title, odds, qualifier)
            },
        )
    }

    /**
     * Without [pickHome] the side is whoever the model gives the better chance.
     * A published side with no chance still shows, with a dash for the model.
     */
    fun moneyline(
        id: String, label: String, homeChance: Double?, homePrice: Int?, awayPrice: Int?, cuts: LeanCuts,
        pickHome: Boolean? = null, awayChance: Double? = null, qualifier: String? = null,
        lean: MatchupLean? = null, note: String? = null,
    ): MatchupPick? {
        val home = homeChance?.takeIf { it > 0 && it < 1 } ?: awayChance?.takeIf { it > 0 && it < 1 }?.let { 1 - it }
        val isHome = pickHome ?: home?.let { it >= 0.5 } ?: return null
        val chance = if (isHome) home else awayChance?.takeIf { it > 0 && it < 1 } ?: home?.let { 1 - it }
        val price = (if (isHome) homePrice else awayPrice)?.takeIf { abs(it) >= 100 }
        val implied = price?.let(::impliedChance)
        val edge = if (implied != null && chance != null) (chance - implied) * 100 else null
        val resolved = lean ?: MatchupLean.of(edge, cuts)
        val title = "${team(isHome).shortName} ML"
        return MatchupPick(
            id = id, label = label, market = MatchupMarket.MONEYLINE, title = title, isHome = isHome,
            railMarket = implied?.let { it * 100 }, railModel = chance?.let { it * 100 },
            marketText = price?.let(HomeFeedFormat::price) ?: "—", modelText = chance?.let(HomeFeedFormat::percent) ?: "—",
            lean = resolved,
            // A side can be likelier to win and still cost more than it is worth.
            verdict = if (edge != null && edge < 0) "Win pick" else verdict(resolved, edge, lean != null),
            note = note, awayAbbr = away.abbr, homeAbbr = this.home.abbr,
            saved = save(HomePick.Market.MONEYLINE, if (isHome) HomePick.Side.HOME else HomePick.Side.AWAY, null, title, price, qualifier),
        )
    }

    private fun verdict(lean: MatchupLean, gap: Double?, published: Boolean): String = when {
        !published && gap != null && abs(gap) < 0.05 -> "Even"
        else -> lean.label
    }

    companion object {
        fun impliedChance(american: Int): Double =
            if (american < 0) -american / (100.0 - american) else 100.0 / (100.0 + american)

        /** Score first, then margin, then win chance. A tie has no winner. */
        fun winner(awayScore: Double?, homeScore: Double?, homeMargin: Double? = null, homeChance: Double? = null): Boolean? {
            if (awayScore != null && homeScore != null && awayScore.isFinite() && homeScore.isFinite()) {
                return if (awayScore == homeScore) null else homeScore > awayScore
            }
            homeMargin?.takeIf { it.isFinite() }?.let { return if (it == 0.0) null else it > 0 }
            return homeChance?.takeIf { it.isFinite() && it != 0.5 }?.let { it > 0.5 }
        }

        /** The side whose price is below the model's chance, or null when neither or both are. */
        fun valueSide(homeChance: Double?, homePrice: Int?, awayPrice: Int?): Boolean? {
            val chance = homeChance ?: return null
            val home = homePrice?.takeIf { abs(it) >= 100 }?.let { chance > impliedChance(it) } == true
            val away = awayPrice?.takeIf { abs(it) >= 100 }?.let { 1 - chance > impliedChance(it) } == true
            return if (home == away) null else home
        }
    }
}

internal fun MatchupTeam.saved() = com.wagerproof.core.stores.homefeed.SavedTeam(name, abbr, logoURL)
