package com.wagerproof.app.features.gamecards

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.components.WidgetCollapsingSection
import com.wagerproof.app.features.watchlist.watchTap
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.SportsbookCatalog
import com.wagerproof.core.models.SportsbookGameOdds
import com.wagerproof.core.models.SportsbookMarket
import com.wagerproof.core.models.SportsbookQuote
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.SavedPick

internal val matchupMint = Color(0xFF72E5A6)

// MARK: - Save gesture

/**
 * Double-tap saves a bet and never removes one. With [onTap] a single tap still
 * opens; without it the row stays a plain container, so TalkBack does not
 * announce a button that does nothing.
 */
@Composable
internal fun Modifier.matchupSave(saved: SavedPick?, openLabel: String? = null, onTap: (() -> Unit)? = null): Modifier {
    return watchTap(onOpen = onTap, openLabel = openLabel) { saved }
}

// MARK: - Team mark

/** Team logo. The projected winner carries a check wherever its logo appears. */
@Composable
fun MatchupTeamAvatar(team: MatchupTeam, size: Dp, modifier: Modifier = Modifier, isWinner: Boolean = false) {
    Box(
        modifier.size(size).semantics { contentDescription = if (isWinner) "${team.name}, projected winner" else team.name },
    ) {
        GameCardTeamAvatar(
            sport = team.sport, team = team.name, diameter = size, colors = team.colors, logoURL = team.logoURL ?: resolveLogo(team.sport, team.name), fallback = team.abbr,
            modifier = if (isWinner) Modifier.border(2.5.dp, matchupMint, CircleShape) else Modifier,
            showsTeamRing = !isWinner,
        )
        if (isWinner) {
            val badge = (size * 0.34f).coerceIn(12.dp, 24.dp)
            Box(
                Modifier.align(Alignment.BottomEnd).offset(x = 2.dp, y = 2.dp).size(badge)
                    .background(matchupMint, CircleShape).border(1.5.dp, AppColors.appSurface, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(AppIcon.CHECKMARK.imageVector, null, tint = AppColors.appSurface, modifier = Modifier.size(badge * 0.68f))
            }
        }
    }
}

@Composable
private fun PickMark(matchup: Matchup, pick: MatchupPick, size: Dp) {
    val isHome = pick.isHome
    if (isHome != null) {
        MatchupTeamAvatar(matchup.team(isHome), size, isWinner = matchup.winnerIsHome == isHome)
        return
    }
    Box(Modifier.size(size).background(AppColors.appTextPrimary.copy(alpha = 0.08f), CircleShape), contentAlignment = Alignment.Center) {
        if (pick.isOver == null) Text("=", color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        else Icon(
            (if (pick.isOver) AppIcon.ARROW_UP else AppIcon.ARROW_DOWN).imageVector, null,
            tint = AppColors.appTextPrimary, modifier = Modifier.size(size * 0.52f),
        )
    }
}

// MARK: - Hero

/**
 * Expanded matchup header. It scrolls with the page; [MatchupCompactBar] takes
 * over once it leaves the screen.
 */
@Composable
fun MatchupHero(
    matchup: Matchup,
    date: String,
    time: String,
    awayMl: Int?,
    homeMl: Int?,
    awaySpread: Double?,
    homeSpread: Double?,
    total: Double?,
    modifier: Modifier = Modifier,
    spreadLabel: String = "Spread",
    chips: @Composable () -> Unit = {},
    footer: @Composable () -> Unit = {},
) {
    Column(
        modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row(
            Modifier.horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(date, color = AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            Text(time, color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
            chips()
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
            HeroTeam(matchup.away, matchup.winnerIsHome == false, Modifier.weight(1f))
            Text("@", color = AppColors.appTextSecondary, fontSize = 18.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 28.dp))
            HeroTeam(matchup.home, matchup.winnerIsHome == true, Modifier.weight(1f))
        }
        Row(Modifier.fillMaxWidth()) {
            HeroLine("Moneyline", "${moneyline(awayMl)} / ${moneyline(homeMl)}", Modifier.weight(1f))
            HeroLine(
                spreadLabel, "${GameCardFormatting.formatSpread(awaySpread)} / ${GameCardFormatting.formatSpread(homeSpread)}",
                Modifier.weight(1f),
            )
            HeroLine("O/U", total?.let(HomeFeedFormat::number) ?: "—", Modifier.weight(1f))
        }
        footer()
    }
}

private fun moneyline(value: Int?) = GameCardFormatting.formatMoneyline(value)

@Composable
private fun HeroTeam(team: MatchupTeam, isWinner: Boolean, modifier: Modifier) {
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        MatchupTeamAvatar(team, 76.dp, isWinner = isWinner)
        Text(
            listOfNotNull(team.rank?.takeIf { it in 1..25 }?.let { "#$it" }, team.abbr).joinToString(" "),
            color = AppColors.appTextPrimary, fontSize = 20.sp, fontWeight = FontWeight.Black, maxLines = 1,
        )
        Text(
            team.name, color = AppColors.appTextSecondary, fontSize = 12.sp, textAlign = TextAlign.Center,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 6.dp),
        )
        if (isWinner) {
            Text(
                "Projected Winner", color = matchupMint, fontSize = 11.sp, fontWeight = FontWeight.Bold,
                modifier = Modifier.background(Color(0xFF103321), CircleShape).padding(horizontal = 9.dp, vertical = 4.dp),
            )
        }
    }
}

@Composable
private fun HeroLine(label: String, value: String, modifier: Modifier) {
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        Text(label, color = AppColors.appTextSecondary, fontSize = 11.sp)
        Text(value, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

/** The pinned one-row header. */
@Composable
fun MatchupCompactBar(matchup: Matchup, awayMl: Int?, homeMl: Int?, homeSpread: Double?, total: Double?, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        CompactTeam(matchup.away, awayMl, matchup.winnerIsHome == false)
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            homeSpread?.let {
                Text(
                    "${matchup.home.abbr} ${GameCardFormatting.formatSpread(it)}", color = AppColors.appTextPrimary,
                    fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                )
            }
            total?.let { Text("O/U ${HomeFeedFormat.number(it)}", color = AppColors.appTextSecondary, fontSize = 11.sp, maxLines = 1) }
        }
        CompactTeam(matchup.home, homeMl, matchup.winnerIsHome == true)
    }
}

@Composable
private fun CompactTeam(team: MatchupTeam, moneyline: Int?, isWinner: Boolean) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        MatchupTeamAvatar(team, 30.dp, isWinner = isWinner)
        Column {
            Text(team.abbr, color = AppColors.appTextPrimary, fontSize = 13.sp, lineHeight = 15.sp, fontWeight = FontWeight.Black, maxLines = 1)
            Text(moneyline(moneyline), color = AppColors.appTextSecondary, fontSize = 11.sp, lineHeight = 13.sp, maxLines = 1)
        }
    }
}

