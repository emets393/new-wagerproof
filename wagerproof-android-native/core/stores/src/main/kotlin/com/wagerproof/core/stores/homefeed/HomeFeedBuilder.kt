package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentWithPerformance
import com.wagerproof.core.models.BasketballSignalMarket
import com.wagerproof.core.models.CFBPrediction
import com.wagerproof.core.models.CFBTeamAssets
import com.wagerproof.core.models.GameAgentConsensus
import com.wagerproof.core.models.MLBGame
import com.wagerproof.core.models.MLBPlayerProps
import com.wagerproof.core.models.MLBPropHitSplit
import com.wagerproof.core.models.MLBPropMatchup
import com.wagerproof.core.models.NBAGame
import com.wagerproof.core.models.NBASlateSignal
import com.wagerproof.core.models.NCAABGame
import com.wagerproof.core.models.NFLPrediction
import com.wagerproof.core.models.NFLPropMarket
import com.wagerproof.core.models.NFLPropPlayer
import com.wagerproof.core.models.NFLPropSignalDefinitions
import com.wagerproof.core.models.NFLTeamAssets
import com.wagerproof.core.models.NFLTeams
import com.wagerproof.core.models.NbaPickSide
import com.wagerproof.core.models.NbaPropDef
import com.wagerproof.core.models.NbaRecentForm
import com.wagerproof.core.models.NbaSlateProp
import com.wagerproof.core.models.nbaAthleteNames
import com.wagerproof.core.models.nbaPickSide
import com.wagerproof.core.models.nbaRecentForm
import com.wagerproof.core.models.nbaSignalLines
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.GamesStore.Sport
import com.wagerproof.core.stores.homefeed.HomePick.Market
import com.wagerproof.core.stores.homefeed.HomePick.Reason
import com.wagerproof.core.stores.homefeed.HomePick.Side
import com.wagerproof.core.stores.homefeed.HomePick.Team
import java.time.Instant
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Turns the slates the app already loads into one list of picks. Pure: no
 * fetching, no clock reads and no store access. Port of iOS `HomeFeedBuilder`;
 * change the rules on both platforms together.
 *
 * Rules:
 *  - A game market is listed only when the model sits a meaningful distance from
 *    the posted number ([Scale]). A model lean on every market of every game is
 *    what the Matchups view is for.
 *  - A prop is a pick only when its own history leans clearly one way, or the
 *    board already published a side for it. [propBoard] adds the rest of the
 *    posted props for browsing, with no side claimed.
 *  - Every row belongs to a loaded game, because a tap opens that matchup. A prop
 *    whose game cannot be found is counted in [PropSlate.unmatched], not shown.
 *  - A started, finished or postponed game is dropped; its number is stale.
 *  - The user's own agents attach only to the exact pick: same game, market, side
 *    and number. An agent pick with no matching row gets its own row.
 */
class HomeFeedBuilder(private val input: Input) {
    data class Input(
        val games: GamesStore.SportFeed = GamesStore.SportFeed(),
        val nbaSignals: (NBAGame) -> List<NBASlateSignal> = { emptyList() },
        val consensus: (Sport, String) -> GameAgentConsensus? = { _, _ -> null },
        val mlbProps: List<MLBPropMatchup> = emptyList(),
        val nflPropPlayers: List<NFLPropPlayer> = emptyList(),
        val nbaProps: List<NbaSlateProp> = emptyList(),
        val nbaPropDefs: Map<String, NbaPropDef> = emptyMap(),
        val agentPicks: List<AgentPick> = emptyList(),
        /** False drops the store's agent picks, even ones loaded before the plan lapsed. */
        val includesAgentPicks: Boolean = true,
        val agents: List<AgentWithPerformance> = emptyList(),
        /**
         * False when the plan does not include the game-insight sections. The
         * feed then keeps to the numbers the matchup cards already show.
         */
        val includesInsights: Boolean = true,
        val includesProps: Boolean = true,
        val now: Instant = Instant.now(),
    )

    /** The gap that counts as a full-strength pick, in the market's own units. */
    private object Scale {
        fun spread(sport: Sport): Double = if (sport == Sport.nfl) 4.0 else 6.0
        fun total(sport: Sport): Double = when (sport) {
            Sport.nfl -> 7.0
            Sport.cfb -> 8.0
            Sport.nba, Sport.ncaab -> 10.0
            Sport.mlb -> 1.5
        }

        /** Percentage points of win probability over the price. */
        const val MONEYLINE = 12.0

        /** A game pick needs at least a quarter of full strength to be listed. */
        const val MINIMUM = 0.25
    }

    /** Game facts, one shape for all five leagues. */
    private data class Game(
        val sport: Sport,
        val id: String,
        val away: Team,
        val home: Team,
        val start: Instant?,
        val dateKey: String,
        val awayML: Int? = null,
        val homeML: Int? = null,
        val homeSpread: Double? = null,
        val total: Double? = null,
        val fairHomeSpread: Double? = null,
        val fairTotal: Double? = null,
        val homeWinProbability: Double? = null,
        /** Points over the price the pipeline published itself (baseball). */
        val publishedHomeEdge: Double? = null,
        val publishedAwayEdge: Double? = null,
        val publishedSpreadSide: Side? = null,
        val publishedTotalSide: Side? = null,
        val spreadProbability: Double? = null,
        val totalProbability: Double? = null,
        val hidesTotal: Boolean = false,
        val isOver: Boolean = false,
        val recordNotes: Map<Pair<Market, Side>, Reason> = emptyMap(),
        val signals: List<NBASlateSignal> = emptyList(),
        /** Market to conviction tier. */
        val conviction: Map<String, String> = emptyMap(),
    )

    private val games: Map<String, Game> = LinkedHashMap<String, Game>().apply {
        (
            input.games.nfl.map(::nfl) + input.games.cfb.map(::cfb) + input.games.nba.map(::nba) +
                input.games.ncaab.map(::ncaab) + input.games.mlb.map(::mlb)
            ).forEach { putIfAbsent(HomeFeedStore.gameKey(it.sport, it.id), it) }
    }

    // Index the deduplicated games once per slate. Doubleheaders keep both starts.
    private val gamesByTeams by lazy(LazyThreadSafetyMode.NONE) {
        games.values.filter { it.sport == Sport.mlb || it.sport == Sport.nfl || it.sport == Sport.nba }
            .groupBy { it.sport to setOf(code(it.away.abbr, it.sport), code(it.home.abbr, it.sport)) }
    }

    private fun day(raw: String): String = HomeFeedFormat.instant(raw)?.let(HomeFeedFormat::dateKey) ?: raw.take(10)

