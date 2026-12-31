package com.wagerproof.app.features.outliers

import com.wagerproof.app.features.paywall.TierUpgradePrompt
import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.core.models.SubscriptionTier
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import com.wagerproof.app.features.home.PillButton
import com.wagerproof.app.features.home.SheetHeading
import com.wagerproof.app.features.home.SheetOption
import com.wagerproof.app.features.home.SheetTitle
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.gamecards.CFBTeamColors
import com.wagerproof.app.features.gamecards.NBATeams
import com.wagerproof.app.features.gamecards.TeamInitials
import com.wagerproof.app.features.components.InsetGroupedDivider
import com.wagerproof.app.features.components.InsetGroupedSection
import com.wagerproof.app.features.components.QuickFilterField
import com.wagerproof.app.features.components.SheetSearchField
import com.wagerproof.app.features.parlaygod.ParlayGodAccessState
import com.wagerproof.app.features.parlaygod.ParlayGodDetailSheet
import com.wagerproof.app.features.parlaygod.ParlayGodRail
import com.wagerproof.app.features.paywall.PaywallDialogHost
import com.wagerproof.core.design.components.liquidGlassCapsule
import com.wagerproof.core.design.components.rememberSnappingCarousel
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.Spacing
import com.wagerproof.core.models.CFBTeamAssets
import com.wagerproof.core.models.MLBTeams
import com.wagerproof.core.models.NCAABTeamAssets
import com.wagerproof.core.models.NFLTeamAssets
import com.wagerproof.core.models.OutliersTrendsCard
import com.wagerproof.core.models.OutliersTrendsGame
import com.wagerproof.core.models.OutliersTrendsMarketSection
import com.wagerproof.core.models.OutliersTrendsMatchupFilter
import com.wagerproof.core.models.OutliersTrendsSport
import com.wagerproof.core.models.OutliersTrendsSubject
import com.wagerproof.core.models.ParlayTicket
import com.wagerproof.core.services.RevenueCatService
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.OutliersTrendsStore
import kotlinx.coroutines.launch

/** Identifies the tapped trend card so it can be presented in the detail sheet. */
data class OutliersTrendSelection(
    val card: com.wagerproof.core.models.OutliersTrendsCard,
    val game: OutliersTrendsGame?,
) {
    val id: String get() = card.id
}

