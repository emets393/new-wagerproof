package com.wagerproof.app.features.props.detail

import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.core.models.SubscriptionTier
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.props.NFLPlayerPropSelection
import com.wagerproof.app.features.props.PropsFormatting
import com.wagerproof.app.features.props.components.NFLPlayerHeadshot
import com.wagerproof.app.features.props.components.NFLPropSignalDetailSheet
import com.wagerproof.app.features.props.components.NFLPropSignalGroup
import com.wagerproof.app.features.props.detail.nflpage.NflBestLinesBlock
import com.wagerproof.app.features.props.detail.nflpage.NflHeadToHeadBlock
import com.wagerproof.app.features.props.detail.nflpage.NflMatchupComparison
import com.wagerproof.app.features.props.detail.nflpage.NflProjectionStrip
import com.wagerproof.app.features.props.detail.nflpage.NflPropResearchStrip
import com.wagerproof.app.features.props.detail.nflpage.NflRecentGamesChart
import com.wagerproof.app.features.props.detail.nflpage.NflSituationsGrid
import com.wagerproof.app.features.props.nflTeamColors
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.NFLPropMarket
import com.wagerproof.core.models.NFLPropPageMarket
import com.wagerproof.core.models.NFLPropSignalDefinition
import com.wagerproof.core.models.NFLPropTrendGame
import com.wagerproof.core.models.NFLPropTrendsDetail
import com.wagerproof.core.models.PropLinePrice
import com.wagerproof.core.models.NFLPropVerdicts
import com.wagerproof.core.models.SignalPerformance
import com.wagerproof.core.services.NFLPropPageService
import com.wagerproof.core.services.NFLPropPlayerDetailBundle
import com.wagerproof.core.services.SignalPerformanceService
import com.wagerproof.core.services.SignalSport
import com.wagerproof.core.services.SportsbookPropMarketOdds
import com.wagerproof.core.services.SportsbookPropOddsService
import com.wagerproof.core.stores.GamesStore
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.OffsetDateTime
import java.util.Locale

/**
 * NFL player page: one card per market, each with a sheet holding the full
 * player analysis (signals, projection, recent games, matchup, head-to-head,
 * situations, best lines). [NFLPlayerPropSelection.preferredMarket] opens first,
 * even when only the player page serves it.
 *
 * The cards render at once from the feed selection; the page and trends rows
 * load through `NFLPropPageService` and degrade independently.
 * Port of iOS `NFLPropDetailView.swift`.
 */
@Composable
fun NflPropDetailScreen(
    selection: NFLPlayerPropSelection,
    initialLine: Double? = null,
    onBack: () -> Unit,
) {
    PropDetailFrame(onBack) {
        TieredAccessGate(SubscriptionTier.PREMIUM, "Player Props") { NflPropDetailContent(selection, initialLine) }
    }
}

