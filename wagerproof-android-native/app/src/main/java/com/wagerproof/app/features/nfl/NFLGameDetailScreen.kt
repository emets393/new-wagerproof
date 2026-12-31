package com.wagerproof.app.features.nfl

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.offset
import androidx.compose.ui.semantics.semantics
import com.wagerproof.app.features.gamecards.saved
import com.wagerproof.app.features.gamecards.Matchup
import com.wagerproof.app.features.gamecards.MatchupTeamAvatar
import com.wagerproof.app.features.gamecards.MatchupInfoButton
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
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
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.components.AgentPickRationaleWidget
import com.wagerproof.app.features.analytics.GamePublicBettingCard
import com.wagerproof.app.features.cfb.NFLLineMovementSection
import com.wagerproof.app.features.cfb.currentFootballSeason
import com.wagerproof.app.features.components.MatchupWidgetScroll
import com.wagerproof.app.features.components.WidgetCollapsingSection
import com.wagerproof.app.features.gamecards.BestBookChip
import com.wagerproof.app.features.gamecards.GameCardFormatting
import com.wagerproof.app.features.gamecards.GameCardTeamAvatar
import com.wagerproof.app.features.gamecards.MatchupBookLines
import com.wagerproof.app.features.gamecards.MatchupCompactBar
import com.wagerproof.app.features.gamecards.MatchupHero
import com.wagerproof.app.features.gamecards.matchupWeather
import com.wagerproof.app.features.gamecards.MatchupMarketContent
import com.wagerproof.app.features.gamecards.MatchupRecommendedPlays
import com.wagerproof.app.features.gamecards.MatchupScoreSection
import com.wagerproof.app.features.gamecards.SportsbookLogoStyle
import com.wagerproof.app.features.gamecards.SportsbookLogoView
import com.wagerproof.app.features.gamecards.sheets.H2HHistoryContent
import com.wagerproof.app.features.games.GameConsensusKey
import com.wagerproof.app.features.gamewidgets.AgentConsensusSection
import com.wagerproof.app.features.gamewidgets.InsightWidgetSkeleton
import com.wagerproof.app.features.gamewidgets.MatchupAgentPicks
import com.wagerproof.app.features.nfl.props.NFLMatchupPropsDetailSheet
import com.wagerproof.app.features.nfl.props.NFLMatchupPropsWidget
import com.wagerproof.app.features.parlaygod.MatchupParlaysWidget
import com.wagerproof.app.features.parlaygod.ParlayGodAccessState
import com.wagerproof.app.features.parlaygod.ParlayGodDetailSheet
import com.wagerproof.app.features.paywall.PaywallDialogHost
import com.wagerproof.app.features.paywall.ProContentSection
import com.wagerproof.app.features.props.NFLPlayerPropSelection
import com.wagerproof.app.features.shared.hexColor
import com.wagerproof.core.design.components.PickSignalPillModel
import com.wagerproof.core.design.components.PickSignalsSection
import com.wagerproof.core.design.components.SignalBacktestChart
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.FootballBlanketSignals
import com.wagerproof.core.models.NFLPrediction
import com.wagerproof.core.models.NFLTeamAssets
import com.wagerproof.core.models.ParlayTicket
import com.wagerproof.core.models.SignalPerformance
import com.wagerproof.core.models.SportsbookGameOdds
import com.wagerproof.core.models.SportsbookMarketQuotes
import com.wagerproof.core.models.footballSportsbookMarket
import com.wagerproof.core.services.NFLTeamsService
import com.wagerproof.core.services.ParlayGodEngine
import com.wagerproof.core.services.RevenueCatService
import com.wagerproof.core.services.SignalPerformanceService
import com.wagerproof.core.services.SignalSport
import com.wagerproof.core.services.SportsbookOddsService
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.PropsStore
import com.wagerproof.core.stores.SportsbookPreferenceStore
import com.wagerproof.core.stores.homefeed.SavedPick
import com.wagerproof.core.stores.homefeed.sameGameLegs
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext

