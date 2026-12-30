package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.models.AgentWithPerformance
import com.wagerproof.core.models.MLBGame
import com.wagerproof.core.models.MLBPlayerPropGameEntry
import com.wagerproof.core.models.MLBPlayerPropLineEntry
import com.wagerproof.core.models.MLBPlayerPropRow
import com.wagerproof.core.models.MLBPropMatchup
import com.wagerproof.core.models.MLBPropStarter
import com.wagerproof.core.models.NBAGame
import com.wagerproof.core.models.NFLPrediction
import com.wagerproof.core.models.NFLPropMarket
import com.wagerproof.core.models.NflBoardSide
import com.wagerproof.core.models.NflBoardLean
import com.wagerproof.core.models.NFLPropPlayerPage
import com.wagerproof.core.models.NFLPropPageMarket
import com.wagerproof.core.models.NFLPropProjection
import kotlinx.serialization.json.Json
import com.wagerproof.core.models.NFLPropPlayer
import com.wagerproof.core.models.NFLPropRecentGame
import com.wagerproof.core.models.NbaSlateProp
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.GamesStore.Sport
import com.wagerproof.core.stores.homefeed.HomePick.Market
import com.wagerproof.core.stores.homefeed.HomePick.Reason
import com.wagerproof.core.stores.homefeed.HomePick.Side
import com.wagerproof.core.stores.homefeed.HomePick.Team
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.time.Duration
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Same cases as iOS `HomeFeedTests`, so the two builders cannot drift apart. */
class HomeFeedTest {
    private val now: Instant = Instant.parse("2026-12-22T17:00:00Z")

    private fun nba(
        id: Int = 1, away: String = "Boston Celtics", home: String = "Miami Heat", homeSpread: Double? = 3.5, fair: Double? = 7.0,
        total: Double? = 224.5, fairTotal: Double? = 224.0, homeML: Int? = 140, awayML: Int? = -165, homeProb: Double? = null,
        time: String = "2026-12-22T23:30:00Z",
    ) = NBAGame(
        id = "$id", gameId = id, awayTeam = away, homeTeam = home,
        awayAbbr = if (id == 1) "BOS" else "A$id", homeAbbr = if (id == 1) "MIA" else "H$id",
        homeMl = homeML, awayMl = awayML, homeSpread = homeSpread, awaySpread = homeSpread?.let { -it }, overLine = total,
        gameDate = time.take(10), gameTime = time, trainingKey = "$id", uniqueId = "$id",
        homeAdjOffense = null, awayAdjOffense = null, homeAdjDefense = null, awayAdjDefense = null, homeAdjPace = null, awayAdjPace = null,
        homeAtsPct = null, awayAtsPct = 0.64, homeOverPct = null, awayOverPct = null,
        homeAwayMlProb = homeProb, homeAwaySpreadCoverProb = null, ouResultProb = null, runId = null,
        homeScorePred = null, awayScorePred = null, modelFairHomeSpread = fair, modelFairTotal = fairTotal,
    )

    private fun agent(id: String, name: String) = AgentWithPerformance(Agent(id = id, userId = "u", name = name, createdAt = ""), null)

    private fun pick(
        agent: String, selection: String, type: String = "spread", game: String = "1", period: String? = "full",
        result: AgentPick.PickResultStatus = AgentPick.PickResultStatus.PENDING, odds: String? = "-110",
    ) = AgentPick(
        id = "$agent-$selection", avatarId = agent, gameId = game, sport = AgentSport.NBA, betType = type,
        pickSelection = selection, odds = odds, confidence = 4, result = result, period = period,
    )

    private fun build(
        games: List<NBAGame>, picks: List<AgentPick> = emptyList(), agents: List<AgentWithPerformance> = emptyList(), insights: Boolean = true,
    ) = HomeFeedBuilder.build(
        HomeFeedBuilder.Input(games = GamesStore.SportFeed(nba = games), agentPicks = picks, agents = agents, includesInsights = insights, now = now),
    )

    @Test fun spreadPickTakesTheModelSideAndKeepsItsSign() {
        val picks = build(listOf(nba()))
        assertEquals(listOf("Celtics −3.5"), picks.map { it.title })
        assertEquals(Side.AWAY, picks[0].side)
        assertNull(picks[0].price, "No spread price is loaded, so none is shown")
        assertEquals(listOf(Reason("Model −7", "3.5 pt gap"), Reason("BOS", "64% covers")), picks[0].reasons)
        assertEquals("6:30 PM ET", picks[0].timeLabel)
    }

    @Test fun smallModelGapsAreNotListed() = assertTrue(build(listOf(nba(fair = 4.5, fairTotal = 226.0))).isEmpty())

