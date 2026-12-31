package com.wagerproof.app.features.watchlist

import com.wagerproof.core.services.AnalyticsService
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.widget.Toast
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.components.PillSlider
import com.wagerproof.app.features.gamecards.GameCardTeamAvatar
import com.wagerproof.app.features.gamecards.SportsbookLogoStyle
import com.wagerproof.app.features.gamecards.SportsbookLogoView
import com.wagerproof.app.features.gamecards.defaultColors
import com.wagerproof.app.features.gamecards.resolveLogo
import com.wagerproof.app.features.nfl.NFLTeamColors
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.services.BetslipLinkRow
import com.wagerproof.core.services.BetslipLinks
import com.wagerproof.core.services.GameFinal
import com.wagerproof.core.stores.SportsbookPreferenceStore
import com.wagerproof.core.stores.homefeed.*
import java.time.Instant
import kotlin.math.roundToInt

private val Digits = TextStyle(fontFeatureSettings = "tnum")
private val CardShape = RoundedCornerShape(18.dp)

/** Rows of one section share a card, though each stays its own swipeable list item. */
private fun rowShape(index: Int, count: Int) = RoundedCornerShape(
    topStart = if (index == 0) 18.dp else 0.dp, topEnd = if (index == 0) 18.dp else 0.dp,
    bottomStart = if (index == count - 1) 18.dp else 0.dp, bottomEnd = if (index == count - 1) 18.dp else 0.dp,
)