    private fun nfl(game: NFLPrediction): Game {
        val start = HomeFeedFormat.instant(game.kickoff) ?: HomeFeedFormat.instant(game.gameTime)
        return Game(
            sport = Sport.nfl,
            id = listOf(game.trainingKey, game.gameId, game.id).firstOrNull { it.isNotBlank() } ?: game.id,
            away = Team(game.awayTeam, game.awayAb ?: NFLTeamAssets.abbr(game.awayTeam), NFLTeamAssets.logo(game.awayTeam)),
            home = Team(game.homeTeam, game.homeAb ?: NFLTeamAssets.abbr(game.homeTeam), NFLTeamAssets.logo(game.homeTeam)),
            start = start,
            dateKey = start?.let(HomeFeedFormat::dateKey) ?: day(game.gameDate),
            awayML = game.awayMl, homeML = game.homeMl,
            homeSpread = game.homeSpread ?: game.fgSpreadClose,
            total = game.overLine ?: game.fgTotalClose,
            fairHomeSpread = game.fgPredSpread, fairTotal = game.predTotal,
            homeWinProbability = game.homeAwayMlProb,
            publishedSpreadSide = side(game.fgSpreadPick), publishedTotalSide = side(game.fgTotalPick),
            spreadProbability = game.homeAwaySpreadCoverProb, totalProbability = game.ouResultProb,
            conviction = game.convictionSummary?.plays.orEmpty().mapNotNull { play ->
                play.conviction?.takeIf { it.isNotBlank() && !it.equals("none", ignoreCase = true) }?.let { play.cardGroup.lowercase() to it }
            }.toMap(),
        )
    }

    private fun cfb(game: CFBPrediction): Game {
        val start = HomeFeedFormat.instant(game.kickoff) ?: HomeFeedFormat.instant(game.gameTime)
        return Game(
            sport = Sport.cfb,
            id = listOf(game.trainingKey, game.uniqueId, game.gameId, game.id).firstOrNull { it.isNotBlank() } ?: game.id,
            away = Team(game.awayTeam, CFBTeamAssets.abbr(game.awayTeam), CFBTeamAssets.logo(game.awayTeam)),
            home = Team(game.homeTeam, CFBTeamAssets.abbr(game.homeTeam), CFBTeamAssets.logo(game.homeTeam)),
            start = start,
            dateKey = start?.let(HomeFeedFormat::dateKey) ?: day(game.gameDate),
            awayML = game.awayMl, homeML = game.homeMl,
            homeSpread = game.homeSpread ?: game.fgSpreadClose,
            total = game.overLine ?: game.fgTotalClose,
            fairHomeSpread = game.fgPredSpread, fairTotal = game.fgPredTotal ?: game.predTotal,
            homeWinProbability = game.homeAwayMlProb ?: game.fgHomeWinProb,
            publishedSpreadSide = side(game.fgSpreadPick), publishedTotalSide = side(game.fgTotalPick),
            spreadProbability = game.homeAwaySpreadCoverProb ?: game.fgHomeCoverProb, totalProbability = game.ouResultProb,
        )
    }

    private fun nba(game: NBAGame): Game {
        val away = Team(game.awayTeam, game.awayAbbr)
        val home = Team(game.homeTeam, game.homeAbbr)
        return Game(
            sport = Sport.nba, id = game.gameId.toString(), away = away, home = home,
            start = HomeFeedFormat.instant(game.gameTime), dateKey = day(game.gameDate),
            awayML = game.awayMl, homeML = game.homeMl, homeSpread = game.homeSpread, total = game.overLine,
            fairHomeSpread = game.modelFairHomeSpread, fairTotal = game.modelFairTotal,
            homeWinProbability = game.homeAwayMlProb,
            spreadProbability = game.homeAwaySpreadCoverProb, totalProbability = game.ouResultProb,
            // The pipeline shows a warm-up total as tracking, not as a bet.
            hidesTotal = game.totalTier.equals("warmup", ignoreCase = true),
            recordNotes = records(away, home, game.awayAtsPct, game.homeAtsPct, game.awayOverPct, game.homeOverPct),
            signals = input.nbaSignals(game),
        )
    }

    private fun ncaab(game: NCAABGame): Game = Game(
        sport = Sport.ncaab, id = game.gameId.toString(),
        away = Team(game.awayTeam, game.awayTeamAbbrev ?: game.awayTeam, game.awayTeamLogo),
        home = Team(game.homeTeam, game.homeTeamAbbrev ?: game.homeTeam, game.homeTeamLogo),
        start = HomeFeedFormat.instant(game.gameTime), dateKey = day(game.gameDate),
        awayML = game.awayMl, homeML = game.homeMl, homeSpread = game.homeSpread, total = game.overLine,
        fairHomeSpread = game.modelFairHomeSpread ?: game.predHomeMargin?.let { -it }, fairTotal = game.predTotalPoints,
        homeWinProbability = game.homeAwayMlProb,
        spreadProbability = game.homeAwaySpreadCoverProb, totalProbability = game.ouResultProb,
    )

    private fun mlb(game: MLBGame): Game = Game(
        sport = Sport.mlb, id = game.gamePk.toString(),
        away = Team(game.awayTeamName ?: game.awayTeam ?: game.awayAbbr, game.awayAbbr, game.awayLogoUrl),
        home = Team(game.homeTeamName ?: game.homeTeam ?: game.homeAbbr, game.homeAbbr, game.homeLogoUrl),
        start = HomeFeedFormat.instant(game.gameTimeEt), dateKey = day(game.officialDate),
        awayML = game.awayMl, homeML = game.homeMl, homeSpread = game.homeSpread, total = game.totalLine,
        fairTotal = game.ouFairTotal, homeWinProbability = game.mlHomeWinProb,
        publishedHomeEdge = game.homeMlEdgePct, publishedAwayEdge = game.awayMlEdgePct,
        publishedTotalSide = side(game.ouDirection),
        isOver = game.isPostponed == true || game.isCompleted == true,
    )

    private fun records(
        away: Team, home: Team, awayATS: Double?, homeATS: Double?, awayOver: Double?, homeOver: Double?,
    ): Map<Pair<Market, Side>, Reason> = buildMap {
        fun pct(value: Double?): Double? = value?.takeIf { it.isFinite() && it > 0 }?.let { if (it > 1) it / 100 else it }
        pct(awayATS)?.let { put(Market.SPREAD to Side.AWAY, Reason(away.abbr, "${HomeFeedFormat.percent(it)} covers")) }
        pct(homeATS)?.let { put(Market.SPREAD to Side.HOME, Reason(home.abbr, "${HomeFeedFormat.percent(it)} covers")) }
        // The team that leans further the pick's way speaks for the total.
        val overs = listOf(away to pct(awayOver), home to pct(homeOver)).mapNotNull { (team, value) -> value?.let { team to it } }
        overs.maxByOrNull { it.second }?.takeIf { it.second > 0.5 }?.let { (team, value) ->
            put(Market.TOTAL to Side.OVER, Reason(team.abbr, "${HomeFeedFormat.percent(value)} overs"))
        }
        overs.minByOrNull { it.second }?.takeIf { it.second < 0.5 }?.let { (team, value) ->
            put(Market.TOTAL to Side.UNDER, Reason(team.abbr, "${HomeFeedFormat.percent(1 - value)} unders"))
        }
    }

    // MARK: - Build

    /** Posted markets with a label and how many players have them. */
    data class PropMarket(val key: String, val label: String, val players: Int)

    /** Facts about the whole prop slate that the pills and empty states need. */
    data class PropSlate(
        val markets: List<PropMarket> = emptyList(),
        val sports: Set<Sport> = emptySet(),
        val hasSignals: Boolean = false,
        /** Upcoming players whose game is not on the loaded slate, by league. */
        val unmatched: Map<Sport, Int> = emptyMap(),
    )

