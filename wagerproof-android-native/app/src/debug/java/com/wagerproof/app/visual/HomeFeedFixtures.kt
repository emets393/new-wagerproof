package com.wagerproof.app.visual

import com.wagerproof.app.AppGraph
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.models.NBAGame
import com.wagerproof.core.models.NFLPrediction
import com.wagerproof.core.models.NFLPropMarket
import com.wagerproof.core.models.NFLPropPlayer
import com.wagerproof.core.models.NFLPropRecentGame
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import java.time.Instant
import java.time.temporal.ChronoUnit

/**
 * The Home fixture slate, the same rows as iOS `HomeFeedFixtures`. Debug source
 * set only; shipped builds contain no fixture rows. Games start a few hours from
 * now so the started-game rule does not empty the feed.
 */
internal object HomeFeedFixtures {
    fun seed(graph: AppGraph, scenario: VisualScenario) {
        graph.homeFeed.isFixture = true
        when {
            scenario.slug == "home-failed" -> graph.games.debugSet(sport = GamesStore.Sport.nfl, state = LoadState.Failed("Failed to fetch games"))
            scenario.state == VisualState.Loading -> graph.games.debugSet(sport = GamesStore.Sport.nfl, state = LoadState.Loading)
            scenario.state == VisualState.Empty -> graph.games.debugSet(sport = GamesStore.Sport.nfl)
            else -> seedLoaded(graph, isThinking = scenario.slug == "home-thinking", arrival = scenario.slug == "home-arrival")
        }
    }

    private fun seedLoaded(graph: AppGraph, isThinking: Boolean, arrival: Boolean) {
        graph.games.debugSet(
            nfl = listOf(
                nfl("sf-lar", "San Francisco 49ers", "Los Angeles Rams", 30, -2.5, -5.0, 46.5, 45.8, 125, -145),
                nfl("kc-buf", "Kansas City Chiefs", "Buffalo Bills", 5, -1.5, -1.0, 47.5, 51.2, 105, -125),
            ),
            nba = listOf(
                nba(1, "Boston Celtics", "BOS", "Miami Heat", "MIA", 4, 3.5, if (arrival) 10.5 else 7.0, 218.5, 219.0, -165, 140, 0.38),
                nba(2, "New York Knicks", "NYK", "Cleveland Cavaliers", "CLE", 5, -2.5, -1.5, 221.0, 222.0, 125, -145, 0.47),
                nba(4, "Phoenix Suns", "PHX", "Dallas Mavericks", "DAL", 10, 2.5, 7.0, 225.0, 231.0, -140, 125, 0.41),
                nba(5, "Chicago Bulls", "CHI", "Indiana Pacers", "IND", 11, -3.0, -6.0, 221.0, 215.0, 140, -165, 0.62),
                nba(3, "Denver Nuggets", "DEN", "Los Angeles Lakers", "LAL", 8, 1.5, 2.0, 229.5, 224.0, -120, 100, 0.48),
            ),
            sport = GamesStore.Sport.nfl,
        )
        graph.props.debugSetNflPlayers(
            listOf(
                player("Josh Allen", "3918298", "BUF", "KC", true, "player_pass_yds", 262.5, listOf(280, 274, 301, 256, 290, 342, 280, 248, 268, 285), 282.4),
                player("Travis Kelce", "15847", "KC", "BUF", false, "player_reception_yds", 58.5, listOf(41, 38, 62, 29, 50, 44, 71, 33, 48, 39), 45.5),
                // No lean either way: listed only while browsing props.
                player("Patrick Mahomes", "3139477", "KC", "BUF", false, "player_pass_yds", 271.5, listOf(291, 246, 331, 262, 210, 305, 286, 254, 269, 269), 272.3, listOf("P1")),
                player("James Cook", "4379399", "BUF", "KC", true, "player_rush_yds", 71.5, listOf(88, 62, 74, 51, 90, 66, 103, 58, 79, 70), 74.1),
                // His game is not on this slate, so he must be counted and not listed.
                player("Jordan Love", "4036378", "GB", "DET", false, "player_pass_yds", 239.5, listOf(260, 281, 244, 250, 301, 255, 230, 262, 247, 270), 260.0),
            ),
        )
        graph.agents.debugSet(VisualFixtures.agents.take(4))
        graph.homeFeed.debugSet(
            listOf(
                // Four agreements exercise the three visible faces and overflow count.
                pick("visual-a1", AgentSport.NBA, "1", "spread", "Boston Celtics -3.5", "-110"),
                pick("visual-a2", AgentSport.NBA, "1", "spread", "Celtics -3.5", "-110"),
                pick("visual-a3", AgentSport.NBA, "1", "spread", "Celtics -3.5", "-110"),
                pick("visual-a4", AgentSport.NBA, "1", "spread", "Boston Celtics -3.5", "-110"),
                pick("visual-a3", AgentSport.NBA, "2", "moneyline", "New York Knicks ML", "+125"),
                pick("visual-a4", AgentSport.NFL, "kc-buf", "spread", "Buffalo Bills -1.5", "-112"),
            ),
        )
        if (isThinking) graph.agentActivity.setFollowing(true, "visual-a1")
    }

