package com.wagerproof.app.features.agents.components

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.wagerproof.app.features.agents.AgentDay
import com.wagerproof.app.features.agents.AgentPastDay
import com.wagerproof.app.features.agents.AgentTally
import com.wagerproof.app.features.agents.TicketMark
import com.wagerproof.app.features.agents.iconVector
import com.wagerproof.app.features.agents.ticketDate
import com.wagerproof.app.features.agents.ticketMark
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.app.features.watchlist.WatchSwipe
import com.wagerproof.app.nav.propOpener
import com.wagerproof.core.stores.homefeed.PlayerPropRoute
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.stores.AgentDetailStore
import com.wagerproof.core.stores.homefeed.HomePick
import com.wagerproof.core.stores.homefeed.rosterReasons
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.compose.runtime.rememberCoroutineScope

// The ticket rows shared by an agent's Picks tab and its full history.

internal data class TicketLabels(val title: String, val detail: String, val price: String)

/**
 * What a row says about a ticket. [day] is the date heading it sits under, so
 * a ticket for another day names its own date.
 */
internal fun ticketLabels(
    item: AgentBetItem,
    day: String? = null,
    showDates: Boolean = false,
    slate: AgentDay = AgentDay.slate,
): TicketLabels {
    val title: String
    val price: String?
    val details: List<String>
    when (item) {
        is AgentBetItem.Pick -> {
            val pick = item.pick
            val teams = pick.awayHomeNames()
            title = pick.pickSelection.ifBlank { PickTicketFormat.market(pick) }
            price = pick.odds
            details = listOf(
                if (teams == null) pick.matchup
                else "${PickTicketFormat.teamCode(teams.first, pick.sport)} @ ${PickTicketFormat.teamCode(teams.second, pick.sport)}",
                pick.sport.label,
            )
        }
        is AgentBetItem.Parlay -> {
            title = "${item.parlay.displayLegsCount}-leg ${if (item.parlay.isWeekly) "weekly " else ""}parlay"
            price = item.parlay.combinedOdds
            details = listOf(item.parlay.legs.map { it.pickSelection }.filter(String::isNotBlank).joinToString(", "))
        }
    }
    val detail = (details + listOfNotNull(ticketDate(item, day, showDates, slate))).filter(String::isNotBlank).joinToString(" · ")
    return TicketLabels(title, detail, price?.takeIf(String::isNotBlank) ?: "—")
}

/** One ticket. [onDelete] is null unless the owner may still remove it. */
@Composable
internal fun AgentTicketRow(
    item: AgentBetItem,
    accent: Color,
    onSelect: () -> Unit,
    modifier: Modifier = Modifier,
    day: String? = null,
    showDates: Boolean = false,
    divided: Boolean = false,
    onDelete: (() -> Unit)? = null,
) {
    val slate = AgentDay.slate
    val labels = remember(item, day, showDates, slate.today) { ticketLabels(item, day, showDates) }
    val large = usesLargeText()
    val openProp = propOpener()
    val prop = remember(item, openProp) { if (openProp == null) null else PlayerPropRoute.of(item) }
    Box(modifier.fillMaxWidth()) {
        WatchSwipe(item, onDelete) { Row(verticalAlignment = Alignment.CenterVertically) {
            Column(
                Modifier.weight(1f).clickable(role = Role.Button, onClickLabel = if (prop == null) "Open ticket" else "Open player prop") {
                    if (prop == null) onSelect() else openProp?.invoke(prop)
                }.padding(vertical = 11.dp),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                if (large) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        TicketArt(item, accent)
                        TicketText(item, labels)
                        TicketOutcome(item, labels.price, Alignment.Start, slate.today)
                    }
                } else {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        TicketArt(item, accent)
                        TicketText(item, labels, Modifier.weight(1f))
                        TicketOutcome(item, labels.price, Alignment.End, slate.today)
                    }
                }
                val reasons = remember(item) { rosterReasons(item) }
                if (reasons.isNotEmpty()) {
                    TicketReasonLine(
                        reasons, item.id, rotates = item.result == AgentPick.PickResultStatus.PENDING,
                        maxLines = if (large) 4 else 2, modifier = Modifier.padding(start = if (large) 0.dp else 55.dp),
                    )
                }
            }
            if (prop != null) TicketInfoButton(onSelect)
        } }
        if (divided) {
            HorizontalDivider(Modifier.align(Alignment.BottomStart).padding(start = 55.dp), thickness = 0.5.dp, color = AppColors.appBorder)
        }
    }
}