/**
 * Matchup-specific trends hub. A sticky filter pill row (sport / subject /
 * matchup) sits over per-market horizontal card carousels. Port of iOS
 * `OutliersTrendsView.swift`.
 *
 * // FIDELITY-WAIVER #234: iOS `LazyVStack(pinnedViews:[.sectionHeaders])` (glass
 * // pills the cards refract through) → a LazyColumn `stickyHeader` with glass
 * // pills over the same market carousels — the closest Compose equivalent.
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
fun OutliersTrendsView(
    store: OutliersTrendsStore,
    modifier: Modifier = Modifier,
) {
    val access = appGraph().proAccess
    if (!LocalFeatureGatePreview.current && !access.isLoading && !access.hasAccess(SubscriptionTier.PREMIUM)) FreeOutliers(modifier)
    else TieredAccessGate(SubscriptionTier.PREMIUM, "Betting Trends", includesLegacyFree = true) { OutliersTrendsViewContent(store, modifier) }
}

/** Below Premium: Parlay God stays open, and the filters and trends are behind one gate. */
@Composable
private fun FreeOutliers(modifier: Modifier = Modifier) {
    val parlayGod = appGraph().parlayGod
    val scope = rememberCoroutineScope()
    var selected by remember { mutableStateOf<ParlayTicket?>(null) }
    LaunchedEffect(Unit) { parlayGod.refreshIfNeeded() }
    LazyColumn(modifier.fillMaxWidth(), contentPadding = PaddingValues(Spacing.lg), verticalArrangement = Arrangement.spacedBy(Spacing.lg)) {
        item(key = "parlay-god") {
            ParlayGodRail(
                title = "Parlay God",
                tickets = parlayGod.slateTickets,
                isLoading = parlayGod.isLoading,
                sports = parlayGod.slateSports,
                emptyMessage = "No parlays are available yet. Check back when more lines post.",
                errorMessage = parlayGod.errorMessage,
                onRetry = { scope.launch { parlayGod.refreshIfNeeded(force = true) } },
                onTicketClick = { selected = it },
                modifier = Modifier.fillMaxWidth(),
                contentPadding = PaddingValues(0.dp),
            )
        }
        item(key = "trends-gate") {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { TierUpgradePrompt(SubscriptionTier.PREMIUM, "Outlier trends") }
        }
    }
    selected?.let { ParlayGodDetailSheet(ticket = it, onDismiss = { selected = null }) }
}

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun OutliersTrendsViewContent(
    store: OutliersTrendsStore,
    modifier: Modifier = Modifier,
) {
    val featurePreview = LocalFeatureGatePreview.current
    val graph = appGraph()
    val parlayGod = graph.parlayGod
    val scope = rememberCoroutineScope()
    var showMatchupPicker by remember { mutableStateOf(false) }
    var selectedTrend by remember { mutableStateOf<OutliersTrendSelection?>(null) }
    var selectedParlay by remember { mutableStateOf<ParlayTicket?>(null) }
    var showParlayPaywall by remember { mutableStateOf(false) }
    var quickFilterText by remember { mutableStateOf("") }

    val parlayAccess = when {
        graph.proAccess.isLoading -> ParlayGodAccessState.Resolving
        graph.proAccess.hasAccess(com.wagerproof.core.models.SubscriptionTier.PREMIUM) -> ParlayGodAccessState.Granted
        else -> ParlayGodAccessState.Locked
    }

    // Keep this on the always-mounted page container. The rail intentionally
    // renders nothing on a thin slate, so attaching the fetch to the rail would
    // leave the feature permanently empty on its first appearance.
    LaunchedEffect(Unit) {
        if (featurePreview) return@LaunchedEffect
 parlayGod.refreshIfNeeded() }

    // iOS `.onChange(of: store.sport)` — reset dependent filters + refetch. Skip
    // the initial composition so we don't refetch what the root screen already loaded.
    var firstSport by remember { mutableStateOf(true) }
    LaunchedEffect(store.sport) {
        if (featurePreview) return@LaunchedEffect

        if (firstSport) {
            firstSport = false
            return@LaunchedEffect
        }
        store.onSportChanged()
        store.subject = store.sport.allowedSubjects.firstOrNull() ?: OutliersTrendsSubject.ALL
        store.refresh()
    }

    var activeQuickFilter by remember { mutableStateOf("") }
    LaunchedEffect(quickFilterText) {
        if (quickFilterText.isNotBlank()) kotlinx.coroutines.delay(160)
        activeQuickFilter = quickFilterText.trim()
    }
    var bySample by remember { mutableStateOf(false) }
    var market by remember(store.sport) { mutableStateOf<String?>(null) }
    var showSort by remember { mutableStateOf(false) }
    val gamesById = remember(store.games) { store.games.associateBy { it.id } }
    val all = store.marketSections
    val defaultSubject = store.sport.allowedSubjects.firstOrNull() ?: OutliersTrendsSubject.ALL
    val hasPill = store.subject != defaultSubject || store.matchupFilter != OutliersTrendsMatchupFilter.AllGames || market != null
    fun reset(clearSearch: Boolean) {
        store.subject = defaultSubject
        store.matchupFilter = OutliersTrendsMatchupFilter.AllGames
        market = null
        if (clearSearch) { quickFilterText = ""; bySample = false }
    }
    LaunchedEffect(all, store.isLoading) {
        if (!store.isLoading && all.none { it.id == market }) market = null
    }
    val source = remember(all, market) {
        if (market == null) all else all.filter { it.id == market }
    }
    val sections by androidx.compose.runtime.produceState(remember(source) { source.map { it.copy(cards = it.cards.take(OutliersTrendsStore.sectionCardCap)) } },
        source, gamesById, activeQuickFilter, bySample) {
        val query = HomeFeedFormat.fold(activeQuickFilter)
        val sample = bySample
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
            filteredSections(source, query, gamesById, sample)
        }
    }
    if (showSort) {
        ModalBottomSheet(onDismissRequest = { showSort = false }, containerColor = AppColors.appSurface) {
            LazyColumn {
                item {
                    SheetTitle("Sort and filter") { showSort = false }
                    SheetHeading("Sort")
                    SheetOption("Strongest Trend", !bySample) { bySample = false }
                    SheetOption("Largest Sample", bySample) { bySample = true }
                    if (all.isNotEmpty()) SheetHeading("Pick types")
                }
                items(all) { section ->
                    SheetOption(section.title, market == section.id) { market = if (market == section.id) null else section.id }
                }
                item {
                    SheetOption("Reset filters", false, AppColors.appLoss) { reset(true) }
                }
            }
        }
    }
    val onRetry: () -> Unit = { scope.launch { store.refresh() } }

    LazyColumn(
        modifier = modifier.fillMaxWidth(),
        contentPadding = PaddingValues(bottom = Spacing.md),
    ) {
        stickyHeader {
            FilterPills(
                store = store,
                quickFilterText = quickFilterText,
                onQuickFilterText = { quickFilterText = it },
                onOpenMatchup = { showMatchupPicker = true },
                hasPill = hasPill, defaultSubject = defaultSubject, onReset = { reset(false) },
                sortActive = bySample || market != null, onSort = { showSort = true },
                market = market, onMarket = { market = if (market == it) null else it },
            )
        }

        // The page-level perfect-streak category leads the content exactly as
        // it does on iOS. A Quick Filter narrows trend cards, so the slate-wide
        // rail gets out of the way while that field is active.
        if (activeQuickFilter.isEmpty() && !hasPill) {
            item(key = "parlay-god") {
                ParlayGodRail(
                    title = "Parlay God",
                    tickets = parlayGod.slateTickets,
                    isLoading = parlayGod.isLoading,
                    sports = parlayGod.slateSports,
                    errorMessage = parlayGod.errorMessage,
                    onRetry = { scope.launch { parlayGod.refreshIfNeeded(force = true) } },
                    onTicketClick = { selectedParlay = it },
                    accessState = parlayAccess,
                    onRequestPro = { showParlayPaywall = true },
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = Spacing.lg)
                        .padding(top = 4.dp, bottom = Spacing.lg),
                    contentPadding = PaddingValues(0.dp),
                )
            }
        }

        when {
            !store.sport.hasTrendsData -> item { ComingSoonState(store.sport) }

            store.loadState is LoadState.Failed && store.slateGames.isEmpty() ->
                item { ErrorState((store.loadState as LoadState.Failed).message, onRetry) }

            store.isLoadingTrends && sections.isEmpty() -> item { LoadingState() }

            store.lastError != null && sections.isEmpty() ->
                item { ErrorState(store.lastError!!, onRetry) }

            sections.isEmpty() -> item {
                EmptyState(activeQuickFilter)
                if (hasPill || activeQuickFilter.isNotEmpty()) SheetOption("Clear filters", false, AppColors.appPrimary) { reset(true) }
            }

            else -> {
                itemsIndexed(sections, key = { _, s -> s.id }) { index, section ->
                    SectionBlock(
                        section = section,
                        sport = store.sport,
                        gamesById = gamesById,
                        topPadding = if (index == 0) 4.dp else 22.dp,
                        onCardTap = { selectedTrend = it },
                    )
                }
                if (store.isLoadingTrends) item { UpdatingIndicator() }
            }
        }
    }

    if (showMatchupPicker) {
        MatchupPickerSheet(
            sport = store.sport,
            games = store.games,
            selection = store.matchupFilter,
            onSelect = { store.matchupFilter = it },
            onDismiss = { showMatchupPicker = false },
        )
    }

    selectedTrend?.let { selection ->
        DisposableEffect(selection.id) {
            onDispose { graph.reviewPrompts.recordResearchDetailViewed() }
        }
        OutliersTrendDetailSheet(
            card = selection.card,
            sport = store.sport,
            game = selection.game,
            onDismiss = { selectedTrend = null },
        )
    }

    selectedParlay?.let { ticket ->
        ParlayGodDetailSheet(ticket = ticket, onDismiss = { selectedParlay = null })
    }

    PaywallDialogHost(
        show = showParlayPaywall,
        placementId = RevenueCatService.Placement.GENERIC_FEATURE,
        onDismiss = { showParlayPaywall = false },
    )
}

