package com.wagerproof.app.features.watchlist

import com.wagerproof.core.services.AnalyticsService

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.widget.Toast
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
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
import androidx.compose.foundation.border
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.gamecards.SportsbookLogoStyle
import com.wagerproof.app.features.gamecards.SportsbookLogoView
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.core.design.components.liquidGlassCapsule
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.services.BetslipLinkRow
import com.wagerproof.core.services.BetslipLinks
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.SportsbookPreferenceStore
import com.wagerproof.core.stores.homefeed.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import java.time.Instant
import kotlin.math.roundToInt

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
    val tint = if (count > 0) AppColors.appPrimary else AppColors.appTextPrimary
    Row(Modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(24.dp))
        .clickable { store.presented = true }.padding(horizontal = 7.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(if (count > 0) Icons.Filled.Bookmark else Icons.Outlined.BookmarkBorder, "Watchlist", tint = tint)
        AnimatedContent(count, label = "Saved picks") {
            if (it > 0) Text(it.toString(), color = tint, fontWeight = FontWeight.Bold, fontSize = 13.sp)
        }
    }
}

@Composable
private fun clock() = produceState(Instant.now()) {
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
    val context = LocalContext.current
    SwipeAction(saved, {
        if (legs.none { it.upcoming(Instant.now()) }) {
            Toast.makeText(context, "This game has started", Toast.LENGTH_SHORT).show()
        } else {
            store.toggle(legs, source)
            Toast.makeText(context, if (saved) "Removed from Watchlist" else "Saved to Watchlist", Toast.LENGTH_SHORT).show()
        }
    }, onDelete = onDelete, allowSave = legs.isNotEmpty(), content = content)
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
internal fun SaveTicketButton(pick: () -> SavedPick?) {
    if (LocalFeatureGatePreview.current) return
    val save = rememberWatchSaver()
    Column(Modifier.fillMaxWidth()) {
        Button(onClick = { save(pick()) }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
            colors = ButtonDefaults.buttonColors(containerColor = AppColors.appPrimary, contentColor = Color.Black)) {
            Icon(Icons.Filled.BookmarkAdd, null)
            Text("Save to Watchlist", Modifier.padding(start = 8.dp), fontWeight = FontWeight.SemiBold)
        }
        Text("Saved as one ticket with each leg’s own price. Your sportsbook sets the combined price.",
            Modifier.padding(top = 6.dp), fontSize = 12.sp, color = AppColors.appTextSecondary)
    }
}

/** Material owns gesture arbitration, velocity and cancellation. A successful save leaves the row in place. */
@Composable
private fun SwipeAction(remove: Boolean, action: () -> Unit, onDelete: (() -> Unit)? = null, allowSave: Boolean = true, content: @Composable () -> Unit) {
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
                    Icon(if (remove) Icons.Filled.BookmarkRemove else Icons.Filled.BookmarkAdd, null, tint = AppColors.appTextPrimary)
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
    LaunchedEffect(store) { AnalyticsService.track("Watchlist Opened", mapOf("list_size" to store.saved.size)) }
    val context = LocalContext.current
    val now by clock()
    val (upcoming, started) = store.saved.partition { it.upcoming(now) }
    val estimate = remember(upcoming) { WatchlistEstimate(upcoming) }
    val snackbar = remember(store) { SnackbarHostState() }
    fun dismiss() { store.presented = false; store.finishRemoval(false) }
    fun shareText(): String = WatchlistEstimate(store.saved.filter { it.upcoming(Instant.now()) }).share(store.wager)
    LaunchedEffect(store.undo) {
        if (store.undo != null) {
            val result = snackbar.showSnackbar("Removed from Watchlist", "Undo", duration = SnackbarDuration.Short)
            store.finishRemoval(result == SnackbarResult.ActionPerformed)
        }
    }
    ModalBottomSheet(
        onDismissRequest = ::dismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = AppColors.appSurface, contentColor = AppColors.appTextPrimary,
    ) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(.92f).navigationBarsPadding()) {
            Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Watchlist", Modifier.weight(1f), fontSize = 22.sp, fontWeight = FontWeight.Bold)
                if (upcoming.isNotEmpty()) {
                    IconButton(onClick = {
                        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Watchlist", shareText()))
                    }) { Icon(Icons.Filled.ContentCopy, "Copy list") }
                    IconButton(onClick = {
                        val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, shareText())
                        context.startActivity(Intent.createChooser(intent, "Share Watchlist"))
                    }) { Icon(Icons.Filled.Share, "Share Watchlist") }
                }
                IconButton(onClick = ::dismiss) { Icon(Icons.Filled.Close, "Close") }
            }
            LazyColumn(Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(16.dp)) {
                if (upcoming.isEmpty()) item {
                    Column(Modifier.padding(vertical = 28.dp).fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(Icons.Outlined.BookmarkBorder, null, Modifier.size(42.dp), tint = AppColors.appPrimary)
                        Text("Save a pick for later", fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 14.dp))
                        Text("Swipe left on a pick to add it here.", color = AppColors.appTextSecondary)
                    }
                }
                val grouped = upcoming.groupBy { it.game }.values.flatten()
                items(grouped, key = { it.id }) { pick ->
                    val checked = pick.id in estimate.ids
                    val note = when {
                        pick.sameGame != null -> null
                        pick.side == "undecided" -> "No side selected"
                        pick.price == null -> "No price available"
                        !checked && grouped.any { it.selectionGroup == pick.selectionGroup && it.id in estimate.ids } -> "Same market · choose one"
                        pick.original != null && pick.original != pick.price -> "Saved at ${HomeFeedFormat.price(requireNotNull(pick.original))}"
                        else -> null
                    }
                    SwipeAction(true, { store.remove(listOf(pick)) }) {
                        SavedRow(pick, checked, note, onOpenProp) { store.choose(pick, !checked) }
                    }
                }
                if (upcoming.any { it.sameGame == null }) item(key = "estimate") {
                    EstimatePanel(store, estimate, upcoming)
                }
                if (started.isNotEmpty()) {
                    item {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            // A ticket with no posted start may or may not be under way today.
                            val unknown = started.any { it.sameGame != null && it.start == null && it.date == HomeFeedFormat.dateKey(now) }
                            Text(if (unknown) "Started or time unknown" else "Started", Modifier.weight(1f), fontWeight = FontWeight.Bold)
                            TextButton(onClick = { store.remove(started) }) { Text("Clear started", color = AppColors.appPrimary) }
                        }
                    }
                    items(started, key = { it.id }) { p ->
                        SwipeAction(true, { store.remove(listOf(p)) }) { SavedRow(p, false, null, onOpenProp, null) }
                    }
                }
            }
            SnackbarHost(snackbar)
        }
    }
}

