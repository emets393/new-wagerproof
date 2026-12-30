package com.wagerproof.app.features.nba

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.components.WidgetCollapsingSection
import com.wagerproof.app.features.gamecards.Matchup
import com.wagerproof.app.features.gamecards.MatchupCuts
import com.wagerproof.app.features.gamecards.MatchupMarketContent
import com.wagerproof.app.features.gamecards.MatchupPick
import com.wagerproof.core.design.components.PickSignalPillModel
import com.wagerproof.core.design.components.PickSignalsSection
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.BasketballSignalMarket
import com.wagerproof.core.models.NBAFirstHalfMarket
import com.wagerproof.core.models.NBASlateSignal

@Composable
fun NbaFirstHalfSection(matchup: Matchup, markets: List<NBAFirstHalfMarket>, signals: List<NBASlateSignal> = emptyList()) {
    val picks = remember(matchup, markets) { nbaFirstHalfPicks(matchup, markets) }
    if (picks.isEmpty()) return
    WidgetCollapsingSection("First Half") {
        Column(verticalArrangement = Arrangement.spacedBy(28.dp)) {
            picks.forEach { pick ->
                MatchupMarketContent(matchup, pick, showsLabel = true) {
                    NbaMarketSignals(
                        signals = signals.filter { it.market == pick.id },
                        market = pick.id,
                        modelLikesHome = pick.isHome,
                        modelLikesOver = pick.isOver,
                        homeName = matchup.home.name,
                        awayName = matchup.away.name,
                        homeAbbr = matchup.home.abbr,
                        awayAbbr = matchup.away.abbr,
                    )
                }
            }
        }
    }
}

/** The numbers are home-side spreads or point totals, as the slate publishes them. */
internal fun nbaFirstHalfPicks(matchup: Matchup, markets: List<NBAFirstHalfMarket>): List<MatchupPick> = markets.mapNotNull { market ->
    val note = if (market.trackingOnly) "Tracking only. The first-half total is never a bet." else null
    val pick = if (market.id == "h1_total") {
        matchup.total(market.id, "1st Half Total", market.marketNumber, market.modelNumber, MatchupCuts.nbaHalf.total, qualifier = "1st Half", note = note)
    } else {
        matchup.spread(market.id, "1st Half Spread", market.marketNumber, market.modelNumber, MatchupCuts.nbaHalf.spread, qualifier = "1st Half", note = note)
    }
    if (market.trackingOnly) pick?.tracking() else pick
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NbaMarketSignals(
    signals: List<NBASlateSignal>,
    market: String,
    modelLikesHome: Boolean? = null,
    modelLikesOver: Boolean? = null,
    homeName: String = "",
    awayName: String = "",
    homeAbbr: String = "",
    awayAbbr: String = "",
) {
    if (signals.isEmpty()) return
    val ordered = remember(signals, market, modelLikesHome, modelLikesOver, homeName, awayName, homeAbbr, awayAbbr) {
        BasketballSignalMarket.supportingFirst(signals) { signal ->
            BasketballSignalMarket.contradicts(
                side = signal.side,
                market = market,
                modelLikesHome = modelLikesHome,
                modelLikesOver = modelLikesOver,
                homeName = homeName,
                awayName = awayName,
                homeAbbr = homeAbbr,
                awayAbbr = awayAbbr,
            )
        }
    }
    var selected by remember { mutableStateOf<NBASlateSignal?>(null) }
    PickSignalsSection(
        signals = ordered.map { signal ->
            PickSignalPillModel(
                id = signal.id,
                title = signal.title,
                contradicts = BasketballSignalMarket.contradicts(
                    side = signal.side,
                    market = market,
                    modelLikesHome = modelLikesHome,
                    modelLikesOver = modelLikesOver,
                    homeName = homeName,
                    awayName = awayName,
                    homeAbbr = homeAbbr,
                    awayAbbr = awayAbbr,
                ),
            )
        },
        onSelect = { pill -> selected = ordered.firstOrNull { it.id == pill.id } },
    )
    selected?.let { signal ->
        ModalBottomSheet(onDismissRequest = { selected = null }, sheetState = rememberModalBottomSheetState()) {
            Column(Modifier.padding(16.dp)) {
                Text(signal.title, color = AppColors.appTextPrimary, fontWeight = FontWeight.Bold, fontSize = 20.sp)
                signal.side?.let { Text(it, color = AppColors.appTextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, modifier = Modifier.padding(top = 6.dp)) }
                signal.definition?.let { Text(it, color = AppColors.appTextSecondary, fontSize = 14.sp, modifier = Modifier.padding(top = 6.dp)) }
                Text("BACK-TEST", color = AppColors.appTextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 12.dp))
                Text(signal.recordText ?: "—", color = AppColors.appTextPrimary, fontSize = 13.sp)
                Text("THIS SEASON", color = AppColors.appTextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 10.dp))
                Text(signal.seasonRecordText ?: "—", color = AppColors.appTextPrimary, fontSize = 13.sp, modifier = Modifier.padding(bottom = 24.dp))
            }
        }
    }
}