/**
 * NFL game-detail page — port of iOS `NFLGameBottomSheet` (slate contract).
 * The model's sides come first, then projections, props, public money and
 * research. Order lives in the section list below; each market is one
 * [NFLMarket] shared by every widget that shows it.
 *
 * Data loads only when `runId` contains "slate" (parity with iOS) from
 * `nfl_slate_picks` / `nfl_signal_defs` / `nfl_team_trends` /
 * `nfl_matchup_history` + `SignalPerformanceService`.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NFLGameDetailPage(
    game: NFLPrediction,
    topInset: Dp,
    bottomInset: Dp,
    onSelectProp: (NFLPlayerPropSelection) -> Unit = {},
) {
    val achievementStore = com.wagerproof.app.di.appGraph().achievements
    androidx.compose.runtime.LaunchedEffect(Unit) { achievementStore.record("game_analysis") }

    val graph = appGraph()
    val propsStore = graph.props
    val awayAbbr = game.awayAb ?: NFLTeamAssets.abbr(game.awayTeam)
    val homeAbbr = game.homeAb ?: NFLTeamAssets.abbr(game.homeTeam)

    var picks by remember { mutableStateOf<List<NFLSlatePickRow>>(emptyList()) }
    var signalsByKey by remember { mutableStateOf<Map<String, NFLSignalDefinition>>(emptyMap()) }
    var perfByKey by remember { mutableStateOf<Map<String, SignalPerformance>>(emptyMap()) }
    var trendsByAbbr by remember { mutableStateOf<Map<String, NFLTeamTrendRow>>(emptyMap()) }
    var matchupHistory by remember { mutableStateOf<List<NFLMatchupHistoryRow>>(emptyList()) }

    var selectedSignal by remember { mutableStateOf<NFLSignalDefinition?>(null) }
    var selectedTrend by remember { mutableStateOf<NFLTrendDetailSelection?>(null) }
    var matchupParlayTickets by remember(game.gameId) { mutableStateOf<List<ParlayTicket>>(emptyList()) }
    var selectedParlay by remember(game.gameId) { mutableStateOf<ParlayTicket?>(null) }
    var showParlayPaywall by remember(game.gameId) { mutableStateOf(false) }
    var showAllMatchupProps by remember(game.gameId) { mutableStateOf(false) }
    var bookOdds by remember(game.gameId) { mutableStateOf<SportsbookGameOdds?>(null) }

    LaunchedEffect(game.gameId, game.awayTeam, game.homeTeam, game.kickoff) {
        bookOdds = SportsbookOddsService.odds(
            gameId = game.gameId,
            awayTeam = game.awayTeam,
            homeTeam = game.homeTeam,
            kickoff = game.kickoff,
        )
    }

    LaunchedEffect(game.gameId) {
        // iOS gates ALL detail data on the slate pipeline; legacy rows show
        // the empty-picks state instead.
        if (!(game.runId ?: "").contains("slate", ignoreCase = true)) return@LaunchedEffect
        NFLTeamsService.ensureLoaded()
        coroutineScope {
            val picksTask = async { loadNFLSlateDetailPicks(game.gameId) }
            val signalsTask = async { loadNFLSignalDefs() }
            val trendsTask = async { loadNFLTeamTrends(awayAbbr, homeAbbr) }
            val historyTask = async { loadNFLMatchupHistory(awayAbbr, homeAbbr) }
            val perfTask = async { SignalPerformanceService.shared.performances(SignalSport.NFL, game.season ?: currentFootballSeason()) }
            picks = picksTask.await()
            signalsByKey = signalsTask.await()
            trendsByAbbr = trendsTask.await()
            matchupHistory = historyTask.await()
            perfByKey = perfTask.await()
        }
    }

    val matchup = remember(game) { nflMatchup(game) }
    val markets = remember(matchup, game, picks) { nflMarkets(matchup, game, picks) }

    // Same-game tickets come only from this game's own prop rows.
    LaunchedEffect(matchup) { propsStore.refreshNFL() }
    val source = remember(matchup, propsStore.nflPlayers) { nflPropsForGame(propsStore.nflPlayers, matchup) }
    LaunchedEffect(matchup, source) {
        matchupParlayTickets = if (source == null) {
            emptyList()
        } else {
            withContext(Dispatchers.Default) {
                ParlayGodEngine.gameTickets(pool = ParlayGodEngine.nflPropLegs(source.second), gameKey = source.first)
            }
        }
    }
    fun savedParlay(ticket: ParlayTicket): SavedPick? {
        val sourceId = ticket.legs.firstOrNull()?.gameKey ?: return null
        val legs = ticket.sameGameLegs(matchup.gameId, sourceId, awayAbbr, homeAbbr) ?: return null
        return SavedPick.sameGame(matchup.sport, matchup.gameId, matchup.date, matchup.time, awayAbbr, homeAbbr, legs,
            awayTeam = matchup.away.saved(), homeTeam = matchup.home.saved())
    }

    val parlayAccess = when {
        graph.proAccess.isLoading -> ParlayGodAccessState.Resolving
        graph.proAccess.hasAccess(com.wagerproof.core.models.SubscriptionTier.PREMIUM) -> ParlayGodAccessState.Granted
        else -> ParlayGodAccessState.Locked
    }

    MatchupWidgetScroll(
        topInset = topInset,
        bottomInset = bottomInset,
        hero = {
            MatchupHero(
                modifier = Modifier.matchupWeather(listOfNotNull(game.wxIcon, game.wxSummary).joinToString(" "), game.wxIndoors),
                matchup = matchup,
                date = GameCardFormatting.formatCompactDate(game.kickoff ?: game.gameDate),
                time = GameCardFormatting.convertTimeToEST(game.kickoff ?: game.gameTime),
                awayMl = game.awayMl, homeMl = game.homeMl,
                awaySpread = game.awaySpread, homeSpread = game.homeSpread, total = game.overLine,
                footer = { HeroWeatherRow(game) },
            )
        },
        compact = { MatchupCompactBar(matchup, game.awayMl, game.homeMl, game.homeSpread, game.overLine) },
    ) {
        val main = markets.filterNot { it.isTeamTotal || it.isHalf }

        if (markets.isNotEmpty()) {
            item {
                ProContentSection(title = "Recommended Plays", minHeight = 154.dp) {
                    MatchupRecommendedPlays(matchup, markets.filterNot { it.isHalf }.map { it.pick }) { jump(it) }
                }
            }
        }

        val tickets = awayShare(game.awaySpreadBets, game.homeSpreadBets)
        val money = awayShare(game.awaySpreadHandle, game.homeSpreadHandle)
        if (tickets != null || money != null) item {
            ProContentSection(title = "Public spread bets", minHeight = 120.dp) {
                PublicSpreadSummary(matchup, game, tickets, money) { jump("public") }
            }
        }
        item {
            AgentConsensusSection(
                matchup = matchup,
                sport = GamesStore.Sport.nfl,
                gameId = GameConsensusKey.of(game),
                gameDate = game.gameDate,
            )
        }

        fun marketSection(market: NFLMarket) = item(key = market.pick.id) {
            val pick = market.pick
            WidgetCollapsingSection(pick.label) {
                ProContentSection(title = pick.label, minHeight = 154.dp) {
                    MatchupMarketContent(matchup, pick) {
                        val row = market.row
                        val board = sportsbookBoard(bookOdds, row).takeIf { pick.isHome != null || pick.isOver != null }
                        if (board != null) {
                            BestBookChip(
                                quotes = board,
                                selectedBookKeys = SportsbookPreferenceStore.selectedKeys,
                                marketTitle = pick.label,
                                selectionTitle = pick.title,
                                formatLine = { formatPickLine(it, row) },
                            )
                        } else if (hasBestBook(row)) {
                            BestBookRow(row)
                        }
                        SignalGroups(game, row, awayAbbr, homeAbbr, signalsByKey) { selectedSignal = it }
                        trendKind(market.group)?.let { kind ->
                            TeamTrendStrip(
                                game = game,
                                group = NFLPickGroup(market.group, listOf(row)),
                                kind = kind,
                                awayAbbr = awayAbbr,
                                homeAbbr = homeAbbr,
                                trendsByAbbr = trendsByAbbr,
                                onTrendTap = { selectedTrend = it },
                            )
                        }
                    }
                }
            }
        }

        if (markets.isEmpty()) {
            item {
                WidgetCollapsingSection("NFL Predictions") {
                    Text(
                        "No model picks are posted for this matchup yet. They will appear here once it is published.",
                        color = AppColors.appTextSecondary, fontSize = 15.sp, lineHeight = 21.sp,
                    )
                }
            }
        }

        main.forEach { marketSection(it) }
        game.predictedScore?.let { score -> item { MatchupScoreSection(matchup, score.away, score.home) } }
        markets.filter { it.isTeamTotal }.forEach { marketSection(it) }
        markets.filter { it.isHalf }.forEach { marketSection(it) }

        item(key = "player-props") {
            NFLPlayerPropsSection(
                players = source?.second.orEmpty(),
                propsStore = propsStore,
                onSelectProp = onSelectProp,
                onExpand = { showAllMatchupProps = true },
            )
        }

        // One public section: the slate's own splits when it has them, else the shared board.
        item(key = "public") {
            WidgetCollapsingSection("Public Betting") {
                if (hasPublicBetting(game)) {
                    ProContentSection(title = "Public Betting", minHeight = 200.dp) {
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(
                                publicBettingHeadline(game, awayAbbr, homeAbbr),
                                color = AppColors.appTextPrimary, fontSize = 15.sp, lineHeight = 21.sp,
                            )
                            NFLPublicBettingBars(game)
                        }
                    }
                } else {
                    GamePublicBettingCard(
                        sport = "nfl",
                        awayTeam = game.awayTeam,
                        homeTeam = game.homeTeam,
                        awayColor = matchup.away.colors.primary,
                        homeColor = matchup.home.colors.primary,
                        gameDate = game.gameDate,
                    )
                }
            }
        }

        item {
            WidgetCollapsingSection("Line Movement") {
                ProContentSection(title = "Line Movement", minHeight = 100.dp) {
                    NFLLineMovementSection(
                        game = game,
                        awayColor = matchup.away.colors.primary,
                        homeColor = matchup.home.colors.primary,
                    )
                }
            }
        }

        // The highlighted column is the model's side, so it is gated like the picks.
        if (bookOdds != null && main.isNotEmpty()) {
            item {
                ProContentSection(title = "Sportsbook Lines", minHeight = 120.dp) {
                    MatchupBookLines(matchup, bookOdds, main.map { it.pick }, SportsbookPreferenceStore.selectedKeys)
                }
            }
        }

        if (matchupParlayTickets.isNotEmpty()) {
            item {
                MatchupParlaysWidget(
                    tickets = matchupParlayTickets,
                    onTicketClick = { selectedParlay = it },
                    accessState = parlayAccess,
                    onRequestPro = { showParlayPaywall = true },
                    saveFor = ::savedParlay,
                )
            }
        }

        item {
            WidgetCollapsingSection("Matchup History", headline = matchupHistoryHeadline(matchupHistory)) {
                ProContentSection(title = "Matchup History", minHeight = if (matchupHistory.isEmpty()) 80.dp else 220.dp) {
                    H2HHistoryContent(matchupHistory)
                }
            }
        }

        item {
            AgentPickRationaleWidget(
                gameKeys = listOf(game.trainingKey, game.uniqueId, "${game.awayTeam}_${game.homeTeam}"),
                modifier = Modifier.padding(horizontal = 16.dp).padding(bottom = 12.dp),
            )
        }

        item { MatchupAgentPicks(matchup, GameConsensusKey.of(game)) }
    }

    selectedSignal?.let { signal ->
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = false)
        ModalBottomSheet(onDismissRequest = { selectedSignal = null }, sheetState = sheetState) {
            SignalDefinitionSheet(signal, perfByKey)
        }
    }

    selectedTrend?.let { sel ->
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(onDismissRequest = { selectedTrend = null }, sheetState = sheetState) {
            TrendDetailSheet(sel)
        }
    }


    selectedParlay?.let { ticket ->
        ParlayGodDetailSheet(ticket = ticket, onDismiss = { selectedParlay = null }, saveTicket = { savedParlay(ticket) })
    }

    if (showAllMatchupProps) {
        val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(
            onDismissRequest = { showAllMatchupProps = false },
            sheetState = state,
            containerColor = AppColors.appSurface,
            dragHandle = null,
        ) {
            Box(Modifier.fillMaxWidth().fillMaxHeight(0.94f)) {
                NFLMatchupPropsDetailSheet(
                    awayTeam = game.awayTeam,
                    homeTeam = game.homeTeam,
                    players = source?.second.orEmpty(),
                    onSelect = {
                        showAllMatchupProps = false
                        onSelectProp(it)
                    },
                )
                Icon(
                    AppIcon.XMARK.imageVector,
                    contentDescription = "Close",
                    tint = AppColors.appTextPrimary,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(12.dp)
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(AppColors.appSurfaceElevated.copy(alpha = 0.9f))
                        .clickable { showAllMatchupProps = false }
                        .padding(8.dp),
                )
            }
        }
    }

    PaywallDialogHost(
        show = showParlayPaywall,
        placementId = RevenueCatService.Placement.GENERIC_FEATURE,
        onDismiss = { showParlayPaywall = false },
    )
}

@Composable
private fun NFLPlayerPropsSection(
    players: List<com.wagerproof.core.models.NFLPropPlayer>,
    propsStore: PropsStore,
    onSelectProp: (NFLPlayerPropSelection) -> Unit,
    onExpand: () -> Unit,
) {
    if (players.isNotEmpty()) {
        NFLMatchupPropsWidget(
            players = players,
            onSelect = onSelectProp,
            onExpand = onExpand,
        )
    } else if (propsStore.isLoadingNFL && !propsStore.hasLoadedNFL) {
        WidgetCollapsingSection("Player Props", icon = AppIcon.FOOTBALL_FILL) {
            InsightWidgetSkeleton()
        }
    }
}

/** Normalize rounded ticket counts and tolerate a feed that sends just one side. */
internal fun awayShare(away: String?, home: String?): Double? {
    val a = splitPercent(away)?.takeIf { it <= 100.0 }
    val h = splitPercent(home)?.takeIf { it <= 100.0 }
    return when {
        a == null -> h?.let { 100.0 - it }
        h == null -> a
        a + h > 0.0 -> 100.0 * a / (a + h)
        else -> null
    }
}

