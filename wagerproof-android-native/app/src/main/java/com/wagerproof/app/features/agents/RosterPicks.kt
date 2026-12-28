package com.wagerproof.app.features.agents

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.snapping.SnapLayoutInfoProvider
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.wagerproof.app.features.agents.components.AgentPickFocusView
import com.wagerproof.app.features.agents.components.PickTeamAvatar
import com.wagerproof.app.features.agents.components.PickTicketFormat
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.app.features.agents.components.TicketInfoButton
import com.wagerproof.app.nav.propOpener
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.stores.homefeed.PlayerPropRoute
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.stores.AgentPickAuditStore
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.HomePick
import com.wagerproof.core.stores.homefeed.rosterReasons
import java.time.Instant
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlinx.coroutines.delay

/** The tickets an open drawer pages through. Frozen, so a background refresh can't move them. */
internal data class RosterTicket(val agent: Agent, val items: List<AgentBetItem>, val index: Int)

/** The same ticket sheet the detail pages use, opened over the roster. */
@Composable
internal fun RosterTicketDrawer(ticket: RosterTicket, onClose: () -> Unit) {
    val audit = remember(ticket) { AgentPickAuditStore() }
    AgentPickFocusView(
        items = ticket.items, accent = AgentColorPalette.primary(ticket.agent.avatarColor), agent = ticket.agent,
        startIndex = ticket.index, onAudit = { audit.present(it) }, onClose = onClose,
    )
    if (audit.isPresented) audit.selectedPick?.let { pick ->
        AgentPickPayloadAuditSheet(pick = pick, payload = audit.payload, onDismiss = { audit.dismiss() })
    }
}

private val SIDE = 18.dp
private val GAP = 10.dp

/** Keep all rails aligned, leaving room for a peek when there are more tickets. */
internal fun railCardWidth(room: Dp, fontScale: Float): Dp {
    val peek = if (fontScale >= 1.2f) 24.dp else 48.dp
    return minOf(390.dp, maxOf(room - peek, room * 0.86f))
}

/** Where a released rail comes to rest: the nearest card, or one card on when flung. */
internal fun railStop(offset: Float, velocity: Float, step: Float, end: Float, minFling: Float): Float {
    if (step <= 0f) return offset
    val position = offset / step
    val card = when {
        velocity > minFling -> floor(position) + 1
        velocity < -minFling -> ceil(position) - 1
        else -> position.roundToInt().toFloat()
    }
    return (card * step).coerceIn(0f, end)
}

/**
 * An agent's open tickets, scrolling sideways. Its own list item, outside the
 * agent's row, so paging picks never triggers that row's swipe actions.
 */
@Composable
internal fun RosterPicks(
    agent: Agent,
    items: List<AgentBetItem>,
    /** Rails of pinned agents sit under the grid, away from the face they belong to. */
    named: Boolean,
    onOpen: (RosterTicket) -> Unit,
    modifier: Modifier = Modifier,
) {
    val accent = AgentColorPalette.primary(agent.avatarColor)
    val today = HomeFeedFormat.dateKey(Instant.now())
    val density = LocalDensity.current
    val openProp = propOpener()
    Column(modifier.fillMaxWidth().padding(bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (named) {
            Text(
                agent.name, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = AppColors.appTextSecondary,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = SIDE, end = SIDE, top = 12.dp),
            )
        }
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val card = railCardWidth(maxWidth - SIDE * 2, density.fontScale)
            val scroll = rememberScrollState()
            val step = with(density) { (card + GAP).toPx() }
            val minFling = with(density) { 400.dp.toPx() }
            val snap = remember(scroll, step, minFling) {
                object : SnapLayoutInfoProvider {
                    // Move at most one card per fling, like the iOS rail.
                    override fun calculateApproachOffset(velocity: Float, decayOffset: Float): Float = 0f
                    override fun calculateSnapOffset(velocity: Float): Float =
                        railStop(scroll.value.toFloat(), velocity, step, scroll.maxValue.toFloat(), minFling) - scroll.value
                }
            }
            val viewport = with(density) { maxWidth.toPx() }
            val side = with(density) { SIDE.toPx() }
            val cardPx = with(density) { card.toPx() }
            // Not lazy: the row takes the height of its tallest ticket up front, so
            // the list below never jumps when a longer one scrolls in.
            Row(
                Modifier.horizontalScroll(scroll, flingBehavior = rememberSnapFlingBehavior(snap)).height(IntrinsicSize.Min).padding(horizontal = SIDE),
                horizontalArrangement = Arrangement.spacedBy(GAP),
            ) {
                items.forEachIndexed { index, item ->
                    // Cards off screen must not keep running their reason lines.
                    val visible by remember(scroll, index, step, viewport, cardPx) {
                        derivedStateOf {
                            val start = side + index * step - scroll.value
                            min(start + cardPx, viewport) - max(start, 0f) > cardPx * 0.1f
                        }
                    }
                    val prop = remember(item, openProp) { if (openProp == null) null else PlayerPropRoute.of(item) }
                    val openTicket = { onOpen(RosterTicket(agent, items, index)) }
                    Row(
                        Modifier.width(card).fillMaxHeight().clip(RoundedCornerShape(16.dp)).background(AppColors.appSurfaceMuted),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        RosterTicketCard(
                            item, accent, today, visible,
                            Modifier.weight(1f).fillMaxHeight()
                                .clickable(role = Role.Button, onClickLabel = if (prop == null) "Open pick" else "Open player prop") {
                                    if (prop == null) openTicket() else openProp?.invoke(prop)
                                }
                                .semantics { stateDescription = "${index + 1} of ${items.size}" }
                                .padding(start = 12.dp, end = if (prop == null) 12.dp else 0.dp, top = 10.dp, bottom = 10.dp),
                        )
                        if (prop != null) TicketInfoButton(openTicket)
                    }
                }
            }
        }
    }
}

