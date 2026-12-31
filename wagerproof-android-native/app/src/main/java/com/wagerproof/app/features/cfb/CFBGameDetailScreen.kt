package com.wagerproof.app.features.cfb

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.components.AgentPickRationaleWidget
import com.wagerproof.app.features.analytics.GamePublicBettingCard
import com.wagerproof.app.features.components.MatchupWidgetScroll
import com.wagerproof.app.features.components.WidgetCollapsingSection
import com.wagerproof.app.features.gamecards.BestBookChip
import com.wagerproof.app.features.gamecards.CFBTeamColors
import com.wagerproof.app.features.gamecards.GameCardFormatting
import com.wagerproof.app.features.gamecards.GameCardTeamAvatar
import com.wagerproof.app.features.gamecards.Matchup
import com.wagerproof.app.features.gamecards.MatchupBookLines
import com.wagerproof.app.features.gamecards.MatchupCompactBar
import com.wagerproof.app.features.gamecards.MatchupHero
import com.wagerproof.app.features.gamecards.matchupWeather
import com.wagerproof.app.features.gamecards.MatchupMarket
import com.wagerproof.app.features.gamecards.MatchupMarketContent
import com.wagerproof.app.features.gamecards.MatchupRecommendedPlays
import com.wagerproof.app.features.gamecards.MatchupScoreSection
import com.wagerproof.app.features.gamecards.SportsbookLogoStyle
import com.wagerproof.app.features.gamecards.SportsbookLogoView
import com.wagerproof.app.features.gamecards.matchupSave
import com.wagerproof.app.features.games.GameConsensusKey
import com.wagerproof.app.features.gamewidgets.AgentConsensusSection
import com.wagerproof.app.features.gamewidgets.MatchupAgentPicks
import com.wagerproof.app.features.paywall.ProContentSection
import com.wagerproof.core.design.components.PickSignalPillModel
import com.wagerproof.core.design.components.PickSignalsSection
import com.wagerproof.core.design.components.SignalBacktestChart
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.CFBPrediction
import com.wagerproof.core.models.CFBSignalDefinition
import com.wagerproof.core.models.CFBSlateFlag
import com.wagerproof.core.models.CFBTeamAssets
import com.wagerproof.core.models.SignalPerformance
import com.wagerproof.core.models.SportsbookGameOdds
import com.wagerproof.core.models.SportsbookMarket
import com.wagerproof.core.services.CFBSignalDefinitionsService
import com.wagerproof.core.services.SignalPerformanceService
import com.wagerproof.core.services.SignalSport
import com.wagerproof.core.services.SportsbookOddsService
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.SportsbookPreferenceStore
import java.util.Locale
import kotlin.math.min
import kotlin.math.roundToInt
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