/** A live prop opens its player page, so the agent's own ticket and reasons need a way in beside it. */
@Composable
internal fun TicketInfoButton(onClick: () -> Unit, modifier: Modifier = Modifier) {
    IconButton(onClick, modifier.size(48.dp)) {
        Icon(AppIcon.INFO_CIRCLE.imageVector, "Agent reasoning and ticket", Modifier.size(20.dp), tint = AppColors.appTextSecondary)
    }
}

@Composable
private fun TicketArt(item: AgentBetItem, accent: Color) {
    Box(Modifier.size(43.dp, 47.dp).clearAndSetSemantics {}) {
        when (item) {
            is AgentBetItem.Parlay -> Box(
                Modifier.align(Alignment.Center).size(43.dp).background(accent.copy(alpha = .11f), CircleShape),
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Rounded.Layers, null, Modifier.size(22.dp), tint = accent) }
            is AgentBetItem.Pick -> {
                val teams = item.pick.awayHomeNames()
                if (teams == null) {
                    Icon(item.pick.sport.iconVector(), null, Modifier.align(Alignment.Center).size(26.dp), tint = accent)
                } else {
                    PickTeamAvatar(PickTicketFormat.teamVisual(teams.first, item.pick.sport), 29.dp)
                    // The ring keeps the two badges apart where they overlap.
                    Box(Modifier.offset(12.5.dp, 16.5.dp).background(AppColors.appSurface, CircleShape).padding(1.5.dp)) {
                        PickTeamAvatar(PickTicketFormat.teamVisual(teams.second, item.pick.sport), 29.dp)
                    }
                }
            }
        }
    }
}

@Composable
private fun TicketText(item: AgentBetItem, labels: TicketLabels, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            (item as? AgentBetItem.Pick)?.let { ticketMark(it.pick) }?.let { MarketMark(it, Modifier.padding(top = 2.dp)) }
            // The price or total is often the last word of a long name, so it is never cut.
            Text(labels.title, color = AppColors.appTextPrimary, fontSize = 16.sp, lineHeight = 21.sp, fontWeight = FontWeight.SemiBold)
        }
        if (labels.detail.isNotEmpty()) {
            Text(labels.detail, color = AppColors.appTextSecondary, fontSize = 12.sp, lineHeight = 16.sp,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun TicketOutcome(item: AgentBetItem, price: String, alignment: Alignment.Horizontal, today: String) {
    val net = item.netUnitsContribution
    val (label, tint) = when (item.result) {
        // A past ticket without a grade is waiting on its result, not on its game.
        AgentPick.PickResultStatus.PENDING ->
            (if (item.gameDate >= today) PickTicketFormat.units(item.units) else "Pending") to AppColors.appTextSecondary
        AgentPick.PickResultStatus.WON -> "Won · ${AgentTally.units(net)}" to AppColors.appWin
        AgentPick.PickResultStatus.LOST -> "Lost · ${AgentTally.units(net)}" to AppColors.appLoss
        AgentPick.PickResultStatus.PUSH -> "Push" to AppColors.appTextSecondary
    }
    Column(horizontalAlignment = alignment, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(price, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium, style = TabularFigures, maxLines = 1)
        Text(label, color = tint, fontSize = 12.sp, style = TabularFigures, maxLines = 1)
    }
}

/** The bet type as a small mark, the same as on the Home feed and the roster. */
@Composable
private fun MarketMark(mark: TicketMark, modifier: Modifier = Modifier) {
    val arrow = when (mark) {
        TicketMark.OVER -> AppIcon.ARROW_UP
        TicketMark.UNDER -> AppIcon.ARROW_DOWN
        else -> null
    }
    val tint = when (mark) {
        TicketMark.OVER -> AppColors.appPrimary
        TicketMark.UNDER -> AppColors.appAccentAmber
        TicketMark.MONEYLINE -> AppColors.appAccentPurple
        TicketMark.SPREAD -> AppColors.appAccentBlue
        TicketMark.LINE, TicketMark.TOUCHDOWN -> AppColors.appTextSecondary
    }
    val shape = RoundedCornerShape(5.dp)
    Box(
        modifier.size(if (arrow != null) 18.dp else 26.dp, if (arrow != null) 18.dp else 17.dp)
            .background(tint.copy(alpha = .14f), shape).border(.5.dp, tint.copy(alpha = .28f), shape)
            // The selection beside it already says the side in words.
            .clearAndSetSemantics {},
        contentAlignment = Alignment.Center,
    ) {
        if (arrow != null) {
            Icon(arrow.imageVector, null, Modifier.size(13.dp), tint = tint)
        } else {
            val size = if (mark == TicketMark.SPREAD) 14.sp else 10.sp
            Text(mark.text, color = tint, fontSize = size, lineHeight = size, fontWeight = FontWeight.Bold)
        }
    }
}

/** One recorded fact at a time. Holds on the first, strongest one unless [rotates]. */
@Composable
private fun TicketReasonLine(reasons: List<HomePick.Reason>, seed: String, rotates: Boolean, maxLines: Int, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val owner = LocalLifecycleOwner.current
    var index by remember(reasons) { mutableIntStateOf(0) }
    if (rotates && !reduceMotion && reasons.size > 1) {
        LaunchedEffect(reasons, owner) {
            owner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                // Offset by ticket, so a list of rows doesn't change in unison.
                delay(3_600L + (seed.hashCode() and 0xFFFF) % 40 * 100L)
                while (true) {
                    index = (index + 1) % reasons.size
                    delay(4_500)
                }
            }
        }
    }
    AnimatedContent(
        targetState = index.coerceIn(reasons.indices),
        transitionSpec = { (slideInVertically(tween(350)) { it / 3 } + fadeIn(tween(350))) togetherWith fadeOut(tween(200)) },
        label = "ticket-reason",
        // Read every fact at once instead of announcing each change.
        modifier = modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = reasons.joinToString(". ") { it.spoken } },
    ) { shown ->
        val reason = reasons[shown.coerceIn(reasons.indices)]
        Text(
            buildAnnotatedString {
                withStyle(SpanStyle(color = AppColors.appPrimary, fontWeight = FontWeight.Medium)) { append(reason.highlight) }
                append("  ${reason.detail}")
            },
            color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp,
            maxLines = maxLines, overflow = TextOverflow.Ellipsis, style = TabularFigures,
        )
    }
}

