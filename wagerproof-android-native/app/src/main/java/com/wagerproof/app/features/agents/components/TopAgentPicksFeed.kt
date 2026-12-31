package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentColorPalette
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentTrendChart
import com.wagerproof.app.features.agents.LocalAgentForms
import com.wagerproof.app.features.agents.agentSymbol
import com.wagerproof.core.design.components.SkeletonBlock
import com.wagerproof.core.design.components.SkeletonCircle
import com.wagerproof.core.design.components.liquidGlassCapsule
import com.wagerproof.core.design.components.shimmering
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.Spacing
import com.wagerproof.core.models.AgentPerformance
import com.wagerproof.core.models.AgentSpriteIndex
import com.wagerproof.core.models.TopAgentPickFeedRow
import com.wagerproof.core.stores.FavoriteAgentsStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.TopAgentPicksFeedStore
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Grouped picks with a tappable agent header above each horizontal ticket rail. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun TopAgentPicksFeed(
    store: TopAgentPicksFeedStore,
    favorites: FavoriteAgentsStore,
    modifier: Modifier = Modifier,
    showsFilters: Boolean = true,
    pinnedHeader: @Composable () -> Unit = {},
    onAgentTap: (String) -> Unit,
    onPickTap: (TopAgentPickFeedRow) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var loadingPickId by remember { mutableStateOf<String?>(null) }

    // Debounced search — pump the store's applySearchText 250ms after typing settles.
    LaunchedEffect(store.searchText) {
        delay(250)
        store.applySearchText(store.searchText)
    }
    // Keep the store's local favorites in sync so the Favorites filter can union them.
    LaunchedEffect(favorites.favoriteIds) {
        store.localFavoriteIds = favorites.favoriteIds
    }

    val refreshing = store.loadState is LoadState.Loading && store.items.isNotEmpty()

    PullToRefreshBox(
        isRefreshing = refreshing,
        onRefresh = { scope.launch { store.refresh() } },
        modifier = modifier.fillMaxSize(),
    ) {
        LazyColumn(Modifier.fillMaxSize()) {
            // Optional header for callers displaying a scroll-pinned toolbar.
            stickyHeader(key = "pinnedHeader") { pinnedHeader() }

            if (showsFilters) {
                item(key = "filters") {
                    FilterRow(
                        selected = store.filterMode,
                        onSelect = { store.filterMode = it },
                        modifier = Modifier.padding(horizontal = Spacing.lg).padding(top = Spacing.sm, bottom = Spacing.md),
                    )
                }
            }

            val state = store.loadState
            val sections = store.sections
            when {
                (state is LoadState.Idle || state is LoadState.Loading) && store.items.isEmpty() -> {
                    items(count = 3) { SkeletonSection() }
                }
                state is LoadState.Failed -> {
                    item { ErrorState(state.message) { scope.launch { store.refresh() } } }
                }
                store.items.isEmpty() -> {
                    item { EmptyState(store) }
                }
                else -> {
                    itemsIndexed(sections) { index, section ->
                        AgentSectionView(
                            section = section,
                            loadingPickId = loadingPickId,
                            isFavorite = favorites.isFavorite(section.agentId),
                            onAgentTap = { onAgentTap(section.agentId) },
                            onFavoriteToggle = { favorites.toggle(section.agentId) },
                            onPickTap = { row ->
                                loadingPickId = row.id
                                onPickTap(row)
                                scope.launch {
                                    delay(500)
                                    if (loadingPickId == row.id) loadingPickId = null
                                }
                            },
                        )
                        // Trigger pagination when the last section renders.
                        LaunchedEffect(section.id, index == sections.lastIndex) {
                            if (index == sections.lastIndex) store.loadMore()
                        }
                    }
                    if (store.loadMoreState is LoadState.Loading) {
                        item {
                            Box(Modifier.fillMaxWidth().padding(vertical = Spacing.lg), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator()
                            }
                        }
                    }
                }
            }

            item { Spacer(Modifier.height(96.dp)) }
        }
    }
}

// MARK: - Filter row (segmented pills)