    @Test fun moneylineNeedsValueOverThePrice() {
        val value = build(listOf(nba(fair = null, fairTotal = null, homeML = 125, awayML = -145, homeProb = 0.51)))
        assertEquals(listOf("Heat ML"), value.map { it.title })
        assertEquals(125, value[0].price)
        assertEquals(Reason("Model 51%", "Price implies 44%"), value[0].reasons.first())
        assertTrue(build(listOf(nba(fair = null, fairTotal = null, homeML = 100, awayML = -120, homeProb = 0.51))).isEmpty())
    }

    @Test fun startedGamesAndMissingNumbersAreDropped() {
        assertTrue(build(listOf(nba(time = "2026-12-22T16:00:00Z"))).isEmpty())
        assertTrue(build(listOf(nba(homeSpread = null, fair = null, total = null, fairTotal = null))).isEmpty())
    }

    @Test fun paidInsightsStayOutWithoutAccess() =
        assertEquals(listOf(Reason("BOS", "64% covers")), build(listOf(nba()), insights = false)[0].reasons)

    @Test fun agentsAttachOnlyToTheExactPick() {
        val picks = build(
            listOf(nba()),
            listOf(
                pick("a", "Boston Celtics -3.5").copy(confidence = 4, keyFactors = listOf(" ", "Form"), reasoningText = "Other"),
                pick("b", "Celtics −3.5").copy(confidence = 2, reasoningText = "Rest"),
                pick("c", "Celtics -3"), pick("d", "Miami Heat +3.5"),
            ),
            listOf(agent("a", "Line Hawk"), agent("b", "Tempo"), agent("c", "Scout"), agent("d", "Atlas")),
        )
        assertEquals(listOf("Celtics −3.5", "Heat +3.5"), picks.map { it.title })
        assertEquals(listOf("Line Hawk", "Tempo"), picks[0].agents.map { it.name })
        assertEquals(listOf(4, 2), picks[0].agents.mapNotNull { it.confidence })
        assertEquals(listOf("Form", "Rest"), picks[0].agents.mapNotNull { it.rationale })
        assertTrue(Reason("Scout", "took it at −3") in picks[0].reasons)
        assertEquals(listOf("Atlas"), picks[1].agents.map { it.name })
    }

    @Test fun onlyExactAgentMatchesCanSupplyAMissingPrice() {
        val agents = listOf(agent("a", "Line Hawk"))
        val exact = build(listOf(nba()), listOf(pick("a", "Celtics -3.5", odds = "−114")), agents)
        assertEquals(-114, exact.first().price)
        val moved = build(listOf(nba()), listOf(pick("a", "Celtics -2.5", odds = "−114")), agents)
        assertNull(moved.first().price)
        val quoted = build(
            listOf(nba(fair = null, fairTotal = null, homeML = 125, awayML = -145, homeProb = 0.51)),
            listOf(pick("a", "Heat ML", type = "moneyline", odds = "+120")), agents,
        )
        assertEquals(125, quoted.first().price)
        assertEquals(1, quoted.first().agents.size)
    }

    @Test fun massiveSignalsRequireAFullStrengthGame() {
        assertTrue(build(listOf(nba(fair = 9.5))).first().hasMassiveSignal)
        assertFalse(build(listOf(nba())).first().hasMassiveSignal)
        assertFalse(buildProps(nflPlayer(hits = 10)).first().hasMassiveSignal)
    }

    @Test fun changingAccountsImmediatelyDropsPrivateRows() = runBlocking {
        val store = HomeFeedStore(fetchAgentPicks = { listOf(pick("a", "Celtics -3.5")) })
        store.refreshAgentPicks("u", listOf("a"))
        store.rebuild(HomeFeedBuilder.Input(games = GamesStore.SportFeed(nba = listOf(nba())), agents = listOf(agent("a", "Scout")), now = now))
        store.openedPick = store.picks.single()
        assertEquals(1, store.openedPick?.agents?.size)
        store.bindUser("new")
        assertTrue(store.agentPicks.isEmpty())
        assertTrue(store.visible.isEmpty())
        assertNull(store.openedPick)
    }

    @Test fun anotherLeaguesMarketsDoNotCancelAnUnloadedPropLink() {
        val store = emptyStore()
        store.open(HomePropsLink(sport = "nba", market = "player_points"))
        store.rebuild(propInput(listOf(nflPlayer())))
        assertEquals(HomeFeedFilter.MarketFilter.Prop("player_points"), store.filter.market)
    }

    @Test fun agentPickWithoutARowGetsItsOwn() {
        val picks = build(listOf(nba(fair = 3.5)), listOf(pick("a", "Over 224.5", "total", odds = "+100")), listOf(agent("a", "Line Hawk")))
        assertEquals(listOf("Over 224.5"), picks.map { it.title })
        assertEquals(100, picks[0].price)
        assertEquals(listOf(Reason("Line Hawk", "4/5 confidence")), picks[0].reasons)
    }

