package com.wagerproof.app.features.props.detail

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.components.TeamAuraBackground
import com.wagerproof.app.features.gamecards.teamVisible
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.app.features.props.teamGlassDisc
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

private val BarHeight = 56.dp
private val IndexWidth = 64.dp

/** Keeps Back outside the subscription gate, whose locked preview swallows every touch beneath it. */
@Composable
internal fun PropDetailFrame(onBack: () -> Unit, content: @Composable () -> Unit) {
    BackHandler(onBack = onBack)
    Box(Modifier.fillMaxSize().background(AppColors.appSurface)) {
        content()
        Box(
            Modifier
                .padding(WindowInsets.statusBars.asPaddingValues())
                .padding(start = 8.dp, top = 4.dp)
                .size(48.dp)
                .clip(CircleShape)
                .clickable(role = Role.Button, onClick = onBack),
            contentAlignment = Alignment.Center,
        ) {
            Box(Modifier.size(38.dp).background(AppColors.appSurfaceElevated.copy(alpha = 0.85f), CircleShape), contentAlignment = Alignment.Center) {
                Icon(AppIcon.CHEVRON_LEFT.imageVector, "Back", tint = AppColors.appTextPrimary, modifier = Modifier.size(18.dp))
            }
        }
    }
}

/**
 * Shared page for one player in any sport: a header that hands off to a compact
 * bar, one card per market, and a market index that follows the scroll. Screens
 * wider than 580dp get a vertical index in place of the chips.
 * Port of iOS `PropDetailPage`. Wrap it in [PropDetailFrame].
 */
@Composable
internal fun PropDetailPage(
    name: String,
    subtitle: String,
    team: Color,
    opponent: Color,
    markets: List<PropMarketOption>,
    selected: String,
    onSelected: (String) -> Unit,
    portrait: @Composable (Dp) -> Unit,
    content: @Composable (String) -> Unit,
) {
    val locked = LocalFeatureGatePreview.current
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    // Counts jumps, so an older one that gets cancelled cannot end a newer one.
    var jump by remember { mutableIntStateOf(0) }
    var jumping by remember { mutableStateOf(false) }
    val report by rememberUpdatedState(onSelected)

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val bar = WindowInsets.statusBars.asPaddingValues().calculateTopPadding() + BarHeight
        val focus = remember(maxHeight, bar, density, markets.size) {
            PropScrollFocus(with(density) { (maxHeight - bar).toPx() }, density.density, markets.size)
        }
        val indexed = maxWidth >= 580.dp && markets.size > 1 && !locked

        fun select(id: String) {
            val index = markets.indexOfFirst { it.id == id }
            if (index < 0) return
            onSelected(id)
            val token = ++jump
            jumping = true
            scope.launch {
                try {
                    list.animateScrollToItem(index + 1, -focus.target(index).roundToInt())
                } finally {
                    if (token == jump) jumping = false
                }
            }
        }

        LaunchedEffect(list, focus, markets, locked) {
            if (locked) return@LaunchedEffect
            snapshotFlow {
                if (jumping) null else focus.active(
                    list.layoutInfo.visibleItemsInfo.filter { it.index in 1..markets.size }.map { it.index - 1 to it.offset },
                )
            }.mapNotNull { it?.let(markets::getOrNull)?.id }.distinctUntilChanged().collect { report(it) }
        }

        // Team colors fade out behind the first card.
        Box(Modifier.fillMaxWidth().height(390.dp)) {
            TeamAuraBackground(team.teamVisible(0.5f), opponent.teamVisible(0.5f), showBase = false, modifier = Modifier.alpha(0.66f))
            Box(Modifier.matchParentSize().background(Brush.verticalGradient(listOf(Color.Transparent, AppColors.appSurface))))
        }

        LazyColumn(
            state = list,
            modifier = Modifier.fillMaxSize().padding(end = if (indexed) IndexWidth else 0.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            contentPadding = PaddingValues(
                start = 12.dp, end = 12.dp, top = bar,
                bottom = 44.dp + WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding(),
            ),
        ) {
            item(key = "prop-header") {
                Header(name, subtitle, team, opponent, markets, selected, showChips = !indexed, ::select, portrait)
            }
            itemsIndexed(markets, key = { _, market -> market.id }) { index, market ->
                val tail = if (markets.size > 1 && index == markets.lastIndex) with(density) { focus.tail.toDp() } else 0.dp
                Box(Modifier.widthIn(max = 570.dp).fillMaxWidth().heightIn(min = tail).padding(bottom = 14.dp)) { content(market.id) }
            }
        }

        val collapsed by remember(list, density) {
            derivedStateOf { list.firstVisibleItemIndex > 0 || list.firstVisibleItemScrollOffset > 60 * density.density }
        }
        AnimatedVisibility(collapsed, enter = fadeIn(), exit = fadeOut()) {
            CompactBar(name, markets, selected, bar, ::select, { scope.launch { list.animateScrollToItem(0) } }, portrait)
        }
        if (indexed) MarketIndex(markets, selected, ::select, Modifier.align(Alignment.CenterEnd).padding(end = 10.dp))
    }
}

