package com.wagerproof.app.features.watchlist

import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import com.wagerproof.app.features.paywall.bolt
import com.wagerproof.core.models.SubscriptionTier
import android.widget.Toast
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.foundation.background
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.services.BetslipLinkRow
import com.wagerproof.core.services.BetslipLinks
import com.wagerproof.core.services.GameFinal
import com.wagerproof.core.services.WatchlistResults
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.homefeed.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import java.time.Instant

@Composable
private fun watchlist(): WatchlistStore {
    val graph = appGraph()
    val owner = if (graph.homeFeed.isFixture) "preview" else
        (graph.auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase() ?: "guest"
    return remember(graph, owner) { graph.watchlist(owner) }
}

@Composable
internal fun WatchlistButton() {
    val store = watchlist()
    val now by clock()
    val count = store.saved.count { it.upcoming(now) }
    val charge = remember(store) { Animatable(1f) }
    val haptic = LocalHapticFeedback.current
    var previous by remember(store) { mutableIntStateOf(count) }
    LaunchedEffect(count) {
        val gained = count > previous
        previous = count
        if (gained && android.animation.ValueAnimator.areAnimatorsEnabled()) {
            charge.snapTo(.72f)
            charge.animateTo(1.32f, tween(120))
            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            charge.animateTo(1f, tween(220))
        } else charge.snapTo(1f)
    }
    val tint = if (count > 0) AppColors.appPrimary else AppColors.appTextPrimary
    Row(Modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(24.dp))
        .semantics(mergeDescendants = true) { contentDescription = "Watchlist" }
        .clickable { store.presented = true }.padding(horizontal = 7.dp), verticalAlignment = Alignment.CenterVertically) {
        WatchlistBolt(count, Modifier.graphicsLayer { scaleX = charge.value; scaleY = charge.value })
        AnimatedContent(count, label = "Saved picks") {
            if (it > 0) Text(it.toString(), color = tint, fontWeight = FontWeight.Bold, fontSize = 13.sp)
        }
    }
}

/** Same art as iOS: one, two, then three or more saved picks step up the bolt. Grey when empty. */
@Composable
internal fun WatchlistBolt(count: Int, modifier: Modifier = Modifier) {
    val stage = count.coerceIn(0, 3)
    val tier = when (stage) { 3 -> SubscriptionTier.PRO; 2 -> SubscriptionTier.PREMIUM; else -> SubscriptionTier.STANDARD }
    val filter = remember(stage) {
        if (stage == 0) ColorFilter.colorMatrix(ColorMatrix().apply { setToSaturation(0f) }) else null
    }
    Image(painterResource(tier.bolt()), null, modifier.size(21.dp, 32.dp), contentScale = ContentScale.Fit,
        alpha = if (stage == 0) .78f else 1f, colorFilter = filter)
}

@Composable
internal fun clock() = produceState(Instant.now()) {
    while (true) { delay(15000); value = Instant.now() }
}

@Composable
internal fun WatchSwipe(pick: HomePick, content: @Composable () -> Unit) {
    val graph = appGraph()
    val priceAt = graph.games.lastFetched[pick.sport]
    SaveSwipe(remember(pick, priceAt) { listOf(SavedPick.from(pick, priceAt)) }, content)
}

@Composable
internal fun WatchSwipe(ticket: AgentBetItem, onDelete: (() -> Unit)? = null, content: @Composable () -> Unit) {
    val feed = appGraph().homeFeed.picks
    val legs = remember(ticket, feed) { SavedPick.from(ticket, feed, Instant.now()) }
    if (legs.isEmpty() && onDelete == null) content() else SaveSwipe(legs, content, onDelete, "agent")
}

@Composable
private fun SaveSwipe(legs: List<SavedPick>, content: @Composable () -> Unit, onDelete: (() -> Unit)? = null, source: String = "feed") {
    val store = watchlist()
    val saved = store.contains(legs)
    var strike by remember { mutableIntStateOf(0) }
    val context = LocalContext.current
    SwipeAction(saved, {
        if (legs.none { it.upcoming(Instant.now()) }) {
            Toast.makeText(context, "This game has started", Toast.LENGTH_SHORT).show()
        } else {
            store.toggle(legs, source)
            if (!saved) strike++
            Toast.makeText(context, if (saved) "Removed from Watchlist" else "Saved to Watchlist", Toast.LENGTH_SHORT).show()
        }
    }, onDelete = onDelete, allowSave = legs.isNotEmpty()) {
        Box {
            content()
            if (strike > 0) key(strike) { SaveStrike(Modifier.matchParentSize()) }
        }
    }
}