@Composable
private fun PublicSpreadSummary(matchup: Matchup, game: NFLPrediction, tickets: Double?, money: Double?, onTap: () -> Unit) {
    val share = tickets ?: money ?: return
    val team = if (share.roundToInt() == 50) null else matchup.team(share < 50)
    val spread = if (share < 50) game.homeSpread ?: game.fgSpreadClose else game.awaySpread ?: game.fgSpreadClose?.let { -it }
    WidgetCollapsingSection("Public spread bets", showsHeader = false) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(if (tickets != null) "Public spread bets" else "Public spread money", color = AppColors.appTextPrimary,
                fontSize = 20.sp, lineHeight = 24.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f, fill = false))
            if (team != null) {
                MatchupTeamAvatar(team, 28.dp, isWinner = matchup.winnerIsHome == (team == matchup.home))
                Text(team.abbr + (spread?.let { " " + GameCardFormatting.formatSpread(it) } ?: ""),
                    color = AppColors.appTextPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            }
            MatchupInfoButton("Public spread bets", listOf("Tickets count individual bets. Money measures the amount wagered. The team logo sits over the larger share in each chart."))
        }
        Row(Modifier.fillMaxWidth().clickable(onClickLabel = "Show public betting", onClick = onTap).padding(vertical = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            if (tickets != null) SpreadSharePie("Tickets", tickets, matchup, Modifier.weight(1f))
            if (money != null) SpreadSharePie("Money", money, matchup, Modifier.weight(1f))
        }
    }
}

