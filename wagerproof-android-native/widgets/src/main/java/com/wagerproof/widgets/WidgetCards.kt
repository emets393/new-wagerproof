package com.wagerproof.widgets

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.widget.RemoteViews
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.*
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.compose
import androidx.glance.appwidget.provideContent
import androidx.glance.layout.*
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.wagerproof.core.models.WidgetFace
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

enum class WidgetKind(val title: String, val receiver: Class<*>, internal val link: String) {
    PICKS("Picks", PicksFeedWidgetReceiver::class.java, "wagerproof://feed"),
    AGENTS("Agents", AgentMonitorWidgetReceiver::class.java, "wagerproof://agents"),
    OUTLIERS("Outliers", TopOutliersWidgetReceiver::class.java, "wagerproof://outliers"),
}

internal data class CardRow(
    val title: String, val subtitle: String, val figure: String = "", val label: String = "",
    val detail: String = "", val mark: String = "", val faces: List<WidgetFace> = emptyList(),
    val form: List<Double> = emptyList(), val url: String? = null,
)

internal data class WidgetCard(
    val kind: WidgetKind, val rows: List<CardRow>, val updated: Long? = null,
    val title: String = kind.title, val message: String = "",
) {
    // Only render visible sprites and keep binder payloads small even across all three layouts.
    val sprites by lazy {
        rows.take(5).flatMap { it.faces }.distinct().associateWith {
            AgentWidgetGraphics.sprite(it.spriteIndex, WidgetTheme.parseHex(it.color) ?: Color(0xFF6366F1), 72)
        }
    }
    val lines by lazy {
        rows.take(3).mapNotNull { row ->
            if (row.form.size < 2) null else row to AgentWidgetGraphics.formSparkline(
                row.form, when {
                    row.form.last() > 0 -> WidgetTheme.win
                    row.form.last() < 0 -> WidgetTheme.loss
                    else -> WidgetTheme.textMuted
                }, 150, 66,
            )
        }.toMap()
    }
}

private fun Intent.route(context: Context, url: String) = apply {
    putExtra("wp_widget", true)
    action = Intent.ACTION_VIEW
    data = Uri.parse(url)
    setPackage(context.packageName)
    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
}

@Composable
private fun Line(value: String, size: Int, color: Color = WidgetTheme.textPrimary, bold: Boolean = false, lines: Int = 1) {
    if (value.isNotBlank()) Text(
        value, maxLines = lines, style = TextStyle(
            fontSize = size.sp, color = ColorProvider(color),
            fontWeight = if (bold) FontWeight.Bold else FontWeight.Normal,
        ),
    )
}

@Composable
private fun Faces(card: WidgetCard, item: CardRow, size: Int) {
    item.faces.take(3).forEach { face ->
        Image(ImageProvider(card.sprites.getValue(face)), null, GlanceModifier.size(size.dp))
    }
}

@Composable
private fun Sparkline(bitmap: Bitmap?) {
    if (bitmap != null) Image(ImageProvider(bitmap), "Last seven days", GlanceModifier.width(54.dp).height(20.dp))
}

private fun tint(card: WidgetCard, row: CardRow) = when {
    card.kind != WidgetKind.AGENTS -> WidgetTheme.textPrimary
    row.figure.startsWith("+") -> WidgetTheme.win
    row.figure.startsWith("−") -> WidgetTheme.loss
    else -> WidgetTheme.textPrimary
}

@Composable
private fun SmallCard(card: WidgetCard, item: CardRow) {
    when (card.kind) {
        WidgetKind.AGENTS -> {
            Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Faces(card, item, 32)
                Spacer(GlanceModifier.defaultWeight())
                Sparkline(card.lines[item])
            }
            Spacer(GlanceModifier.height(5.dp))
            Line(item.title, 14, bold = true)
            Line(item.figure, 21, tint(card, item), true)
            Line(item.label, 11, WidgetTheme.textSecondary)
        }
        WidgetKind.PICKS -> {
            Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Line(item.mark, 13, WidgetTheme.accent, true)
                Spacer(GlanceModifier.width(5.dp))
                Line(item.figure, 12, bold = true)
                Spacer(GlanceModifier.defaultWeight())
                Faces(card, item, 16)
            }
            Line(item.title, 14, bold = true, lines = 2)
            Line(item.subtitle.substringBefore(" · "), 11, WidgetTheme.textSecondary)
            Line(item.subtitle.substringAfterLast(" · "), 10, WidgetTheme.textSecondary)
        }
        WidgetKind.OUTLIERS -> {
            Line(item.figure, 23, bold = true)
            Line(item.title, 13, bold = true)
            Line(item.subtitle, 11, WidgetTheme.textSecondary, lines = 2)
        }
    }
}