    fun build(): List<HomePick> {
        val rows = LinkedHashMap<String, HomePick>()
        val picks = games.values.filter(::isUpcoming).flatMap(::gamePicks) + if (input.includesProps) propPicks(Scope()) else emptyList()
        for (pick in picks) {
            val existing = rows[pick.id]
            // Same pick from two sources: keep the better documented one.
            if (existing == null || pick.reasons.size > existing.reasons.size) rows[pick.id] = pick
        }
        attachAgents(rows)
        return rows.values.toList()
    }

    private fun isUpcoming(game: Game): Boolean = !game.isOver && isUpcoming(game.start, game.dateKey)

    private fun isUpcoming(start: Instant?, dateKey: String): Boolean =
        start?.isAfter(input.now) ?: (dateKey >= HomeFeedFormat.dateKey(input.now))

    private fun time(start: Instant?, dateKey: String): String =
        start?.let { HomeFeedFormat.timeLabel(it, input.now) } ?: HomeFeedFormat.dayLabel(dateKey, input.now)

    private fun gamePick(
        game: Game, market: Market, side: Side, line: Double?, title: String, price: Int?,
        strength: Double, reasons: List<Reason?>, idSuffix: String = "",
    ): HomePick = HomePick(
        id = "${HomeFeedStore.gameKey(game.sport, game.id)}|${market.raw}|${side.raw}$idSuffix",
        sport = game.sport, gameId = game.id, away = game.away, home = game.home, market = market, side = side, line = line,
        title = title, price = price, startsAt = game.start, dateKey = game.dateKey, timeLabel = time(game.start, game.dateKey),
        strength = strength.coerceIn(0.0, 1.0), reasons = reasons.filterNotNull().take(HomePick.MAX_REASONS),
    )

    private fun gamePicks(game: Game): List<HomePick> = listOfNotNull(spreadPick(game), totalPick(game), moneylinePick(game))

    private fun spreadPick(game: Game): HomePick? {
        val homeSpread = game.homeSpread ?: return null
        // Fair −6 against a posted −3.5 means the model likes the home side.
        val gap = game.fairHomeSpread?.let { homeSpread - it }
        val side = game.publishedSpreadSide
            ?: gap?.takeIf { it != 0.0 }?.let { if (it > 0) Side.HOME else Side.AWAY }
            ?: game.spreadProbability?.let { if (it >= 0.5) Side.HOME else Side.AWAY }
            ?: return null
        // A published side that disagrees with its own number is not a pick we
        // can explain, so it stays off the list.
        if (gap != null && gap != 0.0 && (gap > 0) != (side == Side.HOME)) return null
        val strength = strength(gap, Scale.spread(game.sport), game.spreadProbability) ?: return null
        val line = if (side == Side.HOME) homeSpread else -homeSpread
        return gamePick(
            game, Market.SPREAD, side, line, "${shortName(team(game, side), game.sport)} ${HomeFeedFormat.spread(line)}", null, strength,
            listOf(
                game.fairHomeSpread?.takeIf { input.includesInsights }?.let { fair ->
                    Reason("Model ${HomeFeedFormat.spread(if (side == Side.HOME) fair else -fair)}", "${HomeFeedFormat.number(abs(gap ?: 0.0))} pt gap")
                },
                consensusReason(game, Market.SPREAD, side, line),
                insight(game, Market.SPREAD, side),
                game.recordNotes[Market.SPREAD to side],
            ),
        )
    }

    private fun totalPick(game: Game): HomePick? {
        val total = game.total?.takeUnless { game.hidesTotal } ?: return null
        val gap = game.fairTotal?.let { it - total }
        val side = game.publishedTotalSide
            ?: gap?.takeIf { it != 0.0 }?.let { if (it > 0) Side.OVER else Side.UNDER }
            ?: game.totalProbability?.let { if (it >= 0.5) Side.OVER else Side.UNDER }
            ?: return null
        if (gap != null && gap != 0.0 && (gap > 0) != (side == Side.OVER)) return null
        val strength = strength(gap, Scale.total(game.sport), game.totalProbability) ?: return null
        val unit = if (game.sport == Sport.mlb) "runs" else "pts"
        return gamePick(
            game, Market.TOTAL, side, total, "${overUnder(side)} ${HomeFeedFormat.number(total)}", null, strength,
            listOf(
                game.fairTotal?.let { fair ->
                    Reason("Model ${HomeFeedFormat.number(fair)}", "${HomeFeedFormat.number(abs(gap ?: 0.0))} $unit ${if ((gap ?: 0.0) >= 0) "above" else "below"}")
                },
                consensusReason(game, Market.TOTAL, side, total),
                insight(game, Market.TOTAL, side),
                game.recordNotes[Market.TOTAL to side],
            ),
        )
    }

    private data class MoneylineOption(val side: Side, val price: Int, val model: Double?, val implied: Double, val edge: Double)

    private fun moneylinePick(game: Game): HomePick? {
        val home = game.homeWinProbability?.takeIf { it > 0 && it < 1 }
        fun option(side: Side, price: Int?, model: Double?, published: Double?): MoneylineOption? {
            if (price == null || price == 0) return null
            val implied = implied(price)
            // Baseball can publish an edge without a win probability.
            val edge = published ?: model?.let { (it - implied) * 100 } ?: return null
            return MoneylineOption(side, price, model, implied, edge)
        }
        val best = listOfNotNull(
            option(Side.HOME, game.homeML, home, game.publishedHomeEdge),
            option(Side.AWAY, game.awayML, home?.let { 1 - it }, game.publishedAwayEdge),
        ).maxByOrNull { it.edge }?.takeIf { it.edge / Scale.MONEYLINE >= Scale.MINIMUM } ?: return null
        return gamePick(
            game, Market.MONEYLINE, best.side, null, "${shortName(team(game, best.side), game.sport)} ML", best.price, best.edge / Scale.MONEYLINE,
            listOf(
                best.model?.let { Reason("Model ${HomeFeedFormat.percent(it)}", "Price implies ${HomeFeedFormat.percent(best.implied)}") }
                    ?: Reason("Model edge", "+${HomeFeedFormat.number(best.edge)} pts over price"),
                consensusReason(game, Market.MONEYLINE, best.side, null),
                insight(game, Market.MONEYLINE, best.side),
            ),
        )
    }

    private fun strength(gap: Double?, scale: Double, probability: Double?): Double? =
        (gap?.let { abs(it) / scale } ?: probability?.let { abs(it - 0.5) * 2 })?.takeIf { it.isFinite() && it >= Scale.MINIMUM }

    private fun implied(price: Int): Double = if (price < 0) -price / (-price + 100.0) else 100.0 / (price + 100.0)

    // MARK: - Shared reasons

    /** Public agents on this exact side, from the slate the matchup cards read. */
    private fun consensusReason(game: Game, market: Market, side: Side, line: Double?): Reason? {
        val consensus = input.consensus(game.sport, game.id) ?: return null
        if (consensus.sideAgents <= 1 || consensus.marketAgents <= 0) return null
        val parsed = parse(consensus.side, null, game.away, game.home, game.sport)
        return if (parsed == Selection(market, side, line)) Reason("${consensus.sideAgents} of ${consensus.marketAgents}", "public agents agree") else null
    }