@Composable
private fun SpreadSharePie(title: String, away: Double, matchup: Matchup, modifier: Modifier) {
    val share = away.roundToInt()
    val side = if (share == 50) null else matchup.team(share < 50)
    val angle = Math.PI * (away + if (share < 50) 100 else 0) / 100
    Row(modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(50.dp), contentAlignment = Alignment.Center) {
            Canvas(Modifier.size(50.dp)) {
                drawCircle(matchup.home.colors.primary)
                drawArc(matchup.away.colors.primary, -90f, (3.6 * away).toFloat(), true)
            }
            if (side != null) MatchupTeamAvatar(side, 24.dp, Modifier.offset(
                x = (11 * kotlin.math.sin(angle)).dp, y = (-11 * kotlin.math.cos(angle)).dp))
        }
        Column {
            Text(title, color = AppColors.appTextSecondary, fontSize = 13.sp)
            Text(maxOf(share, 100 - share).toString() + "%", color = if (side == null) AppColors.appTextPrimary else AppColors.appWin,
                fontSize = 20.sp, fontWeight = FontWeight.Bold)
        }
    }
}

private fun hasPublicBetting(game: NFLPrediction): Boolean = listOf(
    game.homeMlBets, game.awayMlBets, game.homeMlHandle, game.awayMlHandle, game.mlSplitsLabel,
    game.homeSpreadBets, game.awaySpreadBets, game.homeSpreadHandle, game.awaySpreadHandle, game.spreadSplitsLabel,
    game.overBets, game.underBets, game.overHandle, game.underHandle, game.totalSplitsLabel,
).any { !it.isNullOrBlank() }

// MARK: - Hero weather

@Composable
private fun HeroWeatherRow(game: NFLPrediction, modifier: Modifier = Modifier) {
    if (game.wxIndoors == true) {
        Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            WeatherChip("building.2.crop.circle", "INDOOR", game.wxSummary ?: "Game in Dome/Indoor", AppColors.appAccentBlue)
        }
        return
    }
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        weatherConditionDisplay(game)?.let { (icon, title, tint) ->
            WeatherConditionChip(icon, title, tint)
        }
        game.wxTempF?.let { temp ->
            WeatherChip("thermometer.medium", "TEMP", "${temp.roundToInt()}°F", temperatureTint(temp))
        }
        game.wxWindMph?.let { wind ->
            WeatherChip("wind", "WIND", "${wind.roundToInt()} mph", if (wind >= 15) AppColors.appAccentAmber else AppColors.appAccentBlue)
        }
    }
}

@Composable
private fun WeatherConditionChip(systemImage: String, text: String, tint: Color) {
    Row(
        Modifier
            .background(tint.copy(alpha = 0.12f), CircleShape)
            .border(1.dp, tint.copy(alpha = 0.22f), CircleShape)
            .padding(horizontal = 12.dp, vertical = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        (AppIcon.fromSystemName(systemImage) ?: AppIcon.fromSystemName("wind"))?.let {
            Icon(it.imageVector, null, tint = tint, modifier = Modifier.size(17.dp))
        }
        Text(text, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Black, maxLines = 1)
    }
}

@Composable
private fun WeatherChip(systemImage: String, title: String, value: String, tint: Color) {
    Row(
        Modifier
            .background(tint.copy(alpha = 0.12f), CircleShape)
            .border(1.dp, tint.copy(alpha = 0.22f), CircleShape)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        (AppIcon.fromSystemName(systemImage) ?: AppIcon.fromSystemName("wind"))?.let {
            Icon(it.imageVector, null, tint = tint, modifier = Modifier.size(16.dp))
        }
        Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(title, color = AppColors.appTextSecondary, fontSize = 8.sp, fontWeight = FontWeight.Black)
            Text(value, color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1)
        }
    }
}

/** wxIcon/wxSummary keyword → (icon, title, tint), mirrors iOS mapping. */
private fun weatherConditionDisplay(game: NFLPrediction): Triple<String, String, Color>? {
    val icon = (game.wxIcon ?: "").lowercase(Locale.US)
    val summary = game.wxSummary?.lowercase(Locale.US) ?: ""
    val key = icon.ifEmpty { summary }
    val amber = AppColors.appAccentAmber
    val blue = AppColors.appAccentBlue
    val gray = AppColors.appTextSecondary
    return when {
        key.contains("indoor") || key.contains("dome") -> Triple("building.2.crop.circle", "Indoor", blue)
        key.contains("thunder") || key.contains("storm") -> Triple("cloud.bolt.rain.fill", "Storms", amber)
        key.contains("rain") || key.contains("shower") -> Triple("cloud.rain.fill", "Rain", blue)
        key.contains("snow") || key.contains("sleet") -> Triple("cloud.snow.fill", "Snow", blue)
        key.contains("fog") || key.contains("mist") -> Triple("cloud.fog.fill", "Fog", gray)
        key.contains("wind") -> Triple("wind", "Windy", amber)
        key.contains("cold") -> Triple("thermometer.snowflake", "Cold", blue)
        key.contains("cloud") || key.contains("overcast") -> Triple("cloud.fill", "Cloudy", gray)
        key.contains("partly") -> Triple("cloud.sun.fill", "Partly", amber)
        key.contains("clear") || key.contains("sun") -> Triple("sun.max.fill", "Clear", amber)
        icon.isEmpty() && summary.isEmpty() -> null
        else -> Triple("cloud.sun.fill", "Weather", blue)
    }
}

private fun temperatureTint(temp: Double): Color = when {
    temp <= 35 -> AppColors.appAccentBlue
    temp >= 80 -> AppColors.appAccentRed
    else -> AppColors.appAccentAmber
}

// MARK: - Sportsbooks

private fun sportsbookBoard(odds: SportsbookGameOdds?, pick: NFLSlatePickRow): SportsbookMarketQuotes? {
    val market = footballSportsbookMarket(pick.cardGroup, pick.pickSide, "nfl") ?: return null
    val board = odds?.quotes(market) ?: return null
    return board.takeIf { it.quotes.isNotEmpty() }
}

@Composable
private fun BestBookRow(pick: NFLSlatePickRow) {
    val shape = RoundedCornerShape(12.dp)
    Row(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(AppColors.appPrimary.copy(alpha = 0.08f))
            .border(1.dp, AppColors.appPrimary.copy(alpha = 0.18f), shape)
            .padding(10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        SportsbookLogoView(
            bookKey = pick.bestBook ?: pick.bestBookName ?: "",
            logoURL = pick.bestBookLogo,
            style = SportsbookLogoStyle.REGULAR,
        )
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text("BEST BOOK", color = AppColors.appTextSecondary, fontSize = 9.sp, fontWeight = FontWeight.Black)
            Text(
                pick.bestBookName ?: pick.bestBook ?: "Best Available",
                color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Bold,
            )
        }
        Text(
            bestBookValue(pick),
            color = AppColors.appPrimary, fontSize = 15.sp, fontWeight = FontWeight.Black, fontFamily = FontFamily.Monospace,
        )
    }
}