/**
 * CFB matchup page. The model's sides come first, then projections, public
 * money and research. Each market is one [CFBMarket] built from the slate pick
 * and the game row, and every widget that shows it reads the same instance.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CFBGameDetailPage(
    game: CFBPrediction,
    topInset: Dp,
    bottomInset: Dp,
) {
    val achievementStore = com.wagerproof.app.di.appGraph().achievements
    androidx.compose.runtime.LaunchedEffect(Unit) { achievementStore.record("game_analysis") }

    var signalDefs by remember { mutableStateOf<Map<String, CFBSignalDefinition>>(emptyMap()) }
    var trendsByTeam by remember { mutableStateOf<Map<String, CFBTeamTrendRow>>(emptyMap()) }
    var perfByKey by remember { mutableStateOf<Map<String, SignalPerformance>>(emptyMap()) }
    var slatePicks by remember(game.gameId) { mutableStateOf<List<CFBSlatePickRow>>(emptyList()) }

    var selectedSignal by remember { mutableStateOf<CFBSlateFlag?>(null) }
    var selectedTrend by remember { mutableStateOf<TrendDetailSelection?>(null) }
    var bookOdds by remember(game.gameId) { mutableStateOf<SportsbookGameOdds?>(null) }

    LaunchedEffect(game.gameId, game.awayTeam, game.homeTeam, game.kickoff) {
        bookOdds = SportsbookOddsService.cfbOdds(
            gameId = game.gameId,
            awayTeam = game.awayTeam,
            homeTeam = game.homeTeam,
            kickoff = game.kickoff,
        )
    }

    LaunchedEffect(game.gameId) {
        coroutineScope {
            val defs = async { CFBSignalDefinitionsService.shared.definitionsBySource() }
            val trends = async { loadTeamTrends(game) }
            val performance = async { SignalPerformanceService.shared.performances(SignalSport.CFB, game.season ?: currentFootballSeason()) }
            val picks = async {
                if ((game.runId ?: "").contains("slate", ignoreCase = true)) {
                    loadCFBSlateDetailPicksResult(game.gameId)
                } else null
            }
            signalDefs = defs.await()
            trendsByTeam = trends.await()
            perfByKey = performance.await()
            picks.await()?.onSuccess { slatePicks = it }
        }
    }

    val matchup = remember(game) { cfbMatchup(game) }
    val markets = remember(matchup, game, slatePicks) { cfbMarkets(matchup, game, slatePicks) }
    val selectedBooks = SportsbookPreferenceStore.selectedKeys
    val parlay = remember(markets, bookOdds, selectedBooks) { cfbParlay(markets, bookOdds, selectedBooks) }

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

        item {
            AgentConsensusSection(
                matchup = matchup,
                sport = GamesStore.Sport.cfb,
                gameId = GameConsensusKey.of(game),
                gameDate = game.gameDate,
            )
        }

        fun marketSection(market: CFBMarket) = item(key = market.pick.id) {
            val pick = market.pick
            val row = market.row
            WidgetCollapsingSection(pick.label) {
                ProContentSection(title = pick.label, minHeight = 154.dp) {
                    MatchupMarketContent(matchup, pick) {
                        BestBook(market, bookOdds, selectedBooks)
                        val buckets = signalBuckets(game, row, signalDefs, market.slate)
                        // Supporting first, so the amber pills group at the end.
                        val signals = buckets.supporting + buckets.contradicting
                        PickSignalsSection(
                            signals = signals.map { flag ->
                                PickSignalPillModel(
                                    id = flag.id,
                                    title = flag.signalDefinition?.displayName ?: flag.source,
                                    contradicts = buckets.contradicting.any { it.id == flag.id },
                                )
                            },
                            onSelect = { selected -> signals.firstOrNull { it.id == selected.id }?.let { selectedSignal = it } },
                        )
                        TeamTrendStrip(game, row, trendsByTeam) { team, trend ->
                            selectedTrend = TrendDetailSelection(team, row.id, trend)
                        }
                    }
                }
            }
        }

        main.forEach { marketSection(it) }
        game.predictedScore?.let { score -> item { MatchupScoreSection(matchup, score.away, score.home) } }
        markets.filter { it.isTeamTotal }.forEach { marketSection(it) }
        markets.filter { it.isHalf }.forEach { marketSection(it) }

        item {
            WidgetCollapsingSection("Public Betting") {
                GamePublicBettingCard(
                    sport = "cfb",
                    awayTeam = game.awayTeam,
                    homeTeam = game.homeTeam,
                    awayColor = matchup.away.colors.primary,
                    homeColor = matchup.home.colors.primary,
                    gameDate = game.gameDate,
                )
            }
        }

        item { WidgetCollapsingSection("Line Movement") { CFBLineMovementSection(game) } }

        // The columns are the model's sides, so they are gated like the picks.
        if (bookOdds != null && main.isNotEmpty()) {
            item {
                ProContentSection(title = "Sportsbook Lines", minHeight = 120.dp) {
                    MatchupBookLines(matchup, bookOdds, main.map { it.pick }, selectedBooks)
                }
            }
        }

        parlay?.let { ticket ->
            item {
                ProContentSection(title = "Same Game Parlay", minHeight = 210.dp) { SameGameParlay(matchup, ticket) }
            }
        }

        if (trendsByTeam.values.any { it.gameLog.isNotEmpty() }) {
            item {
                ProContentSection(title = "Recent Results", minHeight = 210.dp) { RecentResults(game, trendsByTeam) }
            }
        }

        item { HonestySection() }

        item {
            AgentPickRationaleWidget(
                gameKeys = listOf(game.gameId, game.trainingKey, game.uniqueId, "${game.awayTeam}_${game.homeTeam}"),
                modifier = Modifier.padding(horizontal = 16.dp).padding(bottom = 12.dp),
            )
        }

        item { MatchupAgentPicks(matchup, GameConsensusKey.of(game)) }
    }

    selectedSignal?.let { flag ->
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = false)
        ModalBottomSheet(onDismissRequest = { selectedSignal = null }, sheetState = sheetState) {
            SignalDefinitionSheet(flag, game, signalDefs, perfByKey)
        }
    }

    selectedTrend?.let { sel ->
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(onDismissRequest = { selectedTrend = null }, sheetState = sheetState) {
            TrendDetailSheet(sel)
        }
    }
}

// MARK: - Hero weather

@Composable
private fun HeroWeatherRow(game: CFBPrediction, modifier: Modifier = Modifier) {
    if (game.wxIndoors == true) {
        Row(modifier, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            WeatherChip("building.2.fill", "Indoor / Dome", Color(0xFFA78BFA))
        }
        return
    }
    val temp = game.wxTempF ?: game.temperature
    val wind = game.wxWindMph ?: game.windSpeed
    val condition = weatherCondition(game)
    if (condition == null && temp == null && wind == null) return
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        condition?.let { WeatherChip(it.second, it.first, it.third) }
        temp?.let { WeatherChip("thermometer.medium", "${it.toInt()}°", tempTint(it)) }
        wind?.let { WeatherChip("wind", "${it.toInt()} mph", Color(0xFF60A5FA)) }
    }
}

@Composable
private fun WeatherChip(systemImage: String, text: String, tint: Color) {
    Row(
        Modifier
            .background(tint.copy(alpha = 0.13f), CircleShape)
            .border(0.6.dp, tint.copy(alpha = 0.32f), CircleShape)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(3.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        (AppIcon.fromSystemName(systemImage) ?: AppIcon.fromSystemName("wind"))?.let {
            Icon(it.imageVector, null, tint = tint, modifier = Modifier.size(12.dp))
        }
        Text(text, color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.Black, maxLines = 1)
    }
}

// MARK: - Prices

@Composable
private fun BestBook(market: CFBMarket, odds: SportsbookGameOdds?, selectedBooks: Set<String>) {
    val pick = market.pick
    val quoted = when (market.row.id) {
        "spread" -> pick.isHome?.let { SportsbookMarket.Spread(it) }
        "total" -> pick.isOver?.let { SportsbookMarket.Total(it) }
        "moneyline" -> pick.isHome?.let { SportsbookMarket.Moneyline(it) }
        else -> null
    }
    val board = quoted?.let { odds?.quotes(it) }?.takeIf { it.quotes.isNotEmpty() }
    fun line(value: Double) = if (pick.market == MatchupMarket.SPREAD) GameCardFormatting.formatSpread(value) else fmtHalf(value)
    if (board != null) {
        BestBookChip(
            quotes = board,
            selectedBookKeys = selectedBooks,
            marketTitle = pick.label,
            selectionTitle = pick.title,
            formatLine = ::line,
        )
        return
    }
    val slate = market.slate ?: return
    val book = slate.bestBookName ?: slate.bestBook ?: return
    val number = listOfNotNull(
        slate.bestLine?.takeIf { pick.market != MatchupMarket.MONEYLINE }?.let(::line),
        slate.bestOdds?.let { GameCardFormatting.formatMoneyline(it.roundToInt()) },
    )
    if (number.isEmpty()) return
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        SportsbookLogoView(bookKey = slate.bestBook ?: book, logoURL = slate.bestBookLogo, style = SportsbookLogoStyle.COMPACT)
        Text("$book ${number.joinToString(" ")}", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

@Composable
private fun SameGameParlay(matchup: Matchup, ticket: CFBParlay) {
    WidgetCollapsingSection("Same Game Parlay") {
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).matchupSave(ticket.saved(matchup)).padding(vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            ticket.legs.forEach { leg ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(leg.title, color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                    Text(GameCardFormatting.formatMoneyline(leg.price), color = AppColors.appTextPrimary, fontSize = 15.sp)
                }
            }
            Row(Modifier.fillMaxWidth()) {
                Payout("Est. odds", GameCardFormatting.formatMoneyline(ticket.american), Modifier.weight(1f))
                Payout("Implied chance", String.format(Locale.US, "%.1f%%", 100 / ticket.decimal), Modifier.weight(1f))
                Payout("$100 to win", String.format(Locale.US, "$%.2f", 100 * (ticket.decimal - 1)), Modifier.weight(1f))
            }
            Text("Estimate from individual ${ticket.book} prices. The book may offer less.", color = AppColors.appTextSecondary, fontSize = 13.sp)
        }
    }
}

@Composable
private fun Payout(label: String, value: String, modifier: Modifier) {
    Column(modifier) {
        Text(label, color = AppColors.appTextSecondary, fontSize = 13.sp, maxLines = 1)
        Text(value, color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold, maxLines = 1)
    }
}

// MARK: - Recent results

/** CFB has no head-to-head feed, so this uses each team's own season log. */
@Composable
private fun RecentResults(game: CFBPrediction, trendsByTeam: Map<String, CFBTeamTrendRow>) {
    val teams = listOf(game.awayTeam, game.homeTeam).filter { trendsByTeam[it]?.gameLog?.isNotEmpty() == true }
    var chosen by remember(game.gameId) { mutableStateOf(game.awayTeam) }
    val team = chosen.takeIf { it in teams } ?: teams.firstOrNull() ?: return
    WidgetCollapsingSection("Recent Results") {
        if (teams.size > 1) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                teams.forEach { name ->
                    val isSelected = name == team
                    Text(
                        CFBTeamAssets.abbr(name),
                        color = if (isSelected) AppColors.appSurface else AppColors.appTextSecondary,
                        fontSize = 14.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
                        modifier = Modifier.weight(1f).clip(CircleShape)
                            .background(if (isSelected) AppColors.appTextPrimary else AppColors.appTextPrimary.copy(alpha = 0.07f))
                            .selectable(selected = isSelected, role = Role.Tab) { chosen = name }
                            .heightIn(min = 48.dp).wrapContentHeight(),
                    )
                }
            }
        }
        val results = trendsByTeam[team]?.last5Logs.orEmpty()
        val largest = results.maxOfOrNull { log ->
            val mine = log.ptsFor
            val theirs = log.ptsAgainst
            if (mine == null || theirs == null) 0 else kotlin.math.abs(mine - theirs)
        }?.coerceAtLeast(1) ?: 1
        results.forEach { log ->
            val opponent = CFBTeamAssets.abbr(log.opp ?: "Opponent")
            val place = if (log.neutralSite == true) "(n)" else if (log.isHome == false) "@" else "vs"
            val mine = log.ptsFor
            val theirs = log.ptsAgainst
            val total = when (log.ou?.take(1)?.uppercase(Locale.US)) { "O" -> "Over"; "U" -> "Under"; "P" -> "Push"; else -> null }
            Row(
                Modifier.fillMaxWidth().heightIn(min = 44.dp).semantics(mergeDescendants = true) {},
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("$place $opponent", color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.weight(1.2f))
                Text(if (mine != null && theirs != null) "$mine–$theirs" else "—", color = AppColors.appTextPrimary, fontSize = 15.sp, modifier = Modifier.weight(1f))
                Column(Modifier.weight(1.2f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    val margin = if (mine != null && theirs != null) mine - theirs else null
                    val tint = when {
                        margin == null || margin == 0 -> AppColors.appTextSecondary
                        margin > 0 -> AppColors.appWin
                        else -> AppColors.appLoss
                    }
                    Text(when {
                        margin == null -> "—"
                        margin == 0 -> "Tie"
                        margin > 0 -> "Won by $margin"
                        else -> "Lost by " + -margin
                    }, color = tint, fontSize = 13.sp)
                    if (margin != null && margin != 0) {
                        Box(Modifier.fillMaxWidth(0.86f * kotlin.math.abs(margin) / largest).height(4.dp).background(tint, CircleShape))
                    }
                }
                Text(
                    total?.let { listOfNotNull(it, log.total?.let(::fmtHalf)).joinToString(" ") } ?: "—",
                    color = AppColors.appTextSecondary, fontSize = 13.sp, textAlign = TextAlign.End, maxLines = 1, modifier = Modifier.weight(1.2f),
                )
            }
        }
    }
}