@Composable
private fun SavedRow(pick: SavedPick, checked: Boolean, note: String?, onOpenProp: (PlayerPropRoute) -> Unit, toggle: (() -> Unit)?) {
    pick.sameGame?.let { return TicketRow(pick, it) }
    val prop = remember(pick) { PlayerPropRoute.of(pick) }
    Row(Modifier.fillMaxWidth().padding(bottom = 3.dp).clip(RoundedCornerShape(14.dp))
        .background(AppColors.appSurfaceElevated)
        // A prop opens its player page, so only its checkbox counts it.
        .clickable(enabled = prop != null || toggle != null && pick.eligible,
            onClickLabel = if (prop != null) "Open player prop" else null) { if (prop != null) onOpenProp(prop) else toggle?.invoke() }
        .padding(horizontal = 12.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        if (toggle != null) {
            Checkbox(checked, if (prop != null) { _ -> toggle() } else null,
                Modifier.semantics { contentDescription = if (checked) "Exclude from estimate" else "Count in estimate" }, enabled = pick.eligible, colors = CheckboxDefaults.colors(checkedColor = AppColors.appPrimary))
            Spacer(Modifier.width(12.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(pick.title, fontWeight = FontWeight.SemiBold)
            Text("${pick.matchup} · ${pick.sport}", fontSize = 12.sp, color = AppColors.appTextSecondary)
            Text(pick.timeLabel, fontSize = 12.sp, color = AppColors.appTextSecondary)
            note?.let { Text(it, fontSize = 12.sp, color = AppColors.appPending) }
        }
        pick.price?.let { Text(HomeFeedFormat.price(it), fontWeight = FontWeight.SemiBold) }
    }
}

@Composable
private fun TicketRow(pick: SavedPick, ticket: SameGameTicket) {
    Column(Modifier.fillMaxWidth().padding(bottom = 3.dp).clip(RoundedCornerShape(14.dp))
        .background(AppColors.appSurfaceElevated).padding(horizontal = 12.dp, vertical = 14.dp)
        .semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column {
            Text(pick.title, fontWeight = FontWeight.SemiBold)
            Text("${pick.matchup} · ${pick.sport}", fontSize = 12.sp, color = AppColors.appTextSecondary)
            Text(pick.timeLabel, fontSize = 12.sp, color = AppColors.appTextSecondary)
        }
        ticket.legs.forEach { leg ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(leg.title, Modifier.weight(1f), fontSize = 14.sp)
                Text(HomeFeedFormat.price(leg.odds), fontSize = 14.sp, fontWeight = FontWeight.Medium)
            }
        }
        Text("Saved leg prices${ticket.book?.let { " at $it" }.orEmpty()}. No combined quote, so this ticket stays out of the estimate.",
            fontSize = 12.sp, color = AppColors.appTextSecondary)
    }
}

@Composable
internal fun EstimatePanel(
    store: WatchlistStore,
    estimate: WatchlistEstimate,
    upcoming: List<SavedPick>,
    loadLinks: suspend (String, String) -> List<BetslipLinkRow> = BetslipLinks::fetch,
) {
    val stops = WatchlistEstimate.stops
    val counted = upcoming.filter { it.id in estimate.ids }
    var rows by remember { mutableStateOf<Map<String, List<BetslipLinkRow>>>(emptyMap()) }
    var book by remember { mutableStateOf<String?>(null) }
    var booksOpen by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    LaunchedEffect(counted.map { it.game }) {
        loading = true
        rows = emptyMap()
        val loaded = mutableMapOf<String, List<BetslipLinkRow>>()
        for (key in counted.map { it.game }.distinct()) {
            val parts = key.split("|", limit = 2)
            if (parts.size == 2) loaded[key] = loadLinks(parts[0], parts[1])
        }
        rows = loaded
        loading = false
    }
    Column(Modifier.fillMaxWidth().background(AppColors.appSurfaceElevated).padding(20.dp)) {
        val odds = estimate.odds
        if (odds == null) {
            Text("Select a priced pick to see an estimate.", color = AppColors.appTextSecondary)
            return@Column
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(if (estimate.ids.size == 1) "If it wins" else "If all ${estimate.ids.size} win", color = AppColors.appTextSecondary, fontSize = 12.sp)
                Text("${WatchlistEstimate.money(store.wager.toDouble())} to win ${WatchlistEstimate.money(estimate.profit(store.wager))}",
                    fontSize = 19.sp, fontWeight = FontWeight.Bold)
            }
            Column(horizontalAlignment = Alignment.End) {
                Text(if (estimate.ids.size == 1) "Odds" else "Est. combined odds", color = AppColors.appTextSecondary, fontSize = 12.sp)
                Text(if (estimate.ids.size == 1) HomeFeedFormat.price(odds) else "Est. ${HomeFeedFormat.price(odds)}", fontSize = 26.sp, fontWeight = FontWeight.Bold, color = AppColors.appPrimary)
            }
        }
        Row(Modifier.padding(top = 12.dp).fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text("Wager", fontSize = 13.sp)
            Text("${estimate.chance} implied chance", fontSize = 13.sp, color = AppColors.appTextSecondary)
        }
        Slider(stops.indexOf(store.wager).toFloat(), { store.stake(stops[it.roundToInt()]) },
            valueRange = 0f..stops.lastIndex.toFloat(), steps = stops.size - 2,
            colors = SliderDefaults.colors(thumbColor = AppColors.appPrimary, activeTrackColor = AppColors.appPrimary))
        Text("Estimated from saved prices. Check the current lines at your sportsbook.", fontSize = 12.sp, color = AppColors.appTextSecondary)
        if (counted.isNotEmpty()) {
            if (loading) {
                Text("Checking sportsbook lines…", color = AppColors.appTextSecondary)
                return@Column
            }
            val preferred = BetslipLinks.preferred(SportsbookPreferenceStore.selectedKeys)
            val offers = BetslipLinks.launchBooks.associateWith { option -> offer(counted, rows, option) }
            val available = offers.filterValues { it != null }.keys.toList()
            val ready = book?.takeIf { it in available } ?: available.sortedByDescending { it == preferred }
                .maxByOrNull { offers[it]?.matches?.size ?: 0 }
            val active = ready?.let { offers[it] }
            LaunchedEffect(counted.map { it.id }, available) {
                AnalyticsService.track("Sportsbook Coverage", mapOf("source" to "watchlist",
                    "available_books" to available.size, "requested_legs" to counted.size))
            }
            if (ready == null || active == null) {
                Text("No sportsbook links available for these picks.", color = AppColors.appTextSecondary)
            } else {
                val context = LocalContext.current
                val matched = active.matches.values.toList()
                val omitted = counted.filterNot { it.id in active.matches }
                val moved = counted.filter { pick -> active.matches[pick.id]?.point?.let { it != pick.line } == true }
                var review by remember(active, counted) { mutableStateOf(false) }
                fun launch() {
                    if (counted.all { it.upcoming(Instant.now()) }) {
                        val details = mapOf("handoff_id" to java.util.UUID.randomUUID().toString(),
                            "book" to ready, "source" to "watchlist")
                        AnalyticsService.track("Sportsbook Open Tapped", details + mapOf(
                            "requested_legs" to counted.size, "matched_legs" to matched.size,
                            "selection_ids" to org.json.JSONArray(active.matches.keys.map(AnalyticsService::selectionKey)),
                        ))
                        val result = openBetslip(context, active.url, matched.singleOrNull()?.eventLink)
                        AnalyticsService.track("Sportsbook Handoff Result", details + ("result" to result))
                    } else Toast.makeText(context, "A game has started. Review your picks.", Toast.LENGTH_SHORT).show()
                }
                if (omitted.isNotEmpty()) Text("${matched.size} of ${counted.size} picks will open", color = AppColors.appPrimary)
                moved.forEach { pick ->
                    Text("${pick.title} → ${optionDetail(listOf(active.matches.getValue(pick.id)))}", color = AppColors.appTextSecondary)
                }
                if (review) {
                    AlertDialog(onDismissRequest = { review = false },
                        title = { Text("Review ${BetslipLinks.title(ready)} ticket") },
                        text = {
                            LazyColumn(Modifier.heightIn(max = 320.dp)) {
                                items(counted, key = { it.id }) { pick ->
                                    val quote = active.matches[pick.id]
                                    Text(pick.title, fontWeight = FontWeight.Bold)
                                    Text(if (quote == null) "Not included" else "Included · ${BetslipLinks.label(quote)}",
                                        Modifier.padding(bottom = 12.dp))
                                }
                            }
                        },
                        confirmButton = { TextButton({ review = false; launch() }) { Text("Open ${matched.size} of ${counted.size}") } },
                        dismissButton = { TextButton({ review = false }) { Text("Cancel") } })
                }
                Row(
                    Modifier.padding(top = 12.dp).fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Button(
                        onClick = { if (omitted.isNotEmpty() || moved.isNotEmpty()) review = true else launch() },
                        modifier = Modifier.weight(1f).heightIn(min = 48.dp),
                    ) {
                        SportsbookLogoView(ready, null, SportsbookLogoStyle.COMPACT)
                        Spacer(Modifier.width(8.dp))
                        Text(
                            if (omitted.isNotEmpty() || moved.isNotEmpty()) "Review at ${BetslipLinks.title(ready)}" else if (matched.size == 1) "Bet this at ${BetslipLinks.label(matched.first())}" else "Bet ${matched.size} at ${BetslipLinks.title(ready)}",
                            maxLines = 1,
                        )
                    }
                    if (available.size > 1) {
                        WatchlistBookChip(
                            selected = ready,
                            expanded = booksOpen,
                            onToggle = {
                                booksOpen = !booksOpen
                                if (booksOpen) AnalyticsService.track("Sportsbook Options Viewed", mapOf(
                                    "source" to "watchlist", "available_books" to available.size,
                                ))
                            },
                        )
                    }
                }
                if (available.size > 1) {
                    WatchlistBookList(
                        books = available,
                        selected = ready,
                        expanded = booksOpen,
                        detail = { option ->
                            val quotes = offers[option]?.matches?.values.orEmpty()
                            if (counted.size > 1) "${quotes.size} of ${counted.size}" else optionDetail(quotes.toList())
                        },
                        onSelect = { option ->
                            AnalyticsService.track("Sportsbook Selected", mapOf("book" to option, "source" to "watchlist"))
                            book = option
                            booksOpen = false
                        },
                    )
                }
                if (matched.size > 1) {
                    Text("Combined price is an estimate. The sportsbook sets the final price, and same-game legs usually price lower.", fontSize = 12.sp, color = AppColors.appTextSecondary)
                }
            }
        }
    }
}

internal data class BookOffer(val matches: Map<String, BetslipLinkRow>, val url: String)

internal fun offer(picks: List<SavedPick>, rows: Map<String, List<BetslipLinkRow>>, book: String): BookOffer? {
    val matches = linkedMapOf<String, BetslipLinkRow>()
    for (pick in picks) {
        val text = pick.title.lowercase()
        if (pick.sameGame != null || pick.side == "undecided" || "team total" in text ||
            Regex("""\b(f5|1st 5|first 5)\b""").containsMatchIn(text)) continue
        val half = Regex("""\b(1h|h1|1st half|first half)\b""").containsMatchIn(text)
        if (half && (pick.market == "prop" || pick.sport.lowercase() !in listOf("nba", "nfl", "cfb"))) continue
        val prop = pick.playerMarket?.split("|", limit = 2)
        val market = when (if (half) pick.periodMarket ?: pick.market else pick.market) {
            "prop" -> if (prop?.size == 2) "prop" else continue
            "spread" -> "spreads"
            "moneyline" -> "h2h"
            "total" -> "totals"
            else -> continue
        } + if (half) "_h1" else ""
        val candidates = BetslipLinks.match(
            rows[pick.game].orEmpty().filter { it.bookmakerKey == book },
            market, pick.side, prop?.getOrNull(0), prop?.getOrNull(1),
        ).filter { row ->
            row.link.startsWith("https://") && BetslipLinks.url(book, listOf(row)) != null
        }
        val hit = candidates.firstOrNull { it.point == pick.line }
            ?: candidates.singleOrNull()?.takeIf { pick.line != null && it.point?.isFinite() == true }
            ?: continue
        matches[pick.id] = hit
    }
    val url = BetslipLinks.url(book, matches.values.toList()) ?: return null
    return BookOffer(matches, url)
}

private fun optionDetail(rows: List<BetslipLinkRow>?): String? {
    val row = rows?.singleOrNull() ?: return null
    val parts = mutableListOf<String>()
    row.point?.takeIf { row.market != "h2h" }?.let { point ->
        parts += if (row.market.startsWith("spreads")) {
            if (point > 0) "+${trimmed(point)}" else trimmed(point)
        } else "${if (row.selection == "under") "U" else "O"} ${trimmed(point)}"
    }
    row.price?.let { parts += HomeFeedFormat.price(it) }
    return parts.takeIf { it.isNotEmpty() }?.joinToString(" ")
}

private fun trimmed(value: Double): String =
    if (value == value.toInt().toDouble()) value.toInt().toString() else value.toString()

/** Compact glass chip beside the bet button. Tap to reveal the other launch books. */
@Composable
private fun WatchlistBookChip(
    selected: String,
    expanded: Boolean,
    onToggle: () -> Unit,
) {
    val haptic = LocalHapticFeedback.current
    val chevron by animateFloatAsState(if (expanded) 180f else 0f, tween(220), label = "bookChevron")
    Row(
        Modifier
            .heightIn(min = 48.dp)
            .clip(CircleShape)
            .liquidGlassCapsule()
            .clickable {
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                onToggle()
            }
            .padding(horizontal = 10.dp, vertical = 8.dp)
            .semantics { contentDescription = if (expanded) "Hide sportsbooks" else "Change sportsbook" },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        SportsbookLogoView(selected, null, SportsbookLogoStyle.COMPACT)
        Text("▾", color = AppColors.appTextMuted, fontSize = 9.sp, fontWeight = FontWeight.Black, modifier = Modifier.rotate(chevron))
    }
}

@Composable
private fun WatchlistBookList(
    books: List<String>,
    selected: String,
    expanded: Boolean,
    detail: (String) -> String?,
    onSelect: (String) -> Unit,
) {
    val haptic = LocalHapticFeedback.current
    AnimatedVisibility(visible = expanded, enter = fadeIn(tween(180)) + expandVertically(tween(220)), exit = fadeOut(tween(140)) + shrinkVertically(tween(180))) {
        Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            books.forEach { option ->
                val on = option == selected
                Row(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .clip(CircleShape)
                        .liquidGlassCapsule()
                        .then(if (on) Modifier.border(1.dp, AppColors.appPrimary.copy(alpha = 0.55f), CircleShape) else Modifier)
                        .clickable {
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            onSelect(option)
                        }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    SportsbookLogoView(option, null, SportsbookLogoStyle.COMPACT)
                    Text(BetslipLinks.title(option), Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                    detail(option)?.let {
                        Text(it, color = if (on) AppColors.appPrimary else AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
                    }
                    if (on) Icon(Icons.Filled.Check, contentDescription = "Selected", tint = AppColors.appPrimary)
                }
            }
        }
    }
}