@Composable
private fun NflPropDetailContent(selection: NFLPlayerPropSelection, initialLine: Double?) {
    val featurePreview = LocalFeatureGatePreview.current
    val graph = appGraph()
    DisposableEffect(selection.id) {
        onDispose { graph.reviewPrompts.recordResearchDetailViewed() }
    }
    val player = selection.player

    var detail by remember(selection.id) { mutableStateOf<NFLPropPlayerDetailBundle?>(null) }
    var isLoadingDetail by remember(selection.id) { mutableStateOf(true) }
    var bookOddsByMarket by remember(selection.id) { mutableStateOf<Map<String, SportsbookPropMarketOdds>>(emptyMap()) }
    var selectedSignal by remember { mutableStateOf<SelectedPropSignal?>(null) }
    var propPerfByKey by remember(selection.id) { mutableStateOf<Map<String, SignalPerformance>>(emptyMap()) }

    // The page's order wins, then any feed market it does not serve. The market
    // that was asked for leads either way.
    val markets = remember(detail, selection) {
        val feedByKey = player.markets.associateBy { it.market }
        val served = detail?.page?.markets.orEmpty()
        val keys = served.mapTo(hashSetOf()) { it.key }
        val all = served.map { NflDisplayMarket(it.key, it.label, it, feedByKey[it.key]) } +
            player.markets.filter { it.market !in keys }.map { NflDisplayMarket(it.market, it.label, null, it) }
        val lead = selection.preferredMarket?.takeIf { key -> all.any { it.key == key } }
            ?: (player.markets.firstOrNull { it.flags.isNotEmpty() } ?: player.markets.firstOrNull())?.market
        all.leading { it.key == lead }
    }
    val options = remember(markets) { markets.map { PropMarketOption(it.key, it.label) } }
    var active by rememberSaveable(selection.id) { mutableStateOf("") }
    LaunchedEffect(markets.isNotEmpty()) {
        if (!featurePreview && markets.isNotEmpty()) graph.achievements.record("props")
    }

    LaunchedEffect(selection.id) {
        if (featurePreview) return@LaunchedEffect
        val playerId = player.playerId?.takeIf { it.isNotEmpty() }
        detail = if (playerId != null) {
            NFLPropPageService.shared.detail(playerId)
        } else {
            NFLPropPlayerDetailBundle(page = null, trends = null)
        }
        isLoadingDetail = false
        if (playerId != null) {
            // Union of feed + page market keys: the board is the chart-line
            // fallback for pending page markets and the live Best Lines source.
            val requested = buildSet {
                addAll(player.markets.map { it.market })
                addAll(detail?.page?.markets.orEmpty().map { it.key })
            }
            // season/week scoping keeps stale prior-season boards from rendering
            // as live lines (backup-QB pass-TD incident, 2026-08-27).
            bookOddsByMarket = coroutineScope {
                requested.map { m -> async { m to SportsbookPropOddsService.odds(playerId, m, player.season, player.week) } }.awaitAll()
            }.mapNotNull { (m, odds) -> odds?.let { m to it } }.toMap()
        }
        propPerfByKey = SignalPerformanceService.shared.performances(SignalSport.NFL, player.season ?: 2026)
    }

    val (teamColor, _) = nflTeamColors(player.team ?: "")
    val (oppColor, _) = nflTeamColors(player.opponent ?: "")

    PropDetailPage(
        name = player.playerName,
        subtitle = listOf(subtitle(selection), player.opponentLabel, heroDateLabel(detail?.page?.kickoff, player.gameDate, player.slotLabel))
            .filter { it.isNotEmpty() }.joinToString(" · "),
        team = teamColor,
        opponent = oppColor,
        markets = options,
        selected = active.takeIf { key -> options.any { it.id == key } } ?: options.firstOrNull()?.id.orEmpty(),
        onSelected = { active = it },
        portrait = { NFLPlayerHeadshot(player.playerName, player.playerId, player.headshotUrl, it) },
    ) { key ->
        markets.firstOrNull { it.key == key }?.let { market ->
            NflMarketCard(selection, market, detail, bookOddsByMarket[key], isLoadingDetail,
                initialLine.takeIf { key == selection.preferredMarket }) { selectedSignal = SelectedPropSignal(it) }
        }
    }

    selectedSignal?.let { selected ->
        NFLPropSignalDetailSheet(
            signal = selected.signal,
            seasonRecord = selected.performanceKey?.let { propPerfByKey[it] },
            onDismiss = { selectedSignal = null },
        )
    }
}

