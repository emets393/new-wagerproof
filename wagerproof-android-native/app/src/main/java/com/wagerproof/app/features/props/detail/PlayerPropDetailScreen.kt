package com.wagerproof.app.features.props.detail

import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.app.features.props.PlayerPropSelection
import com.wagerproof.app.features.props.PropsFormatting
import com.wagerproof.app.features.props.components.PlayerHeadshot
import com.wagerproof.app.features.shared.hexColor
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.MLBPitcherArchetypes
import com.wagerproof.core.models.MLBPlayerPropRow
import com.wagerproof.core.models.MLBPlayerProps
import com.wagerproof.core.models.MLBTeams
import com.wagerproof.core.models.PropLinePrice
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.stores.GamesStore

/**
 * MLB player page. [PlayerPropSelection.preferredMarket] opens first, and
 * [initialLine] is that market's starting line when a book posts it.
 * Port of iOS `PlayerPropDetailView`.
 */
@Composable
fun PlayerPropDetailScreen(
    selection: PlayerPropSelection,
    initialLine: Double? = null,
    onBack: () -> Unit,
) {
    PropDetailFrame(onBack) {
        TieredAccessGate(SubscriptionTier.PREMIUM, "Player Props") { PlayerPropDetailContent(selection, initialLine) }
    }
}

@Composable
private fun PlayerPropDetailContent(selection: PlayerPropSelection, initialLine: Double?) {
    val preview = LocalFeatureGatePreview.current
    val graph = appGraph()
    DisposableEffect(selection.id) { onDispose { graph.reviewPrompts.recordResearchDetailViewed() } }
    LaunchedEffect(selection.id) { if (!preview && selection.props.isNotEmpty()) graph.achievements.record("props") }

    val markets = remember(selection) { selection.props.leading { it.market == selection.preferredMarket } }
    val options = remember(markets) { markets.map { PropMarketOption(it.market, MLBPlayerProps.marketLabel(it.market)) } }
    var active by rememberSaveable(selection.id) { mutableStateOf(options.firstOrNull()?.id.orEmpty()) }

    PropDetailPage(
        name = selection.playerName,
        subtitle = subtitle(selection),
        team = hexColor(MLBTeams.colors(selection.teamName).primary),
        opponent = hexColor(MLBTeams.colors(selection.opponentName).primary),
        markets = options,
        selected = active,
        onSelected = { active = it },
        portrait = { PlayerHeadshot(selection.playerId, size = it) },
    ) { key ->
        markets.firstOrNull { it.market == key }?.let { row ->
            MarketCard(selection, row, initialLine.takeIf { key == options.first().id })
        }
    }
}

@Composable
private fun MarketCard(selection: PlayerPropSelection, row: MLBPlayerPropRow, seed: Double?) {
    val label = MLBPlayerProps.marketLabel(row.market)
    val posted = remember(row, seed) {
        (row.lines.firstOrNull { it.line == seed }?.line ?: MLBPlayerProps.defaultLine(row.lines))
            ?.let { MLBPlayerProps.computePropAtLine(row, it) }
    }
    if (posted == null) {
        Text("No posted line for $label", color = AppColors.appTextSecondary, modifier = Modifier.padding(8.dp))
        return
    }
    PropMarketCard(
        label = label,
        values = posted.chartGames.map { it.value },
        threshold = posted.line,
        overs = remember(row) { row.lines.mapNotNull { PropLinePrice.of(it.line, it.over) } },
        unders = remember(row) { row.lines.mapNotNull { PropLinePrice.of(it.line, it.under) } },
        // The whole game log is on hand, so every split can be regraded at any posted line.
        analyzesAlternates = true,
        offer = { adjustment, slider ->
            PropPrices(
                subject = PropSubject(
                    GamesStore.Sport.mlb, selection.playerName, selection.playerId.toString(), selection.gamePk.toString(),
                    selection.teamAbbr, selection.opponentAbbr, selection.officialDate, selection.gameTimeEt,
                ),
                market = row.market, label = label, postedLine = posted.line, adjustment = adjustment,
                over = posted.overOdds, under = posted.underOdds, slider = slider,
            )
        },
    ) { alternate ->
        val result = remember(row, posted, alternate) { alternate?.let { MLBPlayerProps.computePropAtLine(row, it) } ?: posted }
        PropSection(
            "Recent Games", "Each bar shows one game against the selected line. Green is above, red is below and gray is a tie. Use the slider on the market card to compare posted lines.",
            MLBPlayerProps.buildVerdict(row, result),
        ) { RecentPropBarChart(result.chartGames, result.line) }
        PropSection("Situations", "These splits show how often the player cleared the selected line under different conditions. Smaller samples can be less reliable.") {
            PropContextTiles(row, result)
        }
    }
}

private fun subtitle(selection: PlayerPropSelection): String = buildList {
    if (selection.opponentAbbr.isNotEmpty()) add("${selection.teamAbbr} vs ${selection.opponentAbbr}".trim())
    PropsFormatting.gameTime(selection.gameTimeEt).takeIf { it != "TBD" }?.let(::add)
    selection.position?.takeIf { it.isNotEmpty() }?.let(::add)
    selection.batSide?.takeIf { it.isNotEmpty() }?.let(::add)
    if (!selection.isPitcher) {
        add("vs ${selection.opposingStarterName} (${selection.opposingStarterHand}HP)")
        MLBPitcherArchetypes.displayMeta(selection.opposingArchetypeName)?.let { add("${it.icon} ${it.label}") }
    }
}.joinToString(" · ")