// MARK: - Quick Filter
//
// Ported from iOS `OutliersTrendsView.cardMatches` (:423-443). A trend card is
// mostly prose — the headline number lives in `rows[].text`, the book/price in
// `bettingLines[]` — so the query is matched against the WHOLE card, not just
// its subject. That is what lets "referee", "under", "DraftKings" or "+140" all
// find something on a board of ~8 markets × 24 cards.

/**
 * Drop cards that don't match [query], then drop sections that emptied out.
 * Pure — unit-tested in `OutliersTrendsQuickFilterTest`.
 */
internal fun filteredSections(
    sections: List<OutliersTrendsMarketSection>,
    query: String,
    games: Map<String, OutliersTrendsGame> = emptyMap(),
    bySample: Boolean = false,
): List<OutliersTrendsMarketSection> {
    if (query.isEmpty() && !bySample && sections.all { it.cards.size <= OutliersTrendsStore.sectionCardCap }) return sections
    val order = if (bySample) compareByDescending<OutliersTrendsCard> { it.trendSampleN }.thenByDescending { it.trendValue }
                else compareByDescending<OutliersTrendsCard> { it.trendValue }.thenByDescending { it.trendSampleN }
    return sections.mapNotNull { section ->
        val matching = section.cards.filter { query.isEmpty() || cardMatches(it, query, games[it.gameId]) }
            .sortedWith(order).take(OutliersTrendsStore.sectionCardCap)
        if (matching.isEmpty()) {
            null
        } else {
            // Copy rather than mutate: `marketSections` is the store's memoized
            // value and is shared with the Search tab's trend results.
            OutliersTrendsMarketSection(
                marketKey = section.marketKey,
                title = section.title,
                cards = matching,
            )
        }
    }
}