/** Local bolt traces the saved row. No full-screen overlay or pointer interception. */
@Composable
internal fun SaveStrike(modifier: Modifier) {
    if (!android.animation.ValueAnimator.areAnimatorsEnabled()) return
    val progress = remember { Animatable(0f) }
    LaunchedEffect(Unit) { progress.animateTo(1f, tween(540)) }
    val tint = AppColors.appPrimary
    if (progress.value < 1f) androidx.compose.foundation.Canvas(modifier) {
        val path = androidx.compose.ui.graphics.Path()
        val end = (progress.value * 3).coerceAtMost(1f)
        path.moveTo(size.width, size.height * .75f)
        for (i in 1..(24 * end).toInt()) {
            val x = size.width * (1 - i / 24f)
            val y = size.height * (.75f - .5f * i / 24 + if (i % 2 == 0) .07f else -.07f)
            path.lineTo(x, y)
        }
        drawPath(path, tint, alpha = (1f-progress.value)*.35f, style = androidx.compose.ui.graphics.drawscope.Stroke(9.dp.toPx()))
        drawPath(path, tint, alpha = 1f-progress.value, style = androidx.compose.ui.graphics.drawscope.Stroke(2.dp.toPx()))
    }
}

/** Saves a pick built at the moment of the tap, and says what happened. */
@Composable
internal fun rememberWatchSaver(onSaved: (() -> Unit)? = null): (SavedPick?) -> Unit {
    val store = watchlist()
    val context = LocalContext.current
    val haptic = LocalHapticFeedback.current
    return remember(store, context, haptic, onSaved) {
        { pick ->
            val result = store.save(pick)
            if (result == SaveResult.SAVED) haptic.performHapticFeedback(HapticFeedbackType.LongPress)
            if (result == SaveResult.SAVED && onSaved != null) onSaved()
            else Toast.makeText(context, result.message, Toast.LENGTH_SHORT).show()
        }
    }
}

