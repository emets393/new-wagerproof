package com.wagerproof.app.features.gamecards

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.components.LocalMatchupStripVisible
import com.wagerproof.app.features.home.LocalMatchupAccessory
import com.wagerproof.app.features.home.MatchupAccessoryHeight
import com.wagerproof.core.design.components.LiquidGlassCapsule
import com.wagerproof.core.design.tokens.AppColors
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/**
 * Shared full-bleed paging detail engine — port of iOS `GameDetailCarousel.swift`.
 *
 * A [HorizontalPager] over the sport's sorted slate, starting at the tapped
 * game. Only the neighbours are pre-built: every page starts its own network
 * loads, so building the slate fetched props, splits and history for games nobody
 * opened. A floating matchup chip strip pins to the bottom when the slate has more
 * than one game; it hides while the reader scrolls down.
 */
@Composable
fun <G> GameDetailCarousel(
    games: List<G>,
    initialIndex: Int,
    background: @Composable (G) -> Unit,
    chip: @Composable (game: G, selected: Boolean, onTap: () -> Unit) -> Unit,
    page: @Composable (game: G, topInset: Dp, bottomInset: Dp) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (games.isEmpty()) return
    val density = LocalDensity.current
    // Bars + cutout, NOT safeDrawing: safeDrawing folds in the IME, so opening a
    // game from Search with the keyboard still up pushed the bottom strip (and
    // every page's bottom padding) a keyboard's height up the screen. A keyboard
    // must never move this chrome — iOS reads the container safe area, which is
    // the home indicator only.
    val barInsets = WindowInsets.systemBars.union(WindowInsets.displayCutout)
    val safeTop = with(density) { barInsets.getTop(density).toDp() }
    val safeBottom = with(density) { barInsets.getBottom(density).toDp() }
    val pagerState = rememberPagerState(
        initialPage = initialIndex.coerceIn(0, games.lastIndex),
        pageCount = { games.size },
    )
    val scope = rememberCoroutineScope()
    // Set when the page was opened from one specific pick on Home. It belongs to
    // the game that was tapped and to no other.
    val accessory = LocalMatchupAccessory.current
    val accessoryIndex = remember { initialIndex.coerceIn(0, games.lastIndex) }
    val stripHeight = if (games.size > 1) 44.dp else 0.dp
    // Android draws this route edge-to-edge and supplies its own 44dp floating
    // back control. Unlike SwiftUI's NavigationStack inset, safeTop here is
    // only the status bar, so subtracting 36dp put the date underneath both
    // the clock and back button. Start the hero immediately below that control.
    val heroTopInset = safeTop + 44.dp
    val stripBottomInset = if (safeBottom > 0.dp) safeBottom else 12.dp

    var isStripVisible by remember { mutableStateOf(true) }
    val setStripVisible = remember { { visible: Boolean -> isStripVisible = visible } }
    val haptic = LocalHapticFeedback.current
    LaunchedEffect(pagerState) {
        snapshotFlow { pagerState.currentPage }.drop(1).collect {
            isStripVisible = true
            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        }
    }

    Box(modifier.fillMaxSize().background(AppColors.appSurface)) {
        // One stationary aura BEHIND transparent pages. Only content moves during a
        // swipe while the colors cross-fade, and nothing tints the text above it.
        Box(
            Modifier
                .fillMaxWidth()
                .height(390.dp)
                .graphicsLayer {
                    alpha = 0.66f
                    compositingStrategy = CompositingStrategy.Offscreen
                }
                .drawWithContent {
                    drawContent()
                    drawRect(
                        brush = Brush.verticalGradient(0f to Color.White, 1f to Color.Transparent),
                        blendMode = BlendMode.DstIn,
                    )
                },
        ) {
            background(games[pagerState.currentPage.coerceIn(0, games.lastIndex)])
        }

        CompositionLocalProvider(LocalMatchupStripVisible provides setStripVisible) {
            HorizontalPager(
                state = pagerState,
                beyondViewportPageCount = 1,
                modifier = Modifier.fillMaxSize(),
            ) { index ->
                val accessoryInset = if (accessory != null && index == accessoryIndex) MatchupAccessoryHeight else 0.dp
                page(games[index], heroTopInset, safeBottom + stripHeight + 24.dp + accessoryInset)
            }
        }

        if (accessory != null && pagerState.currentPage == accessoryIndex) {
            Box(
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(start = 14.dp, end = 14.dp, bottom = stripBottomInset + if (games.size > 1) stripHeight + 8.dp else 0.dp),
            ) { accessory() }
        }

        AnimatedVisibility(
            visible = games.size > 1 && isStripVisible,
            enter = fadeIn(tween(240)) + slideInVertically(tween(240)) { it },
            exit = fadeOut(tween(240)) + slideOutVertically(tween(240)) { it },
            modifier = Modifier.align(Alignment.BottomCenter),
        ) {
            MatchupChipStrip(
                games = games,
                // Passed as a lambda so each chip reads the pager's page inside
                // its OWN composition — see MatchupChipStrip.
                currentIndex = { pagerState.currentPage },
                chip = chip,
                onSelect = { idx -> scope.launch { pagerState.animateScrollToPage(idx) } },
                modifier = Modifier
                    .padding(PaddingValues(start = 14.dp, end = 14.dp, bottom = stripBottomInset)),
            )
        }
    }
}