    @Test fun firstHalfPickIsNotTheFullGamePick() {
        val picks = build(listOf(nba()), listOf(pick("a", "Celtics 1H -3.5", period = "h1")), listOf(agent("a", "Line Hawk")))
        assertEquals(listOf("Celtics −3.5", "Celtics 1H -3.5"), picks.map { it.title })
        assertTrue(picks[0].agents.isEmpty())
    }

    @Test fun strangersGradedPicksAndUnknownGamesAreIgnored() {
        val picks = build(
            listOf(nba()),
            listOf(pick("stranger", "Celtics -3.5"), pick("a", "Celtics -3.5", result = AgentPick.PickResultStatus.WON), pick("a", "Celtics -3.5", game = "99")),
            listOf(agent("a", "Line Hawk")),
        )
        assertEquals(1, picks.size)
        assertTrue(picks[0].agents.isEmpty())
    }

    @Test fun duplicatePicksFromOneAgentCountOnce() {
        val picks = build(listOf(nba(), nba()), listOf(pick("a", "Celtics -3.5"), pick("a", "Boston -3.5 Celtics")), listOf(agent("a", "Line Hawk")))
        assertEquals(1, picks.size)
        assertEquals(1, picks[0].agents.size)
    }

    @Test fun selectionParsingRefusesUnclearSides() {
        fun parse(text: String, type: String?) =
            HomeFeedBuilder.parse(text, type, Team("New York Yankees", "NYY"), Team("New York Mets", "NYM"), Sport.mlb)
        assertEquals(HomeFeedBuilder.Selection(Market.MONEYLINE, Side.AWAY, null), parse("Yankees -120", "moneyline"))
        assertEquals(HomeFeedBuilder.Selection(Market.SPREAD, Side.HOME, 1.5), parse("New York Mets +1.5", "spread"))
        assertEquals(HomeFeedBuilder.Selection(Market.TOTAL, Side.UNDER, 8.5), parse("Under 8.5", "total"))
        assertEquals(HomeFeedBuilder.Selection(Market.MONEYLINE, Side.HOME, null), parse("Mets +140", null))
        assertNull(parse("New York -1.5", "spread"))
        assertNull(parse("Yankees F5 -0.5", "spread"))
    }

    private fun nflGame(id: String = "gb-det", away: String = "Green Bay Packers", home: String = "Detroit Lions", kickoff: String = "2026-12-24T01:00:00Z") =
        NFLPrediction(idRaw = id, awayTeamRaw = away, homeTeamRaw = home, gameDateRaw = kickoff, gameTimeRaw = kickoff, trainingKeyRaw = id)

    private fun market(key: String = "player_pass_yds", hits: Int, games: Int = 10, flags: List<String> = emptyList()): NFLPropMarket {
        val isTouchdown = key == "player_anytime_td"
        val log = List(games) {
            NFLPropRecentGame(opp = "CHI", week = it + 1, actual = if (isTouchdown) (if (it < hits) 1.0 else 0.0) else if (it < hits) 270.0 else 200.0)
        }
        return NFLPropMarket(
            market = key, closeLine = if (isTouchdown) null else 239.5, openLine = null, lineDelta = null, lineRange = null, overPrice = -115, underPrice = -105,
            nBooks = null, closeYesProb = null, openYesProb = null, lastGame = null, l3Avg = null, l5Avg = 274.0, l10Avg = 261.0, sznAvg = null,
            sznMax = null, sznMin = null, overRateL5 = null, overRateL10 = null, defMatchupIdx = null, flags = flags, recentGames = log,
        )
    }

    private fun nflPlayer(
        name: String = "Jordan Love", id: String = "00-1", team: String = "GB", opponent: String = "DET", gameDate: String = "2026-12-23",
        hits: Int = 8, games: Int = 10, markets: List<NFLPropMarket> = listOf(market(hits = hits, games = games)), kickoff: String? = "2026-12-24T01:00:00Z",
    ) = NFLPropPlayer(
        playerName = name, playerId = id, headshotUrl = null, team = team, opponent = opponent, isHome = false, position = "QB", gameId = "g",
        eventId = null, gameDate = gameDate, slot = null, kickoff = kickoff, week = 16, reportStatus = null, practiceStatus = null, markets = markets,
    )

    private fun propInput(players: List<NFLPropPlayer>, games: List<NFLPrediction> = listOf(nflGame()), allowed: Boolean = true) =
        HomeFeedBuilder.Input(games = GamesStore.SportFeed(nfl = games), nflPropPlayers = players, includesProps = allowed, now = now)

    private fun buildProps(player: NFLPropPlayer, games: List<NFLPrediction> = listOf(nflGame()), allowed: Boolean = true) =
        HomeFeedBuilder.build(propInput(listOf(player), games, allowed))