@Composable
private fun FilterRow(
    selected: TopAgentPicksFeedStore.FilterMode,
    onSelect: (TopAgentPicksFeedStore.FilterMode) -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptics = LocalHapticFeedback.current
    Row(modifier = modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        TopAgentPicksFeedStore.FilterMode.entries.forEach { mode ->
            val active = mode == selected
            Box(
                Modifier
                    .weight(1f)
                    .clip(CircleShape)
                    .then(if (active) Modifier.liquidGlassCapsule(AppColors.brandGreenBright) else Modifier.liquidGlassCapsule())
                    // iOS .sensoryFeedback(.selection, trigger: filterMode)
                    // (TopAgentPicksFeed.swift:92).
                    .clickable {
                        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onSelect(mode)
                    }
                    .padding(vertical = 8.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    mode.label,
                    color = if (active) AppColors.appTextPrimary else AppColors.appTextSecondary,
                    fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                )
            }
        }
    }
}

// MARK: - Per-agent section

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun AgentSectionView(
    section: TopAgentPicksFeedStore.AgentSection,
    loadingPickId: String?,
    isFavorite: Boolean,
    onAgentTap: () -> Unit,
    onFavoriteToggle: () -> Unit,
    onPickTap: (TopAgentPickFeedRow) -> Unit,
) {
    val header = section.rows.firstOrNull() ?: return
    val accent = AgentColorPalette.primary(header.agentAvatarColor)
    val sprite = LocalAgentForms.current[header.avatarId]?.spriteIndex ?: AgentSpriteIndex.forSeed(header.avatarId)
    val selection = com.wagerproof.app.features.agents.LocalAgentHero.current?.selection
    fun openAgent() {
        selection?.select(header.avatarId, "top:${header.id}", sprite, header.agentAvatarColor)
        onAgentTap()
    }
    var menuOpen by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth()) {
        Box {
            AgentHeader(
                section, header,
                Modifier.fillMaxWidth().combinedClickable(
                    onClick = ::openAgent,
                    onLongClickLabel = "Agent options",
                    onLongClick = { menuOpen = true },
                ).padding(horizontal = 18.dp, vertical = 14.dp),
            )
            DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                DropdownMenuItem(
                    text = { Text("View Agent") },
                    onClick = { menuOpen = false; openAgent() },
                    leadingIcon = { Icon(agentSymbol("person.crop.circle"), null) },
                )
                DropdownMenuItem(
                    text = { Text(if (isFavorite) "Remove from Favorites" else "Add to Favorites") },
                    onClick = { menuOpen = false; onFavoriteToggle() },
                    leadingIcon = { Icon(agentSymbol(if (isFavorite) "star.slash" else "star"), null) },
                )
            }
        }
        PicksRow(section, accent, loadingPickId, onPickTap, Modifier.padding(bottom = 12.dp))
    }
}

@Composable
private fun AgentHeader(
    section: TopAgentPicksFeedStore.AgentSection,
    header: TopAgentPickFeedRow,
    modifier: Modifier = Modifier,
) {
    val sports = section.rows.map { it.sport.label }.distinct().sorted().joinToString(" · ")
    val count = section.rows.size
    val performance = AgentPerformance(
        avatarId = header.avatarId,
        wins = header.agentWins, losses = header.agentLosses, pushes = header.agentPushes,
        netUnits = header.agentNetUnits, currentStreak = header.agentCurrentStreak,
    )

    Row(
        modifier = modifier, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        val sprite = LocalAgentForms.current[header.avatarId]?.spriteIndex ?: AgentSpriteIndex.forSeed(header.avatarId)
        AgentMascot(sprite, header.agentAvatarColor, 52.dp, identity = header.avatarId, heroId = "top:${header.id}", crownRank = header.agentRank)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                header.agentRank?.let { RankLabel(it) }
                Text(
                    header.agentName, color = AppColors.appTextPrimary, fontSize = 17.sp,
                    fontWeight = FontWeight.Medium, maxLines = 2, overflow = TextOverflow.Ellipsis,
                )
            }
            Text(
                "$sports · $count ${if (count == 1) "pick" else "picks"}",
                color = AppColors.appTextSecondary, fontSize = 14.sp, lineHeight = 19.sp,
            )
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
            val record = performance.recordLabel
            Text(
                if (performance.currentStreak == 0) record else "$record · ${performance.currentStreakLabel}",
                color = AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium,
            )
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                AgentTrendChart(header.avatarId, compact = true)
                Text(
                    performance.netUnitsLabel, fontSize = 14.sp,
                    color = if (performance.netUnits >= 0) AppColors.appWin else AppColors.appLoss,
                )
            }
        }
    }
}

