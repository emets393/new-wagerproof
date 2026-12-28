package com.wagerproof.app.features.components

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.gamecards.MatchupHelp
import com.wagerproof.app.features.gamecards.MatchupInfoButton
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import kotlinx.coroutines.launch

/** True inside a matchup page, where [WidgetCollapsingSection] drops its card and gains help. */
internal val LocalMatchupSurface = staticCompositionLocalOf { false }

/** Lets a matchup page hide the floating game strip while the reader scrolls down. */
internal val LocalMatchupStripVisible = staticCompositionLocalOf<(Boolean) -> Unit> { {} }

/** Ordered sections of one matchup page. A keyed section can be scrolled to with [jump]. */
class MatchupSections internal constructor(private val scrollTo: (Int) -> Unit) {
    internal class Section(val key: String?, val content: @Composable () -> Unit)

    internal val sections = mutableListOf<Section>()

    fun item(key: String? = null, content: @Composable () -> Unit) {
        sections += Section(key, content)
    }

    fun jump(key: String) {
        val index = sections.indexOfFirst { it.key == key }
        // The hero is list item 0.
        if (index >= 0) scrollTo(index + 1)
    }
}

/** Space the pinned bar takes, and where it sits against the page's top inset. */
private val CompactHeight = 52.dp
private val CompactTopLift = 40.dp

/**
 * Matchup-page scroll engine, matching iOS. The expanded [hero] scrolls away with
 * the page while it shrinks and fades, and [compact] takes its place beside the
 * floating back button. Tapping the pinned bar returns to the top.
 *
 * The page paints no background: GameDetailCarousel owns one fixed aura behind
 * every page, so team color does not slide with a swipe. Rows fade out under the
 * bar through an alpha mask instead of an opaque block, which would cut that aura.
 */
@Composable
fun MatchupWidgetScroll(
    topInset: Dp,
    bottomInset: Dp,
    modifier: Modifier = Modifier,
    hero: @Composable () -> Unit,
    compact: @Composable () -> Unit,
    content: MatchupSections.() -> Unit,
) {
    val listState = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val minimumRange = with(density) { 60.dp.toPx() }
    val compactPx = with(density) { CompactHeight.toPx() }
    val barTop = topInset - CompactTopLift
    val barBottomPx = with(density) { (barTop + CompactHeight).toPx() }
    val jumpOffset = with(density) { -(CompactHeight - CompactTopLift).roundToPx() }

    fun scrollTo(index: Int) {
        scope.launch {
            if (reduceMotion) listState.scrollToItem(index, jumpOffset) else listState.animateScrollToItem(index, jumpOffset)
        }
    }

    // Read only inside draw lambdas, so a scroll frame never recomposes the page.
    val collapse = remember(listState, minimumRange, compactPx) {
        derivedStateOf {
            if (listState.firstVisibleItemIndex > 0) 1f
            else {
                val height = listState.layoutInfo.visibleItemsInfo.firstOrNull { it.index == 0 }?.size ?: 0
                (listState.firstVisibleItemScrollOffset / (height - compactPx).coerceAtLeast(minimumRange)).coerceIn(0f, 1f)
            }
        }
    }
    val isPinned by remember(collapse) { derivedStateOf { collapse.value > 0.7f } }

    val setStripVisible = LocalMatchupStripVisible.current
    val stripScroll = remember(setStripVisible) {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                // The dead zone ignores finger jitter, which made the strip flicker.
                if (available.y < -4f) setStripVisible(false) else if (available.y > 4f) setStripVisible(true)
                return Offset.Zero
            }
        }
    }
    val sections = MatchupSections(::scrollTo).apply(content).sections

    CompositionLocalProvider(LocalMatchupSurface provides true) {
        Box(modifier.fillMaxSize().nestedScroll(stripScroll)) {
            LazyColumn(
                state = listState,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                    .drawWithContent {
                        drawContent()
                        val covered = Color.Black.copy(alpha = 1f - collapse.value)
                        drawRect(
                            Brush.verticalGradient(
                                0f to covered,
                                0.8f to covered,
                                1f to Color.Black,
                                endY = barBottomPx + 14.dp.toPx(),
                            ),
                            blendMode = BlendMode.DstIn,
                        )
                    },
                contentPadding = PaddingValues(top = topInset, bottom = bottomInset),
            ) {
                item(key = "hero") {
                    Box(
                        Modifier.graphicsLayer {
                            val p = collapse.value
                            alpha = 1f - ((p - 0.15f) / 0.58f).coerceIn(0f, 1f)
                            if (!reduceMotion) {
                                transformOrigin = TransformOrigin(0.5f, 0f)
                                scaleX = 1f - 0.26f * p
                                scaleY = scaleX
                                translationY = 0.36f * p * (size.height - compactPx).coerceAtLeast(0f)
                            }
                        },
                    ) { hero() }
                }
                sections.forEachIndexed { index, section ->
                    item(key = section.key ?: "section-$index") { section.content() }
                }
            }
            Box(
                Modifier
                    .padding(top = barTop.coerceAtLeast(0.dp))
                    .fillMaxWidth()
                    .height(CompactHeight)
                    .graphicsLayer {
                        val p = collapse.value
                        alpha = ((p - 0.46f) / 0.5f).coerceIn(0f, 1f)
                        if (!reduceMotion) {
                            scaleX = 1.08f - 0.08f * p
                            scaleY = scaleX
                            translationY = 26.dp.toPx() * (1f - p)
                        }
                    }
                    // Invisible at the top of the page, so it must not take taps or
                    // be announced there.
                    .then(
                        if (isPinned) Modifier.clickable(onClickLabel = "Scroll to top") { scrollTo(0) }
                        else Modifier.clearAndSetSemantics { },
                    )
                    // Clears the carousel host's floating back button.
                    .padding(start = 66.dp, end = 16.dp),
                contentAlignment = Alignment.Center,
            ) { compact() }
        }
    }
}

