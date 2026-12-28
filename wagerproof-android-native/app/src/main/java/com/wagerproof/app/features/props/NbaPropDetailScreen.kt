package com.wagerproof.app.features.props

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.gamecards.NBATeams
import com.wagerproof.app.features.gamecards.SportsbookLogoStyle
import com.wagerproof.app.features.gamecards.SportsbookLogoView
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.app.features.props.detail.PropDetailFrame
import com.wagerproof.app.features.props.detail.PropDetailPage
import com.wagerproof.app.features.props.detail.PropHeading
import com.wagerproof.app.features.props.detail.PropMarketCard
import com.wagerproof.app.features.props.detail.PropMarketOption
import com.wagerproof.app.features.props.detail.PropPrices
import com.wagerproof.app.features.props.detail.PropSection
import com.wagerproof.app.features.props.detail.PropSubject
import com.wagerproof.app.features.props.detail.leading
import com.wagerproof.app.features.shared.InitialsDisc
import com.wagerproof.app.features.shared.RemoteImage
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.NbaBookPrice
import com.wagerproof.core.models.NbaBookQuote
import com.wagerproof.core.models.NbaPickSide
import com.wagerproof.core.models.NbaPropDef
import com.wagerproof.core.models.NbaRecentBar
import com.wagerproof.core.models.NbaRecentForm
import com.wagerproof.core.models.NbaSlateProp
import com.wagerproof.core.models.PropLinePrice
import com.wagerproof.core.models.SportsbookCatalog
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.models.nbaAthleteNames
import com.wagerproof.core.models.nbaBestQuote
import com.wagerproof.core.models.nbaClearedCount
import com.wagerproof.core.models.nbaFormatAmerican
import com.wagerproof.core.models.nbaFormatNumber
import com.wagerproof.core.models.nbaLineMovement
import com.wagerproof.core.models.nbaOdds
import com.wagerproof.core.models.nbaPickSide
import com.wagerproof.core.models.nbaRecentForm
import com.wagerproof.core.models.nbaSiblings
import com.wagerproof.core.models.nbaSignalSentence
import com.wagerproof.core.services.NBAPropsService
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.HomePick
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** A market's posted prices and their history. */
private data class NbaBooks(val current: List<NbaBookQuote>, val history: List<NbaBookQuote>)

/**
 * NBA player page. Opens on [row]'s market, with every other posted market for
 * the same player and game below it. [onMarket] reports the market being read;
 * a caller may ignore it or feed it back as [row] without losing the scroll.
 * Port of iOS `NbaPropDetailPage`.
 */
@Composable
fun NbaPropDetailScreen(
    row: NbaSlateProp, rows: List<NbaSlateProp>, defs: Map<String, NbaPropDef>,
    onMarket: (NbaSlateProp) -> Unit = {}, initialLine: Double? = null, onBack: () -> Unit,
) {
    PropDetailFrame(onBack) {
        // iOS gates each place that opens this page. Gating here covers them all, and
        // a gate inside another gate adds nothing.
        TieredAccessGate(SubscriptionTier.PREMIUM, "Player Props") { NbaPropDetailContent(row, rows, defs, onMarket, initialLine) }
    }
}

@Composable
private fun NbaPropDetailContent(
    row: NbaSlateProp, rows: List<NbaSlateProp>, defs: Map<String, NbaPropDef>, onMarket: (NbaSlateProp) -> Unit, initialLine: Double?,
) {
    val preview = LocalFeatureGatePreview.current
    // Keyed on the player, because [row] can change with every scrolled market.
    val player = "${row.gameKey}|${row.athleteId ?: row.playerName}"
    val opened = rememberSaveable(player) { row.id }
    var active by rememberSaveable(player) { mutableStateOf(row.id) }
    val names = remember(rows) { nbaAthleteNames(rows) }
    val siblings = remember(rows, player, opened) {
        // Without an id, rows cannot be told apart by player.
        val same = if (row.athleteId.isNullOrBlank()) emptyList() else nbaSiblings(rows, row).filter { it.gameKey == row.gameKey }
        same.ifEmpty { listOf(row) }.distinctBy { it.id }.leading { it.id == opened }
    }
    val options = remember(siblings) { siblings.map { PropMarketOption(it.id, it.title) } }
    // Held here so a card that scrolls away does not fetch its books again.
    val books = remember(player) { mutableStateMapOf<String, NbaBooks>() }

    PropDetailPage(
        name = row.playerName ?: "Player",
        subtitle = subtitle(row),
        team = NBATeams.colorPair(row.team.orEmpty()).primary,
        opponent = NBATeams.colorPair(row.opponent.orEmpty()).primary,
        markets = options,
        selected = active.takeIf { id -> options.any { it.id == id } } ?: options.first().id,
        onSelected = { id ->
            if (id != active) {
                active = id
                siblings.firstOrNull { it.id == id }?.let(onMarket)
            }
        },
        portrait = { NbaHeadshot(row.playerName, row.headshotUrl, row.position, it) },
    ) { id ->
        siblings.firstOrNull { it.id == id }?.let { market ->
            // Runs only once the card is on or near the screen.
            LaunchedEffect(market.id, preview) {
                if (preview || market.isOut || market.id in books) return@LaunchedEffect
                val (current, history) = NBAPropsService.books(market)
                books[market.id] = NbaBooks(current, history)
            }
            NbaMarketCard(market, defs, names, books[market.id], initialLine.takeIf { market.id == opened })
        }
    }
}

