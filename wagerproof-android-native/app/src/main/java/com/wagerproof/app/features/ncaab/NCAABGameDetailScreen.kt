package com.wagerproof.app.features.ncaab

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.components.AgentPickRationaleWidget
import com.wagerproof.app.features.analytics.GamePublicBettingCard
import com.wagerproof.app.features.components.MatchupWidgetScroll
import com.wagerproof.app.features.components.WidgetCollapsingSection
import com.wagerproof.app.features.gamecards.CFBTeamColors
import com.wagerproof.app.features.gamecards.GameCardFormatting
import com.wagerproof.app.features.gamecards.GameCardTeamAvatar
import com.wagerproof.app.features.gamecards.Matchup
import com.wagerproof.app.features.gamecards.MatchupCompactBar
import com.wagerproof.app.features.gamecards.MatchupCuts
import com.wagerproof.app.features.gamecards.MatchupHero
import com.wagerproof.app.features.gamecards.MatchupMarketContent
import com.wagerproof.app.features.gamecards.MatchupPick
import com.wagerproof.app.features.gamecards.MatchupRecommendedPlays
import com.wagerproof.app.features.gamecards.MatchupScoreSection
import com.wagerproof.app.features.gamecards.MatchupTeam
import com.wagerproof.app.features.gamecards.TeamInitials
import com.wagerproof.app.features.games.GameConsensusKey
import com.wagerproof.app.features.gamewidgets.AgentConsensusSection
import com.wagerproof.app.features.gamewidgets.GameWidgetHeadlines
import com.wagerproof.app.features.gamewidgets.InsightWidgetSkeleton
import com.wagerproof.app.features.gamewidgets.MatchupAgentPicks
import com.wagerproof.app.features.outliers.BettingTrendsDetailSheet
import com.wagerproof.app.features.outliers.BettingTrendsInsightWidget
import com.wagerproof.app.features.outliers.NCAABTrendsMatrixAdapter
import com.wagerproof.app.features.outliers.TrendsGuide
import com.wagerproof.app.features.shared.hexColor
import com.wagerproof.core.design.components.PickSignalPillModel
import com.wagerproof.core.design.components.PickSignalsSection
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.BasketballSignalMarket
import com.wagerproof.core.models.NCAABAccuracyBucket
import com.wagerproof.core.models.NCAABGame
import com.wagerproof.core.models.NCAABModelAccuracyGame
import com.wagerproof.core.models.NCAABTrendsInsight
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.NCAABBettingTrendsStore
import com.wagerproof.core.stores.NCAABModelAccuracyStore
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * NCAAB matchup page. Recommended Plays, then each market with its numbers, the
 * projected final, team total, first half, public money, trends and team stats.
 * Team trends sit inside each market section.
 *
 * Trends + accuracy stores are screen-local (mirrors NBA/iOS), hydrated in
 * LaunchedEffect keyed on the game. Team identity uses the authoritative
 * mapping-enriched logo/abbreviation fields and the shared college color map.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NCAABGameDetailPage(
    game: NCAABGame,
    topInset: Dp,
    bottomInset: Dp,
    modifier: Modifier = Modifier,
) {
    val achievementStore = com.wagerproof.app.di.appGraph().achievements
    androidx.compose.runtime.LaunchedEffect(Unit) { achievementStore.record("game_analysis") }

    val trendsStore = remember { NCAABBettingTrendsStore() }
    val accuracyStore = remember { NCAABModelAccuracyStore() }
    val detailStore = remember(game.gameId) { NCAABGameDetailStore() }
    // Transient sheet state, reset when a new game opens (keyed on id).
    var trendsDetailOpen by remember(game.id) { mutableStateOf(false) }
    var trendLog by remember(game.id) { mutableStateOf<NcaabTrendOpen?>(null) }

    val awayColors = CFBTeamColors.colorPair(game.awayTeam)
    val homeColors = CFBTeamColors.colorPair(game.homeTeam)

    LaunchedEffect(game.id) {
        trendsStore.refreshIfNeeded()
        accuracyStore.refresh()
        detailStore.load(game.gameId, game.gameDate, game.homeTeam, game.awayTeam)
    }

    val awayAbbr = game.awayTeamAbbrev?.trim().takeUnless { it.isNullOrEmpty() } ?: TeamInitials.from(game.awayTeam)
    val homeAbbr = game.homeTeamAbbrev?.trim().takeUnless { it.isNullOrEmpty() } ?: TeamInitials.from(game.homeTeam)

    // Hoisted out of the LazyColumn builder — the trends detail sheet below needs it too.
    val trends = trendsStore.trends(game.gameId)

    val board = detailStore.board
    val matchup = remember(game, board) { ncaabMatchup(game, awayAbbr, homeAbbr, board) }
    val picks = remember(matchup) { ncaabPicks(matchup, game, board) }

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
                chips = {
                    if (game.conferenceGame == true) ContextChip("Conf")
                    if (game.neutralSite == true) ContextChip("Neutral")
                    detailStore.tournament?.takeIf { it.isNotBlank() }?.let { ContextChip(it) }
                    detailStore.tv?.takeIf { it.isNotBlank() }?.let { ContextChip(it) }
                },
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
                sport = GamesStore.Sport.ncaab,
                gameId = GameConsensusKey.of(game),
                gameDate = game.gameDate,
            )
        }

        picks.forEach { pick ->
            item(key = pick.id) {
                WidgetCollapsingSection(pick.label) {
                    MatchupMarketContent(matchup, pick) {
                        NcaabMarketSignals(board?.signals.orEmpty(), pick.id, modelLikesHome = pick.isHome, modelLikesOver = pick.isOver, game = game, homeAbbr = homeAbbr, awayAbbr = awayAbbr)
                        TeamTrendsFooter(board, pick.id, game, awayAbbr, homeAbbr, awayColors, homeColors) { trendLog = it }
                    }
                }
            }
        }

        val awayScore = game.awayScorePred
        val homeScore = game.homeScorePred
        if (awayScore != null && homeScore != null) {
            item { MatchupScoreSection(matchup, awayScore, homeScore) }
        }

        // Model Projections fallback
        if (game.homeScorePred == null && game.predHomeMargin != null && game.predTotalPoints != null) {
            item {
                WidgetCollapsingSection("Projected Score", headline = modelProjectionsHeadline(game)) {
                    ModelProjections(game)
                }
            }
        }

        if (board != null) {
            if (board.markets.any { it.id == "team_total" }) {
                item { NcaabTeamTotal(board, game, awayAbbr, homeAbbr, awayColors, homeColors) { trendLog = it } }
            }
            val halves = ncaabFirstHalfPicks(matchup, board)
            if (halves.isNotEmpty()) {
                item { NcaabFirstHalf(matchup, halves, board, game, awayColors, homeColors) { trendLog = it } }
            }
        }

        item {
            GamePublicBettingCard(
                sport = "ncaab",
                awayTeam = game.awayTeam,
                homeTeam = game.homeTeam,
                awayColor = awayColors.primary,
                homeColor = homeColors.primary,
                gameDate = game.gameDate,
            )
        }

        // Betting Trends
        if (trends != null) {
            item {
                BettingTrendsInsightWidget(
                    summary = NCAABTrendsInsight.summary(trends),
                    awayAbbr = awayAbbr,
                    homeAbbr = homeAbbr,
                    accent = NCAABTrendsMatrixAdapter.accent,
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

        // Model Accuracy
        accuracyStore.accuracy(game.gameId)?.let { acc ->
            item {
                WidgetCollapsingSection(
                    "Model Accuracy",
                    icon = AppIcon.fromSystemName("scope"),
                    iconTint = hexColor(0x14B8A6),
                    headline = GameWidgetHeadlines.modelAccuracy(),
                ) {
                    ModelAccuracyTable(acc)
                }
            }
        }

        // Team Stats — season ratings when the board has them, else the feed's adjusted numbers.
        val ratings = detailStore.board?.ratings.orEmpty()
        if (ratings.isNotEmpty() || game.homeAdjOffense != null || game.awayAdjOffense != null) {
            item {
                WidgetCollapsingSection(
                    "Team Stats",
                    icon = AppIcon.fromSystemName("chart.bar"),
                    iconTint = AppColors.appAccentBlue,
                    headline = GameWidgetHeadlines.teamStats(
                        awayAbbr = awayAbbr,
                        homeAbbr = homeAbbr,
                        awayOffense = game.awayAdjOffense,
                        homeOffense = game.homeAdjOffense,
                    ),
                ) {
                    if (ratings.isEmpty()) {
                        TeamStats(game, awayAbbr, homeAbbr)
                    } else {
                        RatingTable(ratings, awayAbbr, homeAbbr, detailStore.board?.earlySeason == true)
                    }
                }
            }
        }

        detailStore.board?.let { board ->
            item {
                WidgetCollapsingSection(
                    "Thrill score",
                    icon = AppIcon.fromSystemName("sparkles"),
                    iconTint = AppColors.appAccentAmber,
                ) {
                    if (!board.thrillScore.isNullOrBlank()) {
                        Text(board.thrillScore, color = AppColors.appTextPrimary, fontSize = 28.sp, fontWeight = FontWeight.Bold)
                        if (board.thrillDetail.isNotBlank()) {
                            Text(board.thrillDetail, color = AppColors.appTextSecondary, fontSize = 13.sp, modifier = Modifier.padding(top = 4.dp))
                        }
                    } else {
                        Text(
                            board.thrillDetail.ifBlank { "The watchability score posts the morning of the game." },
                            color = AppColors.appTextSecondary,
                            fontSize = 13.sp,
                        )
                    }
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

    if (trendsDetailOpen && trends != null) {
        BettingTrendsDetailSheet(
            awayName = trends.awayTeam.teamName,
            homeName = trends.homeTeam.teamName,
            timeDisplay = NCAABTrendsMatrixAdapter.timeDisplay(trends),
            stripeColors = NCAABTrendsMatrixAdapter.stripeColors(trends),
            accent = NCAABTrendsMatrixAdapter.accent,
            sections = NCAABTrendsMatrixAdapter.sections(trends),
            guide = TrendsGuide.basketball,
            avatar = NCAABTrendsMatrixAdapter.avatarProvider(trends),
            onDismiss = { trendsDetailOpen = false },
        )
    }

    trendLog?.let { selection ->
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(onDismissRequest = { trendLog = null }, sheetState = sheetState) {
            NcaabTrendLogSheet(selection)
        }
    }
}

// MARK: - Matchup picks

internal fun ncaabMatchup(game: NCAABGame, awayAbbr: String, homeAbbr: String, board: NCAABDetailBoard?) = Matchup(
    sport = GamesStore.Sport.ncaab,
    gameId = game.gameId.toString(),
    date = game.gameDate,
    time = game.gameTime,
    away = MatchupTeam("ncaab", game.awayTeam, awayAbbr, game.awayTeamLogo, CFBTeamColors.colorPair(game.awayTeam), game.awayRanking),
    home = MatchupTeam("ncaab", game.homeTeam, homeAbbr, game.homeTeamLogo, CFBTeamColors.colorPair(game.homeTeam), game.homeRanking),
    winnerIsHome = Matchup.winner(
        game.awayScorePred, game.homeScorePred,
        homeMargin = board?.fullGame?.firstOrNull { it.id == "spread" }?.modelMargin
            ?: game.modelFairHomeSpread?.let { -it } ?: game.predHomeMargin,
        homeChance = game.homeAwayMlProb,
    ),
)

/**
 * The posted line can move after the model runs, so the live number on the slate
 * wins over the one stored with the model. Ids match the board's market ids.
 */
internal fun ncaabPicks(matchup: Matchup, game: NCAABGame, board: NCAABDetailBoard?): List<MatchupPick> {
    val cuts = MatchupCuts.ncaab
    val spread = board?.fullGame?.firstOrNull { it.id == "spread" }
    val total = board?.fullGame?.firstOrNull { it.id == "total" }
    return listOfNotNull(
        matchup.spread(
            "spread", "Spread", game.homeSpread ?: spread?.marketSpread,
            spread?.modelMargin?.let { -it } ?: game.modelFairHomeSpread ?: game.predHomeMargin?.let { -it },
            cuts.spread, homeCoverChance = game.homeAwaySpreadCoverProb,
        ),
        matchup.total(
            "total", "Total", game.overLine ?: total?.marketTotal, total?.modelTotal ?: game.predTotalPoints,
            cuts.total, overChance = game.ouResultProb,
        ),
        matchup.moneyline("moneyline", "Moneyline", game.homeAwayMlProb, game.homeMl, game.awayMl, cuts.moneyline),
    )
}

internal fun ncaabFirstHalfPicks(matchup: Matchup, board: NCAABDetailBoard): List<MatchupPick> {
    val cuts = MatchupCuts.ncaabHalf
    val spread = board.firstHalf.firstOrNull { it.id == "h1_spread" }
    val total = board.firstHalf.firstOrNull { it.id == "h1_total" }
    return listOfNotNull(
        matchup.spread("h1_spread", "1st Half Spread", spread?.marketSpread, spread?.modelMargin?.let { -it }, cuts.spread, qualifier = "1st Half"),
        matchup.total(
            "h1_total", "1st Half Total", total?.marketTotal, total?.modelTotal, cuts.total, qualifier = "1st Half",
            note = "Tracking only. The first-half total is never a bet.",
        )?.tracking(),
    )
}

@Composable
private fun ContextChip(label: String) {
    Text(
        label,
        color = AppColors.appPrimary,
        fontSize = 9.sp,
        fontWeight = FontWeight.SemiBold,
        maxLines = 1,
        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
        modifier = Modifier
            .clip(CircleShape)
            .background(AppColors.appPrimary.copy(alpha = 0.15f))
            .border(1.dp, AppColors.appPrimary.copy(alpha = 0.3f), CircleShape)
            .padding(horizontal = 8.dp, vertical = 4.dp),
    )
}

// MARK: - Shared sub-views

@Composable
private fun TeamTrendsFooter(
    board: NCAABDetailBoard?,
    marketId: String,
    game: NCAABGame,
    awayAbbr: String,
    homeAbbr: String,
    awayColors: com.wagerproof.app.features.gamecards.TeamColorPair,
    homeColors: com.wagerproof.app.features.gamecards.TeamColorPair,
    onOpen: (NcaabTrendOpen) -> Unit,
) {
    val market = board?.markets?.firstOrNull { it.id == marketId } ?: return
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("TEAM TRENDS", color = AppColors.appTextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Black, letterSpacing = 0.6.sp)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            NcaabTrendCard(
                game.awayTeam, awayAbbr, game.awayTeamLogo, awayColors,
                market.awayRecord, market.awayChips, board.awayTrend?.gameLog.orEmpty(),
                market, Modifier.weight(1f), onOpen,
            )
            NcaabTrendCard(
                game.homeTeam, homeAbbr, game.homeTeamLogo, homeColors,
                market.homeRecord, market.homeChips, board.homeTrend?.gameLog.orEmpty(),
                market, Modifier.weight(1f), onOpen,
            )
        }
        Text(market.series, color = AppColors.appTextSecondary, fontSize = 12.sp)
    }
}

@Composable
private fun NcaabTrendCard(
    team: String,
    abbr: String,
    logoURL: String?,
    colors: com.wagerproof.app.features.gamecards.TeamColorPair,
    record: String,
    chips: List<String>,
    games: List<NcaabGameLog>,
    market: NcaabMarketLine,
    modifier: Modifier = Modifier,
    onOpen: (NcaabTrendOpen) -> Unit,
) {
    Column(
        modifier
            .clip(RoundedCornerShape(12.dp))
            .background(AppColors.appSurface.copy(alpha = 0.42f))
            .border(0.7.dp, AppColors.appBorder.copy(alpha = 0.45f), RoundedCornerShape(12.dp))
            .clickable {
                onOpen(NcaabTrendOpen(team, abbr, logoURL, colors, market.id, market.label, games))
            }
            .padding(8.dp),
        verticalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            GameCardTeamAvatar(sport = "ncaab", team = team, diameter = 20.dp, colors = colors, logoURL = logoURL)
            Text(abbr, color = AppColors.appTextPrimary, fontSize = 11.sp, fontWeight = FontWeight.Black, maxLines = 1, modifier = Modifier.weight(1f))
            Text("›", color = AppColors.appTextMuted, fontSize = 14.sp, fontWeight = FontWeight.Bold)
        }
        Text(record, color = AppColors.appTextPrimary, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1)
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
            if (chips.isEmpty()) {
                Text("No L5", color = AppColors.appTextMuted, fontSize = 8.sp, fontWeight = FontWeight.Bold)
            } else {
                Text("L${minOf(chips.size, 5)}", color = AppColors.appTextMuted, fontSize = 8.sp, fontWeight = FontWeight.Black)
                chips.take(5).forEach { letter ->
                    Text(
                        letter.uppercase(),
                        color = AppColors.appSurface,
                        fontSize = 8.sp,
                        fontWeight = FontWeight.Black,
                        modifier = Modifier
                            .size(17.dp)
                            .clip(CircleShape)
                            .background(ncaabChipFill(letter)),
                        textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                    )
                }
            }
        }
    }
}

private fun ncaabChipFill(letter: String): Color = when (letter.uppercase()) {
    "W", "O" -> Color(0xFF22C55E)
    "L", "U" -> Color(0xFFEF4444)
    else -> AppColors.appTextMuted
}

@Composable
private fun NcaabTrendLogSheet(selection: NcaabTrendOpen) {
    val rows = selection.games.filter { !it.result(selection.marketId).isNullOrBlank() }
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            GameCardTeamAvatar(sport = "ncaab", team = selection.team, diameter = 34.dp, colors = selection.colors, logoURL = selection.logoURL)
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text("${selection.abbr} ${selection.label}", color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.Black)
                Text("Season game log, newest first", color = AppColors.appTextMuted, fontSize = 11.sp, fontWeight = FontWeight.Bold)
            }
        }
        if (rows.isEmpty()) {
            Text(
                "No games have been played this season yet.",
                color = AppColors.appTextMuted,
                fontSize = 13.sp,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.fillMaxWidth(),
                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            )
        } else {
            Row(Modifier.fillMaxWidth()) {
                Text("DATE", color = AppColors.appTextMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(56.dp))
                Text("OPP", color = AppColors.appTextMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                Text("SCORE", color = AppColors.appTextMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(56.dp), textAlign = androidx.compose.ui.text.style.TextAlign.End)
                Text("RESULT", color = AppColors.appTextMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(52.dp), textAlign = androidx.compose.ui.text.style.TextAlign.End)
            }
            rows.forEach { entry ->
                val result = entry.result(selection.marketId).orEmpty()
                val score = if (entry.scoreFor != null && entry.scoreAgainst != null) "${entry.scoreFor}–${entry.scoreAgainst}" else "—"
                val opp = entry.opp?.takeIf { it.isNotBlank() } ?: "—"
                Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(ncaabTrendDate(entry.date), color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.width(56.dp))
                    Text(if (entry.isHome == false) "@ $opp" else opp, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.weight(1f))
                    Text(score, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.width(56.dp), textAlign = androidx.compose.ui.text.style.TextAlign.End)
                    Text(result.uppercase(), color = ncaabChipFill(result), fontSize = 13.sp, fontWeight = FontWeight.Black, modifier = Modifier.width(52.dp), textAlign = androidx.compose.ui.text.style.TextAlign.End)
                }
            }
        }
    }
}