    @Test fun propUsesThePlayersOwnRecordOnEitherSide() {
        val over = buildProps(nflPlayer(hits = 7))
        assertEquals(listOf("Love Over 239.5 pass yards"), over.map { it.title })
        assertEquals(-115, over[0].price)
        assertEquals("gb-det", over[0].gameId)
        assertEquals("GB", over[0].prop?.team?.abbr)
        assertEquals(listOf(Reason("7/10 over", "261 avg"), Reason("Last 5", "274 avg")), over[0].reasons)
        val under = buildProps(nflPlayer(hits = 2))
        assertEquals(Side.UNDER, under[0].side)
        assertEquals(-105, under[0].price)
        assertEquals(Reason("8/10 under", "261 avg"), under[0].reasons.first())
    }

    @Test fun unanimousLeanRequiresFourRealVotes() {
        val market = "player_pass_yds"
        val page = NFLPropPlayerPage(
            playerId = "00-1", season = 2026, week = 16, playerName = "Jordan Love",
            markets = listOf(NFLPropPageMarket(market, "Pass yards", 200.0, -110, -110, "posted")),
            projection = mapOf(market to NFLPropProjection.Point(230.0, "ready", "test")),
        )
        val cards = Json.parseToJsonElement(
            """{"matchup":{"vs_position":{"pass_yds_actual":225,"pass_yds_league":201}},
            "throw_depth":{"by":{"deep":{"attempts":9,"def_yards_per_attempt":11,"def_yards_per_attempt_league":10}}}}""",
        )
        val baseline = Json.parseToJsonElement("""{"pass_yds":225}""")
        assertEquals(NflBoardSide(market, true, false, 4), NflBoardLean.best(page, baseline, cards))
        assertNull(NflBoardLean.best(page, null, cards))
        assertNull(NflBoardLean.best(page, Json.parseToJsonElement("""{"pass_yds":170}"""), cards))
    }

    @Test fun spotlightTakesPrecedenceOverTheOppositeTrendOnTheSameMarket() {
        val player = nflPlayer(hits = 8).copy(boardSide = NflBoardSide("player_pass_yds", false, true, 4))
        val row = buildProps(player).single()
        assertEquals(Side.UNDER, row.side)
        assertEquals(-105, row.price)
        assertEquals(Reason("Spotlight pick", "4 factors for it"), row.reasons.first())
        assertTrue(row.prop?.hasSignal == true)
        assertTrue(HomeFeedBuilder(propInput(listOf(player))).propSlate().hasSignals)
        assertTrue(buildProps(player, allowed = false).isEmpty())
    }

    @Test fun propsNeedALeanEnoughGamesAndAccess() {
        assertTrue(buildProps(nflPlayer(hits = 5)).isEmpty())
        assertTrue(buildProps(nflPlayer(hits = 4, games = 4)).isEmpty())
        assertTrue(buildProps(nflPlayer(hits = 9), allowed = false).isEmpty())
        assertTrue(buildProps(nflPlayer(hits = 9), games = listOf(nflGame(kickoff = "2026-12-22T12:00:00Z"))).isEmpty())
    }

    @Test fun propsFindTheirGameWhenTheFeedsDisagree() {
        // Full name against a code, no date on the row, and home and away swapped.
        assertEquals("gb-det", buildProps(nflPlayer(team = "Green Bay Packers", opponent = "Lions", gameDate = "", kickoff = null)).first().gameId)
        assertEquals("gb-det", buildProps(nflPlayer(team = "DET", opponent = "GB")).first().gameId)
        // A date one day off still belongs to the only game between these teams.
        assertEquals("gb-det", buildProps(nflPlayer(gameDate = "2026-12-24", kickoff = null)).first().gameId)
        assertEquals(HomeFeedBuilder.code("GSW", Sport.nba), HomeFeedBuilder.code("GS", Sport.nba))
    }

    @Test fun aPropWithoutAGameIsCountedAndNeverListed() {
        val slates = listOf(
            emptyList(), listOf(nflGame("chi-min", away = "Chicago Bears", home = "Minnesota Vikings")), listOf(nflGame(kickoff = "2027-01-04T01:00:00Z")),
        )
        for (games in slates) {
            val builder = HomeFeedBuilder(propInput(listOf(nflPlayer()), games))
            assertTrue(builder.build().isEmpty())
            assertTrue(builder.propBoard(null, signalsOnly = false).isEmpty())
            assertEquals(mapOf(Sport.nfl to 1), builder.propSlate().unmatched)
            assertTrue(builder.propSlate().markets.isEmpty())
        }
    }