private val NbaSlateProp.title: String get() = marketLabel ?: market ?: "Prop"

private fun subtitle(row: NbaSlateProp): String = listOfNotNull(
    "Out".takeIf { row.isOut },
    row.position,
    if (!row.team.isNullOrBlank() && !row.opponent.isNullOrBlank()) "${row.team} vs ${row.opponent}" else row.game,
    tipLabel(row.commenceTime),
).filter { it.isNotBlank() }.joinToString(" · ")

@Composable
private fun NbaMarketCard(row: NbaSlateProp, defs: Map<String, NbaPropDef>, names: Map<String, String>, books: NbaBooks?, initialLine: Double?) {
    val quotes = books?.current.orEmpty()
    val form = remember(row) { nbaRecentForm(row) }
    val bestOver = remember(quotes, row.line) { nbaBestQuote(quotes, NbaPickSide.OVER, row.line) }
    val bestUnder = remember(quotes, row.line) { nbaBestQuote(quotes, NbaPickSide.UNDER, row.line) }
    val overs = remember(quotes) { quotes.mapNotNull { PropLinePrice.of(it.line, nbaOdds(it.overOdds), bookKey(it.bookmaker)) } }
    val unders = remember(quotes) { quotes.mapNotNull { PropLinePrice.of(it.line, nbaOdds(it.underOdds), bookKey(it.bookmaker)) } }
    val signals = row.flagKeys()

    PropMarketCard(
        label = row.title,
        values = form.bars.map { it.value },
        threshold = row.line,
        initialLine = initialLine,
        signals = signals.size,
        canAdjust = !row.isOut,
        overs = overs,
        unders = unders,
        offer = { adjustment, slider ->
            // Books can lag an injury report, so an absent player has nothing to price or save.
            if (row.isOut) PropHeading("${row.title} · Out", help = "")
            else PropPrices(
                subject = PropSubject(
                    GamesStore.Sport.nba, row.playerName.orEmpty(), row.athleteId.orEmpty(), row.gameKey,
                    row.awayAbbr?.takeIf { it.isNotBlank() } ?: row.team.orEmpty(),
                    row.homeAbbr?.takeIf { it.isNotBlank() } ?: row.opponent.orEmpty(),
                    row.gameDate.orEmpty(), row.commenceTime,
                ),
                market = row.market.orEmpty(), label = row.title, postedLine = row.line, adjustment = adjustment,
                over = nbaOdds(bestOver?.price ?: row.overPrice), under = nbaOdds(bestUnder?.price ?: row.underPrice),
                lean = when (nbaPickSide(row, defs)) {
                    NbaPickSide.OVER -> HomePick.Side.OVER
                    NbaPickSide.UNDER -> HomePick.Side.UNDER
                    null -> null
                },
                overBook = bookKey(bestOver?.book), underBook = bookKey(bestUnder?.book), slider = slider,
            )
        },
    ) {
        if (signals.isNotEmpty()) {
            PropSection("Prop Signals", "These patterns come from the player’s current role, teammate availability and past games. Read each signal’s conditions before interpreting its record.") {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) { signals.forEach { SignalCard(it, row, defs, names) } }
            }
        }
        PropSection("Recent Games", "The bars show the player’s actual totals against the current line. The percentage counts games above the line, regardless of which side is highlighted.") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(form.pct?.let { "${kotlin.math.round(it).toInt()}%" } ?: "—", color = AppColors.appPrimary, fontWeight = FontWeight.Black, fontSize = 32.sp)
                    Text(if (form.games > 0) "Cleared the line · ${form.hits}/${form.games} last ${form.games}" else "Cleared the line", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                val line = row.line
                if (line == null) Text("No line posted", color = AppColors.appTextMuted, fontSize = 13.sp)
                else if (form.bars.isEmpty()) Text("No recent games logged.", color = AppColors.appTextMuted, fontSize = 13.sp)
                else RecentChart(form.bars, line)
            }
        }
        PropSection("Form", "Compare the average and number of games above this line across short and long samples.") {
            val last5 = remember(row) { nbaRecentForm(row, 5) }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val hits = { form: NbaRecentForm -> form.hits.takeIf { form.games > 0 && row.line != null } }
                FormStat("Last 5", row.title, row.l5Avg, hits(last5), last5.games, nbaFormatNumber(row.line), Modifier.weight(1f))
                FormStat("Last 10", row.title, row.l10Avg, hits(form), form.games, nbaFormatNumber(row.line), Modifier.weight(1f))
                FormStat("Season", row.title, row.sznAvg, nbaClearedCount(row.overRateSzn, row.gpPrior).takeIf { row.line != null }, row.gpPrior?.toInt(), nbaFormatNumber(row.line), Modifier.weight(1f))
            }
        }
        val loading = books == null && !row.isOut
        PropSection("Sportsbook Lines", "Compare each book’s line and price together. Best marks the highest payout at the displayed threshold for each side.") {
            ShopCard(quotes, loading, row.line, bestOver, bestUnder)
        }
        PropSection("Line Movement", "The chart follows posted lines over time. The opening and current values show how the market has moved.") {
            MovementCard(books?.history.orEmpty(), loading, row.openLine, row.line)
        }
    }
}