/** [query] must already be trimmed + lowercased. */
internal fun cardMatches(card: OutliersTrendsCard, query: String, game: OutliersTrendsGame? = null): Boolean {
    val searchable = buildString {
        if (game != null) append(listOf(game.awayTeam, game.homeTeam, game.awayAb, game.homeAb).joinToString(" ")).append(' ')
        append(card.subjectName).append(' ')
        append(card.subjectDetail.orEmpty()).append(' ')
        append(card.teamAbbr.orEmpty()).append(' ')
        append(card.matchupLabel).append(' ')
        append(card.betTypeLabel).append(' ')
        append(card.lineContext.orEmpty()).append(' ')
        card.rows.forEach { row ->
            append(row.text).append(' ')
            row.coverageNote?.let { append(it).append(' ') }
        }
        card.bettingLines.forEach { line ->
            append(line.label).append(' ')
            append(line.lineText).append(' ')
            append(line.oddsText.orEmpty()).append(' ')
            append(line.bookName.orEmpty()).append(' ')
            append(line.teamAbbr.orEmpty()).append(' ')
        }
    }
    val text = HomeFeedFormat.fold(searchable)
    return query.split(' ').all { it in text }
}

// MARK: - Filter pills

@Composable
private fun FilterPills(
    store: OutliersTrendsStore,
    quickFilterText: String,
    onQuickFilterText: (String) -> Unit,
    onOpenMatchup: () -> Unit,
    hasPill: Boolean, defaultSubject: OutliersTrendsSubject, onReset: () -> Unit,
    sortActive: Boolean, onSort: () -> Unit, market: String?, onMarket: (String) -> Unit,
) {
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    Column(Modifier.fillMaxWidth().background(AppColors.appSurface).padding(bottom = 4.dp)) {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            QuickFilterField(
                value = quickFilterText, onValueChange = onQuickFilterText,
                accessibilityLabel = "Search outliers", placeholder = "Search teams, players…",
                imeAction = androidx.compose.ui.text.input.ImeAction.Search,
                modifier = Modifier.weight(1f),
            )
            IconButton(onClick = { focus.clearFocus(); onSort() }, modifier = Modifier.size(48.dp)) {
                Icon(AppIcon.ARROW_UP_ARROW_DOWN.imageVector, "Sort and filter",
                    tint = if (sortActive) AppColors.appPrimary else AppColors.appTextSecondary, modifier = Modifier.size(20.dp))
            }
        }
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            SportPill(store)
            if (store.sport.hasTrendsData) {
                PillButton("All", !hasPill, "all", true, "outliers", onReset)
                store.marketSections.firstOrNull { it.id == market }?.let {
                    PillButton(it.title, true, it.id, namespace = "outliers") { onMarket(it.id) }
                }
                store.sport.allowedSubjects.filter { it != defaultSubject }.sortedByDescending { it == store.subject }.forEach { subject ->
                    PillButton(subject.label, store.subject == subject, subject.name, namespace = "outliers") {
                        store.subject = if (store.subject == subject) defaultSubject else subject
                    }
                }
                MatchupPill(store) { focus.clearFocus(); onOpenMatchup() }
                store.marketSections.filter { it.id != market }.forEach {
                    PillButton(it.title, false, it.id, namespace = "outliers") { onMarket(it.id) }
                }
            }
        }
    }
}

