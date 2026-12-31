package com.wagerproof.app.features.home

import androidx.compose.material3.TextButton
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import com.wagerproof.core.design.components.liquidGlassCapsule
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.components.QuickFilterField
import com.wagerproof.core.design.components.AppModalBottomSheet
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.HomeFeedFilter
import com.wagerproof.core.stores.homefeed.HomeFeedFilter.MarketFilter
import com.wagerproof.core.stores.homefeed.HomeFeedStore
import com.wagerproof.core.stores.homefeed.HomePick

/**
 * Search, sorting and the single row of pills. The view-mode pill scrolls with
 * the rest of the filters. A pill is offered only when the board has something for
 * it, so none of them can lead to an empty list by itself. iOS `HomeFeedHeader`.
 *
 * With [onLocked] set the controls are only shown: one tap target covers them all.
 */
@Composable
internal fun HomeFeedHeader(
    feed: HomeFeedStore,
    agentCount: Int,
    /** Sports with games loaded. Matchups can show a league that has no picks. */
    gameSports: List<GamesStore.Sport>,
    onSort: () -> Unit,
    modifier: Modifier = Modifier,
    onLocked: (() -> Unit)? = null,
) {
    if (onLocked == null) return HeaderControls(feed, agentCount, gameSports, onSort, modifier)
    Box(modifier.fillMaxWidth()) {
        // The cover stops touches. Focus and semantics need their own stop, or a
        // keyboard or TalkBack could still reach the field underneath.
        HeaderControls(
            feed, agentCount, gameSports, onSort,
            Modifier.alpha(0.5f).focusProperties { canFocus = false }.clearAndSetSemantics {},
        )
        Box(
            Modifier.matchParentSize().testTag("home.locked")
                .clickable(onClickLabel = "See plans", role = Role.Button, onClick = onLocked)
                .semantics { contentDescription = "Search, sorting and filters are locked" },
            contentAlignment = Alignment.BottomEnd,
        ) {
            Box(
                Modifier.padding(end = 12.dp, bottom = 12.dp).size(32.dp).clip(CircleShape).background(AppColors.appSurfaceElevated)
                    .border(1.dp, AppColors.appBorder, CircleShape),
                contentAlignment = Alignment.Center,
            ) { Icon(AppIcon.LOCK_FILL.imageVector, contentDescription = null, tint = AppColors.appTextPrimary, modifier = Modifier.size(14.dp)) }
        }
    }
}