// MARK: - Team trend strip

@Composable
private fun TeamTrendStrip(
    game: CFBPrediction,
    row: CFBMarketRow,
    trendsByTeam: Map<String, CFBTeamTrendRow>,
    onTrendTap: (String, CFBTeamTrendRow) -> Unit,
) {
    val away = trendsByTeam[game.awayTeam]
    val home = trendsByTeam[game.homeTeam]
    val show = when (row.id) {
        "tt-home" -> home != null
        "tt-away" -> away != null
        else -> away != null || home != null
    }
    if (!show) return
    // No wrapper box: the TrendCards below are already a surface, so boxing them
    // again made this three deep. Mirrors NFLGameDetailScreen's trend strip,
    // which is a bare label + row of cards.
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            AppIcon.fromSystemName("chart.bar.xaxis")?.let { Icon(it.imageVector, null, tint = AppColors.appTextSecondary, modifier = Modifier.size(9.dp)) }
            Text("Team Trends", color = AppColors.appTextSecondary, fontSize = 9.sp, fontWeight = FontWeight.Black)
            (away ?: home)?.let { Text(it.sampleLabel, color = AppColors.appTextMuted, fontSize = 9.sp, fontWeight = FontWeight.Bold) }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            when (row.id) {
                "tt-home" -> TrendCard(game.homeTeam, home, row, Modifier.weight(1f), onTrendTap)
                "tt-away" -> TrendCard(game.awayTeam, away, row, Modifier.weight(1f), onTrendTap)
                else -> {
                    TrendCard(game.awayTeam, away, row, Modifier.weight(1f), onTrendTap)
                    TrendCard(game.homeTeam, home, row, Modifier.weight(1f), onTrendTap)
                }
            }
        }
    }
}