    private fun nbaProp(player: String, id: String, market: String, hits: Int, away: String = "BOS", home: String = "MIA", flags: List<String> = emptyList()) =
        NbaSlateProp(
            gameDate = "2026-12-22", athleteId = id, playerName = player, market = market, marketLabel = if (market == "player_points") "Points" else "Assists",
            line = 26.5, l10Avg = 29.4, awayAbbr = away, homeAbbr = home, overPrice = -105.0, underPrice = -115.0,
            recentGames = JsonArray(List(10) { JsonObject(mapOf("date" to JsonPrimitive("2026-12-${10 + it}"), "value" to JsonPrimitive(if (it < hits) 30 else 20))) }),
            flags = JsonArray(flags.map(::JsonPrimitive)),
        )

    @Test fun basketballPropsJoinTheirGameAcrossTeamCodes() {
        val warriors = nba(id = 2, away = "Golden State Warriors", home = "New York Knicks", homeSpread = null, fair = null, total = null, fairTotal = null)
            .copy(awayAbbr = "GSW", homeAbbr = "NYK")
        val builder = HomeFeedBuilder(
            HomeFeedBuilder.Input(
                games = GamesStore.SportFeed(nba = listOf(nba(fair = null, fairTotal = null), warriors)), now = now,
                nbaProps = listOf(
                    nbaProp("Jalen Brunson", "7", "player_points", hits = 8, away = "GS", home = "NY").copy(team = "NY", headshotUrl = "portrait"),
                    nbaProp("Jalen Brunson", "7", "player_assists", hits = 5, away = "GS", home = "NY"),
                    nbaProp("Jayson Tatum", "8", "player_points", hits = 5, flags = listOf("nba_player_ref_over")),
                    nbaProp("Nobody Listed", "9", "player_points", hits = 9, away = "UTA", home = "POR"),
                ),
            ),
        )
        val picks = builder.build()
        assertEquals(setOf("Brunson Over 26.5 points", "Tatum Over 26.5 points"), picks.map { it.title }.toSet())
        val brunson = picks.first { it.prop?.playerId == "7" }
        assertEquals("2", brunson.gameId)
        assertEquals("NYK", brunson.prop?.team?.abbr)
        assertEquals("portrait", brunson.prop?.headshotUrl)
        assertEquals(-105, brunson.price)
        assertEquals(Reason("8/10 over", "29.4 avg"), brunson.reasons.first())
        assertEquals(true, picks.first { it.prop?.playerId == "8" }.prop?.hasSignal)
        assertEquals(listOf("Brunson 26.5 assists"), builder.propBoard("player_assists", signalsOnly = false).map { it.title })
        assertEquals(mapOf(Sport.nba to 1), builder.propSlate().unmatched)
        assertEquals("player_assists", builder.player("2026-12-22|7|player_assists")?.market)
    }

    @Test fun baseballPropsJoinByGameIdOrTeamsAndSkipAnUnclearDoubleheader() {
        fun game(pk: Int, time: String) = MLBGame(
            id = "$pk", gamePk = pk, officialDate = "2026-12-22", gameTimeEt = time, awayTeamName = "New York Yankees", homeTeamName = "Boston Red Sox",
        ).apply { awayAbbr = "NYY"; homeAbbr = "BOS" }
        fun row(id: Int, name: String, market: String, hits: Int) = MLBPlayerPropRow.of(
            playerId = id, playerName = name, isPitcher = false, market = market, gameIsDay = false, oppArchetypeToday = null, lines = listOf(MLBPlayerPropLineEntry(1.5, -120, 100)),
            games = List(10) { MLBPlayerPropGameEntry(v = if (it < hits) 2.0 else 0.0) },
        )
        val starter = MLBPropStarter(1, "Cole", "", "R", null)
        fun matchup(pk: Int, time: String?) = MLBPropMatchup(
            gamePk = pk, officialDate = "2026-12-22", gameTimeEt = time, awayTeamName = "New York Yankees", homeTeamName = "Boston Red Sox", awayAbbr = "NYY",
            homeAbbr = "BOS", awayLogoUrl = null, homeLogoUrl = null, awayStarter = starter, homeStarter = starter, awayLineup = emptyList(), homeLineup = emptyList(),
            props = listOf(row(9, "Aaron Judge", "batter_total_bases", 8), row(9, "Aaron Judge", "batter_home_runs", 1), row(5, "Rafael Devers", "batter_total_bases", 5)),
        )
        fun builder(games: List<MLBGame>, matchup: MLBPropMatchup) =
            HomeFeedBuilder(HomeFeedBuilder.Input(games = GamesStore.SportFeed(mlb = games), mlbProps = listOf(matchup), now = now))
        val early = "2026-12-22T18:00:00Z"
        val late = "2026-12-22T23:00:00Z"
        val direct = builder(listOf(game(100, early), game(101, late)), matchup(101, late))
        assertEquals(listOf("Judge Over 1.5 total bases"), direct.build().map { it.title })
        assertEquals("101", direct.build().first().gameId)
        assertNull(direct.build().first().prop?.team)
        assertTrue(direct.build().first().prop?.headshotUrl.orEmpty().contains("people/9/"))
        assertEquals(listOf("Rafael Devers"), direct.propBoard(null, signalsOnly = false).filter { it.side == Side.UNDECIDED }.mapNotNull { it.prop?.playerName })
        assertEquals(listOf("batter_total_bases"), direct.propSlate().markets.map { it.key }, "Home runs are not a posted market")
        // The prop feed's game id is unknown, but the teams and start are not.
        assertEquals("101", builder(listOf(game(100, early), game(101, late)), matchup(555, late)).build().first().gameId)
        assertTrue(builder(listOf(game(100, early), game(101, early)), matchup(555, null)).build().isEmpty())
    }