/** Everything inside the Watchlist sheet. [loadLinks] returns null when a game's links couldn't be read. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun WatchlistBody(
    store: WatchlistStore,
    finals: Map<String, GameFinal>,
    onOpenProp: (PlayerPropRoute) -> Unit,
    onDone: () -> Unit,
    modifier: Modifier = Modifier,
    refresh: Boolean = false,
    loadLinks: suspend (String, String) -> List<BetslipLinkRow>? = BetslipLinks::fetch,
) {
    val context = LocalContext.current
    LaunchedEffect(store) { AnalyticsService.track("Watchlist Opened", mapOf("list_size" to store.saved.size)) }
    val now by clock()
    val saved = remember(store.saved, now) { store.saved.filter { it.upcoming(now) }.groupBy { it.game }.values.flatten() }
    val started = store.saved.filterNot { it.upcoming(now) }

    var rows by remember(store) { mutableStateOf<Map<String, List<BetslipLinkRow>>>(emptyMap()) }
    var failed by remember(store) { mutableStateOf<Set<String>>(emptySet()) }
    var loading by remember(store) { mutableStateOf(true) }
    var retry by remember { mutableIntStateOf(0) }
    var chosen by remember(store) { mutableStateOf<String?>(null) }
    // A pick with no saved odds can still get a quote from a sportsbook.
    val requested = remember(saved) {
        val counted = WatchlistEstimate(saved).ids
        saved.filter { (it.id in counted || it.price == null) && it.bookMarket() != null }
    }
    LaunchedEffect(store, retry, requested.map { it.id }) {
        loading = true
        val next = mutableMapOf<String, List<BetslipLinkRow>>()
        val missing = mutableSetOf<String>()
        val games = requested.groupBy { it.game }
        for (key in games.keys) {
            val loaded = loadLinks(key.substringBefore('|'), key.substringAfter('|'))
            if (loaded == null) missing += key else next[key] = loaded
        }
        rows = next
        failed = missing
        loading = false
        // Show the first read at once, then recheck only stale or incomplete markets.
        if (refresh) for ((key, picks) in games) {
            val markets = refreshMarkets(picks, next[key] ?: continue, Instant.now(), combining = requested.size > 1)
            if (markets.isEmpty()) continue
            val fresh = BetslipLinks.refresh(key.substringBefore('|'), key.substringAfter('|'), markets)
            if (!fresh.isNullOrEmpty()) rows = rows + (key to fresh)
        }
    }

    val preferred = BetslipLinks.preferred(SportsbookPreferenceStore.selectedKeys)
    val coverage = remember(saved, rows, failed, loading, chosen, preferred) {
        WatchlistCoverage(saved, if (loading) emptyMap() else rows, failed, chosen, preferred)
    }
    val availableBooks = coverage.offers.count { it.url != null }
    LaunchedEffect(loading, requested.map { it.id }, availableBooks) {
        if (!loading && requested.isNotEmpty()) AnalyticsService.track("Sportsbook Coverage", mapOf(
            "source" to "watchlist", "available_books" to availableBooks, "requested_legs" to requested.size))
    }
    val offer = coverage.selected
    val upcoming = remember(coverage) { saved.map(offer::priced) }
    val estimate = remember(upcoming) { WatchlistEstimate(upcoming, coverage.quotedIds) }

    var priceInfo by remember { mutableStateOf(false) }
    var review by remember(offer) { mutableStateOf(false) }
    fun launch() {
        val url = offer.url
        if (url == null || offer.included.any { !it.upcoming(Instant.now()) }) {
            Toast.makeText(context, "A game has started. Review your picks.", Toast.LENGTH_SHORT).show()
            retry++
        } else {
            val details = mapOf("handoff_id" to java.util.UUID.randomUUID().toString(),
                "book" to offer.book, "source" to "watchlist")
            AnalyticsService.track("Sportsbook Open Tapped", details + mapOf(
                "requested_legs" to offer.total, "matched_legs" to offer.included.size,
                "selection_ids" to org.json.JSONArray(offer.included.map { AnalyticsService.selectionKey(it.id) }),
            ))
            val result = openBetslip(context, url, offer.rows.singleOrNull()?.eventLink)
            AnalyticsService.track("Sportsbook Handoff Result", details + ("result" to result))
        }
    }
    if (priceInfo) AlertDialog(
        onDismissRequest = { priceInfo = false }, title = { Text("Price pending") },
        text = { Text("The sportsbook hasn’t published a price yet. Please check back closer to game time.") },
        confirmButton = { TextButton({ priceInfo = false }) { Text("OK") } },
    )
    if (review) ReviewDialog(offer, saved, { review = false }) { review = false; launch() }

    val snackbar = remember(store) { SnackbarHostState() }
    LaunchedEffect(store.undo) {
        if (store.undo != null) {
            val result = snackbar.showSnackbar("Removed from Watchlist", "Undo", duration = SnackbarDuration.Short)
            store.finishRemoval(result == SnackbarResult.ActionPerformed)
        }
    }
    fun shareText() = estimate.share(store.wager, offer.priceSource, offer.lineChanges)

    Column(modifier.fillMaxWidth()) {
        Row(Modifier.padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("Watchlist", Modifier.weight(1f).semantics { heading() }, color = AppColors.appTextPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            if (upcoming.isNotEmpty()) IconButton(onClick = {
                val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, shareText())
                context.startActivity(Intent.createChooser(intent, "Share Watchlist"))
            }) { Icon(Icons.Filled.Share, "Share Watchlist", tint = AppColors.appTextPrimary) }
            if (store.saved.isNotEmpty()) Box {
                var open by remember { mutableStateOf(false) }
                IconButton(onClick = { open = true }) { Icon(Icons.Filled.MoreVert, "Watchlist options", tint = AppColors.appTextPrimary) }
                DropdownMenu(open, { open = false }) {
                    DropdownMenuItem({ Text("Copy list") }, {
                        open = false
                        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Watchlist", shareText()))
                    }, enabled = upcoming.isNotEmpty(), leadingIcon = { Icon(Icons.Filled.ContentCopy, null) })
                    DropdownMenuItem({ Text("Remove all", color = AppColors.appLoss) }, { open = false; store.remove(store.saved) },
                        leadingIcon = { Icon(Icons.Filled.Delete, null, tint = AppColors.appLoss) })
                }
            }
            TextButton(onClick = onDone) { Text("Done", color = AppColors.appPrimary, fontWeight = FontWeight.SemiBold) }
        }
        if (store.saved.isEmpty()) Column(
            Modifier.weight(1f).fillMaxWidth().padding(24.dp), Arrangement.spacedBy(8.dp, Alignment.CenterVertically), Alignment.CenterHorizontally,
        ) {
            Icon(Icons.Filled.Bolt, null, Modifier.size(44.dp), tint = AppColors.appTextSecondary)
            Text("No saved picks", color = AppColors.appTextPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Text("Swipe left on any pick to save it here.", color = AppColors.appTextSecondary, textAlign = TextAlign.Center)
        } else LazyColumn(Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(16.dp)) {
            if (upcoming.isNotEmpty()) item(key = "pregame") {
                val pending = upcoming.count(offer::pricePending)
                SectionHead("${estimate.ids.size} selected") {
                    if (pending == 0) HeadText("Pregame")
                    else Row(
                        Modifier.heightIn(min = 44.dp).clickable(onClickLabel = "Explain") { priceInfo = true },
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        HeadText(if (pending == 1) "1 price pending" else "$pending prices pending", AppColors.appAccentAmber)
                        Icon(Icons.Filled.Info, null, Modifier.size(16.dp), tint = AppColors.appAccentAmber)
                    }
                }
            }
            itemsIndexed(upcoming, key = { _, it -> it.id }) { index, pick ->
                val checked = pick.id in estimate.ids
                val selectable = pick.id in estimate.selectable
                val rival = if (checked) null else upcoming.firstOrNull { it.selectionGroup == pick.selectionGroup && it.id in estimate.ids }
                CardRow(index, upcoming.size, { store.remove(listOf(pick)) }) {
                    SavedRow(
                        pick, now, onOpenProp, checked, selectable, note = note(pick, rival, selectable),
                        offer = offer.takeUnless { loading },
                    ) { store.choose(pick, !checked) }
                }
            }
            if (upcoming.any { it.sameGame == null }) {
                item(key = "estimate-head") {
                    val count = estimate.ids.size
                    SectionHead("$count ${if (count == 1) "pick" else "picks"}", Modifier.padding(top = 16.dp)) {
                        HeadText(if (estimate.odds == null && count > 0) "Betslip" else "Estimate")
                    }
                }
                item(key = "estimate") {
                    Estimate(store, estimate, upcoming, coverage, loading, now, onChoose = {
                        AnalyticsService.track("Sportsbook Selected", mapOf("book" to it, "source" to "watchlist"))
                        chosen = it
                    }, onRetry = { retry++ }) {
                        val moved = offer.included.any { pick -> offer.lineChanges[pick.id] != null || offer.priced(pick).price != pick.price }
                        // A price or line that moved since the save gets one look before the book opens.
                        if (offer.partial || moved) review = true else launch()
                    }
                }
            }
            if (started.isNotEmpty()) {
                item(key = "started-head") {
                    // A ticket with no posted start may or may not be under way today.
                    val unknown = started.any { it.sameGame != null && it.start == null && it.date == HomeFeedFormat.dateKey(now) }
                    Row(Modifier.padding(start = 12.dp, top = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.weight(1f)) { HeadText(if (unknown) "Started or time unknown" else "Started or finished") }
                        TextButton(onClick = { store.remove(started) }) { Text("Clear", color = AppColors.appPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
                    }
                }
                itemsIndexed(started, key = { _, it -> it.id }) { index, pick ->
                    CardRow(index, started.size, { store.remove(listOf(pick)) }) { SavedRow(pick, now, onOpenProp, result = pick.outcome(finals[pick.game])) }
                }
            }
        }
        SnackbarHost(snackbar)
    }
}

private fun note(pick: SavedPick, rival: SavedPick?, selectable: Boolean): String? {
    val saved = pick.original
    return when {
        pick.sameGame != null -> null
        pick.side == "undecided" -> "No side picked, so it isn’t counted"
        !selectable -> "Price pending · Not counted"
        rival != null -> "Tap to replace ${rival.title}"
        pick.price == null -> "Check another sportsbook for odds"
        saved != null && saved != pick.price -> "Was ${HomeFeedFormat.price(saved)} when saved"
        else -> null
    }
}

@Composable
private fun HeadText(text: String, color: Color = AppColors.appTextSecondary) =
    Text(text, color = color, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)

@Composable
private fun SectionHead(trailing: String, modifier: Modifier = Modifier, title: @Composable () -> Unit) {
    Row(modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) { title() }
        Text(trailing, color = AppColors.appTextSecondary, fontSize = 12.sp)
    }
}

@Composable
private fun ReviewDialog(offer: WatchlistCoverage.Offer, saved: List<SavedPick>, onCancel: () -> Unit, onOpen: () -> Unit) {
    val book = BetslipLinks.title(offer.book)
    val moved = offer.included.mapNotNull { pick ->
        val price = offer.priced(pick).price
        val line = offer.lineChanges[pick.id]
        if (line == null && price == pick.price) null
        else "• ${pick.title} is now ${listOfNotNull(line, price?.let(HomeFeedFormat::price)).joinToString(" at ")}"
    }
    AlertDialog(
        onDismissRequest = onCancel,
        title = { Text(if (offer.partial) "Open fewer picks?" else "Review changes") },
        text = {
            Text(listOfNotNull(
                if (offer.partial) "Only ${offer.included.size} of ${offer.total} picks will open. You selected ${offer.total}.\n\nLeft out\n" +
                    offer.omitted.joinToString("\n") { "• ${it.title} · ${it.matchup}" } else null,
                if (moved.isNotEmpty()) "Changed since you saved\n" + moved.joinToString("\n") else null,
            ).joinToString("\n\n"))
        },
        confirmButton = { TextButton(onOpen) { Text("Open ${offer.included.size} at $book") } },
        dismissButton = { TextButton(onCancel) { Text("Cancel") } },
    )
}

// Rows

@Composable
private fun CardRow(index: Int, count: Int, onRemove: () -> Unit, content: @Composable () -> Unit) {
    Box(Modifier.clip(rowShape(index, count))) {
        SwipeAction(true, onRemove, content = content)
        if (index < count - 1) HorizontalDivider(Modifier.align(Alignment.BottomCenter).padding(start = 101.dp, end = 12.dp), color = AppColors.appBorder.copy(alpha = .5f))
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SavedRow(
    pick: SavedPick,
    now: Instant,
    onOpenProp: (PlayerPropRoute) -> Unit,
    checked: Boolean = false,
    selectable: Boolean = false,
    note: String? = null,
    offer: WatchlistCoverage.Offer? = null,
    result: Outcome? = null,
    toggle: (() -> Unit)? = null,
) {
    pick.sameGame?.let { return TicketRow(pick, it, now, result) }
    val prop = remember(pick) { PlayerPropRoute.of(pick) }
    val haptic = LocalHapticFeedback.current
    val select = { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove); toggle?.invoke(); Unit }
    val action = when {
        prop != null -> Modifier.clickable(onClickLabel = "Open player prop") { onOpenProp(prop) }
        toggle != null -> Modifier.clickable(enabled = selectable, onClickLabel = if (checked) "Deselect pick" else "Select pick", onClick = select)
        else -> Modifier
    }
    Row(
        Modifier.fillMaxWidth().background(AppColors.appSurfaceElevated).then(action)
            .semantics(mergeDescendants = prop == null) { if (toggle != null) selected = checked }
            .testTag("watchlist.pick.${pick.id}").padding(horizontal = 12.dp, vertical = 12.dp).alpha(if (toggle == null || selectable) 1f else .6f),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (toggle != null) {
            val tap = if (prop == null) Modifier else Modifier.clip(CircleShape).clickable(enabled = selectable, onClick = select)
            Icon(
                if (checked) Icons.Filled.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                if (prop == null) null else if (checked) "Deselect pick" else "Select pick",
                tap.heightIn(min = if (prop == null) 24.dp else 44.dp).width(24.dp),
                tint = if (checked) AppColors.appPrimary else AppColors.appTextMuted,
            )
        }
        SavedTeams(pick)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(3.dp), itemVerticalAlignment = Alignment.CenterVertically) {
                Text(pick.title, fontSize = 16.sp, lineHeight = 21.sp, fontWeight = FontWeight.SemiBold,
                    color = AppColors.appTextPrimary.copy(alpha = if (result == null) 1f else .74f))
                val line = offer?.lineChanges?.get(pick.id)
                if (offer != null && line != null) CurrentLine(line, offer.book)
            }
            Text("${pick.matchup} · ${pick.sport} · ${startLabel(pick, now)}", fontSize = 12.sp, lineHeight = 16.sp, color = AppColors.appTextSecondary)
            offer?.issues?.get(pick.id)?.let {
                Text(it.message, Modifier.background(AppColors.appAccentAmber.copy(alpha = .13f), RoundedCornerShape(9.dp)).padding(horizontal = 7.dp, vertical = 3.dp),
                    fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = AppColors.appAccentAmber)
            }
            val warning = if (pick.price != null && offer?.pricePending(pick) == true) "Price pending · Using saved odds" else note
            warning?.let { Text(it, fontSize = 12.sp, lineHeight = 16.sp, color = AppColors.appAccentAmber) }
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            result?.let { ResultBadge(it) }
            if (pick.price != null || result == null) Text(
                pick.price?.let(HomeFeedFormat::price) ?: "—", style = Digits,
                color = if (result == null) AppColors.appTextPrimary else AppColors.appTextSecondary,
                fontSize = if (result == null) 16.sp else 12.sp, fontWeight = FontWeight.Medium,
            )
        }
    }
}

private fun startLabel(pick: SavedPick, now: Instant): String = pick.start?.let { HomeFeedFormat.timeLabel(Instant.ofEpochMilli(it), now) }
    ?: (HomeFeedFormat.dayLabel(pick.date, now) + if (pick.sameGame != null) " · Time TBD" else "")

@Composable
private fun CurrentLine(line: String, book: String) {
    val spoken = "${BetslipLinks.title(book)} will open at $line"
    Row(
        Modifier.background(AppColors.appAccentBlue.copy(alpha = .14f), RoundedCornerShape(8.dp)).padding(start = 4.dp, end = 8.dp, top = 3.dp, bottom = 3.dp)
            .clearAndSetSemantics { contentDescription = spoken },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        SportsbookLogoView(book, null, SportsbookLogoStyle.COMPACT)
        Text("Now $line", color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, style = Digits)
    }
}

@Composable
private fun ResultBadge(result: Outcome) {
    val color = when (result) {
        Outcome.Won -> AppColors.appPrimary
        Outcome.Lost -> AppColors.appLoss
        else -> AppColors.appTextSecondary
    }
    Text(result.name, Modifier.background(color.copy(alpha = .12f), CircleShape).padding(horizontal = 9.dp, vertical = 5.dp),
        color = color, fontSize = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1)
}

/** Away badge above, home badge below and to the right, as on every pick row. */
@Composable
private fun SavedTeams(pick: SavedPick) {
    val away = pick.away
    val home = pick.home
    Box(Modifier.size(width = 35.dp, height = 43.dp).clearAndSetSemantics {}) {
        if (away == null || home == null) Icon(Icons.Filled.Bolt, null, Modifier.align(Alignment.Center), tint = AppColors.appTextSecondary)
        else for ((team, place) in listOf(away to Modifier, home to Modifier.offset(x = 9.dp, y = 17.dp))) {
            val sport = pick.game.substringBefore('|')
            Box(place.background(AppColors.appSurfaceElevated, CircleShape).padding(1.dp)) {
                GameCardTeamAvatar(sport, team.name, 25.dp,
                    colors = if (sport == "nfl") NFLTeamColors.colorPair(team.name) else defaultColors(sport, team.name), logoURL = team.logo ?: resolveLogo(sport, team.name), showsTeamRing = false)
            }
        }
    }
}