@Composable
private fun TrendCard(
    team: String,
    trend: CFBTeamTrendRow?,
    row: CFBMarketRow,
    modifier: Modifier = Modifier,
    onTrendTap: (String, CFBTeamTrendRow) -> Unit,
) {
    val metric = trendMetric(row.id, trend)
    val shape = RoundedCornerShape(12.dp)
    var mod = modifier
        .background(AppColors.appSurface.copy(alpha = 0.42f), shape)
        .border(0.7.dp, metric.tint.copy(alpha = 0.18f), shape)
    if (trend != null) mod = mod.clickable { onTrendTap(team, trend) }
    Column(mod.padding(8.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            GameCardTeamAvatar("cfb", team, 20.dp, colors = CFBTeamColors.colorPair(team))
            Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(CFBTeamAssets.abbr(team), color = AppColors.appTextPrimary, fontSize = 10.sp, fontWeight = FontWeight.Black)
                Text(metric.label, color = AppColors.appTextMuted, fontSize = 8.sp, fontWeight = FontWeight.Black)
            }
            Spacer(Modifier.weight(1f))
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text("SEASON", color = AppColors.appTextMuted, fontSize = 7.sp, fontWeight = FontWeight.Black)
                Text(metric.value, color = metric.tint, fontSize = 11.sp, fontWeight = FontWeight.Black, fontFamily = FontFamily.Monospace, maxLines = 1)
            }
        }
        TrendChips(metric.chips)
        if (trend != null) {
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Tap to expand", color = AppColors.appTextMuted, fontSize = 8.sp, fontWeight = FontWeight.Black)
                AppIcon.fromSystemName("chevron.up.forward")?.let { Icon(it.imageVector, null, tint = AppColors.appTextMuted, modifier = Modifier.size(8.dp)) }
            }
        }
    }
}