// MARK: - Help

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MatchupInfoButton(title: String, paragraphs: List<String>) {
    var isOpen by remember { mutableStateOf(false) }
    IconButton(onClick = { isOpen = true }, modifier = Modifier.size(44.dp)) {
        Icon(AppIcon.INFO_CIRCLE.imageVector, "About $title", tint = AppColors.appTextSecondary, modifier = Modifier.size(18.dp))
    }
    if (!isOpen) return
    ModalBottomSheet(onDismissRequest = { isOpen = false }, containerColor = AppColors.appSurface) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding()
                .padding(start = 20.dp, end = 20.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text(title, color = AppColors.appTextPrimary, fontSize = 22.sp, fontWeight = FontWeight.Bold, modifier = Modifier.semantics { heading() })
            paragraphs.forEach { paragraph ->
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    if ('\n' in paragraph) {
                        Text(paragraph.substringBefore('\n'), color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    }
                    Text(paragraph.substringAfter('\n'), color = AppColors.appTextSecondary, fontSize = 15.sp, lineHeight = 21.sp)
                }
            }
        }
    }
}

// MARK: - Lean and rail

@Composable
fun MatchupLeanMeter(pick: MatchupPick, modifier: Modifier = Modifier) {
    Row(
        modifier.semantics(mergeDescendants = true) { contentDescription = "Lean: ${pick.verdict}" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.Bottom) {
            repeat(3) { index ->
                Box(Modifier.size(width = 4.dp, height = (8 + index * 4).dp).clip(CircleShape).background(AppColors.appTextPrimary.copy(alpha = 0.14f)), Alignment.BottomCenter) {
                    // Slim half-fills the first bar, so it never reads as "no data".
                    val fill = if (index < pick.lean.ordinal) 1f else if (index == 0) 0.5f else 0f
                    if (fill > 0f) Box(Modifier.fillMaxWidth().height((8 + index * 4).dp * fill).background(matchupMint))
                }
            }
        }
        Text(pick.verdict, color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.clearAndSetSemantics { })
    }
}

