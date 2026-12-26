package com.wagerproof.app.features.watchlist

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.widget.Toast
import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.homefeed.*
import kotlinx.coroutines.delay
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
    if (legs.isEmpty() && onDelete == null) content() else SaveSwipe(legs, content, onDelete)
}

@Composable
private fun SaveSwipe(legs: List<SavedPick>, content: @Composable () -> Unit, onDelete: (() -> Unit)? = null) {
    val store = watchlist()
    val saved = store.contains(legs)
    val context = LocalContext.current
    SwipeAction(saved, {
        if (legs.none { it.upcoming(Instant.now()) }) {
            Toast.makeText(context, "This game has started", Toast.LENGTH_SHORT).show()
        } else {
            store.toggle(legs)
            Toast.makeText(context, if (saved) "Removed from Watchlist" else "Saved to Watchlist", Toast.LENGTH_SHORT).show()
        }
    }, onDelete = onDelete, allowSave = legs.isNotEmpty(), content = content)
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
internal fun WatchlistHost() {
    val graph = appGraph()
    val store = watchlist()
    if (store.saved.isNotEmpty()) {
        val feed = graph.homeFeed
        LaunchedEffect(store, feed.picks, feed.visible, feed.otherProps, graph.games.lastFetched, store.presented) {
            store.sync(graph)
        }
    }
    if (!store.presented) return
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
                        pick.side == "undecided" -> "No side selected"
                        pick.price == null -> "No price available"
                        !checked && grouped.any { it.game == pick.game && it.id in estimate.ids } -> "Same game · choose one"
                        pick.original != null && pick.original != pick.price -> "Saved at ${HomeFeedFormat.price(requireNotNull(pick.original))}"
                        else -> null
                    }
                    SwipeAction(true, { store.remove(listOf(pick)) }) {
                        SavedRow(pick, checked, note) { store.choose(pick, !checked) }
                    }
                }
                if (started.isNotEmpty()) {
                    item {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("Started", Modifier.weight(1f), fontWeight = FontWeight.Bold)
                            TextButton(onClick = { store.remove(started) }) { Text("Clear started", color = AppColors.appPrimary) }
                        }
                    }
                    items(started, key = { it.id }) { p ->
                        SwipeAction(true, { store.remove(listOf(p)) }) { SavedRow(p, false, null, null) }
                    }
                }
            }
            SnackbarHost(snackbar)
            if (upcoming.isNotEmpty()) EstimatePanel(store, estimate)
        }
    }
}

@Composable
private fun SavedRow(pick: SavedPick, checked: Boolean, note: String?, toggle: (() -> Unit)?) {
    Row(Modifier.fillMaxWidth().padding(bottom = 3.dp).clip(RoundedCornerShape(14.dp))
        .background(AppColors.appSurfaceElevated)
        .clickable(enabled = toggle != null && pick.eligible) { toggle?.invoke() }
        .padding(horizontal = 12.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        if (toggle != null) {
            Checkbox(checked, null, enabled = pick.eligible, colors = CheckboxDefaults.colors(checkedColor = AppColors.appPrimary))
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
private fun EstimatePanel(store: WatchlistStore, estimate: WatchlistEstimate) {
    val stops = WatchlistEstimate.stops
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
                Text(if (estimate.ids.size == 1) "Odds" else "Combined odds", color = AppColors.appTextSecondary, fontSize = 12.sp)
                Text(HomeFeedFormat.price(odds), fontSize = 26.sp, fontWeight = FontWeight.Bold, color = AppColors.appPrimary)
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
    }
}