@Composable
private fun ListRow(card: WidgetCard, item: CardRow, large: Boolean, preview: Boolean) {
    val modifier = GlanceModifier.fillMaxWidth()
    val link = item.url
    Row(
        if (link != null && !preview) modifier.clickable(actionStartActivity(Intent().route(LocalContext.current, link))) else modifier,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (item.mark.isNotEmpty()) {
            Line(item.mark, 13, WidgetTheme.accent, true)
            Spacer(GlanceModifier.width(7.dp))
        }
        if (card.kind == WidgetKind.AGENTS) {
            Faces(card, item, if (large) 34 else 28)
            Spacer(GlanceModifier.width(8.dp))
        }
        Column(GlanceModifier.defaultWeight()) {
            Line(item.title, 13, bold = true)
            Line(item.subtitle, 11, WidgetTheme.textSecondary)
            if (large) Line(item.detail, 10, if (card.kind == WidgetKind.PICKS) WidgetTheme.accent else WidgetTheme.textSecondary)
        }
        Spacer(GlanceModifier.width(6.dp))
        Column(horizontalAlignment = Alignment.End) {
            Line(item.figure, 13, tint(card, item), true)
            if (card.kind == WidgetKind.PICKS) {
                Row { Faces(card, item, 15) }
            } else Line(item.label, 10, WidgetTheme.textSecondary)
            if (large && card.kind == WidgetKind.AGENTS) Sparkline(card.lines[item])
        }
    }
}

@Composable
internal fun RenderCard(card: WidgetCard, preview: Boolean = false) {
    val small = LocalSize.current.width < 200.dp
    val large = !small && LocalSize.current.height >= 220.dp
    val first = card.rows.firstOrNull()
    val url = if (small) first?.url ?: card.kind.link else card.kind.link
    val root = GlanceModifier.fillMaxSize().background(WidgetTheme.background).padding(12.dp)
    Column(if (preview) root else root.clickable(actionStartActivity(Intent().route(LocalContext.current, url)))) {
        if (!small || card.kind != WidgetKind.AGENTS || first == null) {
            Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Row(GlanceModifier.defaultWeight()) { Line(card.title, 13, bold = true) }
                if (!small && card.updated != null) {
                    val updated = Instant.ofEpochMilli(card.updated).atZone(ZoneId.systemDefault())
                    val pattern = if (updated.toLocalDate() == java.time.LocalDate.now()) "h:mm a" else "MMM d"
                    Line("Updated " + updated.format(DateTimeFormatter.ofPattern(pattern, Locale.US)), 10, WidgetTheme.textSecondary)
                }
            }
        }
        if (small || first == null) Spacer(GlanceModifier.defaultWeight())
        if (first == null) {
            Line(card.message, 12, WidgetTheme.textSecondary, lines = 4)
        } else if (small) {
            SmallCard(card, first)
        } else {
            val limit = if (!large) 2 else if (card.kind == WidgetKind.AGENTS) 3 else 5
            card.rows.take(limit).forEach { row ->
                Column(GlanceModifier.fillMaxWidth().defaultWeight(), verticalAlignment = Alignment.CenterVertically) {
                    ListRow(card, row, large, preview)
                }
            }
        }
        if (small || first == null) Spacer(GlanceModifier.defaultWeight())
    }
}

@Composable
internal fun currentCard(kind: WidgetKind, selected: String? = null): WidgetCard {
    // Read again when Glance keeps the current composition alive during a foreground sync.
    return androidx.compose.runtime.remember(kind, selected, WagerproofWidgets.revision) { readCard(kind, selected) }
}