// MARK: - Signals

@Composable
private fun SignalGroups(
    game: NFLPrediction,
    pick: NFLSlatePickRow,
    awayAbbr: String,
    homeAbbr: String,
    signalsByKey: Map<String, NFLSignalDefinition>,
    onSignalTap: (NFLSignalDefinition) -> Unit,
) {
    val resolved = signalDisplays(game, pick, awayAbbr, homeAbbr, signalsByKey)
    if (resolved.isEmpty()) return
    // Supporting first, then counters, so the amber pills group at the end.
    val ordered = resolved.filter { it.stance != "counter" } + resolved.filter { it.stance == "counter" }
    PickSignalsSection(
        signals = ordered.map { display ->
            PickSignalPillModel(
                id = display.id,
                title = display.displayName,
                contradicts = display.stance == "counter",
            )
        },
        onSelect = { selected ->
            ordered.firstOrNull { it.id == selected.id }
                ?.let { onSignalTap(signalContextDefinition(it)) }
        },
    )
}

private fun signalContextDefinition(signal: NFLSignalDisplay): NFLSignalDefinition {
    val definition = signal.definition
    return NFLSignalDefinition(
        signalKey = signal.key,
        displayName = signal.displayName,
        oneLiner = definition?.oneLiner ?: signal.action ?: signal.team,
        definition = definition?.definition,
        whyItWorks = definition?.whyItWorks,
        betDirection = signal.action ?: signal.label ?: definition?.betDirection,
        typicalHit = definition?.typicalHit ?: signal.tier,
    )
}

private fun signalDisplays(
    game: NFLPrediction,
    pick: NFLSlatePickRow,
    awayAbbr: String,
    homeAbbr: String,
    signalsByKey: Map<String, NFLSignalDefinition>,
): List<NFLSignalDisplay> {
    // Prefer pick.signal_keys (blankets stripped). NFL signals jsonb includes
    // blanket sides_model on nearly every spread — never prefer it raw.
    val displayKeys = FootballBlanketSignals.displayKeys("nfl", pick.signalKeys)
    if (displayKeys.isNotEmpty()) {
        return displayKeys.mapNotNull { key ->
            val embedded = pick.signals.firstOrNull { it.key == key }
            val definition = signalsByKey[key]
            val stance = when {
                embedded?.stance?.lowercase() == "counter" ||
                    embedded?.stance?.lowercase() == "contradict" -> "counter"
                embedded != null -> "support"
                definition == null -> "support"
                signalSupportsPick(game, definition, pick, awayAbbr, homeAbbr) -> "support"
                else -> "counter"
            }
            NFLSignalDisplay(
                key = key,
                displayName = definition?.displayName ?: embedded?.label ?: key,
                team = embedded?.team,
                label = embedded?.label,
                action = embedded?.action,
                stance = stance,
                tier = embedded?.tier,
                definition = definition,
            )
        }
    }
    return pick.signals.mapNotNull { row ->
        if (FootballBlanketSignals.isBlanket("nfl", row.key)) return@mapNotNull null
        val definition = signalsByKey[row.key]
        NFLSignalDisplay(
            key = row.key,
            displayName = definition?.displayName ?: row.label ?: row.key,
            team = row.team,
            label = row.label,
            action = row.action,
            stance = if (row.stance?.lowercase() == "counter") "counter" else "support",
            tier = row.tier,
            definition = definition,
        )
    }
}

/**
 * Stance heuristic used only when the pick row lacks explicit per-signal
 * stances: FADE HOME/AWAY, OVER/UNDER, HOME/AWAY side and team-name matching;
 * unclassified defaults to supporting (mirrors iOS `signalSupportsPick`).
 */
private fun signalSupportsPick(
    game: NFLPrediction,
    signal: NFLSignalDefinition,
    pick: NFLSlatePickRow,
    awayAbbr: String,
    homeAbbr: String,
): Boolean {
    val pickSide = (pick.pickSide ?: "").uppercase(Locale.US)
    val pickLabel = (pick.pickLabel ?: "").uppercase(Locale.US)
    val pickTeam = (pick.pickTeam ?: "").uppercase(Locale.US)
    val direction = (signal.betDirection ?: signal.oneLiner ?: signal.definition ?: "").uppercase(Locale.US)
    val awayUpper = game.awayTeam.uppercase(Locale.US)
    val homeUpper = game.homeTeam.uppercase(Locale.US)

    if (direction.contains("FADE HOME")) {
        return pickSide == "AWAY" || pickTeam == awayUpper || pickLabel.contains(awayAbbr)
    }
    if (direction.contains("FADE AWAY")) {
        return pickSide == "HOME" || pickTeam == homeUpper || pickLabel.contains(homeAbbr)
    }
    if (direction.contains("OVER") || direction.contains("UNDER")) {
        if (pickSide == "OVER" || pickLabel.contains("OVER")) return direction.contains("OVER")
        if (pickSide == "UNDER" || pickLabel.contains("UNDER")) return direction.contains("UNDER")
    }
    if (direction.contains("HOME") || direction.contains("AWAY")) {
        if (pickSide == "HOME") return direction.contains("HOME") && !direction.contains("FADE HOME")
        if (pickSide == "AWAY") return direction.contains("AWAY") && !direction.contains("FADE AWAY")
    }
    if (pickTeam.isNotEmpty()) {
        if (direction.contains(homeUpper) || direction.contains(homeAbbr)) return pickTeam == homeUpper
        if (direction.contains(awayUpper) || direction.contains(awayAbbr)) return pickTeam == awayUpper
    }
    return true
}

// MARK: - Team trends

@Composable
private fun TeamTrendStrip(
    game: NFLPrediction,
    group: NFLPickGroup,
    kind: NFLTrendKind,
    awayAbbr: String,
    homeAbbr: String,
    trendsByAbbr: Map<String, NFLTeamTrendRow>,
    onTrendTap: (NFLTrendDetailSelection) -> Unit,
) {
    val trends = if (group.cardGroup == "team_total") {
        group.picks.mapNotNull { pick ->
            teamAbbrFor(game, pick.pickTeam, awayAbbr, homeAbbr)?.let { trendsByAbbr[it] }
        }
    } else {
        listOfNotNull(trendsByAbbr[awayAbbr], trendsByAbbr[homeAbbr])
    }
    if (trends.isEmpty()) return

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("Team Trends", color = AppColors.appTextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Black)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            trends.forEach { trend ->
                TrendCard(trend, kind, Modifier.weight(1f)) { onTrendTap(NFLTrendDetailSelection(trend, kind)) }
            }
        }
    }
}