/**
 * One tap opens, two taps save. The save is also a named accessibility action.
 * Inert behind a locked feature. [pick] returns null when the bet can't be stated.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun Modifier.watchTap(onOpen: (() -> Unit)?, openLabel: String? = null, pick: () -> SavedPick?): Modifier {
    if (LocalFeatureGatePreview.current) return this
    val pulse = remember { mutableIntStateOf(0) }
    val opacity = remember { Animatable(0f) }
    val announce = LocalContext.current.getSystemService(android.view.accessibility.AccessibilityManager::class.java)
    val show = remember { { pulse.intValue += 1 } }
    // Keep native announcements for TalkBack and for unsuccessful saves.
    val save = rememberWatchSaver(if (announce?.isTouchExplorationEnabled == true) null else show)
    val currentPick by rememberUpdatedState(pick)
    val measurer = rememberTextMeasurer(cacheSize = 1)
    if (pulse.intValue != 0) LaunchedEffect(pulse.intValue) {
        opacity.snapTo(1f)
        delay(850)
        opacity.animateTo(0f, tween(340))
    }
    val target = if (onOpen != null) {
        combinedClickable(role = Role.Button, onClickLabel = openLabel, onDoubleClick = { save(currentPick()) }, onClick = onOpen)
    } else {
        pointerInput(save) { detectTapGestures(onDoubleTap = { save(currentPick()) }) }
    }
    return target.semantics {
        customActions = listOf(CustomAccessibilityAction("Save to Watchlist") { save(currentPick()); true })
    }.drawWithContent {
        drawContent()
        val alpha = opacity.value
        if (alpha <= 0f) return@drawWithContent
        val layout = measurer.measure(SaveResult.SAVED.message, TextStyle(fontWeight = FontWeight.Bold, fontSize = 13.sp))
        val width = layout.size.width + 24.dp.toPx()
        val height = layout.size.height + 14.dp.toPx()
        if (width > size.width || height > size.height) {
            // Narrow price tiles can only fit the short confirmation.
            val short = measurer.measure("Saved", TextStyle(fontWeight = FontWeight.Bold, fontSize = 13.sp))
            drawRoundRect(Color(0xFF113D29), cornerRadius = CornerRadius(12.dp.toPx()), alpha = alpha)
            drawText(short, Color.White, Offset(center.x - short.size.width / 2f, center.y - short.size.height / 2f), alpha)
        } else {
            drawRoundRect(Color(0xFF113D29), Offset(center.x - width / 2, center.y - height / 2),
                Size(width, height), CornerRadius(height / 2), alpha = alpha)
            drawText(layout, Color.White, Offset(center.x - layout.size.width / 2f, center.y - layout.size.height / 2f), alpha)
        }
    }
}

@Composable
internal fun SaveSelectionsButton(picks: List<SavedPick?>) {
    if (LocalFeatureGatePreview.current || picks.isEmpty()) return
    val store = watchlist()
    val context = LocalContext.current
    val haptics = LocalHapticFeedback.current
    val legs = picks.filterNotNull()
    val complete = legs.size == picks.size && legs.distinctBy { it.id }.size == legs.size
    val saved = complete && store.contains(legs)
    Button({
        val result = store.saveAll(legs)
        if (result == SaveResult.SAVED) haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        Toast.makeText(context, result.message, Toast.LENGTH_SHORT).show()
    }, enabled = complete && !saved, modifier = Modifier.fillMaxWidth()) {
        Text(when {
            saved -> "Added to Watchlist"
            !complete -> "Some selections unavailable"
            legs.size > 1 -> "Add all to Watchlist"
            else -> "Save to Watchlist"
        })
    }
}

@Composable
internal fun SaveTicketButton(pick: () -> SavedPick?) {
    if (LocalFeatureGatePreview.current) return
    val save = rememberWatchSaver()
    Column(Modifier.fillMaxWidth()) {
        Button(onClick = { save(pick()) }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
            colors = ButtonDefaults.buttonColors(containerColor = AppColors.appPrimary, contentColor = Color.Black)) {
            Icon(Icons.Filled.Bolt, null)
            Text("Save to Watchlist", Modifier.padding(start = 8.dp), fontWeight = FontWeight.SemiBold)
        }
        Text("Saved as one ticket with each leg’s own price. Your sportsbook sets the combined price.",
            Modifier.padding(top = 6.dp), fontSize = 12.sp, color = AppColors.appTextSecondary)
    }
}

/** Material owns gesture arbitration, velocity and cancellation. A successful save leaves the row in place. */
@Composable
internal fun SwipeAction(remove: Boolean, action: () -> Unit, onDelete: (() -> Unit)? = null, allowSave: Boolean = true, content: @Composable () -> Unit) {
    val state = rememberSwipeToDismissBoxState()
    val haptic = LocalHapticFeedback.current
    val label = if (remove) "Remove from Watchlist" else "Save to Watchlist"
    SwipeToDismissBox(
        state = state,
        enableDismissFromStartToEnd = onDelete != null || allowSave,
        enableDismissFromEndToStart = allowSave,
        modifier = Modifier.semantics {
            customActions = buildList {
                if (allowSave) add(CustomAccessibilityAction(label) { action(); true })
                if (onDelete != null) add(CustomAccessibilityAction("Delete pick") { onDelete(); true })
            }
        },
        backgroundContent = {
            if (state.dismissDirection == SwipeToDismissBoxValue.StartToEnd && onDelete != null) {
                Row(Modifier.fillMaxSize().background(AppColors.appLoss).padding(horizontal = 16.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.Delete, null)
                    Text("Delete", fontWeight = FontWeight.Bold)
                }
            } else if (state.dismissDirection != SwipeToDismissBoxValue.Settled && allowSave) {
                Row(Modifier.fillMaxSize().background(if (remove) AppColors.appLoss else AppColors.appAccentBlue)
                    .padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = if (state.dismissDirection == SwipeToDismissBoxValue.StartToEnd) Arrangement.Start else Arrangement.End) {
                    Icon(if (remove) Icons.Filled.BookmarkRemove else Icons.Filled.Bolt, null, tint = AppColors.appTextPrimary)
                    Text(if (remove) "Remove" else "Save", color = AppColors.appTextPrimary, fontWeight = FontWeight.Bold)
                }
            }
        },
    ) { Box(Modifier.fillMaxWidth().background(AppColors.appSurface)) { content() } }
    LaunchedEffect(state.settledValue) {
        val perform = when (state.settledValue) {
            SwipeToDismissBoxValue.EndToStart -> action.takeIf { allowSave }
            SwipeToDismissBoxValue.StartToEnd -> onDelete ?: action.takeIf { allowSave }
            else -> return@LaunchedEffect
        }
        state.snapTo(SwipeToDismissBoxValue.Settled)
        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
        perform?.invoke()
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun WatchlistHost(hidden: Boolean = false, onOpenProp: (PlayerPropRoute) -> Unit) {
    val graph = appGraph()
    val store = watchlist()
    if (store.saved.isNotEmpty()) {
        val feed = graph.homeFeed
        LaunchedEffect(store, feed.picks, feed.visible, feed.otherProps, graph.games.lastFetched, store.presented) {
            store.sync(graph)
        }
    }
    // A props link replaces whatever is open, including this sheet.
    LaunchedEffect(store) {
        snapshotFlow { graph.homeFeed.openedLinks }.drop(1).collect { store.presented = false }
    }
    if (!store.presented || hidden) return
    val now by clock()
    val started = store.saved.filterNot { it.upcoming(now) }

    var finals by remember(store) { mutableStateOf<Map<String, GameFinal>>(emptyMap()) }
    LaunchedEffect(store, started.map { it.id }) {
        if (graph.homeFeed.isFixture) return@LaunchedEffect
        val groups = started.groupBy { it.game }
        while (groups.isNotEmpty()) {
            val missing = groups.filterValues { picks -> picks.any {
                it.outcome(finals[it.game]) in listOf(Outcome.Pending, Outcome.Ungraded)
            } }
            if (missing.isEmpty()) break
            val loaded = WatchlistResults.load(missing.mapValues { (_, picks) ->
                picks.any { it.market == "prop" || it.sameGame?.legs?.any { leg -> leg.playerId != null } == true }
            })
            finals = finals + loaded.filter { (key, value) -> value.stats.isNotEmpty() || finals[key]?.stats.isNullOrEmpty() }
            delay(90_000)
        }
    }
    fun dismiss() { store.presented = false; store.finishRemoval(false) }
    ModalBottomSheet(
        onDismissRequest = ::dismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = AppColors.appSurface, contentColor = AppColors.appTextPrimary,
    ) {
        WatchlistBody(store, finals, onOpenProp, ::dismiss, Modifier.fillMaxHeight(.92f).navigationBarsPadding(),
            refresh = !graph.homeFeed.isFixture)
    }
}

/** Markets worth another look: stale, unpriced, missing, or unable to join a parlay when [combining]. */
internal fun refreshMarkets(picks: List<SavedPick>, rows: List<BetslipLinkRow>, now: Instant, combining: Boolean = false): List<String> =
    picks.mapNotNull { pick ->
        val market = pick.bookMarket() ?: return@mapNotNull null
        val cutoff = now.minusSeconds(if (market == "prop") 3600 else 900)
        val fresh = rows.filter { row ->
            row.updatedAt?.let { runCatching { Instant.parse(it) }.getOrNull() }?.isAfter(cutoff) == true
        }
        if (BetslipLinks.launchBooks.all { book ->
            val row = bookQuote(pick, fresh, book)
            row != null && SavedPick.valid(row.price) != null && (!combining || BetslipLinks.canCombine(row))
        }) null else if (market == "prop") pick.playerMarket?.substringAfter('|') else market
    }.distinct()

internal fun SavedPick.bookMarket(): String? {
    val text = title.lowercase()
    if (sameGame != null || side == "undecided" || "team total" in text ||
        Regex("""\b(f5|1st 5|first 5)\b""").containsMatchIn(text)) return null
    val half = Regex("""\b(1h|h1|1st half|first half)\b""").containsMatchIn(text)
    if (half && (market == "prop" || sport.lowercase() !in listOf("nba", "nfl", "cfb"))) return null
    val prop = playerMarket?.split("|", limit = 2)
    return when (if (half) periodMarket ?: market else market) {
        "prop" -> if (prop?.size == 2) "prop" else return null
        "spread" -> "spreads"
        "moneyline" -> "h2h"
        "total" -> "totals"
        else -> return null
    } + if (half) "_h1" else ""
}

/** The exact line at [book], or its one current line. Never a guess among alternates. */
internal fun bookQuote(pick: SavedPick, rows: List<BetslipLinkRow>, book: String): BetslipLinkRow? {
    val market = pick.bookMarket() ?: return null
    val prop = pick.playerMarket?.split("|", limit = 2)
    val candidates = BetslipLinks.match(
        rows.filter { it.bookmakerKey == book }, market, pick.side, prop?.getOrNull(0), prop?.getOrNull(1),
    ).filter { row -> row.link.startsWith("https://") && BetslipLinks.url(book, listOf(row)) != null }
    return candidates.firstOrNull { it.point == pick.line }
        ?: candidates.singleOrNull()?.takeIf { pick.line != null && it.point?.isFinite() == true }
}