@Composable
private fun SportPill(store: OutliersTrendsStore) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        PillLabel(icon = sportIcon(store.sport), text = store.sport.label) { expanded = true }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            OutliersTrendsSport.values().forEach { s ->
                DropdownMenuItem(
                    text = { Text(s.label) },
                    leadingIcon = { Icon(sportIcon(s), null, modifier = Modifier.size(18.dp)) },
                    onClick = { store.sport = s; expanded = false },
                )
            }
        }
    }
}

@Composable
private fun MatchupPill(store: OutliersTrendsStore, onOpen: () -> Unit) {
    val filter = store.matchupFilter
    val game = (filter as? OutliersTrendsMatchupFilter.Game)?.let { f ->
        store.games.firstOrNull { it.id == f.id }
    }
    if (game != null) {
        PillContainer(onClick = onOpen) {
            DiagonalMatchupLogos(
                sport = store.sport,
                awayTeam = matchupLogoIdentifier(store.sport, game, away = true),
                homeTeam = matchupLogoIdentifier(store.sport, game, away = false),
                size = 21.dp,
            )
            Text(
                matchupPillText(store.sport, game),
                color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Bold,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            PillChevron()
        }
    } else {
        PillLabel(icon = AppIcon.SQUARE_GRID_2X2_FILL.imageVector, text = "All games", onClick = onOpen)
    }
}

@Composable
private fun PillLabel(icon: ImageVector, text: String, onClick: () -> Unit) {
    PillContainer(onClick = onClick) {
        Icon(icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(14.dp))
        Text(
            text, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Bold, maxLines = 1,
        )
        PillChevron()
    }
}

@Composable
private fun PillContainer(onClick: () -> Unit, content: @Composable () -> Unit) {
    Row(
        // Same capsule material as the QuickFilterField pinned directly above.
        Modifier
            .height(36.dp)
            .liquidGlassCapsule(null)
            .clickable { onClick() }
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        content()
    }
}

@Composable
private fun PillChevron() {
    Icon(
        AppIcon.CHEVRON_DOWN.imageVector,
        contentDescription = null,
        tint = AppColors.appTextMuted,
        modifier = Modifier.size(9.dp),
    )
}

private fun sportIcon(sport: OutliersTrendsSport): ImageVector = when (sport) {
    OutliersTrendsSport.NFL, OutliersTrendsSport.NCAAF -> AppIcon.FOOTBALL_FILL.imageVector
    OutliersTrendsSport.MLB -> AppIcon.FIGURE_BASEBALL.imageVector
    OutliersTrendsSport.NBA, OutliersTrendsSport.NCAAB -> AppIcon.BASKETBALL.imageVector
}

private fun subjectIcon(subject: OutliersTrendsSubject): ImageVector = when (subject) {
    OutliersTrendsSubject.ALL -> outlierSymbol("square.grid.2x2.fill", AppIcon.SQUARE_GRID_2X2_FILL.imageVector)
    OutliersTrendsSubject.TEAMS -> outlierSymbol("shield.lefthalf.filled", AppIcon.SHIELD_FILL.imageVector)
    OutliersTrendsSubject.COACHES -> outlierSymbol("person.fill", AppIcon.PERSON.imageVector)
    OutliersTrendsSubject.REFS -> outlierSymbol("flag.fill")
    OutliersTrendsSubject.PLAYERS -> outlierSymbol("figure.run")
}

/** CFB and NCAAB logos resolve off the school name; NFL, NBA, and MLB off the abbreviation. */
private fun matchupLogoIdentifier(sport: OutliersTrendsSport, game: OutliersTrendsGame, away: Boolean): String =
    when (sport) {
        OutliersTrendsSport.NCAAF, OutliersTrendsSport.NCAAB -> if (away) game.awayTeam else game.homeTeam
        else -> if (away) game.awayAb else game.homeAb
    }

private fun matchupPillText(sport: OutliersTrendsSport, game: OutliersTrendsGame): String {
    val away = if (sport == OutliersTrendsSport.NCAAF) CFBTeamAssets.abbr(game.awayTeam) else game.awayAb
    val home = if (sport == OutliersTrendsSport.NCAAF) CFBTeamAssets.abbr(game.homeTeam) else game.homeAb
    return "$away @ $home"
}

// MARK: - Market sections

@Composable
private fun SectionBlock(
    section: OutliersTrendsMarketSection,
    sport: OutliersTrendsSport,
    gamesById: Map<String, OutliersTrendsGame>,
    topPadding: Dp,
    onCardTap: (OutliersTrendSelection) -> Unit,
) {
    Column(
        Modifier.padding(top = topPadding),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            Modifier.padding(horizontal = Spacing.lg),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(marketIcon(section.marketKey), null, tint = AppColors.appTextSecondary, modifier = Modifier.size(12.dp))
            Text(
                section.title.uppercase(),
                color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
            )
        }
        val railState = rememberLazyListState()
        LazyRow(
            state = railState,
            flingBehavior = rememberSnappingCarousel(railState),
            contentPadding = PaddingValues(horizontal = Spacing.lg),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(section.cards, key = { it.id }) { card ->
                val game = gamesById[card.gameId]
                Box(
                    Modifier
                        .width(300.dp)
                        .clickable { onCardTap(OutliersTrendSelection(card, game)) },
                ) {
                    OutliersTrendCard(card = card, sport = sport, game = game)
                }
            }
        }
    }
}