@Composable
private fun NflMarketCard(
    selection: NFLPlayerPropSelection,
    market: NflDisplayMarket,
    detail: NFLPropPlayerDetailBundle?,
    board: SportsbookPropMarketOdds?,
    isLoading: Boolean,
    initialLine: Double?,
    onSignal: (NFLPropSignalDefinition) -> Unit,
) {
    val player = selection.player
    val page = detail?.page
    val feed = market.feedMarket
    val served = market.pageMarket
    // Trends game log, falling back to the props-feed season log so results
    // still render when the trends row is missing.
    val games = remember(detail, feed) {
        detail?.trends?.recentGameLog?.takeIf { it.isNotEmpty() } ?: feed?.recentGames.orEmpty().reversed().mapNotNull { game ->
            game.actual?.let { NFLPropTrendGame(player.season ?: 0, game.week ?: 0, game.opp ?: "", actuals = mapOf(market.key to it)) }
        }
    }
    val values = remember(games, market.key) { games.take(10).mapNotNull { it.actuals[market.key] }.reversed() }
    // Today's grading threshold (web `chartLine`).
    val line = served?.line
        ?: feed?.closeLine
        ?: board?.over?.quotes?.firstOrNull { it.line != null }?.line
        ?: if (market.isYesNo) 0.5 else null
    // A pending page market has no offer of its own; quote the feed's, whole, or nothing.
    val posted = served?.takeIf { it.isPosted }
    val offerLine = if (posted != null) posted.line else feed?.closeLine
    val overs = remember(board, feed) {
        board?.over?.quotes.orEmpty().mapNotNull { PropLinePrice.of(it.line, it.price, it.bookKey) } + listOfNotNull(
            PropLinePrice.of(feed?.bestOver?.line, feed?.bestOver?.price, feed?.bestOver?.bookKey),
            PropLinePrice.of(feed?.closeLine, feed?.overPrice),
        )
    }
    val unders = remember(board, feed) {
        board?.under?.quotes.orEmpty().mapNotNull { PropLinePrice.of(it.line, it.price, it.bookKey) } + listOfNotNull(
            PropLinePrice.of(feed?.bestUnder?.line, feed?.bestUnder?.price, feed?.bestUnder?.bookKey),
            PropLinePrice.of(feed?.closeLine, feed?.underPrice),
        )
    }
    PropMarketCard(
        label = market.label,
        values = values,
        threshold = line,
        initialLine = initialLine,
        projection = page?.projection?.get(market.key),
        signals = market.flags.size,
        isTouchdown = market.isYesNo,
        canAdjust = offerLine != null,
        overs = overs,
        unders = unders,
        offer = { adjustment, slider ->
            PropPrices(
                subject = PropSubject(
                    GamesStore.Sport.nfl, player.playerName, player.playerId ?: player.playerName, player.gameId,
                    player.team.orEmpty(), player.opponent.orEmpty(), player.gameDate, player.kickoff ?: page?.kickoff,
                ),
                market = market.key, label = market.label, postedLine = offerLine, adjustment = adjustment,
                over = if (posted != null) posted.overPrice else feed?.overPrice,
                under = if (posted != null) posted.underPrice else feed?.underPrice,
                slider = slider,
            )
        },
    ) {
        val odds = board?.over?.quotes?.firstOrNull()?.price ?: served?.overPrice ?: feed?.overPrice
        NflResearch(market, detail, board, isLoading, games, PropRecord.of(values, line), line, odds?.toDouble(), player.opponent.orEmpty(), onSignal)
    }
}