@Composable
private fun TrendChips(chips: List<String>) {
    Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        if (chips.isNotEmpty()) {
            Text("L${min(chips.size, 5)}", color = AppColors.appTextMuted, fontSize = 8.sp, fontWeight = FontWeight.Black)
            chips.take(5).forEach { chip ->
                Box(Modifier.size(17.dp).background(trendChipColor(chip), CircleShape), contentAlignment = Alignment.Center) {
                    Text(chip.uppercase(Locale.US), color = AppColors.appSurface, fontSize = 8.sp, fontWeight = FontWeight.Black)
                }
            }
        } else {
            Text("No L5", color = AppColors.appTextMuted, fontSize = 8.sp, fontWeight = FontWeight.Bold)
        }
    }
}

// MARK: - Honesty section

@Composable
private fun HonestySection() {
    WidgetCollapsingSection(
        title = "Display Notes",
        icon = AppIcon.fromSystemName("checkmark.shield.fill"),
        iconTint = AppColors.appAccentBlue,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            HonestyNote("The full-game moneyline is context for college games, never an official pick.")
            HonestyNote("When the spread projection is too far from the market, we mark it as off-market and make no play.")
            HonestyNote("Tracking signals cover small samples and stay separate from active picks.")
        }
    }
}

@Composable
private fun HonestyNote(text: String) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        AppIcon.fromSystemName("info.circle.fill")?.let { Icon(it.imageVector, null, tint = AppColors.appAccentBlue, modifier = Modifier.size(12.dp)) }
        Text(text, color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Medium)
    }
}