    private fun inHours(hours: Long): String = Instant.now().plus(hours, ChronoUnit.HOURS).truncatedTo(ChronoUnit.SECONDS).toString()

    private fun pick(agent: String, sport: AgentSport, game: String, type: String, selection: String, odds: String) =
        AgentPick(
            id = "$agent-$selection", avatarId = agent, gameId = game, sport = sport,
            gameDate = HomeFeedFormat.dateKey(Instant.now().plus(if (game == "1") 4 else 5, ChronoUnit.HOURS)),
            matchup = when (game) {
                "1" -> "Boston Celtics @ Miami Heat"
                "2" -> "New York Knicks @ Cleveland Cavaliers"
                else -> "Kansas City Chiefs @ Buffalo Bills"
            },
            betType = type, pickSelection = selection, odds = odds, confidence = 4,
            createdAt = inHours(-1), reasoningText = when (game) {
                "1" -> "The model makes Boston a seven-point favorite."
                "2" -> "The Knicks are getting plus money in a close matchup."
                else -> "The Bills have the home advantage."
            },
        )

    private fun nfl(
        id: String, away: String, home: String, hours: Long, spread: Double, fair: Double, total: Double, fairTotal: Double, awayMl: Int, homeMl: Int,
    ) = NFLPrediction(
        idRaw = id, awayTeamRaw = away, homeTeamRaw = home, homeMl = homeMl, awayMl = awayMl, homeSpread = spread, awaySpread = -spread, overLine = total,
        gameDateRaw = inHours(hours), gameTimeRaw = inHours(hours), trainingKeyRaw = id, predTotal = fairTotal, fgPredSpread = fair,
    )

    private fun nba(
        id: Int, away: String, awayAbbr: String, home: String, homeAbbr: String, hours: Long,
        spread: Double, fair: Double, total: Double, fairTotal: Double, awayMl: Int, homeMl: Int, homeProb: Double,
    ) = NBAGame(
        id = "$id", gameId = id, awayTeam = away, homeTeam = home, awayAbbr = awayAbbr, homeAbbr = homeAbbr, homeMl = homeMl, awayMl = awayMl,
        homeSpread = spread, awaySpread = -spread, overLine = total, gameDate = inHours(hours), gameTime = inHours(hours), trainingKey = "$id", uniqueId = "$id",
        homeAtsPct = 0.42, awayAtsPct = 0.61, homeOverPct = 0.44, awayOverPct = 0.39, homeAwayMlProb = homeProb, modelFairHomeSpread = fair, modelFairTotal = fairTotal,
    )

    private fun player(
        name: String, id: String, team: String, opponent: String, isHome: Boolean, market: String, line: Double, log: List<Int>, average: Double,
        flags: List<String> = emptyList(),
    ) = NFLPropPlayer(
        playerName = name, playerId = id, headshotUrl = null, team = team, opponent = opponent, isHome = isHome, position = null, gameId = "kc-buf",
        eventId = null, gameDate = HomeFeedFormat.dateKey(Instant.parse(inHours(5))), slot = null, kickoff = inHours(5), week = 16, reportStatus = null,
        practiceStatus = null,
        markets = listOf(
            NFLPropMarket(
                market = market, closeLine = line, openLine = null, lineDelta = null, lineRange = null, overPrice = -110, underPrice = -115, nBooks = 4,
                closeYesProb = null, openYesProb = null, lastGame = log.last().toDouble(), l3Avg = null, l5Avg = log.takeLast(5).average(), l10Avg = average,
                sznAvg = average, sznMax = log.max().toDouble(), sznMin = log.min().toDouble(), overRateL5 = null, overRateL10 = null, defMatchupIdx = null,
                flags = flags, recentGames = log.mapIndexed { week, value -> NFLPropRecentGame(opp = "NYJ", week = week + 1, actual = value.toDouble()) },
            ),
        ),
    )
}