private fun ncaabTrendDate(raw: String?): String {
    val day = raw?.take(10) ?: return "—"
    val parts = day.split("-")
    return if (parts.size == 3) "${parts[1]}/${parts[2]}" else day
}

private data class NcaabTrendOpen(
    val team: String,
    val abbr: String,
    val logoURL: String?,
    val colors: com.wagerproof.app.features.gamecards.TeamColorPair,
    val marketId: String,
    val label: String,
    val games: List<NcaabGameLog>,
)

@Composable
private fun NcaabFirstHalf(
    matchup: Matchup,
    picks: List<MatchupPick>,
    board: NCAABDetailBoard,
    game: NCAABGame,
    awayColors: com.wagerproof.app.features.gamecards.TeamColorPair,
    homeColors: com.wagerproof.app.features.gamecards.TeamColorPair,
    onOpen: (NcaabTrendOpen) -> Unit,
) {
    WidgetCollapsingSection("First Half") {
        Column(verticalArrangement = Arrangement.spacedBy(28.dp)) {
            picks.forEach { pick ->
                MatchupMarketContent(matchup, pick, showsLabel = true) {
                    NcaabMarketSignals(
                        board.signals, pick.id, modelLikesHome = pick.isHome, modelLikesOver = pick.isOver,
                        game = game, homeAbbr = matchup.home.abbr, awayAbbr = matchup.away.abbr,
                    )
                    TeamTrendsFooter(board, pick.id, game, matchup.away.abbr, matchup.home.abbr, awayColors, homeColors, onOpen)
                }
            }
        }
    }
}