// MARK: - Delete

/** Hands out a delete action for tickets the owner may still remove, and asks before using it. */
internal class TicketDeletion(private val store: AgentDetailStore?) {
    var asking by mutableStateOf<AgentBetItem?>(null)

    fun action(item: AgentBetItem): (() -> Unit)? =
        if (store == null || item.result != AgentPick.PickResultStatus.PENDING) null else ({ asking = item })
}

/**
 * [store] is null for anyone but the owner. The dialogs live here, on the page,
 * because an optimistic delete removes the row that asked for it.
 */
@Composable
internal fun rememberTicketDeletion(store: AgentDetailStore?): TicketDeletion {
    val deletion = remember(store) { TicketDeletion(store) }
    if (store == null) return deletion
    val scope = rememberCoroutineScope()
    deletion.asking?.let { item ->
        AlertDialog(
            onDismissRequest = { deletion.asking = null },
            title = { Text("Delete this ticket?") },
            text = {
                Text(when (item) {
                    is AgentBetItem.Pick -> "Remove ${item.pick.pickSelection.ifBlank { "this pick" }} from this agent’s picks?"
                    is AgentBetItem.Parlay -> "Remove this ${item.parlay.displayLegsCount}-leg parlay from this agent’s picks?"
                })
            },
            confirmButton = {
                TextButton(onClick = {
                    deletion.asking = null
                    scope.launch { store.deleteBetItem(item) }
                }) { Text("Delete", color = AppColors.appLoss) }
            },
            dismissButton = { TextButton(onClick = { deletion.asking = null }) { Text("Cancel") } },
            containerColor = AppColors.appSurfaceElevated,
        )
    }
    store.lastDeleteError?.let { message ->
        AlertDialog(
            onDismissRequest = store::clearDeleteError,
            title = { Text("Couldn’t delete ticket") },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = store::clearDeleteError) { Text("OK") } },
            containerColor = AppColors.appSurfaceElevated,
        )
    }
    return deletion
}