/** The published analysis. It always describes [line], the posted one, never a slider position. */
@Composable
private fun NflResearch(
    market: NflDisplayMarket,
    detail: NFLPropPlayerDetailBundle?,
    board: SportsbookPropMarketOdds?,
    isLoading: Boolean,
    games: List<NFLPropTrendGame>,
    record: PropRecord,
    line: Double?,
    odds: Double?,
    feedOpponent: String,
    onSignal: (NFLPropSignalDefinition) -> Unit,
) {
    val page = detail?.page
    val trends = detail?.trends
    val opponent = page?.scheme?.opponent ?: page?.opponent ?: feedOpponent
    fun help(key: String) = NFLPropMetricHelp.all[key]?.body.orEmpty()

    if (market.flags.isNotEmpty()) {
        PropSection(
            "Prop Signals", "These signals identify patterns that apply to this market. Tap one to see its criteria and historical record.",
            if (market.flags.size == 1) "1 signal fired on this market." else "${market.flags.size} signals fired on this market.",
        ) { NFLPropSignalGroup(market.flags, onSignal) }
    }

    if (isLoading) {
        SkeletonSection("Projection")
    } else {
        val projection = page?.projection?.get(market.key)
        PropSection(
            "Projection", help("projection"),
            NFLPropVerdicts.projectionHeadline(projection = projection, marketKey = market.key, marketLabel = market.label, line = line, vegasOdds = odds),
        ) {
            NflProjectionStrip(
                projection = projection, rookie = page?.rookie ?: false, marketKey = market.key,
                line = if (market.isYesNo) null else line, vegasOdds = odds,
            )
        }
    }

    // Fantasy-Points prop model + Player Prop Report. Only the markets that
    // backtested carry this, so the section is omitted rather than shown empty.
    page?.research?.get(market.key)?.takeIf { it.hasContent }?.let { research ->
        PropSection("Prop Model & Report", "This report compares the player’s expected workload and historical results for this specific stat.") {
            NflPropResearchStrip(research = research)
        }
    }

    PropSection(
        "Recent Games", help("recent_games"),
        NFLPropVerdicts.recentGamesHeadline(hits = record.over, graded = record.graded, isTd = market.isYesNo, hasLine = line != null),
    ) {
        NflRecentGamesChart(games = games, marketKey = market.key, line = line, lineLabel = if (market.isYesNo) "TD" else null)
    }

    if (isLoading) {
        SkeletonSection("Matchup")
    } else if (page?.scheme != null) {
        PropSection(
            if (opponent.isEmpty()) "Matchup" else "Matchup vs $opponent", help("matchup"),
            NFLPropVerdicts.matchupHeadline(opponent, page.scheme?.defense?.identity),
        ) { NflMatchupComparison(page = page, marketKey = market.key) }
    }

    if (trends != null) {
        val matchup = trends.matchups[opponent]
        PropSection(
            "Head-to-Head", help("h2h"),
            NFLPropVerdicts.headToHeadHeadline(matchup = matchup, marketKey = market.key, opponent = opponent),
        ) { NflHeadToHeadBlock(matchup = matchup, marketKey = market.key, marketLabel = market.label, opponent = opponent) }
    }

    val buckets = trends?.splits?.get(market.key)
    if (!buckets.isNullOrEmpty()) {
        PropSection(
            "Situations", help("situations"),
            NFLPropVerdicts.situationsHeadline(overall = buckets["overall"]?.let(NFLPropTrendsDetail::preferredWindow), marketKey = market.key),
        ) { NflSituationsGrid(buckets = buckets, marketKey = market.key) }
    }

    val feedMarket = market.feedMarket
    if (feedMarket != null && (feedMarket.hasBestBooks || board != null)) {
        PropSection("Best Lines", help("book_odds")) { NflBestLinesBlock(market = feedMarket, live = board) }
    }
    Footnote()
}

private data class SelectedPropSignal(
    val signal: NFLPropSignalDefinition,
    val performanceKey: String? = performanceKey(signal),
) {
    companion object {
        private fun performanceKey(signal: NFLPropSignalDefinition): String? =
            when (signal.id.uppercase(Locale.US)) {
                "P1" -> "P1_pass_yds_form_over"
                "P2" -> "P2_pass_yds_form_under"
                "P3" -> "P3_pass_tds_form_over"
                "P4" -> "P4_no_history_qb_under"
                "P5" -> "P5_atd_drift_yes"
                "P6" -> null
                "P7" -> "P7_rush_yds_tough_d_under"
                "P9" -> "P9_pass_tds_regression_over"
                "P10" -> "P10_receptions_raised_under"
                "P12" -> "P12_featured_wr_over"
                "P13" -> "P13_featured_rb_over"
                "P14" -> "P14_attempts_model_under"
                "P15" -> "P15_attempts_steam_under"
                "P16" -> "P16_attempts_confluence"
                "P17" -> "P17_rush_yds_model_under"
                "P18" -> "P18_pass_tds_model_over"
                else -> null
            }
    }
}

/**
 * One pickable market: the served page market (posted/pending, line, prices)
 * joined with the props-feed row (best books, game-log fallback). Key sets
 * can differ between the two tables — union by page order.
 */
private data class NflDisplayMarket(
    val key: String,
    val label: String,
    val pageMarket: NFLPropPageMarket?,
    val feedMarket: NFLPropMarket?,
) {
    val isYesNo: Boolean get() = key == "player_anytime_td"
    val flags: List<String> get() = pageMarket?.flagKeys?.takeIf { it.isNotEmpty() } ?: feedMarket?.flags.orEmpty()
}

