package com.wagerproof.app.features.nba

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.components.AgentPickRationaleWidget
import com.wagerproof.app.features.analytics.GamePublicBettingCard
import com.wagerproof.app.features.components.MatchupWidgetScroll
import com.wagerproof.app.features.components.WidgetCollapsingSection
import com.wagerproof.app.features.components.WidgetHeaderAccessory
import com.wagerproof.app.features.gamecards.GameCardFormatting
import com.wagerproof.app.features.gamecards.Matchup
import com.wagerproof.app.features.gamecards.MatchupCompactBar
import com.wagerproof.app.features.gamecards.MatchupCuts
import com.wagerproof.app.features.gamecards.MatchupHero
import com.wagerproof.app.features.gamecards.MatchupMarketContent
import com.wagerproof.app.features.gamecards.MatchupPick
import com.wagerproof.app.features.gamecards.MatchupRecommendedPlays
import com.wagerproof.app.features.gamecards.MatchupScoreSection
import com.wagerproof.app.features.gamecards.MatchupTeam
import com.wagerproof.app.features.gamecards.NBATeams
import com.wagerproof.app.features.games.GameConsensusKey
import com.wagerproof.app.features.gamewidgets.AgentConsensusSection
import com.wagerproof.app.features.gamewidgets.GameWidgetHeadlines
import com.wagerproof.app.features.gamewidgets.InsightWidgetSkeleton
import com.wagerproof.app.features.gamewidgets.MatchupAgentPicks
import com.wagerproof.app.features.outliers.BettingTrendsDetailSheet
import com.wagerproof.app.features.outliers.BettingTrendsInsightWidget
import com.wagerproof.app.features.outliers.NBATrendsMatrixAdapter
import com.wagerproof.app.features.outliers.TrendsGuide
import com.wagerproof.app.features.paywall.ProContentSection
import com.wagerproof.app.features.shared.hexColor
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.NBAGame
import com.wagerproof.core.models.NBATrendsInsight
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.NBABettingTrendsStore
import com.wagerproof.core.stores.NBAMatchupOverviewStore
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

/**
 * NBA matchup page. The model's sides come first (Recommended Plays, then each
 * market with its numbers), then the projected score, first half, public money,
 * research and agents. Each market is one [MatchupPick] shared by every widget.
 *
 * Stores are screen-local like iOS `@State` stores; three parallel fetches run
 * in a LaunchedEffect keyed on the game (matchup overview + trends + accuracy).
 */
