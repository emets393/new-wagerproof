package com.wagerproof.widgets

import android.content.Context
import androidx.glance.GlanceId
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.provideContent
import com.wagerproof.core.models.OutliersWidgetMarketData
import com.wagerproof.core.models.WidgetClock
import com.wagerproof.core.shared.AppGroup
import com.wagerproof.core.shared.AppGroupKey
import com.wagerproof.core.shared.WidgetPayloadStore
import java.time.Instant

class TopOutliersGlanceWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Responsive(WidgetSizes.ALL)

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        AppGroup.initialize(context)
        val appWidgetId = GlanceAppWidgetManager(context).getAppWidgetId(id)
        provideContent {
            val selected = TopOutliersWidgetPreferences.selectedMarketId(context, appWidgetId)
            RenderCard(currentCard(WidgetKind.OUTLIERS, selected))
        }
    }

    override suspend fun onDelete(context: Context, glanceId: GlanceId) {
        runCatching { GlanceAppWidgetManager(context).getAppWidgetId(glanceId) }.getOrNull()?.let {
            TopOutliersWidgetPreferences.clear(context, it)
        }
        super.onDelete(context, glanceId)
    }
}

class TopOutliersWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = TopOutliersGlanceWidget()
}

/** Never silently switch an explicitly configured widget to another market. */
internal fun resolveOutliersWidgetMarket(
    markets: List<OutliersWidgetMarketData>,
    selectedMarketId: String?,
): OutliersWidgetMarketData? =
    if (selectedMarketId == null) markets.firstOrNull()
    else markets.firstOrNull { it.id == selectedMarketId }

internal fun outliersCard(now: Instant, selected: String?): WidgetCard {
    val payload = WidgetPayloadStore.read()
    val pro = AppGroup.prefs.getBoolean(AppGroupKey.PRO_ENTITLEMENT_GRANTED, false)
    val markets = payload.outlierMarkets.filter { market ->
        (pro || market.id != "parlay-god") && market.items.any { (it.expiresAt ?: Long.MAX_VALUE) > now.toEpochMilli() }
    }
    val market = resolveOutliersWidgetMarket(markets, selected)
    val rows = if (payload.outlierMarketsVersion == 0 && selected == null && market == null) {
        payload.topOutliers.filter { (WidgetClock.expiry(it.gameTime) ?: Long.MAX_VALUE) > now.toEpochMilli() }.take(5).map {
            CardRow(it.side, "${it.awayTeam} @ ${it.homeTeam}", label = it.sport.uppercase(), detail = it.marketType)
        }
    } else market?.items.orEmpty().filter { (it.expiresAt ?: Long.MAX_VALUE) > now.toEpochMilli() }.take(5).map {
        val parlay = it.legCount != null
        val selection = listOfNotNull(it.selection, it.oddsText).joinToString(" ")
        CardRow(
            title = it.subject,
            subtitle = if (parlay) it.selection else it.trendText ?: selection,
            detail = if (parlay) it.trendText.orEmpty() else if (it.trendText == null) it.matchup else "${it.matchup} · $selection",
            figure = if (parlay) it.oddsText ?: it.fractionText else it.fractionText,
            label = it.legCount?.let { count -> "$count legs" } ?: it.sport.uppercase(),
        )
    }
    val message = when {
        selected == "parlay-god" && !pro -> "Parlay God is available with Pro."
        selected != null -> "No upcoming trends in this market."
        else -> "Open WagerProof to check for new trends."
    }
    return WidgetCard(WidgetKind.OUTLIERS, rows, market?.updatedAt, market?.title ?: "Outliers", message)
}