@Composable
private fun SkeletonSection(title: String) {
    PropSection(title, help = "") {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.width(220.dp).height(14.dp).background(AppColors.appSurfaceMuted, RoundedCornerShape(6.dp)))
            Box(Modifier.fillMaxWidth().height(96.dp).background(AppColors.appSurfaceMuted, RoundedCornerShape(12.dp)))
        }
    }
}

/** "Sun, 1:00 PM" in ET from the page kickoff, else the feed's date · slot. */
private fun heroDateLabel(kickoff: String?, gameDate: String, slot: String?): String {
    kickoff?.let { iso ->
        runCatching {
            val date = OffsetDateTime.parse(iso).atZoneSameInstant(ZoneId.of("America/New_York"))
            return date.format(DateTimeFormatter.ofPattern("EEE, h:mm a", Locale.US))
        }
    }
    val date = PropsFormatting.dateLabel(gameDate)
    return if (slot != null) "$date · $slot" else date
}

private fun subtitle(selection: NFLPlayerPropSelection): String {
    val p = selection.player
    val parts = mutableListOf<String>()
    p.position?.takeIf { it.isNotEmpty() }?.let { parts.add(it) }
    p.team?.let { parts.add(it) }
    p.reportStatus?.takeIf { it.isNotEmpty() }?.let { parts.add(it) }
    return parts.joinToString(" · ")
}

@Composable
private fun Footnote() {
    Text(
        "Projections and matchup splits update weekly. Book boards are point-in-time snapshots — confirm at the book before betting.",
        color = AppColors.appTextMuted, fontSize = 10.sp, fontStyle = FontStyle.Italic,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 14.dp),
    )
}

// MARK: - Metric help

data class NFLPropMetricHelp(val id: String, val title: String, val body: String) {
    companion object {
        val all: Map<String, NFLPropMetricHelp> = listOf(
            Triple(
                "projection", "WagerProof Projection",
                "Our projected stat total for this market, placed against the Vegas line. \"Model\" means the live projection model produced the number; \"Preview\" means it comes from the player's recent game-by-game distribution until the model takes over. For anytime TD we project a probability to score and translate it into fair odds you can compare against the posted price.",
            ),
            Triple(
                "recent_games", "Recent Games",
                "Each bar is the player’s actual stat total in one of the last ten games, oldest first. Green cleared today’s line, red fell short and gray indicates a tie or missing data. The dashed line shows today’s threshold.",
            ),
            Triple(
                "matchup", "Matchup",
                "The player's career production against the defensive look this week's opponent plays most — yards per target for receivers, EPA per dropback for QBs, EPA per rush for backs — compared with his career average. Below it: his per-game averages against similar defenses, how often he cleared this market's line against them, and how often the opponent actually uses each look (with the league percentile).",
            ),
            Triple(
                "h2h", "Head-to-Head",
                "The player's career record for this market against this week's opponent. Needs at least 2 career meetings and 2 graded lines before it renders — otherwise the sample is noise.",
            ),
            Triple(
                "situations", "Situations",
                "The player's recent record for this market by game setting — home, away, division, primetime, and so on — over his last few graded games in each spot. Green is above 75%, amber above 60%.",
            ),
            Triple(
                "book_odds", "Best Lines",
                "The best available over and under across sportsbooks. Live boards come from hourly snapshots of each book's posted prop; when no live board exists, the precomputed best shop from the props loader is shown. Confirm at the book before betting.",
            ),
        ).associate { it.first to NFLPropMetricHelp(it.first, it.second, it.third) }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NFLPropMetricHelpSheet(help: NFLPropMetricHelp, onDismiss: () -> Unit) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState, containerColor = AppColors.appSurface) {
        Column(
            Modifier.verticalScroll(rememberScrollState()).padding(20.dp).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(help.title, color = AppColors.appTextPrimary, fontSize = 22.sp, fontWeight = FontWeight.Black)
            Text(help.body, color = AppColors.appTextSecondary, fontSize = 15.sp)
        }
    }
}