@Composable
private fun Header(
    name: String, subtitle: String, team: Color, opponent: Color, markets: List<PropMarketOption>, selected: String,
    showChips: Boolean, onSelect: (String) -> Unit, portrait: @Composable (Dp) -> Unit,
) {
    Column(
        Modifier.widthIn(max = 570.dp).fillMaxWidth().padding(horizontal = 4.dp).padding(top = 4.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Box(Modifier.size(66.dp).teamGlassDisc(team, opponent), contentAlignment = Alignment.Center) { portrait(58.dp) }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(name, color = AppColors.appTextPrimary, fontSize = 25.sp, lineHeight = 29.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (subtitle.isNotEmpty()) Text(subtitle, color = AppColors.appTextSecondary, fontSize = 14.sp, lineHeight = 19.sp)
            }
        }
        if (showChips && markets.size > 1) {
            val chips = rememberLazyListState()
            val current = markets.indexOfFirst { it.id == selected }
            LaunchedEffect(current) { if (current >= 0) chips.animateScrollToItem(maxOf(0, current - 1)) }
            LazyRow(state = chips, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                items(markets, key = { it.id }) { market ->
                    val active = market.id == selected
                    Box(
                        Modifier
                            .heightIn(min = 40.dp)
                            .clip(CircleShape)
                            .background(if (active) AppColors.appTextPrimary else AppColors.appTextPrimary.copy(alpha = 0.09f))
                            .clickable(role = Role.Tab) { onSelect(market.id) }
                            .semantics { this.selected = active }
                            .padding(horizontal = 14.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(market.label, color = if (active) AppColors.appSurface else AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                    }
                }
            }
        }
    }
}

@Composable
private fun CompactBar(
    name: String, markets: List<PropMarketOption>, selected: String, height: Dp,
    onSelect: (String) -> Unit, onTop: () -> Unit, portrait: @Composable (Dp) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    val active = markets.firstOrNull { it.id == selected } ?: markets.firstOrNull()
    Box(Modifier.fillMaxWidth().height(height).background(AppColors.appSurface.copy(alpha = 0.96f)), contentAlignment = Alignment.BottomStart) {
        Row(
            // Leaves room for the back button that PropDetailFrame draws on top.
            Modifier.fillMaxWidth().height(BarHeight).padding(start = 64.dp, end = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                Modifier.weight(1f).heightIn(min = 48.dp).clickable(onClickLabel = "Back to top", onClick = onTop),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                portrait(32.dp)
                Text(name, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (active != null) Box {
                Row(
                    Modifier.widthIn(max = 150.dp).heightIn(min = 48.dp).clickable(enabled = markets.size > 1, onClickLabel = "Choose market") { open = true },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(active.label, Modifier.weight(1f, fill = false), color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (markets.size > 1) Icon(AppIcon.CHEVRON_DOWN.imageVector, null, tint = AppColors.appTextPrimary, modifier = Modifier.size(12.dp))
                }
                DropdownMenu(expanded = open, onDismissRequest = { open = false }, containerColor = AppColors.appSurfaceElevated) {
                    markets.forEach { market ->
                        DropdownMenuItem(
                            text = { Text(market.label, color = if (market.id == active.id) AppColors.appWin else AppColors.appTextPrimary) },
                            onClick = { open = false; onSelect(market.id) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun MarketIndex(markets: List<PropMarketOption>, selected: String, onSelect: (String) -> Unit, modifier: Modifier) {
    val current = markets.indexOfFirst { it.id == selected }.coerceAtLeast(0)
    val list = rememberLazyListState()
    LaunchedEffect(current) { list.animateScrollToItem(maxOf(0, current - 2)) }
    Column(
        modifier.clip(CircleShape).background(AppColors.appSurfaceElevated.copy(alpha = 0.94f)).border(0.5.dp, AppColors.appBorder, CircleShape)
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text("${current + 1}/${markets.size}", color = AppColors.appTextSecondary, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(vertical = 4.dp))
        LazyColumn(state = list, modifier = Modifier.width(48.dp).height(48.dp * minOf(5, markets.size))) {
            items(markets, key = { it.id }) { market ->
                val active = market.id == selected
                Box(
                    Modifier.size(48.dp).clickable(role = Role.Tab) { onSelect(market.id) }
                        .semantics { this.selected = active; contentDescription = market.label },
                    contentAlignment = Alignment.Center,
                ) {
                    Box(Modifier.size(42.dp, 34.dp).background(if (active) AppColors.appWin else Color.Transparent, CircleShape), contentAlignment = Alignment.Center) {
                        Text(market.shortLabel(), color = if (active) Color.Black else AppColors.appTextPrimary, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1, textAlign = TextAlign.Center)
                    }
                }
            }
        }
    }
}
