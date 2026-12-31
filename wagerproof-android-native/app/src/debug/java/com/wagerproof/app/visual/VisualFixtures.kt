package com.wagerproof.app.visual

import com.wagerproof.app.features.props.NFLPlayerPropSelection
import com.wagerproof.app.features.props.NFLPropFeed
import com.wagerproof.app.features.props.PropsFixtures
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentLeaderboardEntry
import com.wagerproof.core.models.AgentPerformance
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.models.AgentWithPerformance
import com.wagerproof.core.models.CFBPrediction
import com.wagerproof.core.models.MLBGame
import com.wagerproof.core.models.NBAGame
import com.wagerproof.core.models.NCAABGame
import com.wagerproof.core.models.NFLPrediction
import com.wagerproof.core.models.TopAgentPickFeedRow
import com.wagerproof.core.models.serialization.WagerproofJson
import com.wagerproof.core.services.AgentDay
import com.wagerproof.core.services.AgentForm
import kotlinx.serialization.decodeFromString

/** Frozen offline fixtures; dates intentionally stay in a future season. */
internal object VisualFixtures {
    // Same first five identities as the iOS screenshot harness, plus an ungraded
    // record and two new agents to exercise each of the eight silhouette variants.
    val agents = listOf(
        agent("visual-a1", "Line Hawk", "#3B82F6", "NFL NBA MLB CFB", 24, 16, 2, 12.4, streak = 5),
        agent("visual-a2", "Sharp Edge", "#EF4444", "MLB", 11, 14, 0, -3.2, streak = -2, generated = java.time.Instant.now().toString()),
        agent("visual-a3", "Model Maven", "#8B5CF6", "NBA NCAAB", 18, 12, 1, 5.1, streak = 3),
        agent("visual-a4", "Value Hunter", "#10B981", "NFL CFB NBA NCAAB MLB", 4, 4, 0, 0.4, streak = 1, active = false),
        agent("visual-a5", "Trend Spotter", "#F97316", "NFL CFB MLB", 33, 21, 2, 8.7, streak = 4),
        agent("visual-a6", "Pocket Passer", "#17BECC", "NFL", generated = "2026-10-16T12:00:00Z"),
        agent("visual-a7", "Extra Innings", "#F2A51A", "MLB"),
        agent("visual-a8", "Fourth Quarter", "#ED63AD", "NBA"),
    )

    private fun agent(
        id: String, name: String, color: String, sports: String,
        wins: Int = 0, losses: Int = 0, pushes: Int = 0, units: Double = 0.0,
        streak: Int = 0, active: Boolean = true, generated: String? = null,
    ): AgentWithPerformance {
        val agent = Agent(
            id = id, userId = "visual-owner", name = name,
            avatarColor = color, preferredSports = sports.split(' ').map { AgentSport.valueOf(it) },
            createdAt = "2026-10-0${id.last()}T10:00:00Z",
            lastGeneratedAt = generated, isActive = active,
        )
        val performance = if (wins + losses > 0) AgentPerformance(
            avatarId = id, totalPicks = wins + losses + pushes, wins = wins,
            losses = losses, pushes = pushes, netUnits = units, currentStreak = streak,
        ) else null
        return AgentWithPerformance(agent, performance)
    }

    /** Flat −110 ledgers, so the roster's letters come from the same math as a real record. */
    fun seedGrades() = agents.forEach { (agent, record) ->
        if (record == null) return@forEach
        val day = java.time.LocalDate.now()
        com.wagerproof.core.stores.AgentGradeStore.shared.debugSet(agent.id, List(record.wins + record.losses) { index ->
            val lost = (index + 1) * record.losses / (record.wins + record.losses) > index * record.losses / (record.wins + record.losses)
            com.wagerproof.core.models.AgentGradeTicket.pick(
                if (lost) com.wagerproof.core.models.AgentPick.PickResultStatus.LOST else com.wagerproof.core.models.AgentPick.PickResultStatus.WON,
                1.0, "-110", day.minusDays(index + 1L).toString(),
            )
        } + List(record.pushes) {
            // A ledger that is short of the record reads as incomplete history.
            com.wagerproof.core.models.AgentGradeTicket.pick(
                com.wagerproof.core.models.AgentPick.PickResultStatus.PUSH, 1.0, "-110", day.minusDays(it + 1L).toString(),
            )
        })
    }

