package com.wagerproof.widgets

import android.content.Context
import androidx.glance.GlanceId
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.provideContent
import com.wagerproof.core.models.WidgetClock
import com.wagerproof.core.shared.AppGroup
import java.time.Instant

class PicksFeedGlanceWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Responsive(WidgetSizes.ALL)
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        AppGroup.initialize(context)
        provideContent { RenderCard(currentCard(WidgetKind.PICKS)) }
    }
}

class PicksFeedWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = PicksFeedGlanceWidget()
}

internal fun picksCard(now: Instant, allowed: Boolean): WidgetCard {
    val snapshot = WidgetFeedCache.picks()
    val rows = snapshot?.items.orEmpty().filter { it.isUpcoming(now) }.take(5).map {
        CardRow(
            title = it.title, mark = it.mark, figure = it.price.orEmpty(), url = it.url,
            subtitle = listOf(it.matchup, it.sport, WidgetClock.label(it.startsAt, it.dateKey, now))
                .filter(String::isNotBlank).joinToString(" · "),
            detail = it.reason.orEmpty(), faces = it.agents,
        )
    }
    val message = when {
        !allowed -> "Model picks are available with Premium."
        snapshot == null -> "Open WagerProof to load your picks."
        snapshot.items.isEmpty() -> "No picks right now. Check back when new games are posted."
        else -> "Those games have started. Open WagerProof for the next picks."
    }
    return WidgetCard(WidgetKind.PICKS, rows, snapshot?.updatedAt, message = message)
}