private fun readCard(kind: WidgetKind, selected: String?): WidgetCard {
    val now = Instant.now()
    val access = WidgetFeedCache.access()
        ?: return WidgetCard(kind, emptyList(), message = "Sign in to WagerProof to see your ${kind.title.lowercase()}.")
    return when (kind) {
        WidgetKind.PICKS -> picksCard(now, access.picks)
        WidgetKind.AGENTS -> if (access.agents) agentsCard(now)
            else WidgetCard(kind, emptyList(), message = "Agents are available with Pro.")
        WidgetKind.OUTLIERS -> if (access.outliers) outliersCard(now, selected)
            else WidgetCard(kind, emptyList(), message = "Outliers are available with Premium Plus.")
    }
}

/** The gallery composes the actual Glance tree, with launcher actions disabled. */
data class GalleryPreview(val content: RemoteViews, val isSample: Boolean)

private class GalleryWidget(private val card: WidgetCard) : GlanceAppWidget() {
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        provideContent { RenderCard(card, preview = true) }
    }
}

suspend fun WidgetKind.preview(context: Context, size: DpSize): GalleryPreview {
    val live = readCard(this, null)
    val sample = live.rows.isEmpty()
    val card = if (sample) example(this) else live
    return GalleryPreview(GalleryWidget(card).compose(context, size = size), sample)
}

/** Static preview only. Never read account data for launcher picker assets. */
suspend fun WidgetKind.samplePreview(context: Context, size: DpSize): RemoteViews =
    GalleryWidget(example(this)).compose(context, size = size)

// Examples are confined to previews. Installed widgets only use readCard.
private fun example(kind: WidgetKind): WidgetCard {
    val blue = WidgetFace("#568FFF", 2)
    val pink = WidgetFace("#FB7185", 4)
    val teal = WidgetFace("#14B8A6", 7)
    return when (kind) {
        WidgetKind.PICKS -> WidgetCard(kind, listOf(
            CardRow("Boston −3.5", "BOS @ MIA · NBA · 7:30 PM ET", "−110", mark = "±",
                detail = "Model −6.5 · 3 pt gap", faces = listOf(blue, pink)),
            CardRow("Baltimore ML", "BAL @ KC · NFL · Sun 1:00 PM ET", "+120", mark = "ML",
                detail = "Model 57% · Market 45%", faces = listOf(teal)),
            CardRow("Over 47.5", "GB @ CHI · NFL · Sun 4:15 PM ET", "−105", mark = "↑",
                detail = "Model 52 · 4.5 pt gap"),
            CardRow("New York +4", "NYK @ PHI · NBA · Mon 6:00 PM ET", "−110", mark = "±",
                detail = "Model +1 · 3 pt gap", faces = listOf(pink)),
            CardRow("Under 225.5", "DEN @ LAL · NBA · Mon 8:00 PM ET", "−115", mark = "↓",
                detail = "Model 221 · 4.5 pt gap", faces = listOf(blue)),
        ))
        WidgetKind.AGENTS -> WidgetCard(kind, listOf(
            CardRow("Frank", "Boston −3.5   −110", "+9.2u", "28-18 · W3", "BOS @ MIA · NBA · Today",
                faces = listOf(blue), form = listOf(0.0,1.0,3.0,2.0,3.0,2.0,4.0,5.0)),
            CardRow("Scout", "Baltimore ML   +120", "+5.4u", "21-17", "BAL @ KC · NFL · Sun",
                faces = listOf(teal), form = listOf(0.0,2.0,1.0,2.0,1.0,3.0,3.0,4.0)),
            CardRow("Moxie", "Won · Over 44", "+2.6u", "17-13", "BUF @ NYJ · NFL · Thu",
                faces = listOf(pink), form = listOf(0.0,1.0,0.0,2.0,3.0,4.0,2.0,3.0)),
        ))
        WidgetKind.OUTLIERS -> WidgetCard(kind, listOf(
            CardRow("Celtics", "Won 9 of 10 on the road", "9/10", "NBA", "BOS @ MIA · BOS ML −145"),
            CardRow("Chiefs", "Won 7 of 8 at home", "7/8", "NFL", "BAL @ KC · KC ML −140"),
            CardRow("Knicks", "Lost 8 of 10 as underdogs", "8/10", "NBA", "NYK @ PHI · NYK ML +165"),
            CardRow("Packers", "Won 6 of 8 on the road", "6/8", "NFL", "GB @ CHI · GB ML +105"),
            CardRow("Lakers", "Won 7 of 10 as favorites", "7/10", "NBA", "DEN @ LAL · LAL ML −175"),
        ), title = "Moneyline")
    }
}