// MARK: - Signal sheet

@Composable
private fun SignalDefinitionSheet(
    flag: CFBSlateFlag,
    game: CFBPrediction,
    signalDefs: Map<String, CFBSignalDefinition>,
    perfByKey: Map<String, SignalPerformance>,
) {
    val def = flag.signalDefinition ?: CFBSignalDefinitionsService.definition(flag.source, signalDefs)
    val color = tierColor(flag.convictionTier)
    Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(36.dp).background(color.copy(alpha = 0.14f), CircleShape), contentAlignment = Alignment.Center) {
                AppIcon.fromSystemName("bolt.fill")?.let { Icon(it.imageVector, null, tint = color, modifier = Modifier.size(16.dp)) }
            }
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(def?.displayName ?: flag.source, color = AppColors.appTextPrimary, fontSize = 20.sp, fontWeight = FontWeight.Black)
                // Direction, signed for the side being bet: `betLine` is already signed for the
                // bet team; `line` is home-perspective, so away-side spreads must flip.
                val directionText = run {
                    val upperSide = flag.side.uppercase(Locale.US)
                    val team = flag.betTeam ?: when { upperSide.contains("HOME") -> game.homeTeam; upperSide.contains("AWAY") -> game.awayTeam; else -> null }
                    val isOU = upperSide.startsWith("OVER") || upperSide.startsWith("UNDER") || flag.betDirection != null
                    when {
                        isOU -> "${(flag.betDirection ?: upperSide.split(" ").first()).lowercase(Locale.US).replaceFirstChar { it.uppercase() }} ${(flag.betLine ?: flag.line)?.let { fmt1(it) } ?: ""}".trim()
                        team != null && flag.market.contains("moneyline") -> "${CFBTeamAssets.abbr(team)} ML"
                        team != null -> {
                            val signed = flag.betLine ?: flag.line?.let { if (team == game.awayTeam) -it else it }
                            "${CFBTeamAssets.abbr(team)} ${signed?.let { GameCardFormatting.formatSpread(it) } ?: ""}".trim()
                        }
                        else -> "${flag.side} ${flag.line?.let { fmt1(it) } ?: ""}".trim()
                    }
                }
                Text(
                    "${marketLabel(flag.market)} · $directionText",
                    color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold,
                )
            }
        }
        if (def != null) {
            // Chart first, then prose — the reader asks "does this actually
            // win?" before "what is it?".
            signalPerformanceFor(flag, signalDefs, perfByKey).let { perf ->
                SignalBacktestChart(
                    backtestRaw = def.typicalHit,
                    seasonN = perf?.n ?: 0,
                    seasonWins = perf?.wins ?: 0,
                    seasonLosses = perf?.losses ?: 0,
                    seasonPushes = perf?.pushes ?: 0,
                    seasonHitRate = perf?.hitRate ?: 0.0,
                )
            }
            def.definition?.let { DefinitionLine("What it means", it) }
            def.whyItWorks?.let { DefinitionLine("Why it works", it) }
            def.betDirection?.let { DefinitionLine("Bet direction", it) }
        } else {
            Text("Signal definition unavailable.", color = AppColors.appTextSecondary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
        }
    }
}