// MARK: - The last week

/** What the days before today have to show. */
internal sealed interface PastWeek {
    data object Loading : PastWeek
    data object Failed : PastWeek
    data class Ready(val days: List<AgentPastDay>, val total: AgentTally) : PastWeek
}

/** Each ticket is its own list item, so a long week stays cheap to scroll. */
internal fun LazyListScope.agentTickets(
    keyPrefix: String,
    items: List<AgentBetItem>,
    accent: Color,
    deletion: TicketDeletion,
    padding: PaddingValues,
    day: String? = null,
    showDates: Boolean = false,
    onSelect: (List<AgentBetItem>, Int) -> Unit,
) {
    items(items.size, key = { "$keyPrefix-${items[it].id}" }, contentType = { "ticket" }) { index ->
        val item = items[index]
        AgentTicketRow(
            item, accent, onSelect = { onSelect(items, index) }, modifier = Modifier.animateItem().padding(padding),
            day = day, showDates = showDates, divided = index < items.lastIndex, onDelete = deletion.action(item),
        )
    }
}

internal fun LazyListScope.agentPastWeek(
    week: PastWeek,
    accent: Color,
    deletion: TicketDeletion,
    padding: PaddingValues,
    onSelect: (List<AgentBetItem>, Int) -> Unit,
) {
    when (week) {
        PastWeek.Loading -> item("past.loading") { ProfileLoading(90) }
        PastWeek.Failed -> item("past.failed") { ProfileNote("Couldn’t load the last 7 days. Pull down to retry.", 90) }
        is PastWeek.Ready -> if (week.days.isNotEmpty()) {
            item("past.title") {
                Column(Modifier.padding(padding).padding(top = 14.dp)) {
                    HorizontalDivider(thickness = 0.5.dp, color = AppColors.appBorder)
                    Row(Modifier.fillMaxWidth().padding(top = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                        ProfileHeading("Last 7 days", Modifier.weight(1f))
                        if (week.total.graded > 0) TallyResult(week.total)
                    }
                }
            }
            week.days.forEachIndexed { index, day ->
                item("past.day.${day.key}") {
                    Column(Modifier.padding(padding)) {
                        if (index > 0) HorizontalDivider(Modifier.padding(top = 4.dp), thickness = 0.5.dp, color = AppColors.appBorder)
                        Row(
                            Modifier.fillMaxWidth().padding(top = 16.dp, bottom = if (day.items.isEmpty()) 12.dp else 2.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(AgentDay.slate.label(day.key), Modifier.weight(1f).semantics { heading() },
                                color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                            val summary = day.summary
                            if (summary == null) TallyResult(remember(day) { AgentTally(day.items) })
                            else Text(summary, color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        }
                    }
                }
                agentTickets("past", day.items, accent, deletion, padding, day = day.key, onSelect = onSelect)
            }
        }
    }
}

@Composable
private fun TallyResult(tally: AgentTally) {
    Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        Text(tally.record, color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, style = TabularFigures)
        Text(AgentTally.units(tally.net), color = AgentTally.tint(tally.net), fontSize = 13.sp, fontWeight = FontWeight.Medium, style = TabularFigures)
    }
}

// MARK: - Shared page pieces

@Composable
internal fun ProfileHeading(title: String, modifier: Modifier = Modifier) {
    Text(title, modifier.semantics { heading() }, color = AppColors.appTextPrimary, fontSize = 20.sp, lineHeight = 25.sp, fontWeight = FontWeight.SemiBold)
}

@Composable
internal fun ProfileLoading(minHeight: Int, label: String? = null) {
    Column(
        Modifier.fillMaxWidth().heightIn(min = minHeight.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterVertically),
    ) {
        CircularProgressIndicator(Modifier.size(24.dp).semantics { contentDescription = label ?: "Loading" }, color = AppColors.appTextSecondary, strokeWidth = 2.dp)
        if (label != null) Text(label, color = AppColors.appTextSecondary, fontSize = 14.sp)
    }
}

@Composable
internal fun ProfileNote(text: String, minHeight: Int) {
    Box(Modifier.fillMaxWidth().heightIn(min = minHeight.dp), contentAlignment = Alignment.Center) {
        Text(text, color = AppColors.appTextSecondary, fontSize = 15.sp, textAlign = TextAlign.Center)
    }
}