@Composable
private fun TicketRow(pick: SavedPick, ticket: SameGameTicket, now: Instant, result: Outcome?) {
    val title = AppColors.appTextPrimary.copy(alpha = if (result == null) 1f else .74f)
    Column(
        Modifier.fillMaxWidth().background(AppColors.appSurfaceElevated)
            .padding(horizontal = 12.dp, vertical = 14.dp).semantics(mergeDescendants = true) {},
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            SavedTeams(pick)
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(pick.title, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = title)
                Text("${pick.matchup} · ${pick.sport} · ${startLabel(pick, now)}", fontSize = 12.sp, color = AppColors.appTextSecondary)
            }
        }
        result?.let { ResultBadge(it) }
        ticket.legs.forEach { leg ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(leg.title, Modifier.weight(1f), color = title, fontSize = 15.sp)
                Text(HomeFeedFormat.price(leg.odds), color = AppColors.appTextPrimary, fontSize = 15.sp, style = Digits)
            }
        }
        if (result == null) Text(
            "Saved leg prices${ticket.book?.let { " at $it" }.orEmpty()}. No combined quote, so this ticket stays out of the estimate.",
            fontSize = 12.sp, lineHeight = 16.sp, color = AppColors.appTextSecondary,
        )
    }
}

// Estimate

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Estimate(
    store: WatchlistStore, estimate: WatchlistEstimate, picks: List<SavedPick>, coverage: WatchlistCoverage,
    loading: Boolean, now: Instant, onChoose: (String) -> Unit, onRetry: () -> Unit, onLaunch: () -> Unit,
) {
    val count = estimate.ids.size
    val odds = estimate.odds
    val profit = estimate.profit(store.wager)
    Column(
        Modifier.fillMaxWidth().clip(CardShape).background(AppColors.appSurfaceElevated).padding(16.dp).animateContentSize(),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (count == 0) {
            Text("No picks counted", color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            Text("Tap a pick with a price to add it.", color = AppColors.appTextSecondary)
            return@Column
        }
        if (odds != null && profit != null) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Column(Modifier.weight(1f)) {
                    Text(if (count == 1) "If it wins" else if (count == 2) "If both win" else "If all $count win", color = AppColors.appTextSecondary, fontSize = 12.sp)
                    Text("${WatchlistEstimate.money(store.wager.toDouble())} to win ${WatchlistEstimate.money(profit)}",
                        color = AppColors.appTextPrimary, fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold, style = Digits)
                }
                Column(horizontalAlignment = Alignment.End) {
                    Text(if (count == 1) "Odds" else "Est. combined odds", color = AppColors.appTextSecondary, fontSize = 12.sp)
                    Text(HomeFeedFormat.price(odds), color = AppColors.appPrimary, fontSize = 28.sp, fontWeight = FontWeight.Bold, style = Digits)
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text("Wager", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                Text("${estimate.chance} implied chance", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
            }
            val stops = WatchlistEstimate.stops
            PillSlider(
                stops.indexOf(store.wager).toFloat(), { store.stake(stops[it.roundToInt()]) }, 0f..stops.lastIndex.toFloat(),
                Modifier.semantics {
                    contentDescription = "Wager"
                    stateDescription = WatchlistEstimate.money(store.wager.toDouble())
                },
            )
        } else {
            Text(if (estimate.sameGame) "Same-game parlay" else "Price at sportsbook", color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            Text("The sportsbook confirms which picks can be combined and sets the final odds.", color = AppColors.appTextSecondary, fontSize = 15.sp, lineHeight = 20.sp)
        }
        BookBar(coverage, loading, onChoose, onRetry, onLaunch)
        if (odds != null) {
            val source = coverage.selected.priceSource
            Text(listOfNotNull(
                ageNote(picks.filter { it.id in estimate.ids }, now),
                "Estimate for $count selected ${if (count == 1) "pick" else "picks"} at $source. Check final odds at the sportsbook. WagerProof doesn’t place bets.",
            ).joinToString(" "), color = AppColors.appTextSecondary, fontSize = 11.sp, lineHeight = 15.sp)
        }
    }
}

/** Only counted prices matter, and the oldest one decides. */
private fun ageNote(counted: List<SavedPick>, now: Instant): String? {
    val oldest = counted.mapNotNull { it.quotedAt }.minOrNull()?.let(Instant::ofEpochMilli)
        ?.takeIf { it.isBefore(now.minusSeconds(1800)) } ?: return null
    return "${if (counted.size == 1) "Price from" else "Oldest price from"} ${HomeFeedFormat.timeLabel(oldest, now)}."
}

private class BookTheme(val tint: Color, val base: Color, val ink: Color, val accent: Color)

private fun theme(book: String) = when (book) {
    "fanduel" -> BookTheme(Color(0xFF12376C), Color(0xFF0C1C34), Color(0xFF75BDFF), Color(0xFF118FFF))
    "williamhill_us" -> BookTheme(Color(0xFF22403C), Color(0xFF102321), Color(0xFFEFCF83), Color(0xFFE6B454))
    "fanatics" -> BookTheme(Color(0xFF522027), Color(0xFF270F18), Color(0xFFFF9398), Color(0xFFFF3F50))
    else -> BookTheme(Color(0xFF153A2A), Color(0xFF0D1E18), Color(0xFF6DE79E), Color(0xFFFF872E))
}

private fun Modifier.bookSurface(theme: BookTheme): Modifier {
    val shape = RoundedCornerShape(15.dp)
    return clip(shape).background(Brush.horizontalGradient(listOf(theme.tint, theme.base))).drawWithContent {
        var x = size.width * .4f
        while (x <= size.width) {
            drawLine(theme.ink.copy(alpha = .1f), Offset(x, size.height), Offset(x + size.height / 2, 0f), 1.dp.toPx())
            x += 8.dp.toPx()
        }
        drawContent()
        drawRoundRect(theme.accent, Offset(17.dp.toPx(), 0f), Size(46.dp.toPx(), 2.dp.toPx()), CornerRadius(1.dp.toPx()))
    }.border(1.dp, theme.ink.copy(alpha = .35f), shape)
}

@Composable
private fun BookLogo(book: String) {
    if (book != "fanatics") return SportsbookLogoView(book, null, SportsbookLogoStyle.REGULAR, Modifier.clip(RoundedCornerShape(8.dp)))
    // The art is white on black. Screening it onto the brand red drops the black box.
    Box(Modifier.size(30.dp).clip(RoundedCornerShape(8.dp)).graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        .background(Color(0xFFE42438)).padding(3.dp)) {
        SportsbookLogoView(book, null, SportsbookLogoStyle.REGULAR, Modifier.drawWithContent {
            drawIntoCanvas { canvas ->
                canvas.saveLayer(Rect(Offset.Zero, size), Paint().apply { blendMode = BlendMode.Screen })
                drawContent()
                canvas.restore()
            }
        })
    }
}

private fun availability(offer: WatchlistCoverage.Offer, loading: Boolean): String {
    val count = offer.included.size
    return when {
        loading -> "Checking availability…"
        offer.partial -> "$count of ${offer.total} picks will open"
        offer.included.distinctBy { it.game }.size < count -> "Review $count picks at the sportsbook"
        offer.total == 1 && optionDetail(offer.rows) != null -> "1 of 1 available · ${optionDetail(offer.rows)}"
        else -> "$count of ${offer.total} ${if (offer.total == 1) "pick" else "picks"} available"
    }
}

@Composable
private fun BookBar(coverage: WatchlistCoverage, loading: Boolean, onChoose: (String) -> Unit, onRetry: () -> Unit, onLaunch: () -> Unit) {
    val offer = coverage.selected
    val name = BetslipLinks.title(offer.book)
    val ready = !loading && offer.url != null
    val style = theme(offer.book)
    val haptic = LocalHapticFeedback.current
    var open by remember { mutableStateOf(false) }
    val turn by animateFloatAsState(if (open) 180f else 0f, label = "books")
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min).bookSurface(style), verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier.weight(1f).heightIn(min = 62.dp).testTag("watchlist.betslip").clickable(enabled = ready, role = Role.Button, onClick = onLaunch).padding(12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            BookLogo(offer.book)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(if (loading || ready) "Open in $name" else "$name unavailable", color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                Text(availability(offer, loading), color = style.ink, fontSize = 12.sp, fontWeight = FontWeight.Medium)
            }
            if (loading) CircularProgressIndicator(Modifier.size(20.dp), color = Color.White, strokeWidth = 2.dp)
            else if (ready) Icon(Icons.Filled.ArrowOutward, null, Modifier.size(18.dp), tint = style.ink)
        }
        if (!loading) {
            Box(Modifier.fillMaxHeight().padding(vertical = 12.dp).width(1.dp).background(style.ink.copy(alpha = .28f)))
            Box(
                Modifier.fillMaxHeight().width(48.dp).clickable(role = Role.Button) {
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    open = !open
                    if (open) AnalyticsService.track("Sportsbook Options Viewed", mapOf(
                        "source" to "watchlist", "available_books" to coverage.offers.count { it.url != null }))
                }.semantics { stateDescription = name },
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Filled.KeyboardArrowDown, if (open) "Hide sportsbooks" else "Change sportsbook", Modifier.rotate(turn), tint = style.ink) }
        }
    }
    if (!loading && open) coverage.offers.forEach { option ->
        val look = theme(option.book)
        val on = option.book == offer.book
        Row(
            Modifier.fillMaxWidth().alpha(if (option.url == null) .65f else 1f).bookSurface(look)
                .clickable(enabled = option.url != null, role = Role.Button) { onChoose(option.book); open = false }
                .semantics { selected = on }.padding(horizontal = 12.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            BookLogo(option.book)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(BetslipLinks.title(option.book), color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                Text(availability(option, false), color = look.ink, fontSize = 12.sp)
            }
            if (on) Icon(Icons.Filled.Check, null, tint = look.ink)
        }
    }
    if (!loading && offer.issues.containsValue(LinkIssue.FAILED)) TextButton(onRetry, contentPadding = PaddingValues(0.dp)) {
        Text("Retry loading links", color = AppColors.appPrimary, fontWeight = FontWeight.SemiBold)
    }
}

private fun optionDetail(rows: List<BetslipLinkRow>): String? {
    val row = rows.singleOrNull() ?: return null
    val point = row.point?.takeIf { !row.market.startsWith("h2h") }?.let {
        val number = HomeFeedFormat.number(it)
        if (row.market.startsWith("spreads")) (if (it > 0) "+" else "") + number else "${if (row.selection == "under") "U" else "O"} $number"
    }
    return listOfNotNull(point, row.price?.let(HomeFeedFormat::price)).joinToString(" ").takeIf { it.isNotEmpty() }
}