@Composable
private fun TrendCard(trend: NFLTeamTrendRow, kind: NFLTrendKind, modifier: Modifier = Modifier, onTap: () -> Unit) {
    val shape = RoundedCornerShape(14.dp)
    Column(
        modifier
            .clip(shape)
            .background(AppColors.appSurfaceMuted.copy(alpha = 0.45f))
            .border(1.dp, Color.White.copy(alpha = 0.08f), shape)
            .clickable(onClick = onTap)
            .padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            GameCardTeamAvatar(sport = "nfl", team = trend.teamAbbr, diameter = 22.dp, colors = NFLTeamColors.colorPair(trend.teamAbbr))
            Text(trend.teamAbbr, color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.Black)
            Spacer(Modifier.weight(1f))
            AppIcon.fromSystemName("chevron.up.forward")?.let {
                Icon(it.imageVector, null, tint = AppColors.appTextSecondary, modifier = Modifier.size(9.dp))
            }
        }
        Text(
            trendSeasonText(trend, kind),
            color = AppColors.appTextPrimary, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
            val chips = lastChips(trend, kind)
            Text("L${chips.size}", color = AppColors.appTextSecondary, fontSize = 9.sp, fontWeight = FontWeight.Black)
            chips.forEach { chip -> TrendResultChip(chip) }
        }
    }
}

@Composable
private fun TrendResultChip(raw: String) {
    val value = raw.uppercase(Locale.US)
    Box(Modifier.size(21.dp).background(nflTrendChipColor(value), CircleShape), contentAlignment = Alignment.Center) {
        Text(value, color = Color.White, fontSize = 9.sp, fontWeight = FontWeight.Black)
    }
}

// MARK: - Signal definition sheet

@Composable
private fun SignalDefinitionSheet(signal: NFLSignalDefinition, perfByKey: Map<String, SignalPerformance>) {
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Text(signal.displayName ?: signal.signalKey, color = AppColors.appTextPrimary, fontSize = 22.sp, fontWeight = FontWeight.Black)
        signal.oneLiner?.let {
            Text(it, color = AppColors.appPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold)
        }
        // Chart first, then prose — the reader asks "does this actually win?"
        // before "what is it?".
        perfByKey[signal.signalKey].let { perf ->
            SignalBacktestChart(
                backtestRaw = signal.typicalHit,
                seasonN = perf?.n ?: 0,
                seasonWins = perf?.wins ?: 0,
                seasonLosses = perf?.losses ?: 0,
                seasonPushes = perf?.pushes ?: 0,
                seasonHitRate = perf?.hitRate ?: 0.0,
            )
        }
        SignalBlock("Definition", signal.definition)
        SignalBlock("Why It Works", signal.whyItWorks)
        SignalBlock("Bet Direction", signal.betDirection)
        Spacer(Modifier.size(12.dp))
    }
}

@Composable
private fun SignalBlock(title: String, body: String?) {
    if (body.isNullOrEmpty()) return
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(AppColors.appSurfaceMuted.copy(alpha = 0.45f))
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(title.uppercase(Locale.US), color = AppColors.appTextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Black)
        Text(body, color = AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
    }
}

// MARK: - Trend detail sheet

@Composable
private fun TrendDetailSheet(sel: NFLTrendDetailSelection) {
    val rows = detailRows(sel)
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            GameCardTeamAvatar(sport = "nfl", team = sel.team.teamAbbr, diameter = 38.dp, colors = NFLTeamColors.colorPair(sel.team.teamAbbr))
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text("${sel.team.teamAbbr} ${sel.kind.title}", color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.Black)
                Text("Season game log, newest first", color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Medium)
            }
        }
        Column {
            TrendDetailHeader(sel.kind)
            if (rows.isEmpty()) {
                Text(
                    "No posted rows for this trend type.",
                    color = AppColors.appTextMuted, fontSize = 13.sp, fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth().padding(vertical = 16.dp),
                )
            } else {
                rows.forEach { row -> TrendDetailRowView(row) }
            }
        }
        Spacer(Modifier.size(12.dp))
    }
}

@Composable
private fun TrendDetailHeader(kind: NFLTrendKind) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(AppColors.appSurfaceMuted.copy(alpha = 0.7f))
            .padding(vertical = 8.dp, horizontal = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        TableHeaderCell("Date", Modifier.width(42.dp))
        TableHeaderCell("Opp", Modifier.width(92.dp), TextAlign.Start)
        TableHeaderCell(kind.lineHeader, Modifier.width(50.dp))
        TableHeaderCell(kind.resultHeader, Modifier.width(42.dp))
        TableHeaderCell(kind.marginHeader, Modifier.weight(1f))
    }
}

@Composable
private fun TableHeaderCell(text: String, modifier: Modifier, align: TextAlign = TextAlign.Center) {
    Text(
        text.uppercase(Locale.US),
        color = AppColors.appTextSecondary, fontSize = 9.sp, fontWeight = FontWeight.Black,
        textAlign = align, maxLines = 1, modifier = modifier,
    )
}

@Composable
private fun TrendDetailRowView(row: NFLTrendGameDetailRow) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 2.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(AppColors.appSurface.copy(alpha = 0.55f))
            .padding(vertical = 9.dp, horizontal = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TableValueCell(trendDateText(row.date), Modifier.width(42.dp))
        Row(Modifier.width(92.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                row.locationMarker,
                color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.Black,
                textAlign = TextAlign.End, modifier = Modifier.width(16.dp),
            )
            GameCardTeamAvatar(sport = "nfl", team = row.opponent, diameter = 20.dp, colors = NFLTeamColors.colorPair(row.opponent))
            Text(row.opponent, color = AppColors.appTextPrimary, fontSize = 10.sp, fontWeight = FontWeight.Black, maxLines = 1)
        }
        TableValueCell(row.lineText, Modifier.width(50.dp))
        Box(Modifier.width(42.dp), contentAlignment = Alignment.Center) { TrendResultChip(row.result) }
        TableValueCell(formatSigned(row.margin), Modifier.weight(1f), marginColor(row.margin))
    }
}

@Composable
private fun TableValueCell(text: String, modifier: Modifier, color: Color = AppColors.appTextPrimary) {
    Text(
        text,
        color = color, fontSize = 10.sp, fontWeight = FontWeight.Bold,
        textAlign = TextAlign.Center, maxLines = 1, modifier = modifier,
    )
}

// MARK: - Headlines (mirror iOS NFLGameBottomSheet 1:1)

/**
 * Per-market summary sentence — port of iOS `predictionHeadline(for:)`.
 *
 * NFL's `nfl_predictions_epa` is a CLASSIFIER with no model fair line, but the
 * slate pick rows DO carry `model_line` / `model_number`, so spread and total
 * cards quote a real model-vs-market gap when those columns are populated and
 * fall back to naming the selection (moneyline quotes win probability) when they
 * are not. Never invent a fair line from the classifier's probabilities.
 */
