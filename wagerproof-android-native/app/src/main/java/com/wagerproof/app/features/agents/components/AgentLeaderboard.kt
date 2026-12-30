package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentTrendChart
import com.wagerproof.app.features.agents.LocalAgentForms
import com.wagerproof.app.features.agents.agentSymbol
import com.wagerproof.core.design.components.SkeletonBlock
import com.wagerproof.core.design.components.SkeletonCircle
import com.wagerproof.core.design.components.shimmering
import com.wagerproof.core.design.components.staggeredAppear
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentLeaderboardEntry
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.services.AgentPerformanceService
import com.wagerproof.core.stores.AgentEntitlementsStore
import com.wagerproof.core.stores.LeaderboardStore
import com.wagerproof.core.stores.LoadState
import java.util.Locale
import kotlinx.coroutines.launch

private val AccentGreen = Color(0xFF00E676)

/**
 * Native port of iOS `AgentLeaderboardView` (`components/agents/AgentLeaderboard.tsx`).
 * Renders the filter pill rows (when [showsFilters]), a ranked list of public
 * agents, loading skeletons, and empty/error states.
 *
 * Owns no state of its own — binds directly to the injected [store] (@Stable, so
 * its `by mutableStateOf` props are read directly and drive recomposition). Each
 * filter pill tap calls a `setX` setter whose guard re-runs the fetch.
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
fun AgentLeaderboard(
    store: LeaderboardStore,
    entitlements: AgentEntitlementsStore,
    showsFilters: Boolean = true,
    /** Narrows the loaded board. Matches keep their place on the full ranking. */
    query: String = "",
    pinnedHeader: @Composable () -> Unit = {},
    onRowTap: (AgentLeaderboardEntry) -> Unit,
) {
    val scope = rememberCoroutineScope()

    // First-load kickoff — mirrors iOS `.task { if idle { refresh() } }`.
    LaunchedEffect(Unit) {
        if (store.loadState is LoadState.Idle) store.refresh()
    }

    val listState = rememberLazyListState()
    val entries = store.entries
    val ranked = remember(entries, query) { rankedEntries(entries, query) }
    val loadState = store.loadState

    // iOS puts `.refreshable` on the leaderboard scroll view too
    // (AgentLeaderboard.swift:45-47); the sibling hub tabs already have it.
    PullToRefreshBox(
        isRefreshing = loadState is LoadState.Loading && entries.isNotEmpty(),
        onRefresh = { scope.launch { store.refresh() } },
        modifier = Modifier.fillMaxSize(),
    ) {
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxWidth(),
        ) {
            // Optional header for callers displaying a scroll-pinned toolbar.
            stickyHeader { pinnedHeader() }

            // Inline filter bar for standalone callers.
            if (showsFilters) {
                item(key = "filters") {
                    LeaderboardFilterBar(
                        store = store,
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp),
                    )
                }
            }

            when (loadState) {
                // Refreshing = stale-while-revalidate: keep showing rows over the fetch.
                is LoadState.Idle, is LoadState.Loading, is LoadState.Refreshing -> {
                    if (entries.isEmpty()) {
                        items(6) { SkeletonRow() }
                    } else {
                        leaderboardRows(ranked, query, store, entitlements, onRowTap)
                    }
                }
                is LoadState.Loaded -> {
                    if (entries.isEmpty()) {
                        item(key = "empty") { EmptyState() }
                    } else {
                        leaderboardRows(ranked, query, store, entitlements, onRowTap)
                    }
                }
                is LoadState.Failed -> {
                    item(key = "error") { ErrorState(loadState.message, store) }
                }
            }

            item(key = "bottom_spacer") { Spacer(Modifier.size(96.dp)) }
        }
    }
}