    /** A named signal or conviction tier behind this side. Paid insight. */
    private fun insight(game: Game, market: Market, side: Side): Reason? {
        if (!input.includesInsights) return null
        game.conviction[market.raw]?.let { return Reason(it.lowercase().replaceFirstChar(Char::titlecase), "conviction") }
        val signal = game.signals.firstOrNull { signal ->
            BasketballSignalMarket.canonical(signal.market) == market.raw && !signal.side.isNullOrEmpty() &&
                !BasketballSignalMarket.contradicts(
                    side = signal.side, market = market.raw,
                    modelLikesHome = if (market == Market.TOTAL) null else side == Side.HOME,
                    modelLikesOver = if (market == Market.TOTAL) side == Side.OVER else null,
                    homeName = game.home.name, awayName = game.away.name, homeAbbr = game.home.abbr, awayAbbr = game.away.abbr,
                )
        }
        return signal?.let { Reason("Signal", it.title) }
    }

    // MARK: - Props

    private data class Scope(
        val market: String? = null,
        val signalsOnly: Boolean = false,
        /** Picks need a clear side. Browsing does not. */
        val needsLean: Boolean = true,
    )

    private fun propPicks(scope: Scope): List<HomePick> = mlbPropPicks(scope) + nflPropPicks(scope) + nbaPropPicks(scope)

    /**
     * One row for every player with a posted prop: their headline market, or
     * [market] when one is chosen.
     */
    fun propBoard(market: String?, signalsOnly: Boolean): List<HomePick> =
        if (input.includesProps) propPicks(Scope(market, signalsOnly, needsLean = false)) else emptyList()

    private fun propPick(
        game: Game?, prop: HomePick.Prop, side: Side, line: Double?, price: Int?, strength: Double, reasons: List<Reason?>, isYesNo: Boolean = false,
    ): HomePick? {
        if (game == null || !isUpcoming(game)) return null
        val number = line?.let(HomeFeedFormat::number).orEmpty()
        return HomePick(
            id = "${game.sport.name}|${game.dateKey}|prop|${HomeFeedFormat.fold(prop.playerName)}|${prop.marketKey}|${side.raw}|$number",
            sport = game.sport, gameId = game.id, away = game.away, home = game.home, market = Market.PROP, side = side, line = line,
            title = propTitle(prop.playerName, side, line.takeUnless { isYesNo }, prop.marketLabel), price = price,
            startsAt = game.start, dateKey = game.dateKey, timeLabel = time(game.start, game.dateKey),
            strength = strength.coerceIn(0.0, 1.0), reasons = reasons.filterNotNull().take(HomePick.MAX_REASONS), prop = prop,
        )
    }

    /** `Brunson Over 26.5 points`. The last name is enough beside the teams. */
    private fun propTitle(player: String, side: Side, line: Double?, market: String): String {
        val words = player.split(" ").filter { it.isNotBlank() }.toMutableList()
        while (words.size > 1 && words.last().lowercase() in SUFFIXES) words.removeAt(words.lastIndex)
        val name = if (words.size > 1) words.drop(1).joinToString(" ") else player
        val pick = if (side == Side.UNDECIDED) null else overUnder(side)
        return listOfNotNull(name, pick, line?.let(HomeFeedFormat::number), market.lowercase()).joinToString(" ")
    }

    private data class Lean(val side: Side, val strength: Double)

    private fun lean(hits: Int, games: Int): Lean? {
        if (games < MINIMUM_PROP_GAMES) return null
        val rate = hits.toDouble() / games
        return when {
            rate >= PROP_LEAN -> Lean(Side.OVER, (rate - 0.5) * 2)
            rate <= 1 - PROP_LEAN + 1e-9 -> Lean(Side.UNDER, (0.5 - rate) * 2)
            else -> null
        }
    }

    /** `8/10 over`. A row with no side states the over record, as the board does. */
    private fun split(hits: Int, games: Int, side: Side): String =
        if (side == Side.UNDER) "${games - hits}/$games under" else "$hits/$games over"

    // MARK: - Which game a prop belongs to

    /**
     * Props and games come from different feeds, which can disagree on team codes,
     * on home and away, or on the date of a late start. The teams must match; among
     * those, the same day wins, then a start within a day and a half. Two equally
     * good games (a doubleheader) are left unmatched.
     */
    private fun resolveGame(sport: Sport, teamA: String, teamB: String, dateKey: String, start: Instant?): Game? {
        val wanted = setOf(code(teamA, sport), code(teamB, sport))
        if (wanted.size != 2) return null
        val candidates = gamesByTeams[sport to wanted] ?: return null
        val sameDay = candidates.filter { it.dateKey == dateKey }
        sameDay.singleOrNull()?.let { return it }
        val pool = sameDay.ifEmpty { candidates }
        val anchor = start ?: noon(dateKey) ?: return pool.singleOrNull()
        val near = pool.mapNotNull { game ->
            val gap = abs((game.start ?: noon(game.dateKey) ?: return@mapNotNull null).epochSecond - anchor.epochSecond)
            if (gap <= 36 * 3600) game to gap else null
        }.sortedBy { it.second }
        val best = near.firstOrNull() ?: return null
        return best.first.takeIf { near.size == 1 || near[1].second > best.second }
    }

    /** The slate's own game, available even when no side qualified for Picks. */
    data class PropGame(
        val gameKey: String,
        val dateKey: String,
        val startsAt: Instant?,
        val away: HomePick.Team,
        val home: HomePick.Team,
    ) {
        val matchup: String get() = "${away.abbr} @ ${home.abbr}"
    }

    internal fun propGame(sport: Sport, id: String, team: String, opponent: String, date: String, time: String?): PropGame? {
        val start = HomeFeedFormat.instant(time)
        val day = date.take(10).ifEmpty { start?.let(HomeFeedFormat::dateKey).orEmpty() }
        // Baseball must keep its game_pk: teams and a day fit both halves of a doubleheader.
        val game = games[HomeFeedStore.gameKey(sport, id)]
            ?: (if (sport == Sport.mlb) null else resolveGame(sport, team, opponent, day, start)) ?: return null
        return PropGame(HomeFeedStore.gameKey(sport, game.id), game.dateKey, game.start, game.away, game.home)
    }

    private fun noon(dateKey: String): Instant? = HomeFeedFormat.day(dateKey)?.atTime(12, 0)?.atZone(HomeFeedFormat.EASTERN)?.toInstant()

    private fun mlbGame(matchup: MLBPropMatchup): Game? = games[HomeFeedStore.gameKey(Sport.mlb, matchup.gamePk.toString())]
        ?: resolveGame(Sport.mlb, matchup.awayAbbr, matchup.homeAbbr, matchup.officialDate.take(10), HomeFeedFormat.instant(matchup.gameTimeEt))

    private fun nflGame(player: NFLPropPlayer): Game? {
        val team = player.team ?: return null
        val opponent = player.opponent ?: return null
        return resolveGame(Sport.nfl, team, opponent, player.gameDate.take(10), HomeFeedFormat.instant(player.kickoff))
    }