@Composable
private fun HeaderControls(
    feed: HomeFeedStore, agentCount: Int, gameSports: List<GamesStore.Sport>, onSort: () -> Unit, modifier: Modifier,
) {
    Column(modifier.fillMaxWidth().padding(bottom = 4.dp)) {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            QuickFilterField(
                value = feed.filter.query,
                onValueChange = { feed.filter = feed.filter.copy(query = it) },
                accessibilityLabel = "Search picks and matchups",
                placeholder = "Search teams, players…",
                imeAction = ImeAction.Search,
                modifier = Modifier.weight(1f).testTag("home.search"),
            )
            IconButton(onClick = onSort, modifier = Modifier.size(48.dp).testTag("home.sort")) {
                Icon(
                    AppIcon.ARROW_UP_ARROW_DOWN.imageVector,
                    contentDescription = "Sort and filter",
                    tint = if (feed.filter.sort == HomeFeedFilter.Sort.FOR_YOU) AppColors.appTextSecondary else AppColors.appPrimary,
                    modifier = Modifier.size(20.dp),
                )
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Row(
                Modifier.weight(1f).horizontalScroll(rememberScrollState()).padding(horizontal = 14.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                ModeMenu(feed)
                PillButton("All", !feed.filter.hasPill, tag = "all", isAll = true) {
                    feed.filter = HomeFeedFilter(query = feed.filter.query, sort = feed.filter.sort)
                }
                // Active pills move next to All so the current filter is always visible.
                pills(feed, agentCount, gameSports).sortedByDescending { it.isOn }.forEach { pill ->
                    PillButton(pill.title, pill.isOn, pill.id) { feed.filter = pill.next }
                }
            }
        }
    }
}

private data class Pill(val id: String, val title: String, val isOn: Boolean, val next: HomeFeedFilter)

private fun pills(feed: HomeFeedStore, agentCount: Int, gameSports: List<GamesStore.Sport>): List<Pill> = buildList {
    val filter = feed.filter
    fun kind(id: String, title: String, kind: HomePick.Kind) = add(Pill(id, title, filter.kind == kind, filter.toggled(kind)))
    if (feed.hasProps || filter.kind != null) kind("games", "Games", HomePick.Kind.GAME)
    // Always offered: on a plan without props it leads to the gate.
    kind("props", "Props", HomePick.Kind.PROP)
    if (filter.signalsOnly || (filter.kind == HomePick.Kind.PROP && feed.propSlate.hasSignals)) {
        add(Pill("signals", "Signals", filter.signalsOnly, filter.copy(signalsOnly = !filter.signalsOnly)))
    }
    fun agents(id: String, title: String, count: Int) =
        add(Pill(id, title, filter.minimumAgents == count, filter.copy(minimumAgents = if (filter.minimumAgents == count) 0 else count)))
    if (agentCount > 0) agents("mine", "My agents", 1)
    GamesStore.Sport.displayOrder().filter { it in feed.sports || it in gameSports || it == filter.sport }.forEach { sport ->
        add(Pill(sport.name, sport.label, filter.sport == sport, filter.copy(sport = sport.takeIf { filter.sport != sport })))
    }
    if (agentCount > 1) agents("agree", "2+ agree", 2)
    marketOptions(feed).forEach { (label, market) ->
        val id = when (market) {
            is MarketFilter.Game -> market.market.raw
            is MarketFilter.Prop -> market.key
        }
        add(Pill("market-$id", label, filter.market == market, filter.toggled(market)))
    }
}

/** Game markets plus every prop market currently on the board. */
private fun marketOptions(feed: HomeFeedStore): List<Pair<String, MarketFilter>> {
    val games = feed.gameMarkets.map { market ->
        val label = when (market) {
            HomePick.Market.SPREAD -> "Spread"
            HomePick.Market.TOTAL -> "Game total"
            HomePick.Market.MONEYLINE -> "Moneyline"
            HomePick.Market.PROP -> "Props"
        }
        label to MarketFilter.Game(market)
    }
    val props = feed.propSlate.markets.map { it.label to MarketFilter.Prop(it.key) }
    // Whichever kind is being browsed has its markets first.
    return if (feed.filter.kind == HomePick.Kind.PROP) props + games else games + props
}

@Composable
private fun ModeMenu(feed: HomeFeedStore, modifier: Modifier = Modifier) {
    var expanded by remember { mutableStateOf(false) }
    Box(modifier) {
        Row(
            Modifier
                .heightIn(min = 48.dp)
                .testTag("home.mode")
                .semantics { contentDescription = "View: ${feed.mode.label}" }
                .clickable(role = Role.DropdownList) { expanded = true },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                Modifier.height(34.dp).liquidGlassCapsule().padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(feed.mode.label, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                Icon(AppIcon.CHEVRON_DOWN.imageVector, contentDescription = null, tint = AppColors.appTextPrimary, modifier = Modifier.size(14.dp))
            }
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            HomeFeedStore.Mode.entries.forEach { mode ->
                DropdownMenuItem(
                    text = { Text(mode.label) },
                    leadingIcon = {
                        val icon = if (mode == HomeFeedStore.Mode.PICKS) AppIcon.LIST_BULLET else AppIcon.RECTANGLE_GRID_2X2_FILL
                        Icon(icon.imageVector, contentDescription = null)
                    },
                    trailingIcon = if (mode == feed.mode) {
                        { Icon(AppIcon.CHECKMARK.imageVector, contentDescription = "Selected", tint = AppColors.appPrimary) }
                    } else null,
                    onClick = { feed.mode = mode; expanded = false },
                )
            }
        }
    }
}

@Composable
internal fun PillButton(title: String, isOn: Boolean, tag: String, isAll: Boolean = false, namespace: String = "home", onClick: () -> Unit) {
    val ink = if (isOn) AppColors.appSurface else AppColors.appTextPrimary
    Box(
        Modifier.heightIn(min = 48.dp).testTag("$namespace.pill.$tag").selectable(selected = isOn, role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier.height(34.dp).feedPillFill(isOn, isAll).padding(horizontal = 12.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(title, color = ink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        }
    }
}

/** A selected pill is solid. The glass tint is only 18% strong, which left dark text on dark grey. */
internal fun Modifier.feedPillFill(isOn: Boolean, isAll: Boolean): Modifier =
    if (isOn) background(if (isAll) AppColors.appTextPrimary else AppColors.appPrimary, CircleShape) else liquidGlassCapsule()

/** Sort order and pick types. */
@Composable
internal fun HomeSortSheet(feed: HomeFeedStore, games: GamesStore, onDismiss: () -> Unit) {
    AppModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(bottom = 16.dp)) {
            SheetTitle("Sort and filter", onDismiss)
            if (feed.mode == HomeFeedStore.Mode.PICKS) {
                SheetHeading("Sort")
                HomeFeedFilter.Sort.entries.forEach { sort ->
                    SheetOption(sort.label, feed.filter.sort == sort) { feed.filter = feed.filter.copy(sort = sort) }
                }
                Text(
                    "For you puts picks your agents made first, then picks furthest from the market, then games starting soon. Extra picks from one game move down the list.",
                    color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp, modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
                )
            } else {
                SheetHeading("Sort matchups")
                val current = games.sortModes[feed.filter.sport ?: GamesStore.Sport.nfl] ?: GamesStore.SortMode.TIME
                MATCHUP_SORTS.forEach { (mode, label) ->
                    SheetOption(label, current == mode) { games.sortModes = GamesStore.Sport.entries.associateWith { mode } }
                }
            }
            val markets = marketOptions(feed)
            if (markets.isNotEmpty()) {
                SheetHeading("Pick types")
                markets.forEach { (label, market) ->
                    SheetOption(label, feed.filter.market == market) { feed.filter = feed.filter.toggled(market) }
                }
            }
            if (feed.filter.isNarrowed || feed.filter.sort != HomeFeedFilter.Sort.FOR_YOU) {
                Spacer(Modifier.height(12.dp))
                SheetOption("Reset filters", false, AppColors.appLoss) { feed.clearFilters() }
            }
        }
    }
}

/** Baseball has no spread model; its list falls back to the moneyline edge. */
private val MATCHUP_SORTS = listOf(
    GamesStore.SortMode.TIME to "Time", GamesStore.SortMode.ML to "Moneyline value", GamesStore.SortMode.SPREAD to "Spread value",
    GamesStore.SortMode.OU to "O/U value", GamesStore.SortMode.SIGNALS to "Signals",
)

/** Centred title with Done, like the iOS sheet's navigation bar. */
@Composable
internal fun SheetTitle(title: String, onDone: () -> Unit) {
    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 8.dp)) {
        Text(
            title, color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
            modifier = Modifier.align(Alignment.Center).semantics { heading() },
        )
        TextButton(onClick = onDone, modifier = Modifier.align(Alignment.CenterEnd)) {
            Text("Done", color = AppColors.appPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
internal fun SheetHeading(title: String) {
    Text(
        title, color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
        modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 16.dp, bottom = 4.dp).semantics { heading() },
    )
}

@Composable
internal fun SheetOption(title: String, isOn: Boolean, color: Color = AppColors.appTextPrimary, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).selectable(selected = isOn, role = Role.Button, onClick = onClick).padding(horizontal = 20.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, color = color, fontSize = 16.sp, modifier = Modifier.weight(1f))
        if (isOn) Icon(AppIcon.CHECKMARK.imageVector, contentDescription = null, tint = AppColors.appPrimary, modifier = Modifier.size(20.dp))
    }
}