@Composable
fun NBAGameDetailPage(
    game: NBAGame,
    topInset: Dp,
    bottomInset: Dp,
    modifier: Modifier = Modifier,
) {
    val achievementStore = com.wagerproof.app.di.appGraph().achievements
    androidx.compose.runtime.LaunchedEffect(Unit) { achievementStore.record("game_analysis") }

    val matchupStore = remember { NBAMatchupOverviewStore() }
    val trendsStore = remember { NBABettingTrendsStore() }
    val gamesStore = com.wagerproof.app.di.appGraph().games

    // Transient sheet state, reset when a new game opens (keyed on id).
    var injuryExpanded by remember(game.id) { mutableStateOf(false) }
    var trendsExpanded by remember(game.id) { mutableStateOf(false) }
    var trendsDetailOpen by remember(game.id) { mutableStateOf(false) }

    val awayColors = NBATeams.colorPair(game.awayTeam)
    val homeColors = NBATeams.colorPair(game.homeTeam)
    val slateSignals = gamesStore.nbaSignals(game.gameId, game.gameDate, game.homeAbbr, game.awayAbbr)

    LaunchedEffect(game.id) {
        matchupStore.reset()
        // Three independent fetches in parallel — mirrors iOS's async-let trio.
        coroutineScope {
            val matchup = async { matchupStore.load(game.awayTeam, game.homeTeam, game.gameDate) }
            val trends = async { trendsStore.refreshIfNeeded() }
            matchup.await(); trends.await()
        }
    }

    val matchup = remember(game) { nbaMatchup(game) }
    val picks = remember(matchup, game) { nbaPicks(matchup, game) }

    MatchupWidgetScroll(
        topInset = topInset,
        bottomInset = bottomInset,
        modifier = modifier,
        hero = {
            MatchupHero(
                matchup = matchup,
                date = GameCardFormatting.formatCompactDate(game.gameDate),
                time = GameCardFormatting.convertTimeToEST(game.gameTime),
                awayMl = game.awayMl, homeMl = game.homeMl,
                awaySpread = game.awaySpread, homeSpread = game.homeSpread, total = game.overLine,
            )
        },
        compact = { MatchupCompactBar(matchup, game.awayMl, game.homeMl, game.homeSpread, game.overLine) },
    ) {
        item {
            MatchupRecommendedPlays(matchup, picks) { jump(it) }
        }

        item {
            AgentConsensusSection(
                matchup = matchup,
                sport = GamesStore.Sport.nba,
                gameId = GameConsensusKey.of(game),
                gameDate = game.gameDate,
            )
        }

        picks.forEach { pick ->
            item(key = pick.id) {
                WidgetCollapsingSection(pick.label) {
                    MatchupMarketContent(matchup, pick) {
                        NbaMarketSignals(
                            signals = slateSignals.filter { it.market == pick.id },
                            market = pick.id,
                            modelLikesHome = pick.isHome,
                            modelLikesOver = pick.isOver,
                            homeName = game.homeTeam,
                            awayName = game.awayTeam,
                            homeAbbr = game.homeAbbr,
                            awayAbbr = game.awayAbbr,
                        )
                    }
                }
            }
        }

        val awayScore = game.awayScorePred
        val homeScore = game.homeScorePred
        if (awayScore != null && homeScore != null) {
            item { MatchupScoreSection(matchup, awayScore, homeScore) }
        }

        item {
            NbaFirstHalfSection(
                matchup = matchup,
                markets = gamesStore.nbaFirstHalf(game.gameId, game.gameDate, game.homeAbbr, game.awayAbbr),
                signals = slateSignals,
            )
        }

        item {
            GamePublicBettingCard(
                sport = "nba",
                awayTeam = game.awayTeam,
                homeTeam = game.homeTeam,
                awayColor = awayColors.primary,
                homeColor = homeColors.primary,
                gameDate = game.gameDate,
            )
        }

        // Injury Report (Pro)
        item {
            WidgetCollapsingSection(
                "Injury Report",
                icon = AppIcon.fromSystemName("bandage"),
                iconTint = AppColors.appAccentRed,
                accessory = WidgetHeaderAccessory.Chevron(injuryExpanded),
                onHeaderTap = { injuryExpanded = !injuryExpanded },
                headline = GameWidgetHeadlines.injuriesWhenLoaded(
                    isLoaded = matchupStore.injuriesState is LoadState.Loaded,
                    awayAbbr = game.awayAbbr,
                    homeAbbr = game.homeAbbr,
                    awayImpact = matchupStore.awayInjuryImpact,
                    homeImpact = matchupStore.homeInjuryImpact,
                    count = matchupStore.awayInjuries.size + matchupStore.homeInjuries.size,
                ),
            ) {
                ProContentSection(title = "Injury Report", minHeight = 60.dp) {
                    NBAInjuryReportWidget(
                        awayTeam = game.awayTeam,
                        homeTeam = game.homeTeam,
                        awayInjuries = matchupStore.awayInjuries,
                        homeInjuries = matchupStore.homeInjuries,
                        awayInjuryImpact = matchupStore.awayInjuryImpact,
                        homeInjuryImpact = matchupStore.homeInjuryImpact,
                        isLoading = matchupStore.injuriesState is LoadState.Loading,
                        errorMessage = matchupStore.injuriesState.errorMessage,
                        expanded = injuryExpanded,
                    )
                }
            }
        }

        // Recent Trends (Pro)
        item {
            WidgetCollapsingSection(
                "Recent Trends",
                icon = AppIcon.fromSystemName("chart.line.uptrend.xyaxis"),
                iconTint = AppColors.appAccentBlue,
                accessory = WidgetHeaderAccessory.Chevron(trendsExpanded),
                onHeaderTap = { trendsExpanded = !trendsExpanded },
                headline = GameWidgetHeadlines.recentTrends(
                    awayAbbr = game.awayAbbr,
                    homeAbbr = game.homeAbbr,
                    trends = matchupStore.trends,
                ),
            ) {
                ProContentSection(title = "Recent Trends", minHeight = 60.dp) {
                    NBARecentTrendsWidget(
                        awayTeam = game.awayTeam,
                        homeTeam = game.homeTeam,
                        trends = matchupStore.trends,
                        isLoading = matchupStore.trendsState is LoadState.Loading,
                        expanded = trendsExpanded,
                    )
                }
            }
        }

        // Betting Trends (situational insight digest → full matrix sheet)
        val trends = trendsStore.trends(game.gameId)
        if (trends != null) {
            item {
                BettingTrendsInsightWidget(
                    summary = NBATrendsInsight.summary(trends),
                    awayAbbr = game.awayAbbr,
                    homeAbbr = game.homeAbbr,
                    accent = NBATrendsMatrixAdapter.accent,
                    onExpand = { trendsDetailOpen = true },
                )
            }
        } else if (trendsStore.loadState is LoadState.Loading && trendsStore.lastFetched == null) {
            item {
                WidgetCollapsingSection("Betting Trends", icon = AppIcon.fromSystemName("chart.line.uptrend.xyaxis"), iconTint = hexColor(0x8B5CF6)) {
                    InsightWidgetSkeleton()
                }
            }
        }

        // Team Stats
        if (game.homeAdjOffense != null || game.awayAdjOffense != null) {
            item {
                WidgetCollapsingSection(
                    "Team Stats",
                    icon = AppIcon.fromSystemName("chart.bar"),
                    iconTint = AppColors.appAccentBlue,
                    headline = GameWidgetHeadlines.teamStats(
                        awayAbbr = game.awayAbbr,
                        homeAbbr = game.homeAbbr,
                        awayOffense = game.awayAdjOffense,
                        homeOffense = game.homeAdjOffense,
                    ),
                ) {
                    TeamStats(game)
                }
            }
        }

        item {
            AgentPickRationaleWidget(
                gameKeys = listOf(game.gameId.toString(), game.trainingKey, game.uniqueId),
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
            )
        }

        item { MatchupAgentPicks(matchup, GameConsensusKey.of(game)) }
    }

    // Re-derive here: the section-scope `trends` above isn't visible at this level.
    val trends = trendsStore.trends(game.gameId)
    if (trendsDetailOpen && trends != null) {
        BettingTrendsDetailSheet(
            awayName = trends.awayTeam.teamName,
            homeName = trends.homeTeam.teamName,
            timeDisplay = NBATrendsMatrixAdapter.timeDisplay(trends),
            stripeColors = NBATrendsMatrixAdapter.stripeColors(trends),
            accent = NBATrendsMatrixAdapter.accent,
            sections = NBATrendsMatrixAdapter.sections(trends),
            guide = TrendsGuide.basketball,
            avatar = NBATrendsMatrixAdapter.avatarProvider(trends),
            onDismiss = { trendsDetailOpen = false },
        )
    }
}