    private fun nbaGame(row: NbaSlateProp): Game? {
        val away = row.awayAbbr?.ifEmpty { null } ?: row.team ?: return null
        val home = row.homeAbbr?.ifEmpty { null } ?: row.opponent ?: return null
        return resolveGame(Sport.nba, away, home, row.gameDate.orEmpty().take(10), HomeFeedFormat.instant(row.commenceTime))
    }

    private fun playerTeam(team: String?, game: Game?): Team? {
        if (game == null || team.isNullOrBlank()) return null
        val key = code(team, game.sport)
        return listOf(game.away, game.home).singleOrNull {
            it.name.equals(team, ignoreCase = true) || code(it.abbr, game.sport) == key
        }
    }

    // MARK: - Baseball

    /** Rows by player and role. Home run lines are in the feed but not posted. */
    private fun mlbPlayers(matchup: MLBPropMatchup) =
        matchup.props.filter { it.market != "batter_home_runs" }.groupBy { it.playerId to it.isPitcher }.values

    private fun mlbPropPicks(scope: Scope): List<HomePick> {
        // Baseball props carry no published signal.
        if (scope.signalsOnly) return emptyList()
        return input.mlbProps.flatMap { matchup ->
            val game = mlbGame(matchup) ?: return@flatMap emptyList()
            // Only use this game's starters and lineup. A player's team can change mid-season.
            val awayIds = matchup.awayLineup.mapTo(HashSet()) { it.playerId }.apply { add(matchup.awayStarter.pitcherId) }
            val homeIds = matchup.homeLineup.mapTo(HashSet()) { it.playerId }.apply { add(matchup.homeStarter.pitcherId) }
            // One headline per player and role.
            mlbPlayers(matchup).mapNotNull player@{ rows ->
                val headline = (
                    if (scope.market != null) MLBPlayerProps.pickHeadlineProp(rows, scope.market)
                    else MLBPlayerProps.pickHeadlineProp(rows.filter { it.market == "pitcher_strikeouts" }.ifEmpty { rows })
                    ) ?: return@player null
                val row = headline.row
                val at = headline.computed
                val lean = lean(at.l10.over, at.l10.games)
                val side = lean?.side ?: Side.UNDECIDED
                val price = when (side) {
                    Side.OVER -> at.overOdds
                    Side.UNDER -> at.underOdds
                    else -> null
                }
                if (scope.needsLean && (lean == null || price == null)) return@player null
                val recent = row.games.take(10).map { it.v }
                fun reason(split: MLBPropHitSplit?, label: String): Reason? =
                    split?.takeIf { it.games >= 3 }?.let { Reason(split(it.over, it.games, side), label) }
                propPick(
                    game, HomePick.Prop(
                        row.playerId.toString(), row.playerName, row.market, MLBPlayerProps.marketLabel(row.market),
                        team = when {
                            row.playerId <= 0 || (row.playerId in awayIds) == (row.playerId in homeIds) -> null
                            row.playerId in awayIds -> game.away
                            else -> game.home
                        },
                        headshotUrl = row.playerId.takeIf { it > 0 }?.let(MLBPlayerProps::headshotURL),
                    ),
                    side, at.line, price, lean?.strength ?: 0.0,
                    listOf(
                        if (at.l10.games > 0) {
                            Reason(
                                split(at.l10.over, at.l10.games, side),
                                if (recent.isEmpty()) "last ${at.l10.games}" else "${HomeFeedFormat.number(recent.average())} avg",
                            )
                        } else null,
                        reason(at.season, "this season"),
                        reason(at.contextualDayNight, if (row.gameIsDay) "in day games" else "in night games"),
                        reason(at.contextualArchetype, "vs this pitcher type"),
                    ),
                )
            }
        }
    }

    // MARK: - Football

    // iOS also lists the NFL board's Spotlight picks and unanimous leans. That
    // board has no Android port yet, so Android lists the record-based props.
    private fun nflPropPicks(scope: Scope): List<HomePick> {
        // A published side outranks form on the same market. Preserve a distinct
        // trend for the player on another market, as the iOS board does.
        val published = input.nflPropPlayers.mapNotNull { player ->
            val signal = player.boardSide ?: return@mapNotNull null
            if (scope.market != null && scope.market != signal.market) return@mapNotNull null
            val market = player.markets.firstOrNull { it.market == signal.market } ?: return@mapNotNull null
            val game = nflGame(player) ?: return@mapNotNull null
            val quote = if (signal.over) market.bestOver else market.bestUnder
            val line = quote.line ?: market.closeLine
            if (line == null && !market.isYesNo) return@mapNotNull null
            val price = quote.price ?: if (signal.over) market.overPrice else market.underPrice
            val side = if (signal.over) Side.OVER else Side.UNDER
            val why = if (signal.spotlight) {
                Reason("Spotlight pick", signal.factors?.let { "$it factors for it" } ?: "WagerProof pick")
            } else Reason("Lean", "every factor agrees")
            propPick(
                game, HomePick.Prop(
                    player.playerId ?: player.playerName, player.playerName, market.market, market.label,
                    hasSignal = true, team = playerTeam(player.team, game),
                    headshotUrl = player.headshotUrl ?: NFLTeams.headshotUrl(player.playerId),
                ),
                side, line, price, if (signal.spotlight) .9 else .6, listOf(why) + nflReasons(market, side), market.isYesNo,
            )
        }
        return (published + nflTrends(scope)).distinctBy { it.gameKey to (it.prop?.playerId to it.prop?.marketKey) }
    }

    private fun nflTrends(scope: Scope): List<HomePick> = input.nflPropPlayers.mapNotNull { player ->
        val markets = player.markets.filter { (scope.market == null || it.market == scope.market) && (!scope.signalsOnly || it.flags.isNotEmpty()) }
        // The strongest market on its posted-price record.
        val leaning = markets.mapNotNull { market ->
            if (market.closeLine == null || market.isYesNo) return@mapNotNull null
            lean(market.l10Hits.hits, market.l10Hits.n)?.let { market to it }
        }.maxByOrNull { it.second.strength }
        val (market, lean) = leaning
            ?: (if (scope.needsLean) null else markets.firstOrNull { it.closeLine != null } ?: markets.firstOrNull())?.let { it to Lean(Side.UNDECIDED, 0.0) }
            ?: return@mapNotNull null
        val quote = if (lean.side == Side.UNDER) market.bestUnder else market.bestOver
        val posted = if (lean.side == Side.UNDER) market.underPrice else market.overPrice
        val game = nflGame(player)
        propPick(
            game,
            HomePick.Prop(
                player.playerId ?: player.playerName, player.playerName, market.market, market.label,
                hasSignal = market.flags.isNotEmpty(), team = playerTeam(player.team, game),
                headshotUrl = player.headshotUrl ?: NFLTeams.headshotUrl(player.playerId),
            ),
            lean.side,
            if (lean.side == Side.UNDECIDED || quote.price == null) market.closeLine else quote.line ?: market.closeLine,
            // An anytime touchdown has one price. A line with no side has two.
            if (lean.side == Side.UNDECIDED && !market.isYesNo) null else quote.price ?: posted,
            lean.strength, nflReasons(market, lean.side), isYesNo = market.isYesNo,
        )
    }