@Composable
private fun SignalCard(key: String, row: NbaSlateProp, defs: Map<String, NbaPropDef>, names: Map<String, String>) {
    val def = defs[key]
    val specific = nbaSignalSentence(key, row.flagDetail) { names[it] }
    Column(Modifier.fillMaxWidth().background(AppColors.appPrimary.copy(alpha = 0.08f), RoundedCornerShape(16.dp)).padding(12.dp)) {
        Text(def?.displayName ?: key, color = AppColors.appTextPrimary, fontWeight = FontWeight.Bold, fontSize = 15.sp)
        def?.oneLiner?.takeIf { it.isNotBlank() }?.let { Text(it, color = AppColors.appTextPrimary, fontSize = 13.sp) }
        if (specific != null && specific != def?.oneLiner?.trim()) Text(specific, color = AppColors.appTextPrimary, fontSize = 13.sp)
        def?.definition?.takeIf { it.isNotBlank() && it != def.oneLiner }?.let { Text(it, color = AppColors.appTextSecondary, fontSize = 12.sp) }
        def?.whyItWorks?.takeIf { it.isNotBlank() && it != def.definition && it != def.oneLiner }?.let { Text(it, color = AppColors.appTextSecondary, fontSize = 12.sp) }
        listOfNotNull(def?.seasonRecordText, def?.recordText).filter { it.isNotBlank() }.takeIf { it.isNotEmpty() }?.let {
            Text(it.joinToString(" · "), color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun ShopCard(books: List<NbaBookQuote>, loading: Boolean, line: Double?, bestOver: NbaBookPrice?, bestUnder: NbaBookPrice?) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        when {
            loading -> Text("Loading posted prices…", color = AppColors.appTextSecondary, fontSize = 12.sp)
            books.isEmpty() -> Text("No posted prices yet.", color = AppColors.appTextSecondary, fontSize = 12.sp)
            else -> books.sortedBy { it.bookmaker.orEmpty() }.forEach { quote ->
                val book = quote.bookmaker.orEmpty()
                val overBest = quote.line == line && bestOver?.book == book && bestOver.price == quote.overOdds
                val underBest = quote.line == line && bestUnder?.book == book && bestUnder.price == quote.underOdds
                val key = SportsbookCatalog.key(book) ?: book.lowercase()
                Row(verticalAlignment = Alignment.Top) {
                    SportsbookLogoView(key, null, SportsbookLogoStyle.REGULAR)
                    Spacer(Modifier.width(8.dp))
                    Column {
                        Text(SportsbookCatalog.name(key), color = AppColors.appTextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, maxLines = 1)
                        Text(
                            "${nbaFormatNumber(quote.line)}   O ${nbaFormatAmerican(quote.overOdds)}${if (overBest) " Best" else ""}   U ${nbaFormatAmerican(quote.underOdds)}${if (underBest) " Best" else ""}",
                            color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun MovementCard(history: List<NbaBookQuote>, loading: Boolean, openLine: Double?, currentLine: Double?) {
    val summary = remember(history) { nbaLineMovement(history) }
    val openValue = summary.open?.line ?: openLine
    val currentValue = summary.current?.line ?: currentLine
    Column {
        when {
            loading -> Text("Loading the line history…", color = AppColors.appTextSecondary, fontSize = 12.sp)
            openValue == null && currentValue == null -> Text("Not charted.", color = AppColors.appTextSecondary, fontSize = 12.sp)
            else -> {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Stamp("Opening", openValue)
                    summary.mid?.let { Stamp("Middle", it.line) }
                    Stamp("Current", currentValue)
                }
                MovementLine(
                    summary.moves.map { it.line }.ifEmpty { listOfNotNull(openValue, currentValue) },
                )
            }
        }
    }
}

@Composable
private fun MovementLine(lines: List<Double>) {
    if (lines.size < 2) return
    val minLine = lines.min()
    val maxLine = lines.max()
    val span = (maxLine - minLine).coerceAtLeast(0.5)
    Canvas(Modifier.fillMaxWidth().height(72.dp).padding(top = 8.dp)) {
        val path = Path()
        lines.forEachIndexed { index, line ->
            val x = size.width * index / (lines.size - 1)
            val y = size.height - ((line - minLine) / span).toFloat() * (size.height - 8f) - 4f
            if (index == 0) path.moveTo(x, y) else path.lineTo(x, y)
        }
        drawPath(
            path,
            AppColors.appPrimary,
            style = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
        )
    }
}

@Composable
private fun Stamp(title: String, value: Double?) {
    Column {
        Text(title.uppercase(), color = AppColors.appTextMuted, fontWeight = FontWeight.Bold, fontSize = 9.sp)
        Text(nbaFormatNumber(value), color = AppColors.appTextPrimary, fontWeight = FontWeight.Bold, fontSize = 14.sp)
    }
}

@Composable
private fun RecentChart(bars: List<NbaRecentBar>, line: Double) {
    val peak = maxOf(bars.maxOf { it.value }, line)
    Row(Modifier.fillMaxWidth().height(150.dp), horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.Bottom) {
        bars.forEach { bar ->
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Bottom) {
                Text(nbaFormatNumber(bar.value), color = if (bar.cleared) AppColors.appPrimary else AppColors.appTextMuted, fontSize = 9.sp, fontWeight = FontWeight.Bold)
                Box(Modifier.fillMaxWidth().height((bar.value / peak * 88).dp.coerceAtLeast(8.dp)).background(if (bar.cleared) AppColors.appPrimary else AppColors.appTextMuted.copy(alpha = 0.35f), RoundedCornerShape(3.dp)))
                RemoteImage(NBATeams.logoURL(bar.opponent.orEmpty()), bar.opponent, Modifier.size(16.dp).padding(top = 4.dp), ContentScale.Fit)
                Text(shortDate(bar.date), color = AppColors.appTextMuted, fontSize = 9.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
private fun FormStat(window: String, market: String, avg: Double?, hits: Int?, games: Int?, line: String, modifier: Modifier) {
    Column(modifier.background(AppColors.appSurfaceMuted, RoundedCornerShape(14.dp)).padding(8.dp)) {
        Text(window.uppercase(), color = AppColors.appTextMuted, fontWeight = FontWeight.Bold, fontSize = 9.sp, maxLines = 2)
        Text(if (avg == null) "—" else String.format("%.1f", avg), color = AppColors.appTextPrimary, fontWeight = FontWeight.Bold, fontSize = 18.sp)
        Text("$market per game", color = AppColors.appTextSecondary, fontSize = 11.sp, maxLines = 2)
        if (hits != null && games != null && games > 0) Text("Over $line in $hits of $games", color = AppColors.appTextPrimary, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun NbaHeadshot(name: String?, url: String?, position: String?, size: Dp) {
    val initials = (name ?: position ?: "NBA").split(" ").mapNotNull { it.firstOrNull() }.take(2).joinToString("").uppercase()
    Box(Modifier.size(size).clip(CircleShape), contentAlignment = Alignment.Center) {
        RemoteImage(url, name, Modifier.size(size), ContentScale.Crop, loading = { InitialsDisc(initials, size) }, error = { InitialsDisc(initials, size) })
    }
}

/** Quotes name a book by key or by display name; logos and saves need the key. */
private fun bookKey(book: String?): String? = SportsbookCatalog.key(book) ?: book?.takeIf { it.isNotBlank() }?.lowercase()

private fun shortDate(iso: String?): String {
    if (iso == null || iso.length < 10) return ""
    val month = iso.substring(5, 7).toIntOrNull() ?: return ""
    val day = iso.substring(8, 10).toIntOrNull() ?: return ""
    return "$month/$day"
}

private fun tipLabel(iso: String?): String? {
    if (iso.isNullOrBlank()) return null
    val instant = runCatching { Instant.parse(iso) }.getOrNull() ?: return null
    val formatter = DateTimeFormatter.ofPattern("EEE MMM d h:mm a", Locale.US).withZone(ZoneId.of("America/New_York"))
    return "${formatter.format(instant)} ET"
}