@Composable
private fun NcaabTeamTotal(
    board: NCAABDetailBoard,
    game: NCAABGame,
    awayAbbr: String,
    homeAbbr: String,
    awayColors: com.wagerproof.app.features.gamecards.TeamColorPair,
    homeColors: com.wagerproof.app.features.gamecards.TeamColorPair,
    onOpen: (NcaabTrendOpen) -> Unit,
) {
    WidgetCollapsingSection("Team Total", icon = AppIcon.fromSystemName("trophy.fill"), iconTint = AppColors.appPrimary) {
        NcaabMarketSignals(board.signals, "team_total", game = game, homeAbbr = homeAbbr, awayAbbr = awayAbbr)
        TeamTrendsFooter(board, "team_total", game, awayAbbr, homeAbbr, awayColors, homeColors, onOpen)
    }
}

@Composable
private fun NcaabMarketSignals(
    signals: List<NcaabSignalLine>,
    market: String,
    modelLikesHome: Boolean? = null,
    modelLikesOver: Boolean? = null,
    game: NCAABGame,
    homeAbbr: String,
    awayAbbr: String,
) {
    val ordered = remember(signals, market, modelLikesHome, modelLikesOver, game.homeTeam, game.awayTeam, homeAbbr, awayAbbr) {
        val rows = signals.filter { BasketballSignalMarket.canonical(it.market) == market }
        BasketballSignalMarket.supportingFirst(rows) { signal ->
            BasketballSignalMarket.contradicts(
                side = signal.side,
                market = market,
                modelLikesHome = modelLikesHome,
                modelLikesOver = modelLikesOver,
                homeName = game.homeTeam,
                awayName = game.awayTeam,
                homeAbbr = homeAbbr,
                awayAbbr = awayAbbr,
            )
        }
    }
    if (ordered.isEmpty()) return
    var selected by remember { mutableStateOf<NcaabSignalLine?>(null) }
    PickSignalsSection(
        signals = ordered.map { signal ->
            PickSignalPillModel(
                id = signal.id,
                title = signal.name,
                contradicts = BasketballSignalMarket.contradicts(
                    side = signal.side,
                    market = market,
                    modelLikesHome = modelLikesHome,
                    modelLikesOver = modelLikesOver,
                    homeName = game.homeTeam,
                    awayName = game.awayTeam,
                    homeAbbr = homeAbbr,
                    awayAbbr = awayAbbr,
                ),
            )
        },
        onSelect = { pill -> selected = ordered.firstOrNull { it.id == pill.id } },
    )
    selected?.let { signal ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { selected = null },
            confirmButton = {
                Text(
                    "Close",
                    color = AppColors.appPrimary,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.clickable { selected = null }.padding(8.dp),
                )
            },
            title = { Text(signal.name) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (signal.side.isNotBlank()) Text(signal.side, fontWeight = FontWeight.SemiBold)
                    if (signal.trigger.isNotBlank()) Text(signal.trigger, color = AppColors.appTextSecondary, fontSize = 14.sp)
                    if (!signal.play) Text("Tracking read. Not a play.", color = AppColors.appTextSecondary, fontSize = 13.sp)
                    Text("BACK-TEST", color = AppColors.appTextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                    Text(signal.record.ifBlank { "—" }, fontSize = 13.sp)
                    Text("THIS SEASON", color = AppColors.appTextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                    Text(signal.seasonRecord.ifBlank { "—" }, fontSize = 13.sp)
                }
            },
        )
    }
}