    // Deliberately include winning, losing, tied and ungraded weeks.
    val forms = mapOf(
        "visual-a1" to listOf(1, 2, -1, 0, 2, -1, 3),
        "visual-a2" to listOf(1, -2, 1, -2, 1, -1, -2),
        "visual-a3" to listOf(1, 1, -2, 3, -1, -1, -1),
        "visual-a4" to listOf(1, -1, 1, 0, 1, -1, 1),
        "visual-a5" to listOf(1, -1, 2, 2, -1, 1, 2),
    ).mapValues { (_, deltas) ->
        AgentForm(deltas.map { AgentDay(wins = maxOf(it, 0), losses = maxOf(-it, 0)) })
    }

    val leaderboard = agents.mapNotNull { (agent, performance) ->
        performance?.let { p ->
            AgentLeaderboardEntry(
                avatarId = agent.id, name = agent.name, avatarColor = agent.avatarColor,
                userId = agent.userId, preferredSports = agent.preferredSports,
                totalPicks = p.totalPicks, wins = p.wins, losses = p.losses, pushes = p.pushes,
                netUnits = p.netUnits, winRate = p.wins.toDouble() / (p.wins + p.losses),
            )
        }
    }.sortedByDescending { it.winRate }

    val topPicks = leaderboard.take(2).flatMapIndexed { index, entry ->
        val pick = TopAgentPickFeedRow(
            id = "pick-$index", avatarId = entry.id, gameId = "visual-nfl",
            matchup = "Buffalo Bills @ Kansas City Chiefs", gameDate = "2027-10-17",
            betType = "spread", pickSelection = "Bills +2.5", odds = "-110",
            createdAt = "2027-10-16T10:00:00Z", agentName = entry.name,
            agentAvatarColor = entry.avatarColor, agentRank = index + 1,
            agentWins = entry.wins, agentLosses = entry.losses, agentPushes = entry.pushes,
            agentNetUnits = entry.netUnits,
            archivedPersonality = agents.first { it.id == entry.id }.agent.personalityParams,
        )
        listOf(
            pick,
            pick.copy(
                id = "total-$index", gameId = "visual-nba", sport = AgentSport.NBA,
                matchup = "Boston Celtics @ Los Angeles Lakers", gameDate = "2027-02-14",
                betType = "total", pickSelection = "Over 224.5", confidence = 4,
            ),
            pick.copy(
                id = "ml-$index", gameId = "visual-mlb", sport = AgentSport.MLB,
                matchup = "New York Yankees @ Boston Red Sox", gameDate = "2027-06-12",
                betType = "moneyline", pickSelection = "Yankees ML", odds = "-125",
            ),
        )
    }

    /** The two open tickets the iOS roster fixture shows under Line Hawk. */
    val rosterPicks: List<com.wagerproof.core.models.AgentPick>
        get() {
            val today = com.wagerproof.core.stores.homefeed.HomeFeedFormat.dateKey(java.time.Instant.now())
            fun pick(id: String, sport: AgentSport, matchup: String, type: String, selection: String, odds: String, units: Double, factors: List<String>) =
                com.wagerproof.core.models.AgentPick(
                    id = id, avatarId = "visual-a1", gameId = id, sport = sport, matchup = matchup, gameDate = today, betType = type,
                    pickSelection = selection, odds = odds, units = units, confidence = 4, reasoningText = "", keyFactors = factors,
                    createdAt = java.time.Instant.now().toString(),
                )
            return listOf(
                pick("p0", AgentSport.NBA, "Boston Celtics @ Miami Heat", "spread", "Celtics -3.5", "-110", 1.5,
                    listOf("Model spread edge: 1.8 points", "Boston covered 7 of its last 10 games", "Fair spread: Boston −5.3")),
                pick("p1", AgentSport.NFL, "Buffalo Bills @ Kansas City Chiefs", "total", "Over 47.5", "-105", 1.0,
                    listOf("Model total: 50.2 vs 47.5 market", "The over hit in 7 of 10 meetings")),
            )
        }

    val nfl: NFLPrediction = WagerproofJson.decodeFromString(
        """{
          "id":"visual-nfl","game_id":"visual-nfl","away_team":"Buffalo Bills","home_team":"Kansas City Chiefs",
          "away_ab":"BUF","home_ab":"KC","gameday":"2027-10-17","kickoff":"2027-10-17T20:25:00Z",
          "game_date":"2027-10-17","game_time":"4:25 PM","unique_id":"visual-nfl","training_key":"visual-nfl",
          "away_ml":115,"home_ml":-135,"away_spread":2.5,"home_spread":-2.5,"over_line":49.5,
          "fg_spread_close":-2.5,"fg_total_close":49.5,"fg_ml_home_close":-135,"fg_ml_away_close":115,
          "home_away_ml_prob":0.61,"home_away_spread_cover_prob":0.66,"ou_result_prob":0.58,
          "fg_pred_margin":4.6,"away_spread_bets":"62%","home_spread_bets":"38%",
          "away_spread_handle":"29%","home_spread_handle":"71%",
          "pred_total":51.8,"run_id":"visual-fixture","season":2027,"week":7
        }""",
    )