/** Keep the dots on their actual values. Only the labels shift to avoid collisions. */
@Composable
private fun MatchupRail(matchup: Matchup, pick: MatchupPick) {
    val rail = pick.rail
    if (rail == null) {
        Row(Modifier.fillMaxWidth()) {
            MarketMarker(false, pick.marketText, null, Modifier.weight(1f))
            MarketMarker(true, pick.modelText, null, Modifier.weight(1f))
        }
        return
    }
    val spread = pick.market == MatchupMarket.SPREAD
    fun team(value: Double) = if (spread && value != 0.0) matchup.team(value > 0) else null
    fun caption(value: Double): String {
        val amount = HomeFeedFormat.number(kotlin.math.abs(value))
        return when (pick.market) {
            MatchupMarket.SPREAD -> team(value)?.let { it.abbr + " by " + amount } ?: "Tie"
            MatchupMarket.MONEYLINE -> amount + "%"
            MatchupMarket.TOTAL -> amount
        }
    }
    val vegas = pick.railMarket ?: return
    val model = pick.railModel ?: return
    val track = AppColors.appTextPrimary.copy(alpha = 0.16f)
    val ink = AppColors.appTextPrimary
    val surface = AppColors.appSurface
    val tint = pick.isHome?.let { matchup.team(it).colors.primary } ?: matchupMint
    val vegasLeft = rail.market <= rail.model
    Column(Modifier.fillMaxWidth().clearAndSetSemantics {
        contentDescription = "Vegas " + caption(vegas) + ", WagerProof " + caption(model)
    }) {
        androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxWidth()) {
            val half = minOf(75.dp, maxWidth * 0.24f)
            val span = (maxWidth - 16.dp).coerceAtLeast(0.dp)
            val x = 8.dp + span * rail.market
            val y = 8.dp + span * rail.model
            val middle = ((x + y) / 2).coerceIn(half * 2, maxWidth - half * 2)
            val left = minOf(x, y, middle - half).coerceAtLeast(half)
            val right = maxOf(x, y, middle + half).coerceAtMost(maxWidth - half)
            val vegasLabel = if (vegasLeft) left else right
            val modelLabel = if (vegasLeft) right else left
            Column {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
                    MarketMarker(!vegasLeft, caption(if (vegasLeft) vegas else model), team(if (vegasLeft) vegas else model),
                        Modifier.width(half * 2).offset(x = left - half))
                    MarketMarker(vegasLeft, caption(if (vegasLeft) model else vegas), team(if (vegasLeft) model else vegas),
                        Modifier.width(half * 2).offset(x = right - half * 3))
                }
                Canvas(Modifier.fillMaxWidth().height(36.dp)) {
                    val a = x.toPx()
                    val b = y.toPx()
                    val axis = 20.dp.toPx()
                    val delta = if (kotlin.math.abs(a - b) < 15.dp.toPx()) 6.dp.toPx() else 0f
                    val guide = ink.copy(alpha = 0.36f)
                    drawLine(guide, Offset(vegasLabel.toPx(), 2.dp.toPx()), Offset(a, axis + delta), 1.dp.toPx())
                    drawLine(guide, Offset(modelLabel.toPx(), 2.dp.toPx()), Offset(b, axis - delta), 1.dp.toPx())
                    drawLine(track, Offset(8.dp.toPx(), axis), Offset(size.width - 8.dp.toPx(), axis), 6.dp.toPx(), StrokeCap.Round)
                    if (a != b) {
                        val start = Offset(a, axis)
                        val end = Offset(b, axis)
                        val colors = if (spread) listOf(Color(0xFFFFA04C), tint) else listOf(matchupMint, matchupMint)
                        drawLine(androidx.compose.ui.graphics.Brush.linearGradient(colors, start, end), start, end, 7.dp.toPx(), StrokeCap.Round)
                    }
                    drawLine(guide, Offset(center.x, axis - 7.dp.toPx()), Offset(center.x, axis + 7.dp.toPx()), 1.dp.toPx())
                    drawCircle(ink, 6.5.dp.toPx(), Offset(a, axis + delta))
                    drawCircle(surface, 4.5.dp.toPx(), Offset(a, axis + delta))
                    drawCircle(surface, 6.5.dp.toPx(), Offset(b, axis - delta))
                    drawCircle(matchupMint, 5.5.dp.toPx(), Offset(b, axis - delta))
                }
            }
        }
        Row(Modifier.fillMaxWidth()) {
            RailLabel(rail.startLabel, TextAlign.Start, Modifier.weight(1f))
            RailLabel(rail.midLabel, TextAlign.Center, Modifier.weight(1f))
            RailLabel(rail.endLabel, TextAlign.End, Modifier.weight(1f))
        }
    }
}