/** SF Symbol per bet-type — ported verbatim from iOS, routed through [outlierSymbol]. */
private fun marketIcon(marketKey: String): ImageVector = when (marketKey) {
    "spread", "rl", "f5_rl" -> outlierSymbol("arrow.left.and.right", AppIcon.ARROW_LEFT_ARROW_RIGHT.imageVector)
    "moneyline", "ml", "f5_ml" -> outlierSymbol("dollarsign.circle.fill", AppIcon.DOLLARSIGN_CIRCLE_FILL.imageVector)
    "total", "ou", "f5_ou" -> outlierSymbol("sum", AppIcon.SUM.imageVector)
    "team_total" -> outlierSymbol("person.2.fill", AppIcon.PERSON_2_FILL.imageVector)
    "h1_spread" -> outlierSymbol("clock.arrow.trianglehead.counterclockwise.rotate.90", AppIcon.CLOCK_ARROW_CIRCLEPATH.imageVector)
    "h1_total" -> outlierSymbol("clock.badge.checkmark", AppIcon.CLOCK_BADGE.imageVector)
    "player_anytime_td" -> outlierSymbol("figure.run.circle.fill")
    "player_rush_yds" -> outlierSymbol("figure.run")
    "player_reception_yds" -> outlierSymbol("arrow.down.right.circle.fill")
    "player_receptions" -> outlierSymbol("hand.raised.fill")
    "player_pass_yds" -> outlierSymbol("paperplane.fill")
    "player_pass_tds" -> outlierSymbol("trophy.fill", AppIcon.TROPHY_FILL.imageVector)
    else -> outlierSymbol("chart.line.uptrend.xyaxis", AppIcon.CHART_LINE_UPTREND.imageVector)
}

// MARK: - States

@Composable
private fun UpdatingIndicator() {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = AppColors.appPrimary)
        Text("Updating trends…", color = AppColors.appTextSecondary, fontSize = 12.sp)
    }
}