    private fun nflReasons(market: NFLPropMarket, side: Side): List<Reason?> {
        val record = market.l10Hits
        if (market.isYesNo) return listOf(if (record.n > 0) Reason("${record.hits}/${record.n}", "scored a touchdown") else null)
        return listOf(
            if (record.n > 0) Reason(split(record.hits, record.n, side), market.l10Avg?.let { "${HomeFeedFormat.number(it)} avg" } ?: "last ${record.n}") else null,
            NFLPropSignalDefinitions.resolve(market.flags).firstOrNull()?.let { Reason("Signal", it.displayName) },
            market.l5Avg?.let { Reason("Last 5", "${HomeFeedFormat.number(it)} avg") },
            market.sznAvg?.let { Reason("Season", "${HomeFeedFormat.number(it)} avg") },
        )
    }

    // MARK: - Basketball

    private data class NbaOption(val row: NbaSlateProp, val side: Side, val strength: Double, val form: NbaRecentForm)

    private val nbaPosted by lazy { input.nbaProps.filter { it.line != null && !it.playerName.isNullOrEmpty() && !it.reportStatus?.trim().equals("out", ignoreCase = true) } }
    private fun nbaPlayers(rows: List<NbaSlateProp>) = rows.groupBy { listOf(it.gameDate, it.awayAbbr, it.homeAbbr, it.athleteId) }.values

    private fun nbaPropPicks(scope: Scope): List<HomePick> {
        val names = nbaAthleteNames(input.nbaProps)
        val rows = nbaPosted.filter { (scope.market == null || it.market == scope.market) && (!scope.signalsOnly || it.flagKeys().isNotEmpty()) }
        // One row per player: the strongest market, with a signalled one ahead.
        return nbaPlayers(rows).mapNotNull player@{ group ->
            val best = group.mapNotNull option@{ row ->
                val form = nbaRecentForm(row)
                val trend = lean(form.hits, form.games)
                val signalled = when (nbaPickSide(row, input.nbaPropDefs)) {
                    NbaPickSide.OVER -> Side.OVER
                    NbaPickSide.UNDER -> Side.UNDER
                    null -> null
                }
                when {
                    signalled != null -> NbaOption(row, signalled, if (trend?.side == signalled) max(0.6, trend.strength) else 0.5, form)
                    trend != null -> NbaOption(row, trend.side, trend.strength, form)
                    scope.needsLean -> null
                    else -> NbaOption(row, Side.UNDECIDED, 0.0, form)
                }
            }.maxByOrNull { it.strength } ?: return@player null
            val row = best.row
            val market = row.market ?: return@player null
            val price = when (best.side) {
                Side.OVER -> row.overPrice
                Side.UNDER -> row.underPrice
                else -> null
            }
            val game = nbaGame(row)
            propPick(
                game,
                HomePick.Prop(
                    row.athleteId.orEmpty(), row.playerName.orEmpty(), market, row.marketLabel ?: market, row.id,
                    hasSignal = row.flagKeys().isNotEmpty(), team = playerTeam(row.team, game), headshotUrl = row.headshotUrl,
                ),
                best.side, row.line, price?.roundToInt(), best.strength,
                listOf(
                    if (best.form.games > 0) {
                        Reason(split(best.form.hits, best.form.games, best.side), row.l10Avg?.let { "${HomeFeedFormat.number(it)} avg" } ?: "last ${best.form.games}")
                    } else null,
                    nbaSignalLines(row, input.nbaPropDefs, names).firstOrNull()?.let { Reason("Signal", it) },
                    row.l5Avg?.let { Reason("Last 5", "${HomeFeedFormat.number(it)} avg") },
                    row.sznAvg?.let { Reason("Season", "${HomeFeedFormat.number(it)} avg") },
                ),
            )
        }
    }

    // MARK: - The whole prop slate

    fun propSlate(): PropSlate {
        if (!input.includesProps) return PropSlate()
        val labels = LinkedHashMap<String, Pair<String, Int>>()
        val sports = HashSet<Sport>()
        val unmatched = HashMap<Sport, Int>()
        var hasSignals = false

        // Counts one player once per market, or as unmatched when no game fits.
        fun add(sport: Sport, game: Game?, dateKey: String, start: Instant?, markets: List<Pair<String, String>>, hasSignal: Boolean) {
            if (markets.isEmpty()) return
            if (game == null) {
                if (isUpcoming(start, dateKey)) unmatched.merge(sport, 1, Int::plus)
                return
            }
            if (!isUpcoming(game)) return
            sports += sport
            hasSignals = hasSignals || hasSignal
            for ((key, label) in markets) labels[key] = label to (labels[key]?.second ?: 0) + 1
        }

        for (matchup in input.mlbProps) {
            val game = mlbGame(matchup)
            for (rows in mlbPlayers(matchup)) {
                val markets = rows.map { it.market to MLBPlayerProps.marketLabel(it.market) }
                add(Sport.mlb, game, matchup.officialDate.take(10), HomeFeedFormat.instant(matchup.gameTimeEt), markets, false)
            }
        }
        for (player in input.nflPropPlayers) {
            add(Sport.nfl, nflGame(player), player.gameDate.take(10), HomeFeedFormat.instant(player.kickoff), player.markets.map { it.market to it.label }, player.allFlags.isNotEmpty() || player.boardSide != null)
        }
        for (rows in nbaPlayers(nbaPosted)) {
            val first = rows.first()
            add(
                Sport.nba, nbaGame(first), first.gameDate.orEmpty().take(10), HomeFeedFormat.instant(first.commenceTime),
                rows.mapNotNull { row -> row.market?.let { it to (row.marketLabel ?: it) } }, rows.any { it.flagKeys().isNotEmpty() },
            )
        }
        return PropSlate(
            markets = labels.map { (key, value) -> PropMarket(key, value.first, value.second) }.sortedWith(compareByDescending<PropMarket> { it.players }.thenBy { it.key }),
            sports = sports, hasSignals = hasSignals, unmatched = unmatched,
        )
    }

    internal data class PropMatch(val name: String, val sport: Sport, val market: String?)

    /**
     * The board player WagerBot's `prop_id` points at. Ids join a player id and a
     * market (`2026-12-22|3917376|player_points`, `00-0034857:player_pass_yds`).
     * Null when nothing on the loaded slate fits.
     */
    internal fun player(propId: String): PropMatch? {
        val whole = propId.lowercase()
        val parts = whole.split('|', ':', '/', ',', ' ').filterTo(HashSet()) { it.isNotEmpty() }
        val folded = HomeFeedFormat.fold(propId)
        fun market(keys: List<String>): String? = keys.firstOrNull { it.lowercase() in parts || whole.endsWith(it.lowercase()) }
        fun names(id: String?, name: String): Boolean {
            val key = id?.lowercase().orEmpty()
            if (key.isNotEmpty() && (key in parts || whole.startsWith("$key-"))) return true
            return name.isNotBlank() && HomeFeedFormat.fold(name) in folded
        }
        input.nflPropPlayers.firstOrNull { names(it.playerId, it.playerName) }?.let { player ->
            return PropMatch(player.playerName, Sport.nfl, market(player.markets.map { it.market }))
        }
        nbaPosted.firstOrNull { names(it.athleteId, it.playerName.orEmpty()) }?.let { row ->
            return PropMatch(row.playerName.orEmpty(), Sport.nba, market(nbaPosted.filter { it.athleteId == row.athleteId }.mapNotNull { it.market }))
        }
        val batters = input.mlbProps.flatMap { it.props }
        return batters.firstOrNull { names(it.playerId.toString(), it.playerName) }?.let { row ->
            PropMatch(row.playerName, Sport.mlb, market(batters.filter { it.playerId == row.playerId }.map { it.market }))
        }
    }