@Composable
private fun MarketMarker(model: Boolean, text: String, team: MatchupTeam?, modifier: Modifier) {
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(3.dp)) {
        if (model) Row {
            Text("Wager", fontSize = 12.sp, fontWeight = FontWeight.ExtraBold, color = AppColors.appTextPrimary)
            Text("Proof", fontSize = 12.sp, fontWeight = FontWeight.ExtraBold, color = Color(0xFF00E676))
        } else Text("Vegas", fontSize = 12.sp, color = AppColors.appTextSecondary)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            if (team != null) MatchupTeamAvatar(team, 18.dp)
            Text(text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center,
                color = if (model) matchupMint else AppColors.appTextPrimary)
        }
    }
}

@Composable
private fun RailLabel(text: String, align: TextAlign, modifier: Modifier) =
    Text(text, color = AppColors.appTextSecondary, fontSize = 11.sp, textAlign = align, maxLines = 1, modifier = modifier)

private val MatchupPick.displayTitle: String
    get() = if (market == MatchupMarket.MONEYLINE && marketText != "—") {
        "$title $marketText"
    } else title

// MARK: - Sections

/** The model's side in each main market. A tap scrolls to that market's section. */
@Composable
fun MatchupRecommendedPlays(matchup: Matchup, allPicks: List<MatchupPick>, onJump: (String) -> Unit) {
    val picks = allPicks.filterNot { it.isTracking }
    if (picks.isEmpty()) return
    WidgetCollapsingSection("Recommended Plays") {
        Column {
            picks.forEachIndexed { index, pick ->
                Row(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                        .matchupSave(pick.saved, "Show the numbers") { onJump(pick.id) }
                        .heightIn(min = 60.dp).padding(vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    PickMark(matchup, pick, 36.dp)
                    Column(Modifier.weight(1f)) {
                        Text(pick.displayTitle, color = AppColors.appTextPrimary, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                        Text("${pick.label} · Model ${pick.modelText}", color = AppColors.appTextSecondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    MatchupLeanMeter(pick)
                }
                if (index < picks.lastIndex) Box(Modifier.fillMaxWidth().height(0.5.dp).background(AppColors.appBorder.copy(alpha = 0.4f)))
            }
        }
    }
}

/** One market: pick, both numbers, rail, then whatever [extras] the league has. */
@Composable
fun MatchupMarketContent(matchup: Matchup, pick: MatchupPick, showsLabel: Boolean = false, extras: @Composable () -> Unit = {}) {
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).matchupSave(pick.saved).padding(vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                PickMark(matchup, pick, 42.dp)
                Column(Modifier.weight(1f)) {
                    if (showsLabel) Text(pick.label, color = AppColors.appTextSecondary, fontSize = 13.sp)
                    Text(pick.displayTitle, color = AppColors.appTextPrimary, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                }
                MatchupLeanMeter(pick)
            }
            MatchupRail(matchup, pick)
        }
        pick.note?.let { Text(it, color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp) }
        extras()
    }
}

@Composable
fun MatchupScoreSection(matchup: Matchup, away: Double, home: Double, title: String = "Projected Score", winnerIsHome: Boolean? = matchup.winnerIsHome) {
    WidgetCollapsingSection(title) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            ScoreTeam(matchup.away, away, winnerIsHome == false, Modifier.weight(1f))
            Text("–", color = AppColors.appTextMuted, fontSize = 22.sp)
            ScoreTeam(matchup.home, home, winnerIsHome == true, Modifier.weight(1f))
        }
    }
}