/**
 * Team-color aura backdrop — port of iOS `TeamAuraBackground`. Opaque surface
 * base + two blurred radial glows hugging the left (away) / right (home) edges,
 * dimming + shrinking as progress→1. Colors cross-fade when the tint changes.
 */
@Composable
fun TeamAuraBackground(
    awayPrimary: Color,
    homePrimary: Color,
    progress: Float = 0f,
    showBase: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val away by animateColorAsState(awayPrimary, label = "aura-away")
    val home by animateColorAsState(homePrimary, label = "aura-home")
    val alpha = 0.85f - 0.30f * progress
    Box(modifier.fillMaxSize()) {
        if (showBase) Box(Modifier.fillMaxSize().background(AppColors.appSurface))
        Box(
            Modifier
                .fillMaxSize()
                .blur(48.dp)
                .background(
                    Brush.horizontalGradient(
                        0f to away.copy(alpha = alpha),
                        0.35f to Color.Transparent,
                        0.65f to Color.Transparent,
                        1f to home.copy(alpha = alpha),
                    ),
                ),
        )
    }
}

/**
 * On a matchup page this is an open section: large title, help button and a fade
 * that starts at the top edge instead of a boxed card. Everywhere else it is
 * the iOS-Weather widget card — port of `WidgetCollapsingSection`. A 48pt glass
 * header band (uppercase title + icon + accessory) over a padded body inside a
 * rounded-16 glass card. `showsHeader = false` renders a bare body (NFL/CFB
 * pick cards).
 *
 * [headline] is the plain-language answer to the card's question, built by
 * [com.wagerproof.app.features.gamewidgets.GameWidgetHeadlines] from values the
 * body has ALREADY derived — so a headline can never contradict the numbers
 * under it. It lives inside the body (not the header band) so it can wrap
 * without changing the fixed header geometry, exactly as iOS does.
 */