    // Browsing every prop on Home

    private fun emptyStore() = HomeFeedStore({ emptyList() }, { emptyList<NbaSlateProp>() to emptyMap() })

    private fun propStore() = emptyStore().apply {
        rebuild(
            propInput(
                listOf(
                    nflPlayer(hits = 8),
                    nflPlayer("Jared Goff", "00-2", "DET", "GB", markets = listOf(market(hits = 5, flags = listOf("P1")), market("player_anytime_td", hits = 2))),
                    nflPlayer("Josh Jacobs", "00-3", markets = listOf(market("player_anytime_td", hits = 9))),
                ),
            ),
        )
    }

    private fun HomeFeedStore.players() = (visible + otherProps).mapNotNull { it.prop?.playerName }

    @Test fun propsFilterListsEveryPostedPlayer() {
        val store = propStore()
        assertEquals(listOf("Love Over 239.5 pass yards"), store.visible.map { it.title })
        assertTrue(store.otherProps.isEmpty(), "For you stays on picks")
        store.filter = store.filter.toggled(HomePick.Kind.PROP)
        assertEquals(listOf("Love Over 239.5 pass yards"), store.visible.map { it.title })
        assertEquals(listOf("Goff 239.5 pass yards", "Jacobs anytime td"), store.otherProps.map { it.title })
        val goff = store.otherProps[0]
        assertEquals(Side.UNDECIDED, goff.side)
        assertNull(goff.price, "A line with no side has two prices, so neither is shown")
        assertEquals(Reason("5/10 over", "261 avg"), goff.reasons.first())
        assertEquals(-115, store.otherProps[1].price)
        assertEquals(listOf(Reason("9/10", "scored a touchdown")), store.otherProps[1].reasons)
        assertEquals(setOf("nfl|gb-det"), store.visibleGameKeys)
    }

    @Test fun marketSignalAndSearchFiltersReachTheWholeBoard() {
        val store = propStore()
        assertEquals(listOf("player_anytime_td", "player_pass_yds"), store.propSlate.markets.map { it.key })
        store.filter = HomeFeedFilter().toggled(HomeFeedFilter.MarketFilter.Prop("player_anytime_td"))
        assertEquals(HomePick.Kind.PROP, store.filter.kind)
        assertEquals(listOf("Jared Goff", "Josh Jacobs"), store.players())
        store.filter = HomeFeedFilter(kind = HomePick.Kind.PROP, signalsOnly = true)
        assertEquals(listOf("Jared Goff"), store.players())
        assertFalse(store.filter.toggled(HomePick.Kind.GAME).signalsOnly, "Signals belongs to props")
        store.filter = HomeFeedFilter(query = "goff")
        assertEquals(listOf("Jared Goff"), store.players(), "Search finds players without a pick")
        store.filter = store.filter.copy(minimumAgents = 1)
        assertTrue(store.otherProps.isEmpty())
    }

    // Links to props

    @Test fun propsLinkSelectsPropsInPicksAndKeepsTheLeague() {
        val store = propStore()
        store.mode = HomeFeedStore.Mode.MATCHUPS
        store.filter = HomeFeedFilter(sport = Sport.nfl, minimumAgents = 2)
        store.open(HomePropsLink())
        assertEquals(HomeFeedStore.Mode.PICKS, store.mode)
        assertEquals(HomeFeedFilter(kind = HomePick.Kind.PROP, sport = Sport.nfl), store.filter)
        store.filter = HomeFeedFilter(sport = Sport.cfb)
        store.open(HomePropsLink())
        assertNull(store.filter.sport, "College football has no player props")
        store.open(HomePropsLink.of(sport = " NFL", player = "Goff", market = "player_pass_yds"))
        assertEquals(listOf("Goff 239.5 pass yards"), (store.visible + store.otherProps).map { it.title })
    }