/** Entries matching a name or sport, each with its 1-based place on the whole board. */
internal fun rankedEntries(entries: List<AgentLeaderboardEntry>, query: String): List<Pair<Int, AgentLeaderboardEntry>> {
    val term = query.trim()
    return entries.mapIndexed { index, entry -> index + 1 to entry }.filter { (_, entry) ->
        entry.name.contains(term, ignoreCase = true) || entry.preferredSports.any { it.label.contains(term, ignoreCase = true) }
    }
}

/** Shared row emission used by both the loaded and stale-loading branches. */
private fun LazyListScope.leaderboardRows(
    ranked: List<Pair<Int, AgentLeaderboardEntry>>,
    query: String,
    store: LeaderboardStore,
    entitlements: AgentEntitlementsStore,
    onRowTap: (AgentLeaderboardEntry) -> Unit,
) {
    // LazyListScope.items(count) member overload — keyed on the stable entry id.
    if (ranked.isEmpty()) {
        item(key = "no-match") {
            Text(
                "No agents match “${query.trim()}”.", color = AppColors.appTextSecondary, fontSize = 15.sp,
                modifier = Modifier.padding(horizontal = 18.dp, vertical = 24.dp),
            )
        }
    }
    items(count = ranked.size, key = { ranked[it].second.id }) { idx ->
        val (rank, entry) = ranked[idx]
        LeaderboardRow(
            entry = entry,
            rank = rank,
            lockStats = !entitlements.canViewAgentPicks,
            isEntitlementsLoading = entitlements.isLoading,
            isBottomMode = store.isBottomMode,
            onTap = { onRowTap(entry) },
            modifier = Modifier
                .padding(horizontal = 18.dp)
                // Cascade each row in as it replaces the loading shimmer.
                .staggeredAppear(index = idx),
        )
    }
}

// MARK: - Filter bar

/**
 * Sort-mode + timeframe pill rows plus the 10+ picks toggle. Extracted so it can
 * render inline here or be lifted into the Outliers tab's pinned glass header.
 * Each pill tap flips a store property whose setter re-runs the fetch.
 */
@Composable
private fun LeaderboardFilterBar(
    store: LeaderboardStore,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier
                .horizontalScroll(rememberScrollState())
                .padding(vertical = 2.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            AgentPerformanceService.LeaderboardSortMode.values().forEach { mode ->
                FilterPill(
                    label = mode.label,
                    isActive = store.sortMode == mode,
                ) { store.setSortMode(mode) }
            }
        }

        Row(
            modifier = Modifier
                .horizontalScroll(rememberScrollState())
                .padding(vertical = 2.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            AgentPerformanceService.LeaderboardTimeframe.values().forEach { tf ->
                FilterPill(
                    label = tf.label,
                    isActive = store.timeframe == tf,
                    isSubtle = true,
                ) { store.setTimeframe(tf) }
            }
            // Toggle-as-button — active state matches the pill treatment.
            FilterPill(
                label = "10+ picks",
                isActive = store.excludeUnder10Picks,
            ) { store.setExcludeUnder10Picks(!store.excludeUnder10Picks) }
        }
    }
}

@Composable
private fun FilterPill(
    label: String,
    isActive: Boolean,
    isSubtle: Boolean = false,
    onClick: () -> Unit,
) {
    val fill = if (isActive) {
        AccentGreen.copy(alpha = 0.15f)
    } else {
        AppColors.appBorder.copy(alpha = if (isSubtle) 0.3f else 0.5f)
    }
    val stroke = if (isActive) AccentGreen.copy(alpha = 0.45f) else AppColors.appBorder.copy(alpha = 0.3f)
    val haptics = LocalHapticFeedback.current
    Box(
        Modifier
            .clip(CircleShape)
            .background(fill)
            .border(1.dp, stroke, CircleShape)
            // iOS .sensoryFeedback(.selection, ...) on the pill (AgentLeaderboard.swift:218).
            .clickableNoRipple {
                haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                onClick()
            }
            .padding(horizontal = 12.dp, vertical = 6.dp),
    ) {
        Text(
            label,
            fontSize = 12.sp,
            fontWeight = FontWeight.Bold,
            color = if (isActive) AccentGreen else AppColors.appTextSecondary,
        )
    }
}