@Composable
private fun RosterTicketCard(item: AgentBetItem, accent: Color, today: String, isActive: Boolean, modifier: Modifier) {
    // At the largest type sizes the figure, the pick and the price stack instead of sharing a line.
    val stacked = LocalDensity.current.fontScale >= 1.6f
    val reasons = remember(item) { rosterReasons(item) }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(3.dp)) {
        if (stacked) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                TicketFigure(item, accent)
                TicketSelection(item, today)
                TicketPrice(item, Alignment.Start)
            }
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                TicketFigure(item, accent)
                TicketSelection(item, today, Modifier.weight(1f))
                TicketPrice(item, Alignment.End)
            }
        }
        if (reasons.isNotEmpty()) {
            RosterReasonLine(reasons, item.id, isActive, if (stacked) 4 else 2, Modifier.padding(start = if (stacked) 0.dp else 55.dp))
        }
    }
}

/** Away badge above, home badge below and to the right. A parlay shows a stack. */
@Composable
private fun TicketFigure(item: AgentBetItem, accent: Color) {
    // The matchup is spelled out beside it.
    Box(Modifier.size(width = 43.dp, height = 47.dp).clearAndSetSemantics {}) {
        when (item) {
            is AgentBetItem.Parlay -> Box(
                Modifier.size(43.dp).background(accent.copy(alpha = 0.11f), CircleShape).align(Alignment.Center),
                contentAlignment = Alignment.Center,
            ) { Icon(AppIcon.RECTANGLE_STACK_FILL.imageVector, null, tint = accent, modifier = Modifier.size(22.dp)) }
            is AgentBetItem.Pick -> {
                val teams = PickTicketFormat.splitMatchup(item.pick.matchup)
                if (teams.size == 2) {
                    PickTeamAvatar(PickTicketFormat.teamVisual(teams[0], item.pick.sport), 29.dp)
                    // The ring keeps the two badges apart where they overlap.
                    Box(Modifier.offset(x = 12.5.dp, y = 16.5.dp).background(AppColors.appSurfaceMuted, CircleShape).padding(1.5.dp)) {
                        PickTeamAvatar(PickTicketFormat.teamVisual(teams[1], item.pick.sport), 29.dp)
                    }
                } else {
                    Icon(item.pick.sport.iconVector(), null, tint = accent, modifier = Modifier.size(26.dp).align(Alignment.Center))
                }
            }
        }
    }
}