    // MARK: - The user's own agents

    private fun attachAgents(rows: LinkedHashMap<String, HomePick>) {
        val agents = input.agents.associate { row ->
            row.agent.id.lowercase() to HomePick.AgentRef(
                row.agent.id, row.agent.name, row.agent.avatarColor, row.agent.spriteIndex, streak = row.performance?.currentStreak ?: 0,
            )
        }

        fun attach(agent: HomePick.AgentRef, id: String, odds: Int?) {
            val pick = rows[id] ?: return
            // Recorded ticket odds only fill an exact match without a live quote.
            if (pick.agents.none { it.id == agent.id }) {
                val told = agent.copy(insights = AgentInsight.options(pick.title, agent.factors, agent.explanation))
                rows[id] = pick.copy(agents = pick.agents + told, price = pick.price ?: odds)
            }
        }

        val topics = mutableMapOf<String, MutableSet<String>>()
        for (pick in input.agentPicks) {
            if (pick.result != AgentPick.PickResultStatus.PENDING) continue
            val owner = agents[pick.avatarId.lowercase()] ?: continue
            val sport = Sport.entries.firstOrNull { it.name == pick.sport.raw } ?: continue
            val game = games[HomeFeedStore.gameKey(sport, pick.gameId)]?.takeIf(::isUpcoming) ?: continue
            val group = listOf(game.id, sport.name, pick.betType, pick.period, pick.pickSelection.lowercase()).joinToString("|")
            val used = topics.getOrPut(group) { mutableSetOf() }
            val fact = com.wagerproof.core.models.PickReasoning.of(pick, owner.name).commentary(used)
            val rationale = fact ?: (pick.keyFactors.orEmpty() + pick.reasoningText).firstOrNull {
                it.isNotBlank() && used.add(it.trim().lowercase())
            }
            val agent = owner.copy(
                confidence = pick.confidence.takeIf { it in 1..5 }, rationale = rationale,
                factors = pick.keyFactors.orEmpty().map(String::trim).filter(String::isNotEmpty), explanation = pick.reasoningText.trim(),
            )
            val confidence = Reason(agent.name, "${pick.confidence}/5 confidence")
            val odds = pick.odds?.replace("−", "-")?.trim()?.removePrefix("+")?.toIntOrNull()

            if (pick.betType == "prop") {
                attachProp(pick, agent, game, confidence, odds, rows, ::attach)
                continue
            }

            val isFullGame = pick.period.isNullOrEmpty() || pick.period.equals("full", ignoreCase = true)
            val parsed = if (isFullGame) parse(pick.pickSelection, pick.betType, game.away, game.home, sport) else null
            if (parsed != null) {
                val current = "${HomeFeedStore.gameKey(sport, game.id)}|${parsed.market.raw}|${parsed.side.raw}"
                val row = rows[current]
                if (row != null) {
                    if (row.line == parsed.line) {
                        attach(agent, current, odds)
                    } else if (parsed.line != null) {
                        // Same side at an older number. Say so instead of showing
                        // the agent's face on a pick it did not make.
                        val old = if (parsed.market == Market.SPREAD) HomeFeedFormat.spread(parsed.line) else HomeFeedFormat.number(parsed.line)
                        rows[current] = row.withReason(Reason(agent.name, "took it at $old"))
                    }
                    continue
                }
            }
            // First-half, first-five and team totals keep the agent's own words.
            if (pick.pickSelection.isBlank()) continue
            val market = parsed?.market ?: if (pick.betType == "team_total") Market.TOTAL else Market.entries.firstOrNull { it.raw == pick.betType } ?: continue
            val side = parsed?.side ?: looseSide(pick.pickSelection, game) ?: continue
            val title = parsed?.let { title(it, game) } ?: HomeFeedFormat.periodTitle(pick.pickSelection, pick.period)
            val row = gamePick(
                game, market, side, parsed?.line, title, odds, Scale.MINIMUM, listOf(confidence),
                idSuffix = if (parsed == null) "|${HomeFeedFormat.fold(title)}" else "",
            )
            rows.putIfAbsent(row.id, row)
            attach(agent, row.id, odds)
        }
        attachOpponents(rows)
    }

    /**
     * Only compares exact, full-game markets. Loose period and team-total titles and
     * alternate lines can both win, even with opposite directions.
     */
    private fun attachOpponents(rows: LinkedHashMap<String, HomePick>) {
        val picked = rows.values.filter { it.agents.isNotEmpty() && it.side != Side.UNDECIDED }
        for (row in picked) {
            if (row.prop == null && row.id != "${row.gameKey}|${row.market.raw}|${row.side.raw}") continue
            if (row.market != Market.MONEYLINE && row.line == null) continue
            val opposite = when (row.side) {
                Side.AWAY -> Side.HOME
                Side.HOME -> Side.AWAY
                Side.OVER -> Side.UNDER
                else -> Side.OVER
            }
            val peer = picked.firstOrNull {
                it.gameKey == row.gameKey && it.market == row.market && it.side == opposite &&
                    it.prop?.playerId == row.prop?.playerId && it.prop?.marketKey == row.prop?.marketKey &&
                    (it.prop != null || it.id == "${it.gameKey}|${it.market.raw}|${it.side.raw}") &&
                    (row.market == Market.MONEYLINE || it.line == if (row.market == Market.SPREAD) row.line?.let { line -> 0.0 - line } else row.line)
            } ?: continue
            rows[row.id] = row.copy(agents = row.agents.map { me -> me.copy(opponents = peer.agents.filter { it.id != me.id }.map { it.peer }) })
        }
    }

    private fun attachProp(
        pick: AgentPick, agent: HomePick.AgentRef, game: Game, confidence: Reason, odds: Int?,
        rows: LinkedHashMap<String, HomePick>, attach: (HomePick.AgentRef, String, Int?) -> Unit,
    ) {
        if (!input.includesProps) return
        val player = pick.propPlayer ?: return
        val market = pick.propMarket ?: return
        val line = pick.propLine ?: return
        val side = side(pick.propDirection) ?: return
        val same = rows.values.firstOrNull { row ->
            row.sport == game.sport && row.gameId == game.id && row.prop?.marketKey == market && row.side == side && row.line == line &&
                HomeFeedFormat.fold(row.prop.playerName) == HomeFeedFormat.fold(player)
        }
        if (same != null) return attach(agent, same.id, odds)
        val prop = propSource(game, player, market) ?: return
        val row = propPick(game, prop, side, line, odds, Scale.MINIMUM, listOf(confidence)) ?: return
        rows.putIfAbsent(row.id, row)
        attach(agent, row.id, odds)
    }