@Composable
fun WidgetCollapsingSection(
    title: String,
    modifier: Modifier = Modifier,
    icon: AppIcon? = null,
    iconTint: Color = AppColors.appTextSecondary,
    accessory: WidgetHeaderAccessory = WidgetHeaderAccessory.None,
    showsHeader: Boolean = true,
    onHeaderTap: (() -> Unit)? = null,
    headline: String? = null,
    bodyPadding: Dp = 16.dp,
    content: @Composable () -> Unit,
) {
    if (LocalMatchupSurface.current) {
        MatchupSection(title, modifier, accessory, showsHeader, onHeaderTap, headline, bodyPadding, content)
        return
    }
    val shape = RoundedCornerShape(WidgetCard.corner)
    Column(
        modifier
            .fillMaxWidth()
            .padding(horizontal = WidgetCard.hInset, vertical = WidgetCard.gap / 2)
            .clip(shape)
            .background(AppColors.appSurfaceElevated.copy(alpha = 0.92f))
            .border(0.5.dp, Color.White.copy(alpha = 0.08f), shape),
    ) {
        if (showsHeader) {
            val headerMod = if (onHeaderTap != null) {
                Modifier.fillMaxWidth().height(48.dp)
                    .clickable(onClick = onHeaderTap)
            } else {
                Modifier.fillMaxWidth().height(48.dp)
            }
            Row(
                headerMod.padding(horizontal = 16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                icon?.let {
                    Icon(it.imageVector, contentDescription = null, tint = iconTint, modifier = Modifier.size(13.dp))
                    Spacer(Modifier.width(8.dp))
                }
                Text(
                    title.uppercase(),
                    color = AppColors.appTextSecondary,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                )
                Spacer(Modifier.weight(1f))
                AccessoryView(accessory)
            }
        }
        SectionBody(headline, Modifier.padding(bodyPadding), content)
    }
}

@Composable
private fun SectionBody(headline: String?, modifier: Modifier, content: @Composable () -> Unit) {
    val trimmedHeadline = headline?.takeIf { it.isNotBlank() }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(if (trimmedHeadline == null) 0.dp else 14.dp)) {
        trimmedHeadline?.let {
            Text(
                it,
                color = AppColors.appTextPrimary,
                fontSize = 17.sp,
                lineHeight = 22.sp,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.semantics { contentDescription = "Summary: $it" },
            )
        }
        content()
    }
}

private val MatchupCorner = 21.dp

@Composable
private fun MatchupSection(
    title: String,
    modifier: Modifier,
    accessory: WidgetHeaderAccessory,
    showsHeader: Boolean,
    onHeaderTap: (() -> Unit)?,
    headline: String?,
    bodyPadding: Dp,
    content: @Composable () -> Unit,
) {
    Column(
        modifier
            .fillMaxWidth()
            .padding(horizontal = WidgetCard.hInset)
            .padding(top = 19.dp, bottom = 20.dp)
            .drawBehind { drawMatchupFade() }
            .padding(top = 12.dp),
    ) {
        if (showsHeader) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .then(if (onHeaderTap != null) Modifier.clickable(onClick = onHeaderTap) else Modifier)
                    .heightIn(min = 44.dp)
                    .padding(start = 16.dp, end = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    title,
                    color = AppColors.appTextPrimary,
                    fontSize = 22.sp,
                    lineHeight = 27.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.weight(1f).semantics { heading() },
                )
                AccessoryView(accessory)
                MatchupHelp.forTitle(title)?.let { MatchupInfoButton(title, it) }
            }
        }
        SectionBody(headline, Modifier.padding(horizontal = bodyPadding).padding(top = 8.dp), content)
    }
}

/** Top-edge fade and hairline that separate open sections without boxing them. */
private fun DrawScope.drawMatchupFade() {
    val height = size.height.coerceAtMost(188.dp.toPx())
    val corner = CornerRadius(MatchupCorner.toPx())
    val ink = Color.White
    drawRoundRect(
        Brush.verticalGradient(
            0f to ink.copy(alpha = 0.115f), 0.32f to ink.copy(alpha = 0.066f), 1f to Color.Transparent, endY = height,
        ),
        size = Size(size.width, height), cornerRadius = corner,
    )
    drawRoundRect(
        Brush.verticalGradient(0f to ink.copy(alpha = 0.17f), 1f to Color.Transparent, endY = height * 0.6f),
        size = Size(size.width, height), cornerRadius = corner, style = Stroke(0.6.dp.toPx()),
    )
}

@Composable
private fun AccessoryView(accessory: WidgetHeaderAccessory) {
    when (accessory) {
        WidgetHeaderAccessory.None -> {}
        is WidgetHeaderAccessory.TapHint -> Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                if (accessory.expanded) "Less" else "Tap",
                color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
            )
            Spacer(Modifier.width(4.dp))
            Icon(AppIcon.INFO_CIRCLE.imageVector, null, tint = AppColors.appTextSecondary, modifier = Modifier.size(13.dp))
        }
        is WidgetHeaderAccessory.Chevron -> Icon(
            AppIcon.CHEVRON_DOWN.imageVector, null,
            tint = AppColors.appTextSecondary,
            modifier = Modifier.size(16.dp).rotate(if (accessory.expanded) 180f else 0f),
        )
        is WidgetHeaderAccessory.Verdict -> Box(
            Modifier.clip(CircleShape).background(accessory.tint.copy(alpha = 0.15f)).padding(horizontal = 8.dp, vertical = 3.dp),
        ) {
            Text(accessory.text, color = accessory.tint, fontSize = 10.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}