@Composable
private fun ScoreTeam(team: MatchupTeam, score: Double, isWinner: Boolean, modifier: Modifier) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
        MatchupTeamAvatar(team, 40.dp, isWinner = isWinner)
        Column {
            Text(team.abbr, color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            Text(HomeFeedFormat.number(score), color = AppColors.appTextPrimary, fontSize = 30.sp, lineHeight = 34.sp, fontWeight = FontWeight.Black)
        }
    }
}

/** Every book's number for the model's side of each main market. */
@Composable
fun MatchupBookLines(matchup: Matchup, odds: SportsbookGameOdds?, picks: List<MatchupPick>, selectedBooks: Set<String>) {
    val columns = picks.map { pick ->
        val market = when (pick.market) {
            MatchupMarket.SPREAD -> SportsbookMarket.Spread(pick.isHome == true)
            MatchupMarket.TOTAL -> SportsbookMarket.Total(pick.isOver == true)
            MatchupMarket.MONEYLINE -> SportsbookMarket.Moneyline(pick.isHome == true)
        }
        pick to odds?.quotes(market)
    }.filter { !it.second?.quotes.isNullOrEmpty() }
    val books = columns.flatMap { it.second?.quotes.orEmpty() }.map { it.bookKey }.distinct()
        .sortedWith(compareByDescending<String> { it in selectedBooks }.thenBy { SportsbookCatalog.name(it) })
    if (books.isEmpty()) return
    WidgetCollapsingSection("Sportsbook Lines") {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(Modifier.fillMaxWidth()) {
                Spacer(Modifier.weight(1.2f))
                columns.forEach { (pick, _) -> BookCell((pick.isHome?.let { matchup.team(it).abbr } ?: pick.title.substringBefore(' ')) + if (pick.market == MatchupMarket.MONEYLINE) " ML" else "", false, Modifier.weight(1f)) }
            }
            books.forEach { book ->
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(SportsbookCatalog.name(book), color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1.2f))
                    columns.forEach { (pick, board) ->
                        val quote = board?.quote(book)
                        BookCell(quoteText(pick.market, quote), quote != null && quote == board.best, Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

internal fun quoteText(market: MatchupMarket, quote: SportsbookQuote?): String {
    val line = quote?.line?.let { if (market == MatchupMarket.SPREAD) HomeFeedFormat.spread(it) else HomeFeedFormat.number(it) }
    return listOfNotNull(line.takeIf { market != MatchupMarket.MONEYLINE }, quote?.price?.let(HomeFeedFormat::price)).joinToString("\n").ifEmpty { "—" }
}

@Composable
private fun BookCell(text: String, isBest: Boolean, modifier: Modifier) = Text(
    text, color = if (isBest) matchupMint else AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 17.sp,
    fontWeight = if (isBest) FontWeight.Bold else FontWeight.Normal, textAlign = TextAlign.Center, modifier = modifier,
)