internal fun predictionHeadline(group: NFLPickGroup): String? {
    val pick = group.picks.firstOrNull { it.hasPlay == true } ?: group.picks.firstOrNull() ?: return null

    val selection = displayPickLabel(pick)
    val marketLine = pick.bestLine ?: pick.vegasLine
    val modelLine = pick.modelLine ?: pick.modelNumber
    val direction = overUnderDirection(pick)

    return when (group.cardGroup) {
        "spread", "h1_spread" -> {
            val team = pick.pickTeam
            if (team != null && modelLine != null && marketLine != null &&
                modelLine.isFinite() && marketLine.isFinite()
            ) {
                val scope = if (group.cardGroup == "h1_spread") "First half" else "Full game"
                "$scope: model makes ${teamNickname(team)} ${formatPickLine(modelLine, pick)} versus " +
                    "${formatPickLine(marketLine, pick)} at the market, backing $selection."
            } else {
                "The model backs $selection."
            }
        }

        "total", "h1_total" -> {
            if (direction == null) {
                "The model backs $selection."
            } else {
                val scope = if (group.cardGroup == "h1_total") "First half" else "Full game"
                if (modelLine != null && marketLine != null && modelLine.isFinite() && marketLine.isFinite()) {
                    "$scope: model projects ${roundedStr(modelLine)} versus ${roundedStr(marketLine)} " +
                        "at the market — leans $direction."
                } else {
                    "$scope: model leans $direction."
                }
            }
        }

        "team_total" -> {
            val team = pick.pickTeam
            if (team != null && direction != null) {
                val model = modelLine?.let { roundedStr(it) } ?: "—"
                val market = marketLine?.let { roundedStr(it) } ?: "—"
                "The model projects ${teamNickname(team)} for $model points versus $market at the market, " +
                    "leaning $direction."
            } else {
                "The model backs $selection."
            }
        }

        "moneyline", "h1_ml" -> {
            val team = pick.pickTeam
            val probability = pick.modelNumber
            if (team != null && probability != null && probability.isFinite()) {
                val scope = if (group.cardGroup == "h1_ml") "First half" else "Full game"
                "$scope: model backs ${teamNickname(team)} to win at ${(probability * 100).roundToInt()}%."
            } else {
                "The model backs $selection."
            }
        }

        else -> "The model backs $selection."
    }
}

/**
 * The widest ticket-vs-money divergence across the posted NFL markets — port of
 * iOS `publicBettingHeadline`. Below a 5-point gap the split isn't a finding, so
 * the copy says so rather than dressing up noise.
 */
internal fun publicBettingHeadline(game: NFLPrediction, awayAbbr: String, homeAbbr: String): String {
    data class Split(val market: String, val side: String, val bets: Double, val money: Double) {
        val gap: Double get() = money - bets
    }

    val rows = listOf(
        Triple("moneyline", awayAbbr, game.awayMlBets to game.awayMlHandle),
        Triple("moneyline", homeAbbr, game.homeMlBets to game.homeMlHandle),
        Triple("spread", awayAbbr, game.awaySpreadBets to game.awaySpreadHandle),
        Triple("spread", homeAbbr, game.homeSpreadBets to game.homeSpreadHandle),
        Triple("total", "OVER", game.overBets to game.overHandle),
        Triple("total", "UNDER", game.underBets to game.underHandle),
    )
    val complete = rows.mapNotNull { (market, side, raw) ->
        val bets = splitPercent(raw.first) ?: return@mapNotNull null
        val money = splitPercent(raw.second) ?: return@mapNotNull null
        Split(market, side, bets, money)
    }

    val strongest = complete.maxByOrNull { abs(it.gap) }
        ?: return "Ticket and money percentages show where public volume and wager size agree or diverge."
    if (abs(strongest.gap) < 5) {
        return "Tickets and money are broadly aligned across the available NFL markets."
    }
    return "${strongest.money.roundToInt()}% of ${strongest.market} money is on ${strongest.side}, " +
        "versus ${strongest.bets.roundToInt()}% of tickets — the clearest public split."
}

/** Splits arrive as "62", "62%", or a 0…1 fraction; normalise to whole points. */
private fun splitPercent(raw: String?): Double? {
    val trimmed = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    val number = trimmed.removeSuffix("%").replace("%", "").toDoubleOrNull() ?: return null
    if (!number.isFinite() || number < 0) return null
    return if (number <= 1 && !trimmed.endsWith("%")) number * 100 else number
}

/** Head-to-head read — port of iOS `matchupHistoryHeadline`. */
internal fun matchupHistoryHeadline(history: List<NFLMatchupHistoryRow>): String? {
    if (history.isEmpty()) return null
    val winners = history.mapNotNull { it.winnerTeam }
    // Ties break on the LOWER team name so repeated renders never flip the copy
    // (Swift's `max(by:)` keeps the later element on equal counts, which for its
    // descending name comparison is the alphabetically smaller key).
    val leader = winners.groupingBy { it }.eachCount().entries
        .sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key })
        .firstOrNull()
    val overs = history.count { it.ouResult?.uppercase(Locale.US) == "OVER" }
    val unders = history.count { it.ouResult?.uppercase(Locale.US) == "UNDER" }

    val parts = mutableListOf<String>()
    if (leader != null && leader.value > winners.size - leader.value) {
        parts += "${leader.key} won ${leader.value} of ${history.size} recent meetings"
    } else {
        parts += "The last ${history.size} meetings are split"
    }
    if (overs > unders) {
        parts += "$overs finished OVER"
    } else if (unders > overs) {
        parts += "$unders finished UNDER"
    }
    return parts.joinToString("; ") + "."
}

// MARK: - Grouping / formatting logic (mirrors iOS helpers 1:1)

private fun isMoneylineCard(pick: NFLSlatePickRow): Boolean =
    pick.cardGroup == "moneyline" || pick.cardGroup == "h1_ml"

private fun displayPickLabel(pick: NFLSlatePickRow): String {
    if (pick.cardGroup != "spread" && pick.cardGroup != "h1_spread") {
        return pick.pickLabel ?: pick.recommendation ?: "No Bet"
    }
    val team = pick.pickTeam ?: return pick.pickLabel ?: pick.recommendation ?: "No Bet"
    val prefix = if (pick.cardGroup == "h1_spread") "$team 1H" else team
    return "$prefix ${formatPickLine(pick.bestLine ?: pick.vegasLine, pick)}"
}

private fun overUnderDirection(pick: NFLSlatePickRow): String? = nflDirection(pick)

private fun teamNickname(team: String): String {
    val abbr = NFLTeamAssets.abbr(team)
    NFLTeamAssets.byAbbr[abbr.uppercase(Locale.US)]?.nick?.takeIf { it.isNotEmpty() }?.let { return it }
    return team.split(" ").lastOrNull { it.isNotEmpty() } ?: team
}