// MARK: - Matchup picks

internal fun nbaMatchup(game: NBAGame) = Matchup(
    sport = GamesStore.Sport.nba,
    gameId = game.gameId.toString(),
    date = game.gameDate,
    time = game.gameTime,
    away = MatchupTeam("nba", game.awayTeam, game.awayAbbr, NBATeams.logoURL(game.awayTeam), NBATeams.colorPair(game.awayTeam)),
    home = MatchupTeam("nba", game.homeTeam, game.homeAbbr, NBATeams.logoURL(game.homeTeam), NBATeams.colorPair(game.homeTeam)),
    winnerIsHome = Matchup.winner(
        game.awayScorePred, game.homeScorePred,
        homeMargin = game.modelFairHomeSpread?.let { -it }, homeChance = game.homeAwayMlProb,
    ),
)

/** Ids match `NBASlateSignal.market`, which is how each section finds its signals. */
internal fun nbaPicks(matchup: Matchup, game: NBAGame): List<MatchupPick> {
    val cuts = MatchupCuts.nba
    val isWarmup = game.totalTier.equals("warmup", ignoreCase = true)
    return listOfNotNull(
        matchup.spread(
            "spread", "Spread", game.homeSpread, game.modelFairHomeSpread, cuts.spread,
            homeCoverChance = game.homeAwaySpreadCoverProb,
        ),
        matchup.total(
            "total", "Total", game.overLine, game.modelFairTotal, cuts.total,
            overChance = game.ouResultProb,
            note = if (isWarmup) "Tracking only while the total model warms up. This number is not a bet." else null,
        )?.let { if (isWarmup) it.tracking() else it },
        matchup.moneyline("moneyline", "Moneyline", game.homeAwayMlProb, game.homeMl, game.awayMl, cuts.moneyline),
    )
}

// MARK: - Team stats / simulator / accuracy

@Composable
private fun TeamStats(game: NBAGame) {
    val shape = RoundedCornerShape(8.dp)
    Column(
        Modifier.fillMaxWidth().clip(shape).background(AppColors.appTextMuted.copy(alpha = 0.05f)).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(Modifier.fillMaxWidth().padding(bottom = 4.dp)) {
            Spacer(Modifier.weight(1f))
            Text(game.awayAbbr, color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f), textAlign = TextAlign.Center)
            Text(game.homeAbbr, color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f), textAlign = TextAlign.Center)
        }
        StatRow("Adj. Offense", fmt1(game.awayAdjOffense), fmt1(game.homeAdjOffense))
        StatRow("Adj. Defense", fmt1(game.awayAdjDefense), fmt1(game.homeAdjDefense))
        StatRow("Adj. Pace", fmt1(game.awayAdjPace), fmt1(game.homeAdjPace))
        if (game.homeAtsPct != null || game.awayAtsPct != null) {
            StatRow("ATS %", pct(game.awayAtsPct), pct(game.homeAtsPct))
        }
        if (game.homeOverPct != null || game.awayOverPct != null) {
            StatRow("Over %", pct(game.awayOverPct), pct(game.homeOverPct))
        }
    }
}

@Composable
private fun StatRow(label: String, away: String, home: String) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
        Text(away, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f), textAlign = TextAlign.Center)
        Text(home, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f), textAlign = TextAlign.Center)
    }
}

// MARK: - small helpers

private fun fmt1(v: Double?): String = v?.let { String.format(Locale.US, "%.1f", it) } ?: "-"
private fun pct(v: Double?): String = v?.let { "${(it * 100).roundToInt()}%" } ?: "-"