// MARK: - Row

@Composable
internal fun LeaderboardRow(
    entry: AgentLeaderboardEntry,
    rank: Int,
    lockStats: Boolean,
    isEntitlementsLoading: Boolean,
    isBottomMode: Boolean,
    onTap: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val sprite = LocalAgentForms.current[entry.id]?.spriteIndex ?: entry.spriteIndex
    val selection = com.wagerproof.app.features.agents.LocalAgentHero.current?.selection
    val source = "rank:${entry.avatarId}"
    Row(
        modifier = modifier.fillMaxWidth().clickable {
            selection?.select(entry.avatarId, source, sprite, entry.avatarColor)
            onTap()
        }.heightIn(min = 82.dp)
            .padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        AgentMascot(
            sprite, entry.avatarColor, 52.dp, identity = entry.id, heroId = source,
            crownRank = rank.takeIf { !isBottomMode && it <= 3 },
        )
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                RankLabel(rank)
                Text(
                    entry.name, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.Medium,
                    color = AppColors.appTextPrimary, maxLines = 2, overflow = TextOverflow.Ellipsis,
                )
            }
            com.wagerproof.app.features.agents.AgentRecord(entry.preferredSports, recordLabel(entry))
        }
        StatsSection(entry, lockStats, isEntitlementsLoading, isBottomMode)
    }
}

@Composable
internal fun RankLabel(rank: Int) {
    val color = when (rank) {
        1 -> AppColors.appAccentAmber
        2 -> Color(0xFFC0C0C0)
        3 -> Color(0xFFCD7F32)
        else -> AppColors.appTextSecondary
    }
    Text("#$rank", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = color)
}

/**
 * Overlapping sport-icon coins under the agent name. Compact enough that a
 * 4–5 sport agent never wraps the way "NFL NCAAB +2" text did.
 */
@Composable
fun LeaderboardSportIconCluster(
    sports: List<AgentSport>,
    coinSize: Dp = 18.dp,
) {
    if (sports.isEmpty()) return
    Row(horizontalArrangement = Arrangement.spacedBy((-7).dp)) {
        sports.forEachIndexed { idx, sport ->
            Box(
                Modifier
                    .zIndex((sports.size - idx).toFloat())
                    .size(coinSize)
                    .clip(CircleShape)
                    .background(AppColors.appSurfaceMuted)
                    .border(1.dp, AppColors.appBorder.copy(alpha = 0.6f), CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    agentSymbol(sport.sfSymbol),
                    contentDescription = sport.label,
                    tint = AppColors.appTextPrimary,
                    modifier = Modifier.size(coinSize * 0.44f),
                )
            }
        }
    }
}