@Composable
private fun TicketSelection(item: AgentBetItem, today: String, modifier: Modifier = Modifier) {
    val title: String
    val details: List<String>
    val mark: TicketMark?
    when (item) {
        is AgentBetItem.Pick -> {
            val teams = PickTicketFormat.splitMatchup(item.pick.matchup)
            val matchup = if (teams.size != 2) item.pick.matchup
                else teams.joinToString(" @ ") { PickTicketFormat.teamCode(it, item.pick.sport) }
            title = item.pick.pickSelection
            details = listOf(matchup, item.pick.sport.label)
            mark = ticketMark(item.pick)
        }
        is AgentBetItem.Parlay -> {
            title = "${item.parlay.displayLegsCount}-leg ${if (item.parlay.isWeekly) "weekly " else ""}parlay"
            details = listOf(item.parlay.legs.joinToString(", ") { it.pickSelection })
            mark = null
        }
    }
    val date = item.gameDate.takeIf { it.isNotEmpty() && it != today }?.let { key ->
        val label = ticketDay(key, today)
        if (item is AgentBetItem.Parlay && item.parlay.isWeekly) "Through $label" else label
    }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            mark?.let { TicketMarkBadge(it, Modifier.padding(top = 2.dp)) }
            // The price or total is often the last word of a long team name, so it is never cut.
            Text(title, fontSize = 16.sp, lineHeight = 21.sp, fontWeight = FontWeight.SemiBold, color = AppColors.appTextPrimary)
        }
        Text(
            (details + listOfNotNull(date)).filter { it.isNotEmpty() }.joinToString(" · "), fontSize = 12.sp, lineHeight = 16.sp,
            color = AppColors.appTextSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun TicketPrice(item: AgentBetItem, alignment: Alignment.Horizontal) {
    val odds = when (item) {
        is AgentBetItem.Pick -> item.pick.odds
        is AgentBetItem.Parlay -> item.parlay.combinedOdds
    }
    // Rails only hold open tickets, so there is never a result to show here.
    Column(horizontalAlignment = alignment, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(odds ?: "—", fontSize = 15.sp, fontWeight = FontWeight.Medium, color = AppColors.appTextPrimary, style = Tabular)
        Text(PickTicketFormat.units(item.units), fontSize = 12.sp, color = AppColors.appTextSecondary, style = Tabular)
    }
}

private val Tabular = TextStyle(fontFeatureSettings = "tnum")

/** "Tomorrow", then "Sun, Dec 27". Slate days are Eastern, whatever the phone is set to. */
internal fun ticketDay(key: String, today: String): String {
    val day = HomeFeedFormat.day(key) ?: return key
    val now: LocalDate = HomeFeedFormat.day(today) ?: return key
    return when (day) {
        now -> "Today"
        now.plusDays(1) -> "Tomorrow"
        else -> day.format(DateTimeFormatter.ofPattern(if (day.year == now.year) "EEE, MMM d" else "EEE, MMM d, yyyy", Locale.US))
    }
}

/** The same marks as the Home feed. */
internal enum class TicketMark(val text: String) {
    OVER("↑"), UNDER("↓"), MONEYLINE("ML"), SPREAD("±"), LINE("O/U"), TOUCHDOWN("TD")
}

/** Null when the bet type is not one it knows. */
internal fun ticketMark(pick: AgentPick): TicketMark? {
    val bet = pick.betType.lowercase().replace('_', ' ')
    // Whole words only, so "Thunder" never reads as an under.
    val words = "${pick.pickSelection.lowercase()} $bet".split(Regex("[^\\p{L}]+")).toSet()
    val direction = pick.propDirection?.lowercase()
    val side = when {
        direction == "over" -> TicketMark.OVER
        direction == "under" -> TicketMark.UNDER
        "over" in words -> TicketMark.OVER
        "under" in words -> TicketMark.UNDER
        else -> TicketMark.LINE
    }
    return when {
        pick.propMarket != null || "prop" in bet ->
            if (side == TicketMark.LINE && pick.propMarket == "player_anytime_td") TicketMark.TOUCHDOWN else side
        "moneyline" in bet || bet == "ml" -> TicketMark.MONEYLINE
        "spread" in bet || "run line" in bet || "runline" in bet -> TicketMark.SPREAD
        "total" in bet || "over" in bet || "under" in bet -> side
        else -> null
    }
}

@Composable
private fun TicketMarkBadge(mark: TicketMark, modifier: Modifier = Modifier) {
    val isArrow = mark == TicketMark.OVER || mark == TicketMark.UNDER
    val tint = when (mark) {
        TicketMark.OVER -> AppColors.appPrimary
        TicketMark.UNDER -> AppColors.appAccentAmber
        TicketMark.MONEYLINE -> AppColors.appAccentPurple
        TicketMark.SPREAD -> AppColors.appAccentBlue
        TicketMark.LINE, TicketMark.TOUCHDOWN -> AppColors.appTextSecondary
    }
    val shape = RoundedCornerShape(5.dp)
    Box(
        modifier.size(width = if (isArrow) 18.dp else 26.dp, height = if (isArrow) 18.dp else 17.dp)
            .background(tint.copy(alpha = 0.14f), shape).border(0.5.dp, tint.copy(alpha = 0.28f), shape)
            // The selection beside it already says the side in words.
            .clearAndSetSemantics {},
        contentAlignment = Alignment.Center,
    ) {
        if (isArrow) {
            val icon = if (mark == TicketMark.OVER) AppIcon.ARROW_UP else AppIcon.ARROW_DOWN
            Icon(icon.imageVector, null, tint = tint, modifier = Modifier.size(13.dp))
        } else {
            val size = if (mark == TicketMark.SPREAD) 14.sp else 10.sp
            Text(mark.text, color = tint, fontSize = size, lineHeight = size, fontWeight = FontWeight.Bold)
        }
    }
}

/**
 * Up to four facts, one at a time and on the ticket's own beat. Stays on the
 * first, strongest fact when animations are off or the card is out of view.
 */
@Composable
private fun RosterReasonLine(reasons: List<HomePick.Reason>, seed: String, isActive: Boolean, maxLines: Int, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val owner = LocalLifecycleOwner.current
    var index by remember(reasons) { mutableIntStateOf(0) }
    if (isActive && !reduceMotion && reasons.size > 1) {
        LaunchedEffect(reasons, owner) {
            owner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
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
        label = "roster-reason",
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
            minLines = maxLines, maxLines = maxLines, overflow = TextOverflow.Ellipsis, style = Tabular,
        )
    }
}