@Composable
private fun <G> MatchupChipStrip(
    games: List<G>,
    currentIndex: () -> Int,
    chip: @Composable (game: G, selected: Boolean, onTap: () -> Unit) -> Unit,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val listState = rememberLazyListState()
    // snapshotFlow, not LaunchedEffect(index): the strip itself never has to
    // recompose to follow the pager, and the flow re-collects on every settled
    // page even though the lambda identity is stable.
    LaunchedEffect(listState, games.size) {
        var firstEmission = true
        snapshotFlow { currentIndex().coerceIn(0, games.lastIndex) }.collect { idx ->
            // Centering needs a measured viewport; on the opening frame there
            // isn't one yet.
            if (listState.layoutInfo.viewportEndOffset == 0) {
                snapshotFlow { listState.layoutInfo.viewportEndOffset }.first { it > 0 }
            }
            val offset = listState.centerOffsetFor(idx)
            // iOS lands the opening matchup with a plain `scrollTo` and animates
            // only later changes (GameDetailCarousel.swift `.task` vs `.onChange`).
            if (firstEmission) {
                firstEmission = false
                listState.scrollToItem(idx, offset)
            } else {
                listState.animateScrollToItem(idx, offset)
            }
        }
    }
    LiquidGlassCapsule(
        modifier = modifier.height(44.dp),
        // The strip floats above independently scrolling game-detail cards.
        // Haze alone lets too much of those cards show through, visually merging
        // the switcher with the content beneath it. Keep the glass treatment,
        // but give this navigation surface a near-opaque base. It goes through
        // `scrim` because a .background() chained here would be painted UNDER
        // hazeEffect and never appear.
        scrim = AppColors.appSurfaceElevated.copy(alpha = MatchupStripSurfaceAlpha),
    ) {
        LazyRow(
            state = listState,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            itemsIndexed(games) { idx, game ->
                // The pager's page is read HERE, inside the item, so the snapshot
                // system invalidates each chip directly. Capturing the index in
                // the LazyRow content lambda instead left chips that were
                // composed as the strip scrolled holding the previous page, so
                // after a swipe no chip was marked current at all.
                chip(game, idx == currentIndex()) { onSelect(idx) }
            }
        }
    }
}

internal const val MatchupStripSurfaceAlpha = 0.92f

/**
 * Scroll offset that lands [index] in the middle of the strip rather than at its
 * leading edge — iOS scrolls the current chip with `anchor: .center`.
 */
private fun LazyListState.centerOffsetFor(index: Int): Int {
    val info = layoutInfo
    val visible = info.visibleItemsInfo
    val itemSize = visible.firstOrNull { it.index == index }?.size
        // Off-screen target: every chip is the same shape, so any visible one
        // estimates it well enough to center within a few pixels.
        ?: visible.takeIf { it.isNotEmpty() }?.map { it.size }?.average()?.toInt()
        ?: return 0
    return matchupStripCenterOffset(info.viewportEndOffset - info.viewportStartOffset, itemSize)
}

/** Pure half of [centerOffsetFor], split out so the math is unit-testable. */
internal fun matchupStripCenterOffset(viewport: Int, itemSize: Int): Int =
    if (viewport <= 0) 0 else -((viewport - itemSize) / 2)

/**
 * Matchup chip: awayLogo + "AWY @ HOM" + homeLogo. Current game = appPrimary
 * 20% fill capsule + 0.55 stroke; others clear at 0.7 opacity.
 */
@Composable
fun CarouselMatchupChip(
    awayLogoURL: String?,
    homeLogoURL: String?,
    awayAbbr: String,
    homeAbbr: String,
    selected: Boolean,
    sport: String,
    onTap: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val bg = if (selected) AppColors.appPrimary.copy(alpha = 0.20f) else androidx.compose.ui.graphics.Color.Transparent
    Row(
        modifier
            .clip(CircleShape)
            .background(bg)
            .then(if (selected) Modifier.border(1.dp, AppColors.appPrimary.copy(alpha = 0.55f), CircleShape) else Modifier)
            .semantics {
                this.selected = selected
                role = Role.Button
            }
            .clickable(onClick = onTap)
            .alpha(if (selected) 1f else 0.7f)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        GameCardTeamAvatar(sport = sport, team = awayAbbr, diameter = 18.dp, logoURL = awayLogoURL)
        Spacer(Modifier.width(5.dp))
        Text(
            "$awayAbbr @ $homeAbbr",
            // iOS dims the label on non-current matchups too, not just the capsule.
            color = if (selected) AppColors.appTextPrimary else AppColors.appTextSecondary,
            fontSize = 11.sp,
            fontWeight = FontWeight.Bold,
        )
        Spacer(Modifier.width(5.dp))
        GameCardTeamAvatar(sport = sport, team = homeAbbr, diameter = 18.dp, logoURL = homeLogoURL)
    }
}