@Composable
private fun PicksRow(
    section: TopAgentPicksFeedStore.AgentSection,
    accent: Color,
    loadingPickId: String?,
    onPickTap: (TopAgentPickFeedRow) -> Unit,
    modifier: Modifier = Modifier,
) {
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val room = maxWidth - 36.dp
        val card = if (LocalDensity.current.fontScale >= 1.2f) minOf(380.dp, room - 18.dp) else minOf(278.dp, room * 0.78f)
        // Not lazy inside a rail this short: every card takes the tallest one's height.
        Row(
            Modifier.horizontalScroll(rememberScrollState()).height(IntrinsicSize.Min).padding(horizontal = 18.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            section.rows.forEach { row ->
                Box(Modifier.width(card).fillMaxHeight()) {
                    AgentSlateCard(
                        row.asAgentPick, accent,
                        Modifier.fillMaxSize().clip(RoundedCornerShape(19.dp))
                            .clickable(role = Role.Button, onClickLabel = "Open the pick and reasoning") { onPickTap(row) },
                    )
                    if (loadingPickId == row.id) {
                        Box(
                            Modifier.matchParentSize().clip(RoundedCornerShape(19.dp)).background(Color.Black.copy(alpha = 0.4f)),
                            contentAlignment = Alignment.Center,
                        ) { CircularProgressIndicator(color = Color.White) }
                    }
                }
            }
        }
    }
}

// MARK: - Skeleton / empty / error

@Composable
private fun SkeletonSection() {
    Column(Modifier.fillMaxWidth()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 14.dp).shimmering(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SkeletonCircle(52.dp)
            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                SkeletonBlock(height = 14.dp, width = 140.dp)
                SkeletonBlock(height = 11.dp, width = 90.dp)
            }
        }
        LazyRow(
            Modifier.padding(top = 10.dp, bottom = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(Spacing.md),
            contentPadding = PaddingValues(horizontal = 18.dp, vertical = 4.dp),
        ) {
            items(3) { SkeletonBlock(height = 130.dp, width = 270.dp, cornerRadius = 19.dp) }
        }
    }
}

@Composable
private fun EmptyState(store: TopAgentPicksFeedStore) {
    val searching = store.appliedSearchText.isNotEmpty()
    val title = when {
        searching -> "No matches"
        store.filterMode == TopAgentPicksFeedStore.FilterMode.Top10 -> "No top picks yet"
        store.filterMode == TopAgentPicksFeedStore.FilterMode.Following -> "No followed agents"
        else -> "No favorites yet"
    }
    val icon = when {
        searching -> "magnifyingglass"
        store.filterMode == TopAgentPicksFeedStore.FilterMode.Top10 -> "sparkles"
        store.filterMode == TopAgentPicksFeedStore.FilterMode.Following -> "person.crop.circle.badge.plus"
        else -> "star"
    }
    val message = if (searching) {
        "Nothing matched “${store.appliedSearchText}”. Try a different agent, team, or pick."
    } else {
        store.filterMode.emptyMessage
    }
    Column(
        Modifier.fillMaxWidth().padding(top = Spacing.xl, start = Spacing.xl, end = Spacing.xl),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(agentSymbol(icon), null, tint = AppColors.appTextMuted, modifier = Modifier.size(44.dp))
        Text(title, color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold)
        Text(message, color = AppColors.appTextSecondary, fontSize = 14.sp)
    }
}

@Composable
private fun ErrorState(message: String, onRetry: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(top = Spacing.xl, start = Spacing.xl, end = Spacing.xl),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(agentSymbol("exclamationmark.triangle"), null, tint = AppColors.appPending, modifier = Modifier.size(44.dp))
        Text("Couldn't load feed", color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold)
        Text(message, color = AppColors.appTextSecondary, fontSize = 14.sp)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier
                .clip(CircleShape)
                .background(AppColors.brandGreenBright)
                .clickable(onClick = onRetry)
                .padding(horizontal = 16.dp, vertical = 8.dp),
        ) {
            Icon(agentSymbol("arrow.clockwise"), null, tint = Color(0xFF0B1010), modifier = Modifier.size(14.dp))
            Text("Retry", color = Color(0xFF0B1010), fontSize = 14.sp, fontWeight = FontWeight.Bold)
        }
    }
}