@Composable
private fun ComingSoonState(sport: OutliersTrendsSport) {
    CenteredState {
        Icon(
            outlierSymbol("chart.line.uptrend.xyaxis", AppIcon.CHART_LINE_UPTREND.imageVector),
            null, tint = AppColors.appTextMuted, modifier = Modifier.size(34.dp),
        )
        Text("Trends coming soon", color = AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        Text(
            "${sport.label} situational betting trends aren't live yet.",
            color = AppColors.appTextSecondary, fontSize = 13.sp, textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun EmptyState(activeQuickFilter: String) {
    CenteredState {
        Icon(
            outlierSymbol("line.3.horizontal.decrease.circle", AppIcon.LINE_3_HORIZONTAL_DECREASE_CIRCLE.imageVector),
            null, tint = AppColors.appTextMuted, modifier = Modifier.size(34.dp),
        )
        Text("No trends match", color = AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        Text(
            // A query is the control the user just touched, so point them at it
            // rather than at the pills they didn't change.
            if (activeQuickFilter.isEmpty()) {
                "Try a different matchup or subject — or check back when the slate fills in."
            } else {
                "Try another team, player, matchup, or market."
            },
            color = AppColors.appTextSecondary, fontSize = 13.sp, textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun ErrorState(message: String, onRetry: () -> Unit) {
    CenteredState {
        Icon(
            outlierSymbol("exclamationmark.triangle", AppIcon.EXCLAMATION_TRIANGLE.imageVector),
            null, tint = AppColors.appTextMuted, modifier = Modifier.size(34.dp),
        )
        Text("Couldn't load trends", color = AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        Text(message, color = AppColors.appTextSecondary, fontSize = 13.sp, textAlign = TextAlign.Center)
        Button(
            onClick = onRetry,
            colors = ButtonDefaults.buttonColors(containerColor = AppColors.appPrimary, contentColor = AppColors.appTextInverse),
        ) { Text("Retry") }
    }
}

@Composable
private fun CenteredState(content: @Composable () -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = Spacing.lg, vertical = 48.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) { content() }
}

@Composable
private fun LoadingState() {
    Column(
        Modifier.padding(top = 4.dp),
        verticalArrangement = Arrangement.spacedBy(22.dp),
    ) {
        repeat(3) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    Modifier.padding(horizontal = Spacing.lg),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(Modifier.size(14.dp).clip(RoundedCornerShape(4.dp)).background(Color.White.copy(alpha = 0.35f)))
                    com.wagerproof.core.design.components.SkeletonBlock(height = 12.dp, width = 110.dp)
                }
                // Same gutter as the real rail below it, so placeholders don't
                // shift sideways when the cards land (iOS gives its Outliers
                // loading shimmer the same treatment).
                LazyRow(
                    userScrollEnabled = false,
                    contentPadding = PaddingValues(horizontal = Spacing.lg),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    items(3) { OutliersTrendCardShimmer(Modifier.width(300.dp)) }
                }
            }
        }
    }
}

// MARK: - Matchup picker

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MatchupPickerSheet(
    sport: OutliersTrendsSport,
    games: List<OutliersTrendsGame>,
    selection: OutliersTrendsMatchupFilter,
    onSelect: (OutliersTrendsMatchupFilter) -> Unit,
    onDismiss: () -> Unit,
) {
    var query by remember { mutableStateOf("") }
    val filtered = remember(query, games) {
        val trimmed = query.trim()
        if (trimmed.isEmpty()) games
        else games.filter { g ->
            listOf(g.awayTeam, g.homeTeam, g.awayAb, g.homeAb).any { it.contains(trimmed, ignoreCase = true) }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = AppColors.appSurfaceElevated,
        dragHandle = { BottomSheetDefaults.DragHandle() },
    ) {
        Column(Modifier.fillMaxWidth().padding(horizontal = Spacing.lg).padding(bottom = 24.dp)) {
            Text(
                "Select matchup",
                color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold,
                modifier = Modifier.padding(vertical = 8.dp),
            )
            SheetSearchField(query, { query = it }, "Search teams")
            Spacer(Modifier.height(12.dp))
            Column(Modifier.heightIn(max = 460.dp).verticalScroll(rememberScrollState())) {
                InsetGroupedSection {
                    MatchupPickerRow(
                        selected = selection is OutliersTrendsMatchupFilter.AllGames,
                        onClick = { onSelect(OutliersTrendsMatchupFilter.AllGames); onDismiss() },
                    ) {
                        Icon(AppIcon.SQUARE_GRID_2X2_FILL.imageVector, null, tint = AppColors.appPrimary, modifier = Modifier.size(20.dp))
                        Text("All games", color = AppColors.appTextPrimary, fontSize = 15.sp)
                    }
                    if (filtered.isNotEmpty()) InsetGroupedDivider()
                    // MLB is capped to today's slate; the others list the week.
                    filtered.forEachIndexed { index, game ->
                        val isSelected = (selection as? OutliersTrendsMatchupFilter.Game)?.id == game.id
                        MatchupPickerRow(
                            selected = isSelected,
                            onClick = { onSelect(OutliersTrendsMatchupFilter.Game(game.id)); onDismiss() },
                        ) {
                            DiagonalMatchupLogos(
                                sport = sport,
                                awayTeam = matchupLogoIdentifier(sport, game, away = true),
                                homeTeam = matchupLogoIdentifier(sport, game, away = false),
                                size = 30.dp,
                            )
                            Column(verticalArrangement = Arrangement.spacedBy(1.dp), modifier = Modifier.weight(1f)) {
                                Text(
                                    teamName(sport, game, away = true),
                                    color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    "@ ${teamName(sport, game, away = false)}",
                                    color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Medium,
                                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        if (index != filtered.lastIndex) InsetGroupedDivider()
                    }
                }
            }
        }
    }
}

@Composable
private fun MatchupPickerRow(
    selected: Boolean,
    onClick: () -> Unit,
    content: @Composable () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().clickable { onClick() }.padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        content()
        Spacer(Modifier.weight(1f))
        if (selected) {
            Icon(AppIcon.CHECKMARK.imageVector, null, tint = AppColors.appPrimary, modifier = Modifier.size(18.dp))
        }
    }
}

private fun teamName(sport: OutliersTrendsSport, game: OutliersTrendsGame, away: Boolean): String {
    val full = if (away) game.awayTeam else game.homeTeam
    return when (sport) {
        OutliersTrendsSport.NCAAF -> CFBTeamAssets.displayName(full)
        OutliersTrendsSport.MLB -> MLBTeams.nickname(full)
        OutliersTrendsSport.NBA, OutliersTrendsSport.NCAAB -> full
        OutliersTrendsSport.NFL -> NFLTeamAssets.nickname(full)
    }
}

// MARK: - Diagonal matchup logos

/**
 * Two team discs on a diagonal (away upper-left, home lower-right) — the matchup
 * motif reused for the filter pill + picker rows.
 * // FIDELITY-WAIVER #235: iOS `LiquidGlassMergeContainer` + `teamGlassDisc` →
 * // two [OutlierGlassTeamAvatar]s offset diagonally (no glass blob merge).
 */
@Composable
private fun DiagonalMatchupLogos(
    sport: OutliersTrendsSport,
    awayTeam: String,
    homeTeam: String,
    size: Dp,
) {
    val off = size * 0.48f
    Box(Modifier.size(size + off)) {
        OutlierGlassTeamAvatar(
            logoUrl = diagonalLogoUrl(awayTeam, sport),
            initials = TeamInitials.from(awayTeam),
            primary = matchupTint(awayTeam, sport, away = true),
            size = size,
            modifier = Modifier.align(Alignment.TopStart),
        )
        OutlierGlassTeamAvatar(
            logoUrl = diagonalLogoUrl(homeTeam, sport),
            initials = TeamInitials.from(homeTeam),
            primary = matchupTint(homeTeam, sport, away = false),
            size = size,
            modifier = Modifier.align(Alignment.BottomEnd),
        )
    }
}

private fun matchupTint(team: String, sport: OutliersTrendsSport, away: Boolean): Color = when (sport) {
    OutliersTrendsSport.NBA -> NBATeams.colorPair(team).primary
    OutliersTrendsSport.NCAAB -> CFBTeamColors.colorPair(team).primary
    else -> OutlierTeamPalette.color(
        team,
        sport.league(),
        if (away) OutlierTeamPalette.Slot.away else OutlierTeamPalette.Slot.home,
    )
}

private fun diagonalLogoUrl(team: String, sport: OutliersTrendsSport): String? = when (sport) {
    OutliersTrendsSport.NCAAF -> CFBTeamAssets.logo(team)
    OutliersTrendsSport.NCAAB -> NCAABTeamAssets.logo(team) ?: CFBTeamAssets.logo(team)
    OutliersTrendsSport.MLB -> MLBTeams.logoUrl(team)
    OutliersTrendsSport.NBA -> NBATeams.logoURL(team)
    OutliersTrendsSport.NFL -> NFLTeamAssets.logo(team)
}
