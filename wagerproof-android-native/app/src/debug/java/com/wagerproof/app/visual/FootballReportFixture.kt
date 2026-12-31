package com.wagerproof.app.visual

import com.wagerproof.core.models.FootballRecordSplit
import com.wagerproof.core.models.FootballRegressionPayload
import com.wagerproof.core.models.FootballRegressionReport
import com.wagerproof.core.models.FootballSignalDef
import com.wagerproof.core.models.FootballSignalRow
import com.wagerproof.core.models.FootballStoryline
import com.wagerproof.core.models.FootballUpcomingFlag

/** One NFL week for the report scenarios. [signedIn] false drops the splits, as the server does. */
internal fun footballReportFixture(signedIn: Boolean) = FootballRegressionPayload(
    report = FootballRegressionReport(
        sport = "nfl", season = 2026, week = 17,
        narrative = "Week 17 has 16 games. Injuries drive most of the movement, and two unders carry the strongest signals.",
        games = 16, families = mapOf("injuries" to 5, "signals" to 4, "luck" to 2),
        comingSoon = listOf(FootballRegressionReport.ComingSoon("🦓", "Referee crews", "Posted Friday")),
        modelRecord = listOf(
            FootballRegressionReport.ModelRecord("Spread", 118, 96, 6, 12.4),
            FootballRegressionReport.ModelRecord("Total", 104, 108, 3, -9.2),
            FootballRegressionReport.ModelRecord("Team total", 61, 47, 1, 7.8),
        ),
        digestDate = "2026-12-30",
        digest = listOf(
            FootballRegressionReport.DigestEntry(true, "Bills left tackle ruled out"),
            FootballRegressionReport.DigestEntry(false, "Commanders total moved to 41"),
        ),
    ),
    storylines = listOf(
        FootballStoryline(1, "matchups", "KC @ BUF", "Two offenses that finish drives", "Both teams rank in the top five in red zone touchdown rate.",
            "Both teams rank in the top five in red zone touchdown rate. Buffalo has scored on nine straight trips at home.", "Play-by-play"),
        FootballStoryline(2, "injuries", "KC @ BUF", "Buffalo is short at tackle", "The Bills have allowed pressure on 41% of snaps without their starter.", null, null),
        FootballStoryline(3, "signals", "DAL @ WAS", "December under in Washington", "Wind above 15 mph has pushed totals under.", null, null),
        FootballStoryline(4, "luck", "SF @ LAR", "Turnover luck is due to turn", "The Rams have recovered 71% of fumbles.", null, null),
    ),
    signals = listOf(
        FootballSignalRow("wind_under", 12, 8, 4, 0, .667, .27),
        FootballSignalRow("wall_tt_under", 7, 5, 2, 0, .714, .328),
        FootballSignalRow("short_week_dog", 5, 2, 3, 0, .4, -.24),
    ),
    definitions = mapOf(
        "wall_tt_under" to FootballSignalDef("December Wall", "Cold-weather team totals tend to stay under.", "Team total under for outdoor games in December."),
        "wind_under" to FootballSignalDef("Wind Under", "Strong wind lowers scoring.", "Game total under when wind is 15 mph or more."),
        "short_week_dog" to FootballSignalDef("Short Week Dog", "Underdogs on short rest.", "Underdog spread on a Thursday."),
    ),
    upcoming = mapOf(
        "wall_tt_under" to listOf(FootballUpcomingFlag("Commanders UNDER 17.5", "DAL @ WAS", "2027-01-03T18:00:00Z", false)),
        "wind_under" to listOf(FootballUpcomingFlag("UNDER 41", "DAL @ WAS", "2027-01-03T18:00:00Z", false)),
    ),
    splits = if (!signedIn) emptyList() else buildList {
        fun add(market: String, scope: String, key: String, wins: Int, losses: Int, roi: Double, pushes: Int = 0) =
            add(FootballRecordSplit(market, scope, key, wins, losses, pushes, roi, wins + losses + pushes))
        add("fg_spread", "edge", "0-3", 58, 55, -2.1, 3)
        add("fg_spread", "edge", "3-6", 38, 28, 6.8, 2)
        add("fg_spread", "edge", "6-10", 17, 10, 5.9)
        add("fg_spread", "edge", "10+", 5, 3, 1.8, 1)
        add("fg_total", "edge", "0-3", 60, 66, -10.4)
        add("fg_total", "edge", "3-6", 44, 42, 1.2)
        listOf("BUF" to 9, "KC" to 8, "DET" to 11, "WAS" to 6, "DAL" to 7, "LAR" to 10, "SF" to 5, "PHI" to 9, "GB" to 8, "MIN" to 10, "SEA" to 7, "DEN" to 6)
            .forEach { (team, wins) -> add("fg_spread", "team", team, wins, 15 - wins, (wins - 7.8) * 1.1) }
        add("fg_total", "team", "BUF", 9, 6, 2.3)
    },
    signedIn = signedIn, incomplete = false,
)