    val cfb: CFBPrediction = WagerproofJson.decodeFromString(
        """{
          "id":"visual-cfb","game_id":"visual-cfb","away_team":"Texas","home_team":"Georgia",
          "game_date":"2027-10-16","game_time":"7:30 PM","kickoff":"2027-10-16T23:30:00Z",
          "training_key":"visual-cfb","unique_id":"visual-cfb","away_ml":185,"home_ml":-220,
          "away_spread":5.5,"home_spread":-5.5,"over_line":52.5,"fg_spread_close":-5.5,
          "fg_total_close":52.5,"fg_pred_margin":8.1,"fg_pred_total":55.4,"fg_spread_pick":"HOME",
          "fg_home_cover_prob":0.69,"fg_home_win_prob":0.74,"run_id":"visual-fixture",
          "conviction_tier":"strong","mammoth":false,"flags":[]
        }""",
    )

    val nba = NBAGame(
        id = "visual-nba", gameId = 9001, awayTeam = "Boston Celtics", homeTeam = "Los Angeles Lakers",
        awayAbbr = "BOS", homeAbbr = "LAL", homeMl = -125, awayMl = 108,
        homeSpread = -2.5, awaySpread = 2.5, overLine = 224.5,
        gameDate = "2027-02-14", gameTime = "8:30 PM", trainingKey = "visual-nba", uniqueId = "visual-nba",
        homeAwayMlProb = 0.59, homeAwaySpreadCoverProb = 0.64, ouResultProb = 0.57,
        homeScorePred = 116.8, awayScorePred = 111.9, modelFairHomeSpread = -4.9, modelFairTotal = 228.7,
    )

    val ncaab = NCAABGame(
        id = "visual-ncaab", gameId = 9002, awayTeam = "North Carolina", homeTeam = "Duke",
        homeMl = -180, awayMl = 155, homeSpread = -4.0, awaySpread = 4.0, overLine = 151.5,
        gameDate = "2027-02-15", gameTime = "7:00 PM", trainingKey = "visual-ncaab", uniqueId = "visual-ncaab",
        homeRanking = 3, awayRanking = 8, conferenceGame = true,
        homeAwayMlProb = 0.65, homeAwaySpreadCoverProb = 0.68, ouResultProb = 0.55,
        predHomeMargin = 7.2, predTotalPoints = 154.1, homeScorePred = 80.7, awayScorePred = 73.4,
        modelFairHomeSpread = -7.2, homeTeamAbbrev = "DUKE", awayTeamAbbrev = "UNC",
    )

    val mlb = MLBGame(
        id = "visual-mlb", gamePk = 9003, officialDate = "2027-06-12", gameTimeEt = "7:05 PM",
        awayTeamName = "New York Yankees", homeTeamName = "Boston Red Sox",
        awayTeam = "New York Yankees", homeTeam = "Boston Red Sox",
        awayAbbr = "NYY", homeAbbr = "BOS", awayMl = -130, homeMl = 110,
        awaySpread = -1.5, homeSpread = 1.5, totalLine = 8.5,
        // Same numbers as iOS InsightWidgetFixtures.game.
        mlHomeWinProb = 0.44, mlAwayWinProb = 0.56, homeMlEdgePct = -4.0, awayMlEdgePct = 3.2,
        ouEdge = 4.1, ouDirection = "OVER", ouFairTotal = 9.2,
        f5HomeMl = 120, f5AwayMl = -140, f5FairTotal = 5.1, f5TotalLine = 4.5, f5OuEdge = 5.0, f5HomeWinProb = 0.42, f5AwayWinProb = 0.58,
        homeSpName = "Garrett Crochet", awaySpName = "Gerrit Cole",
        homeSpConfirmed = true, awaySpConfirmed = true,
        temperatureF = 72.0, windSpeedMph = 8.0, sky = "Clear", venueName = "Fenway Park",
    )

    val nflPropSelection: NFLPlayerPropSelection
        get() = NFLPropFeed.items(PropsFixtures.nflBoard).first().selection
}