@Composable
private fun RatingTable(rows: List<NcaabRatingLine>, awayAbbr: String, homeAbbr: String, earlySeason: Boolean) {
    val shape = RoundedCornerShape(8.dp)
    val better = Color(0xFF059669)
    Column(
        Modifier.fillMaxWidth().clip(shape).background(AppColors.appTextMuted.copy(alpha = 0.05f)).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(Modifier.fillMaxWidth().padding(bottom = 4.dp)) {
            Spacer(Modifier.weight(1f))
            Text(awayAbbr, color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            Text(homeAbbr, color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        }
        rows.forEach { row ->
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(row.label, color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
                Text(row.away, color = if (row.better == "away") better else AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                Text(row.home, color = if (row.better == "home") better else AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            }
        }
        if (earlySeason) {
            Text(
                "Season records start after opening night. Last five and head-to-head still use prior seasons. In-season rating fields stay blank until games are played.",
                color = AppColors.appTextSecondary,
                fontSize = 12.sp,
            )
        }
    }
}

@Composable
private fun TeamStats(game: NCAABGame, awayAbbr: String, homeAbbr: String) {
    val shape = RoundedCornerShape(8.dp)
    Column(
        Modifier.fillMaxWidth().clip(shape).background(AppColors.appTextMuted.copy(alpha = 0.05f)).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(Modifier.fillMaxWidth().padding(bottom = 4.dp)) {
            Spacer(Modifier.weight(1f))
            Text(awayAbbr, color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            Text(homeAbbr, color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        }
        StatRow("Adj. Offense", game.awayAdjOffense, game.homeAdjOffense)
        StatRow("Adj. Defense", game.awayAdjDefense, game.homeAdjDefense)
        StatRow("Adj. Pace", game.awayAdjPace, game.homeAdjPace)
    }
}

@Composable
private fun StatRow(label: String, away: Double?, home: Double?) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
        Text(away?.let { String.format("%.1f", it) } ?: "-", color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        Text(home?.let { String.format("%.1f", it) } ?: "-", color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
    }
}

@Composable
private fun ModelProjections(game: NCAABGame) {
    val shape = RoundedCornerShape(8.dp)
    val margin = game.predHomeMargin ?: 0.0
    val total = game.predTotalPoints ?: 0.0
    Column(
        Modifier.fillMaxWidth().clip(shape).background(AppColors.appTextMuted.copy(alpha = 0.05f)).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text("Predicted Margin", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
            Text("${if (margin > 0) game.homeTeam else game.awayTeam} by ${String.format("%.1f", abs(margin))}", color = AppColors.appAccentPurple, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text("Predicted Total", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
            Text("${String.format("%.1f", total)} points", color = AppColors.appAccentPurple, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

/**
 * Inline Model Accuracy table — port of the shared iOS `ModelAccuracyWidget`
 * (no Kotlin equivalent exists; see doc §2.7). Header Type/Pick/Edge/Accuracy;
 * rows Spread/ML/O-U. Edge always blue #3B82F6; accuracy ≥60 green / ≥50 yellow
 * / else red.
 */
@Composable
private fun ModelAccuracyTable(game: NCAABModelAccuracyGame) {
    val shape = RoundedCornerShape(8.dp)
    Column(Modifier.fillMaxWidth().clip(shape).background(Color.White.copy(alpha = 0.05f)).padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(Modifier.fillMaxWidth()) {
            // Pick loses a little width and Edge gains it: the ML row's pick is
            // now a bare abbr while every edge cell carries a " pts"/"%" unit.
            HeaderCell("Type", 1.0f)
            HeaderCell("Pick", 1.3f)
            HeaderCell("Edge", 1.3f)
            HeaderCell("Accuracy", 1.4f)
        }
        val homeCovers = (game.homeSpreadDiff ?: 0.0) > 0
        AccuracyRow(
            "Spread",
            if (game.homeSpread != null) "${if (homeCovers) game.homeAbbr else game.awayAbbr} ${GameCardFormatting.formatSpread(if (homeCovers) game.homeSpread else -game.homeSpread!!)}" else "—",
            // Spread/OU edges are POINTS; without the unit the column reads as a
            // price or a percentage next to the ML row's percent.
            game.homeSpreadDiff?.let { "+${fmtHalf(abs(it))} pts" } ?: "—",
            game.spreadAccuracy,
        )
        AccuracyRow(
            "ML",
            // Pick cell is the bare abbr and the win probability IS the edge, so
            // the column stops rendering a permanent "—" that reads as missing
            // data (iOS `mlPick` / `mlEdge`).
            game.mlPickIsHome?.let { if (it) game.homeAbbr else game.awayAbbr } ?: "—",
            game.mlPickProbRounded?.let { "${(it * 100).roundToInt()}%" } ?: "—",
            game.mlAccuracy,
        )
        val isOver = (game.overLineDiff ?: 0.0) > 0
        AccuracyRow(
            "O-U",
            if (game.overLine != null) "${if (isOver) "Over" else "Under"} ${fmtHalf(game.overLine)}" else "—",
            game.overLineDiff?.let { "+${fmtHalf(abs(it))} pts" } ?: "—",
            game.ouAccuracy,
        )
    }
}

@Composable
private fun androidx.compose.foundation.layout.RowScope.HeaderCell(text: String, weight: Float) {
    Text(text, color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.Black, modifier = Modifier.weight(weight))
}

@Composable
private fun AccuracyRow(type: String, pick: String, edge: String, acc: NCAABAccuracyBucket?) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(type, color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1.0f))
        Text(pick, color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.Black, maxLines = 1, modifier = Modifier.weight(1.3f))
        // Blue regardless of direction — the color encodes "this is the edge",
        // not a good/bad result (RN convention, mirrored on iOS).
        Text(edge, color = hexColor(0x3B82F6), fontSize = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1, modifier = Modifier.weight(1.3f))
        val accText = acc?.let { "${it.accuracyPct.roundToInt()}% (${it.games}g)" } ?: "—"
        val accColor = when {
            acc == null -> AppColors.appTextSecondary
            acc.accuracyPct >= 60 -> hexColor(0x22C55E)
            acc.accuracyPct >= 50 -> hexColor(0xEAB308)
            else -> hexColor(0xEF4444)
        }
        Text(accText, color = accColor, fontSize = 12.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1.4f))
    }
}

/**
 * Fallback projection read — mirrors iOS's inline sentence on the RN "Model
 * Projections" card, which only renders when there are no per-team predicted
 * scores but the model still publishes margin + total.
 */
private fun modelProjectionsHeadline(game: NCAABGame): String? {
    val margin = game.predHomeMargin ?: return null
    val total = game.predTotalPoints ?: return null
    val leader = if (margin > 0) game.homeTeam else game.awayTeam
    return "Model projects $leader by ${GameWidgetHeadlines.one(abs(margin))} with " +
        "${GameWidgetHeadlines.one(total)} total points."
}

// MARK: - small helpers

private fun fmtHalf(value: Double?): String {
    val r = GameCardFormatting.roundToNearestHalf(value) ?: return "—"
    return if (r % 1.0 == 0.0) r.toInt().toString() else r.toString()
}