@Composable
private fun StatsSection(
    entry: AgentLeaderboardEntry,
    lockStats: Boolean,
    isEntitlementsLoading: Boolean,
    isBottomMode: Boolean,
) {
    Column(
        modifier = Modifier.widthIn(min = 56.dp),
        horizontalAlignment = Alignment.End,
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Text(
            entry.winRate?.let { String.format(Locale.US, "%.1f%%", it * 100) } ?: "—",
            fontSize = 16.sp,
            fontWeight = FontWeight.Medium,
            color = when {
                !isBottomMode -> AppColors.appTextPrimary
                entry.winRate?.let { it < 0.35 } == true -> AppColors.appLoss
                else -> Color(0xFFF97316)
            },
        )
        Box(contentAlignment = Alignment.Center) {
            if (isEntitlementsLoading) {
                CircularProgressIndicator(
                    modifier = Modifier.size(14.dp),
                    strokeWidth = 1.5.dp,
                    color = AppColors.appTextSecondary,
                )
            } else {
                Text(
                    netUnitsLabel(entry),
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium,
                    color = if (entry.netUnits >= 0) AppColors.appWin else AppColors.appLoss,
                    // Frosted, not hidden — iOS fills the plate with
                    // .ultraThinMaterial so the number is present but unreadable
                    // (AgentLeaderboard.swift:335-344). RenderEffect blur needs
                    // API 31, which is this app's minSdk, and the translucent
                    // plate below keeps it illegible regardless.
                    modifier = if (lockStats) Modifier.clearAndSetSemantics {}.blur(8.dp) else Modifier,
                )
            }
            // Lock overlay when the viewer can't see agent picks.
            if (!isEntitlementsLoading && lockStats) {
                Box(
                    Modifier
                        .matchParentSize()
                        .clip(RoundedCornerShape(4.dp))
                        .background(AppColors.appSurface.copy(alpha = 0.55f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        agentSymbol("lock.fill"),
                        contentDescription = "Units locked",
                        tint = AppColors.appTextSecondary,
                        modifier = Modifier.size(9.dp),
                    )
                }
            }
        }
        if (!lockStats && !isEntitlementsLoading) AgentTrendChart(entry.id, compact = true)
    }
}

private fun recordLabel(entry: AgentLeaderboardEntry): String {
    var s = "${entry.wins}-${entry.losses}"
    if (entry.pushes > 0) s += "-${entry.pushes}"
    return s
}

private fun netUnitsLabel(entry: AgentLeaderboardEntry): String {
    val sign = if (entry.netUnits >= 0) "+" else ""
    return String.format("%s%.2fu", sign, entry.netUnits)
}

// MARK: - Skeleton / empty / error

@Composable
private fun SkeletonRow() {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 18.dp)
            .heightIn(min = 82.dp)
            .shimmering(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        SkeletonCircle(diameter = 52.dp)
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            SkeletonBlock(width = 120.dp, height = 14.dp)
            SkeletonBlock(width = 60.dp, height = 10.dp)
        }
        Column(
            horizontalAlignment = Alignment.End,
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            SkeletonBlock(width = 44.dp, height = 12.dp)
            SkeletonBlock(width = 52.dp, height = 14.dp)
        }
    }
}

@Composable
private fun EmptyState() {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp)
            .padding(vertical = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(
            agentSymbol("trophy"),
            contentDescription = null,
            tint = AppColors.appTextSecondary,
            modifier = Modifier.size(48.dp),
        )
        Text(
            "No public agents yet",
            fontSize = 16.sp,
            fontWeight = FontWeight.SemiBold,
            color = AppColors.appTextSecondary,
        )
        Text(
            "Be the first to make your agent public!",
            fontSize = 13.sp,
            color = AppColors.appTextSecondary,
        )
    }
}

@Composable
private fun ErrorState(message: String, store: LeaderboardStore) {
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(
            agentSymbol("exclamationmark.triangle"),
            contentDescription = null,
            tint = AppColors.appTextSecondary,
            modifier = Modifier.size(40.dp),
        )
        Text(
            "Couldn't load leaderboard",
            fontSize = 16.sp,
            fontWeight = FontWeight.SemiBold,
            color = AppColors.appTextPrimary,
        )
        Text(message, fontSize = 13.sp, color = AppColors.appTextSecondary)
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(AccentGreen)
                .clickableNoRipple { scope.launch { store.refresh() } }
                .padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                agentSymbol("arrow.clockwise"),
                contentDescription = null,
                tint = Color.Black,
                modifier = Modifier.size(13.dp),
            )
            Text("Retry", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Color.Black)
        }
    }
}

// Rows/pills are whole-surface tappable with no ripple (iOS `.buttonStyle(.plain)`).
private fun Modifier.clickableNoRipple(onClick: () -> Unit): Modifier = composed {
    val interaction = remember { MutableInteractionSource() }
    clickable(interactionSource = interaction, indication = null, onClick = onClick)
}