    @Test fun propIdWaitsForTheSlateAndYieldsToTheUser() {
        val input = propInput(listOf(nflPlayer(), nflPlayer("Jared Goff", "00-2", "DET", "GB", hits = 5)))
        val passing = HomeFeedFilter.MarketFilter.Prop("player_pass_yds")
        val store = emptyStore()
        store.open(HomePropsLink(market = "player_pass_yds"))
        assertEquals(passing, store.filter.market, "The market waits for the slate")
        store.open(HomePropsLink(propId = "00-2:player_pass_yds"))
        store.rebuild(input)
        assertEquals(listOf("Jared Goff"), store.players())
        assertEquals(passing, store.filter.market)
        assertEquals("Jared Goff", store.linkedProp?.prop?.playerName)
        store.clearPropLink()
        store.rebuild(input)
        assertNull(store.linkedProp, "Closing the page must not open it again")

        val moved = emptyStore()
        moved.open(HomePropsLink(propId = "00-2:player_pass_yds"))
        moved.filter = moved.filter.copy(query = "love")
        moved.rebuild(input)
        assertEquals("love", moved.filter.query)
        assertNull(moved.linkedProp)

        store.open(HomePropsLink(propId = "nothing-like-this"))
        assertEquals(HomePick.Kind.PROP, store.filter.kind, "An unknown id still shows props")
    }

    @Test fun widgetLinkOpensOneExactPlayerAfterTheSlateLoads() {
        val input = propInput(listOf(nflPlayer("Jared Goff", "00-2", "DET", "GB", hits = 5)))
        val store = emptyStore()
        store.open(HomePropsLink.of(sport = "nfl", player = "Jared Goff", market = "player_pass_yds"))
        assertNull(store.linkedProp)
        store.rebuild(input)
        assertEquals("00-2", store.linkedProp?.prop?.playerId)
        store.open(HomePropsLink.of(sport = "nfl", player = "Goff", market = "player_pass_yds"))
        assertNull(store.linkedProp, "A partial name stays on the list")
        assertEquals(listOf("Jared Goff"), store.players())
        store.open(HomePropsLink.of(sport = "nfl", player = "Jared Goff", market = "player_pass_yds"))
        store.bindUser("first")
        store.bindUser("second")
        assertNull(store.linkedProp)
    }

    @Test fun linkToTwoPlayersWithOneNameLetsTheUserChoose() {
        val store = emptyStore()
        store.rebuild(propInput(listOf(nflPlayer("Josh Allen", "00-2", hits = 5), nflPlayer("Josh Allen", "00-3", "DET", "GB", hits = 5))))
        store.open(HomePropsLink.of(sport = "nfl", player = "Josh Allen", market = "player_pass_yds"))
        assertNull(store.linkedProp)
        assertEquals(2, store.players().size)
    }

    @Test fun propGameKeepsTheBaseballGameIdAndMatchesFootballByTeams() {
        val baseball = MLBGame(id = "100", gamePk = 100, officialDate = "2026-12-22", gameTimeEt = "2026-12-22T23:00:00Z",
            awayTeamName = "New York Yankees", homeTeamName = "Boston Red Sox").apply { awayAbbr = "NYY"; homeAbbr = "BOS" }
        val store = emptyStore()
        store.rebuild(HomeFeedBuilder.Input(games = GamesStore.SportFeed(nfl = listOf(nflGame()), mlb = listOf(baseball)), now = now))
        fun mlb(id: String) = store.propGame(Sport.mlb, id, "NYY", "BOS", "2026-12-22", "2026-12-22T23:00:00Z")
        assertEquals("mlb|100", mlb("100")?.gameKey)
        assertNull(mlb("101"), "The other half of a doubleheader is not this game")
        assertEquals("nfl|gb-det", store.propGame(Sport.nfl, "g", "GB", "DET", "2026-12-23", "2026-12-24T01:00:00Z")?.gameKey)
    }

    @Test fun propSavedFromItsPlayerPageIsTheFeedsOwnBet() {
        val store = propStore()
        val pick = store.visible.first { it.prop?.playerName == "Jordan Love" }
        val saved = SavedPick.playerProp(
            Sport.nfl, "g", "", "2026-12-23", null, "Jordan Love", "player_pass_yds", "Pass Yards", Side.OVER, 239.5, -120,
            store.propGame(Sport.nfl, "g", "GB", "DET", "2026-12-23", "2026-12-24T01:00:00Z"),
        )
        assertEquals(SavedPick.from(pick, null).id, saved?.id)
        assertEquals(pick.startsAt?.toEpochMilli(), saved?.start)
        val route = PlayerPropRoute.of(pick)
        assertEquals("00-1", route?.playerId)
        assertEquals(239.5, route?.line)
    }

    private fun row(id: String, game: String, agents: Int = 0, strength: Double = 0.5, hours: Long = 10): HomePick {
        val start = now.plus(Duration.ofHours(hours))
        return HomePick(
            id = id, sport = Sport.nba, gameId = game, away = Team("Denver Nuggets", "DEN"), home = Team("Los Angeles Lakers", "LAL"),
            market = Market.SPREAD, side = Side.AWAY, line = 1.0, title = id, price = null, startsAt = start, dateKey = HomeFeedFormat.dateKey(start),
            timeLabel = "", strength = strength, reasons = emptyList(), agents = List(agents) { HomePick.AgentRef("$it", "Agent $it", "", 0) },
        )
    }