    /**
     * The board entry an agent's prop refers to. Without one there is no prop
     * page to open, so the row would be a dead end.
     */
    private fun propSource(game: Game, player: String, market: String): HomePick.Prop? {
        val name = HomeFeedFormat.fold(player)
        return when (game.sport) {
            Sport.nfl -> input.nflPropPlayers.firstOrNull { HomeFeedFormat.fold(it.playerName) == name && nflGame(it)?.id == game.id }?.let { match ->
                match.markets.firstOrNull { it.market == market }?.let { HomePick.Prop(match.playerId ?: match.playerName, match.playerName, market, it.label, team = playerTeam(match.team, game), headshotUrl = match.headshotUrl ?: NFLTeams.headshotUrl(match.playerId)) }
            }
            Sport.nba -> input.nbaProps.firstOrNull {
                it.market == market && HomeFeedFormat.fold(it.playerName.orEmpty()) == name && nbaGame(it)?.id == game.id
            }?.let { HomePick.Prop(it.athleteId.orEmpty(), it.playerName ?: player, market, it.marketLabel ?: market, it.id, team = playerTeam(it.team, game), headshotUrl = it.headshotUrl) }
            else -> null
        }
    }

    private fun title(selection: Selection, game: Game): String = when (selection.market) {
        Market.SPREAD -> "${shortName(team(game, selection.side), game.sport)} ${HomeFeedFormat.spread(selection.line ?: 0.0)}"
        Market.MONEYLINE -> "${shortName(team(game, selection.side), game.sport)} ML"
        else -> "${overUnder(selection.side)} ${HomeFeedFormat.number(selection.line ?: 0.0)}"
    }

    private fun looseSide(text: String, game: Game): Side? {
        side(text)?.takeIf { it == Side.OVER || it == Side.UNDER }?.let { return it }
        val folded = HomeFeedFormat.fold(text)
        val home = names(game.home, game.sport).any { mentions(it, folded) }
        val away = names(game.away, game.sport).any { mentions(it, folded) }
        return if (home == away) null else if (home) Side.HOME else Side.AWAY
    }

    private fun team(game: Game, side: Side): Team = if (side == Side.HOME) game.home else game.away
    private fun overUnder(side: Side): String = if (side == Side.OVER) "Over" else "Under"

    internal data class Selection(val market: Market, val side: Side, val line: Double?)

    companion object {
        internal const val MINIMUM_PROP_GAMES = 5
        internal const val PROP_LEAN = 0.7
        private val SUFFIXES = setOf("jr.", "jr", "sr.", "sr", "ii", "iii", "iv", "v")
        private val PERIOD = Regex("\\b(f5|1h|h1)\\b")
        private val TOTAL = Regex("^(over|under)\\s*(\\d+(?:\\.\\d+)?)")
        private val SIGNED = Regex("[+-]\\d+(\\.\\d+)?(?!\\d)")
        private val PICK_EM = Regex("\\bpk\\b|pick'?em")

        fun build(input: Input): List<HomePick> = HomeFeedBuilder(input).build()

        /** One code per franchise, whichever feed spelled it. */
        internal fun code(team: String, sport: Sport): String {
            val raw = team.trim().uppercase()
            return when (sport) {
                Sport.nfl -> NFLTeams.abbr(team).uppercase()
                Sport.nba -> NBA_CODES[raw] ?: raw
                else -> raw
            }
        }

        private val NBA_CODES = mapOf(
            "GS" to "GSW", "NY" to "NYK", "SA" to "SAS", "NO" to "NOP", "NOR" to "NOP", "UTAH" to "UTA", "UTH" to "UTA",
            "WSH" to "WAS", "PHO" to "PHX", "BRK" to "BKN", "BK" to "BKN", "CHO" to "CHA", "PHL" to "PHI",
        )

        private fun side(raw: String?): Side? {
            val text = raw.orEmpty().uppercase()
            return when {
                "UNDER" in text -> Side.UNDER
                "OVER" in text -> Side.OVER
                "HOME" in text -> Side.HOME
                "AWAY" in text -> Side.AWAY
                else -> null
            }
        }

        /**
         * Reads "Bills -1.5", "Over 48.5" or "Yankees ML -120". Returns null when
         * the side is not clear, so an unclear pick never shows as agreement.
         */
        internal fun parse(selection: String, betType: String?, away: Team, home: Team, sport: Sport): Selection? {
            val text = HomeFeedFormat.fold(selection.replace("−", "-"))
            if (PERIOD.containsMatchIn(text)) return null
            TOTAL.find(text)?.let { match ->
                if (betType != null && betType != "total") return null
                return Selection(Market.TOTAL, if (match.groupValues[1] == "over") Side.OVER else Side.UNDER, match.groupValues[2].toDouble())
            }
            val isHome = names(home, sport).any { mentions(it, text) }
            val isAway = names(away, sport).any { mentions(it, text) }
            if (isHome == isAway) return null
            val side = if (isHome) Side.HOME else Side.AWAY
            val number = SIGNED.find(text)?.value?.toDoubleOrNull()
            return when (betType) {
                "moneyline" -> Selection(Market.MONEYLINE, side, null)
                "spread" -> (number ?: 0.0.takeIf { PICK_EM.containsMatchIn(text) })?.let { Selection(Market.SPREAD, side, it) }
                // American odds start at 100, which no point spread reaches.
                null -> if (number != null && abs(number) < 100) Selection(Market.SPREAD, side, number) else Selection(Market.MONEYLINE, side, null)
                else -> null
            }
        }

        private fun names(team: Team, sport: Sport): List<String> =
            listOfNotNull(team.name, team.abbr, nickname(team.name, sport)).map(HomeFeedFormat::fold).filter { it.isNotEmpty() }

        private fun mentions(name: String, text: String): Boolean =
            Regex("(?<![a-z0-9])${Regex.escape(name)}(?![a-z0-9])").containsMatchIn(text)

        /** "Celtics", "Trail Blazers". Schools and unknown names stay as they are. */
        internal fun shortName(team: Team, sport: Sport): String = nickname(team.name, sport) ?: team.name

        fun nickname(name: String, sport: Sport): String? = when (sport) {
            Sport.nfl -> NFLTeams.nickname(name)
            Sport.nba -> NBA_NICKNAMES.firstOrNull { name == it || name.endsWith(" $it") }
            Sport.mlb -> MLB_NICKNAMES.firstOrNull { name == it || name.endsWith(" $it") }
            Sport.cfb, Sport.ncaab -> null
        }

        private val NBA_NICKNAMES = listOf(
            "Trail Blazers", "76ers", "Bucks", "Bulls", "Cavaliers", "Celtics", "Clippers", "Grizzlies", "Hawks", "Heat", "Hornets",
            "Jazz", "Kings", "Knicks", "Lakers", "Magic", "Mavericks", "Nets", "Nuggets", "Pacers", "Pelicans", "Pistons", "Raptors",
            "Rockets", "Spurs", "Suns", "Thunder", "Timberwolves", "Warriors", "Wizards",
        )
        private val MLB_NICKNAMES = listOf(
            "Blue Jays", "Red Sox", "White Sox", "Angels", "Astros", "Athletics", "Braves", "Brewers", "Cardinals", "Cubs", "Diamondbacks",
            "Dodgers", "Giants", "Guardians", "Mariners", "Marlins", "Mets", "Nationals", "Orioles", "Padres", "Phillies", "Pirates",
            "Rangers", "Rays", "Reds", "Rockies", "Royals", "Tigers", "Twins", "Yankees",
        )
    }
}