@Composable
private fun DefinitionLine(label: String, value: String) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(label.uppercase(Locale.US), color = AppColors.appTextMuted, fontSize = 8.sp, fontWeight = FontWeight.Black)
        Text(value, color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.Medium)
    }
}

// MARK: - Trend detail sheet

@Composable
private fun TrendDetailSheet(sel: TrendDetailSelection) {
    val rows = trendDetailRows(sel)
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            GameCardTeamAvatar("cfb", sel.team, 34.dp, colors = CFBTeamColors.colorPair(sel.team))
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text("${CFBTeamAssets.abbr(sel.team)} ${trendDetailTitle(sel.rowId)}", color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.Black)
                Text("Season game log · newest first", color = AppColors.appTextMuted, fontSize = 11.sp, fontWeight = FontWeight.Bold)
            }
        }
        if (rows.isEmpty()) {
            Text("No posted rows for this trend type.", color = AppColors.appTextMuted, fontSize = 13.sp, fontWeight = FontWeight.Bold, modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
        } else {
            // Game logs are short (~12 rows); a plain column avoids nesting a
            // LazyColumn inside the wrap-height bottom sheet (infinite constraint).
            Column { rows.forEach { r -> TrendDetailRow(r) } }
        }
    }
}

@Composable
private fun TrendDetailRow(r: TrendDetailGameRow) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(r.date, color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, modifier = Modifier.width(48.dp))
        Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            if (r.locationMarker.isNotEmpty()) {
                Text(r.locationMarker, color = AppColors.appTextMuted, fontSize = 10.sp, fontWeight = FontWeight.Black)
            }
            GameCardTeamAvatar("cfb", r.opponent, 22.dp, colors = CFBTeamColors.colorPair(r.opponent))
            Text(CFBTeamAssets.abbr(r.opponent), color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Black, maxLines = 1)
        }
        Text(r.line, color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, modifier = Modifier.width(56.dp))
        Box(Modifier.width(42.dp)) {
            Text(
                r.result.uppercase(Locale.US),
                modifier = Modifier.background(trendChipColor(r.result), CircleShape).padding(horizontal = 8.dp, vertical = 4.dp),
                color = AppColors.appSurface, fontSize = 11.sp, fontWeight = FontWeight.Black,
            )
        }
        r.margin?.let {
            Text(signed(it), color = marginColor(it), fontSize = 13.sp, fontWeight = FontWeight.Black, fontFamily = FontFamily.Monospace, modifier = Modifier.width(64.dp))
        }
    }
    Box(Modifier.fillMaxWidth().height(0.7.dp).background(AppColors.appBorder.copy(alpha = 0.22f)))
}