private fun formatPickLine(value: Double?, pick: NFLSlatePickRow): String {
    value ?: return "—"
    if (pick.cardGroup == "spread" || pick.cardGroup == "h1_spread") {
        return GameCardFormatting.formatSpread(value)
    }
    return fmtHalf(value)
}

private fun roundedStr(value: Double): String =
    if (value == value.toLong().toDouble()) value.toLong().toString() else String.format(Locale.US, "%.1f", value)

private fun formatSigned(value: Double?): String {
    value ?: return "—"
    return "${if (value >= 0) "+" else ""}${String.format(Locale.US, "%.1f", value)}"
}

private fun bestBookValue(pick: NFLSlatePickRow): String {
    if (isMoneylineCard(pick)) {
        return GameCardFormatting.formatMoneyline(pick.bestOdds?.roundToInt())
    }
    val line = formatPickLine(pick.bestLine, pick)
    val odds = GameCardFormatting.formatMoneyline(pick.bestOdds?.roundToInt())
    return "$line $odds"
}

private fun hasBestBook(pick: NFLSlatePickRow): Boolean =
    pick.bestBook != null || pick.bestBookName != null || pick.bestBookLogo != null ||
        pick.bestLine != null || pick.bestOdds != null

private fun marginColor(value: Double?): Color = when {
    value == null -> AppColors.appTextSecondary
    value > 0 -> hexColor(0x22C55E)
    value < 0 -> AppColors.appAccentRed
    else -> AppColors.appTextSecondary
}

private fun trendKind(cardGroup: String): NFLTrendKind? = when (cardGroup) {
    "spread" -> NFLTrendKind.SPREAD
    "total" -> NFLTrendKind.TOTAL
    "team_total" -> NFLTrendKind.TEAM_TOTAL
    "h1_spread" -> NFLTrendKind.H1_SPREAD
    "h1_total" -> NFLTrendKind.H1_TOTAL
    else -> null
}

private fun trendSeasonText(trend: NFLTeamTrendRow, kind: NFLTrendKind): String = when (kind) {
    NFLTrendKind.SPREAD ->
        "Season ATS ${trend.atsW ?: 0}-${trend.atsL ?: 0}-${trend.atsP ?: 0} ${percentStr(trend.atsPct)}"
    NFLTrendKind.TOTAL ->
        "Season O/U ${trend.ouO ?: 0}-${trend.ouU ?: 0} ${percentStr(trend.overPct)}"
    NFLTrendKind.TEAM_TOTAL ->
        "Season TT Over ${trend.ttO ?: 0}-${trend.ttU ?: 0} ${percentStr(trend.ttOverPct)}"
    NFLTrendKind.MONEYLINE ->
        "Season SU ${trend.suRecord ?: "${trend.suW ?: 0}-${trend.suL ?: 0}"}"
    NFLTrendKind.H1_SPREAD ->
        "Season 1H ATS ${trend.h1AtsW ?: 0}-${trend.h1AtsL ?: 0}-${trend.h1AtsP ?: 0} ${percentStr(trend.h1AtsPct)}"
    NFLTrendKind.H1_TOTAL ->
        "Season 1H O/U ${trend.h1OuO ?: 0}-${trend.h1OuU ?: 0} ${percentStr(trend.h1OverPct)}"
}

private fun lastChips(trend: NFLTeamTrendRow, kind: NFLTrendKind): List<String> = when (kind) {
    NFLTrendKind.SPREAD -> trend.last5Ats.take(5)
    NFLTrendKind.H1_SPREAD -> trend.gameLog.mapNotNull { it.h1Ats }.take(5)
    NFLTrendKind.TOTAL -> trend.last5Ou.take(5)
    NFLTrendKind.H1_TOTAL -> trend.gameLog.mapNotNull { it.h1Ou }.take(5)
    NFLTrendKind.TEAM_TOTAL -> trend.gameLog.mapNotNull { it.tt }.take(5)
    NFLTrendKind.MONEYLINE -> trend.last5Su.take(5)
}

private fun detailRows(sel: NFLTrendDetailSelection): List<NFLTrendGameDetailRow> =
    sel.team.gameLog.mapNotNull { log ->
        val result: String?
        val line: Double?
        val margin: Double?
        when (sel.kind) {
            NFLTrendKind.SPREAD -> { result = log.ats; line = log.spread; margin = log.coverMargin }
            NFLTrendKind.TOTAL -> { result = log.ou; line = log.total; margin = log.ouMargin }
            NFLTrendKind.TEAM_TOTAL -> { result = log.tt; line = log.ttLine; margin = log.ttMargin }
            NFLTrendKind.MONEYLINE -> { result = log.su; line = null; margin = null }
            NFLTrendKind.H1_SPREAD -> { result = log.h1Ats; line = log.h1Spread; margin = log.h1CoverMargin }
            NFLTrendKind.H1_TOTAL -> { result = log.h1Ou; line = log.h1Total; margin = log.h1OuMargin }
        }
        if (result.isNullOrEmpty()) return@mapNotNull null
        NFLTrendGameDetailRow(
            date = log.date,
            opponent = log.opp ?: "",
            locationMarker = if (log.isHome == false) "@" else "",
            lineText = line?.let { fmtHalf(it) } ?: "—",
            result = result,
            margin = margin,
        )
    }

private fun teamAbbrFor(game: NFLPrediction, team: String?, awayAbbr: String, homeAbbr: String): String? {
    team ?: return null
    if (team == game.homeTeam) return homeAbbr
    if (team == game.awayTeam) return awayAbbr
    return NFLTeamAssets.abbr(team)
}

private fun percentStr(value: Double?): String =
    value?.let { "${(it * 100).roundToInt()}%" } ?: "—"

private fun trendDateText(raw: String?): String {
    if (raw.isNullOrEmpty()) return "—"
    for (pattern in listOf("yyyy-MM-dd", "yyyy-MM-dd HH:mm:ss")) {
        runCatching {
            val date = LocalDate.parse(raw.take(10), DateTimeFormatter.ofPattern(pattern.take(10)))
            return date.format(DateTimeFormatter.ofPattern("MM/dd"))
        }
    }
    return shortDate(raw)
}

private fun shortDate(raw: String?): String {
    if (raw.isNullOrEmpty()) return "—"
    return if (raw.length >= 10) raw.substring(5, 10).replace("-", "/") else raw
}

private fun fmtHalf(value: Double?): String {
    val r = GameCardFormatting.roundToNearestHalf(value) ?: return "—"
    return if (r % 1.0 == 0.0) r.toInt().toString() else String.format(Locale.US, "%.1f", r)
}