    @Test fun forYouRanksAgentsThenEdgeThenStart() {
        val rows = listOf(
            row("later", "1", hours = 40), row("soon", "2", hours = 3), row("agent", "3", agents = 2), row("edge", "4", strength = 1.0),
        )
        assertEquals(listOf("agent", "edge", "soon", "later"), HomeFeedRanking.sorted(rows, HomeFeedFilter.Sort.FOR_YOU, now).map { it.id })
        assertEquals("soon", HomeFeedRanking.sorted(rows, HomeFeedFilter.Sort.STARTING_SOON, now).first().id)
        assertEquals("agent", HomeFeedRanking.sorted(rows, HomeFeedFilter.Sort.MOST_AGENTS, now).first().id)
    }

    @Test fun repeatedGameIsMovedDownNotHidden() {
        val rows = listOf(row("a1", "a", strength = 0.9), row("a2", "a", strength = 0.85), row("b1", "b", strength = 0.7))
        assertEquals(listOf("a1", "b1", "a2"), HomeFeedRanking.sorted(rows, HomeFeedFilter.Sort.FOR_YOU, now).map { it.id })
    }

    @Test fun filtersCombineAndSearchFoldsAccents() {
        val store = emptyStore()
        val runner = nflPlayer("Jared Goff", "00-2", "DET", "GB", markets = listOf(market("player_rush_yds", hits = 9)))
        val input = HomeFeedBuilder.Input(
            games = GamesStore.SportFeed(nfl = listOf(nflGame()), nba = listOf(nba(), nba(id = 2, away = "Denver Nuggets", home = "Phoenix Suns"))),
            nflPropPlayers = listOf(nflPlayer(hits = 8), runner), now = now,
        )
        val passing = HomeFeedFilter.MarketFilter.Prop("player_pass_yds")
        store.rebuild(input)
        assertEquals(4, store.visible.size)
        assertEquals(listOf(Sport.nfl, Sport.nba), store.sports)
        store.filter = HomeFeedFilter(kind = HomePick.Kind.PROP, market = passing)
        assertEquals(listOf("Love Over 239.5 pass yards"), store.visible.map { it.title })
        store.filter = HomeFeedFilter(query = "  NÚGGETS ")
        assertEquals(listOf("2"), store.visible.map { it.gameId })
        assertEquals(setOf("nba|2"), store.visibleGameKeys)
        store.filter = HomeFeedFilter(market = passing)
        store.rebuild(input.copy(nflPropPlayers = listOf(runner)))
        assertNull(store.filter.market, "A filter whose pill is gone must not stay on")
    }

    // App open and activity

    private class Calls(vararg replies: Any) {
        val log = mutableListOf<Boolean>()
        private val queue = ArrayDeque(replies.toList())

        @Suppress("UNCHECKED_CAST")
        fun next(statusOnly: Boolean): List<String> {
            log += statusOnly
            return when (val reply = queue.removeFirstOrNull()) {
                null -> emptyList()
                is Throwable -> throw reply
                else -> reply as List<String>
            }
        }
    }

    @Test fun openIsSentOnceThenOnlyStatusIsRead() = runBlocking {
        val calls = Calls(listOf("A", "B"), listOf("b"), emptyList<String>(), emptyList<String>())
        val store = AgentActivityStore(calls::next) {}
        store.appOpened("u", now)
        store.appOpened("u", now)
        assertEquals(listOf(false, true, true, true), calls.log)
        assertFalse(store.isActive)
        assertEquals(2, store.finishedRuns)
    }

    @Test fun nextEasternDayOpensAgainAndSignedOutSendsNothing() = runBlocking {
        val calls = Calls()
        val store = AgentActivityStore(calls::next) {}
        store.appOpened(null, now)
        store.appOpened("u", now)
        store.appOpened("u", now.plus(Duration.ofDays(1)))
        assertEquals(listOf(false, false), calls.log)
    }

    @Test fun failureIsQuiet() = runBlocking {
        val calls = Calls(IllegalStateException("404"), listOf("a"), IllegalStateException("offline"))
        val store = AgentActivityStore(calls::next) {}
        store.appOpened("u", now)
        assertFalse(store.isActive)
        store.appOpened("u", now)
        assertFalse(store.isActive, "A lost status read must not leave the bubble on")
    }

    @Test fun followedRunLightsTheBubble() {
        val store = AgentActivityStore({ emptyList() }) {}
        store.setFollowing(true, "A")
        assertEquals(setOf("a"), store.activeIds)
        store.setFollowing(false, "a")
        assertFalse(store.isActive)
        assertEquals(1, store.finishedRuns)
    }
}
