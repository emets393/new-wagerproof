package com.wagerproof.app.nav

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.ui.input.pointer.pointerInput
import com.wagerproof.app.features.agents.AgentColorPalette
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentMotionProvider
import com.wagerproof.app.features.agents.components.AgentSlateCard
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.models.AgentPick
import com.wagerproof.app.features.home.HomePickRow
import com.wagerproof.app.features.home.PillButton
import com.wagerproof.app.features.watchlist.SaveResult
import com.wagerproof.app.features.watchlist.WatchlistBolt
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.HomePick
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import com.wagerproof.core.design.tokens.AppColors
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val titles = listOf("One unified feed", "Swipe to save", "Meet Agents v4")
private val details = listOf(
    "Browse game picks and player props in one feed, or filter by sport.",
    "Swipe left on a pick. When the bolt lights up, it’s in your Watchlist.",
    "See the odds and confidence behind each pick. With Pro, create unlimited agents and run up to 10 a day.",
)
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun WhatsNew(done: () -> Unit) {
    val pager = rememberPagerState { titles.size }
    val scope = rememberCoroutineScope()
    val motion = android.animation.ValueAnimator.areAnimatorsEnabled()
    fun go(index: Int) {
        scope.launch { if (motion) pager.animateScrollToPage(index) else pager.scrollToPage(index) }
    }
    ModalBottomSheet(onDismissRequest = done, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = AppColors.appSurface, contentColor = AppColors.appTextPrimary, dragHandle = null) {
        Column(Modifier.fillMaxWidth().heightIn(max = (606 * LocalDensity.current.fontScale.coerceAtLeast(1f)).dp)
            .padding(vertical = 10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp), contentAlignment = Alignment.Center) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    Icon(Icons.Rounded.AutoAwesome, null, tint = AppColors.appPrimary)
                    Text("What’s New", fontSize = 20.sp, fontWeight = FontWeight.ExtraBold)
                }
                IconButton(done, Modifier.align(Alignment.CenterEnd)) { Icon(Icons.Rounded.Close, "Close") }
            }
            HorizontalPager(state = pager, modifier = Modifier.weight(1f), verticalAlignment = Alignment.Top) { page ->
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 10.dp),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Illustration(page, pager.settledPage == page, motion)
                    Text(titles[page], Modifier.padding(top = 18.dp, bottom = 8.dp).semantics { heading() },
                        fontSize = 25.sp, fontWeight = FontWeight.ExtraBold, textAlign = TextAlign.Center)
                    Text(details[page], Modifier.widthIn(max = 310.dp), color = AppColors.appTextSecondary,
                        fontSize = 16.sp, lineHeight = 22.sp, textAlign = TextAlign.Center)
                }
            }
            Row {
                titles.forEachIndexed { i, title ->
                    val current = pager.currentPage == i
                    Box(Modifier.size(40.dp, 44.dp).semantics { contentDescription = title; selected = current }
                        .clickable { go(i) }, contentAlignment = Alignment.Center) {
                        Box(Modifier.size(if (current) 22.dp else 8.dp, 8.dp)
                            .background(if (current) AppColors.appPrimary else AppColors.appTextSecondary.copy(.3f), CircleShape))
                    }
                }
            }
            val last = pager.currentPage == titles.lastIndex
            Button({ if (last) done() else go(pager.currentPage + 1) }, Modifier.padding(horizontal = 20.dp).fillMaxWidth().heightIn(min = 54.dp),
                colors = ButtonDefaults.buttonColors(containerColor = AppColors.appPrimary, contentColor = Color.Black)) {
                Text(if (last) "Got it" else "Next", fontSize = 18.sp, fontWeight = FontWeight.Bold)
                if (!last) Icon(Icons.AutoMirrored.Rounded.ArrowForward, null, Modifier.padding(start = 8.dp))
            }
        }
    }
}

@Composable
private fun Illustration(page: Int, active: Boolean, motion: Boolean) {
    var replay by remember { mutableIntStateOf(0) }
    var step by remember { mutableIntStateOf(0) }
    LaunchedEffect(active, replay, motion) {
        step = if (motion || page == 2) 0 else 3
        if (!active || !motion) return@LaunchedEffect
        val pauses = when (page) {
            0 -> listOf(200L, 380L, 380L)
            1 -> listOf(650L, 1250L, 400L)
            else -> List(demoPicks.lastIndex) { 1800L }
        }
        for (pause in pauses) { delay(pause); step++ }
    }
    val shape = RoundedCornerShape(22.dp)
    BoxWithConstraints(Modifier.widthIn(max = 370.dp).fillMaxWidth().aspectRatio(390f / 288)
        .clip(shape).background(AppColors.appSurface).border(1.dp, AppColors.appBorder, shape)) {
        val scale = maxWidth.value / 390
        val density = LocalDensity.current.density
        CompositionLocalProvider(LocalDensity provides Density(density * scale, 1f), LocalLayoutDirection provides LayoutDirection.Ltr) {
            Column(Modifier.fillMaxSize()) {
                Row(Modifier.padding(horizontal = 16.dp).height(54.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(if (page == 2) "Agents" else "Picks", Modifier.weight(1f), color = AppColors.appTextPrimary,
                        fontWeight = FontWeight.Bold, fontSize = 22.sp)
                    if (motion) IconButton({ replay++ }) {
                        Icon(Icons.Rounded.Replay, "Replay demo", tint = AppColors.appTextSecondary)
                    }
                    if (page == 2) HeaderPill(AppColors.appPrimary.copy(alpha = .10f)) {
                        Icon(AppIcon.CROWN_FILL.imageVector, null, Modifier.size(16.dp), tint = AppColors.appPrimary)
                        Text("Top Picks", color = AppColors.appPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                    } else HeaderPill(AppColors.appSurfaceElevated) {
                        WatchlistBolt(if (page == 1 && step >= 2) 3 else 2, Modifier.size(19.dp, 28.dp))
                        Text(if (page == 1 && step >= 2) "3" else "2", color = AppColors.appPrimary, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                    }
                }
                Box(Modifier.fillMaxSize().clearAndSetSemantics { }) {
                    AgentMotionProvider(active && motion) {
                        if (page == 2) Roster(step.coerceAtMost(demoPicks.lastIndex), motion) else Column {
                            val labels = listOf("All", "Games", "Props", "My agents", "NFL")
                            Row(Modifier.padding(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                labels.forEach { PillButton(it, it == "All", it, isAll = it == "All", namespace = "tour") {} }
                            }
                            Feed(page == 1, step, motion)
                        }
                    }
                    // Keep sample controls inert while allowing the parent pager to scroll.
                    Box(Modifier.matchParentSize().pointerInput(Unit) { awaitPointerEventScope {
                        while (true) awaitPointerEvent()
                    } })
                }
            }
        }
    }
}

private val colors = listOf("#F97316", "#3B82F6", "#8B5CF6", "#10B981", "#EF4444",
    "#14B8A6", "#EC4899", "#6366F1", "#EAB308", "#06B6D4")
private val bills = HomePick.Team("Buffalo Bills", "BUF")
private val picks = listOf(
    HomePick("tour-spread", GamesStore.Sport.nba, "tour-bos-mia",
        HomePick.Team("Boston Celtics", "BOS"), HomePick.Team("Miami Heat", "MIA"),
        HomePick.Market.SPREAD, HomePick.Side.AWAY, -3.5, "Celtics −3.5", -110,
        null, "", "7:30 PM ET", .4, listOf(HomePick.Reason("Model −7", "3.5 pts gap")),
        agents = listOf("Trend Spotter", "Line Hawk", "Model Maven").mapIndexed { i, name ->
            HomePick.AgentRef("tour-$i", name, colors[i], i)
        }),
    HomePick("tour-prop", GamesStore.Sport.nfl, "tour-kc-buf",
        HomePick.Team("Kansas City Chiefs", "KC"), bills, HomePick.Market.PROP, HomePick.Side.OVER,
        262.5, "Allen Over 262.5 pass yards", -110, null, "", "8:15 PM ET", .6,
        listOf(HomePick.Reason("8/10 over", "282.4 avg")),
        prop = HomePick.Prop("3918298", "Josh Allen", "player_pass_yds", "Pass yards", team = bills)),
)

@Composable
private fun Feed(swipe: Boolean, step: Int, motion: Boolean) {
    val reveal by animateFloatAsState(if (swipe && (step == 1 || !motion)) 1f else 0f,
        tween(if (step == 1) 700 else 340), label = "Swipe")
    Box {
        Column {
            picks.forEachIndexed { i, pick ->
                val progress by animateFloatAsState(if (swipe || step > i) 1f else 0f, tween(350), label = "Pick")
                Box(Modifier.fillMaxWidth().graphicsLayer {
                    alpha = progress
                    translationY = (1 - progress) * 25.dp.toPx()
                }) {
                    if (swipe && i == 0) Row(Modifier.matchParentSize().background(AppColors.appAccentBlue).padding(end = 14.dp),
                        horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Filled.Bolt, null, tint = AppColors.appTextPrimary)
                        Text("Save", color = AppColors.appTextPrimary, fontWeight = FontWeight.Bold)
                    }
                    HomePickRow(pick, {}, Modifier.offset(x = if (i == 0) (-86 * reveal).dp else 0.dp).background(AppColors.appSurface))
                }
            }
        }
        if (swipe && step < 2) Icon(Icons.Rounded.TouchApp, null, Modifier.offset((291 - 94 * reveal).dp, 42.dp)
            .size(40.dp).background(AppColors.appTextPrimary, CircleShape).padding(8.dp), tint = AppColors.appSurface)
        if (swipe && motion && step == 2) com.wagerproof.app.features.watchlist.SaveStrike(Modifier.matchParentSize())
        if (swipe && step >= 2) Text(SaveResult.SAVED.message, Modifier.align(Alignment.BottomCenter).padding(bottom = 12.dp)
            .background(Color(0xFF113D29), CircleShape).padding(12.dp, 7.dp), color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun HeaderPill(color: Color, content: @Composable RowScope.() -> Unit) {
    Row(Modifier.background(color, CircleShape).padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp), content = content)
}

// Local examples only. The tour never reads or saves the user's agents.
private val demoAgents = listOf("Trend Spotter", "Line Hawk", "Model Maven", "Pace", "Scout")
private val demoTimes = listOf("3:25 PM", "7:20 PM", "12:00 PM", "3:05 PM", "7:15 PM")
private val demoPicks = listOf(
    demoPick(0, "San Francisco 49ers @ Kansas City Chiefs", "spread", "Chiefs +2.5", "-110", 1.5, 4),
    demoPick(1, "Baltimore Ravens @ Buffalo Bills", "total", "Under 47.5", "-115", 2.0, 5),
    demoPick(2, "Green Bay Packers @ Detroit Lions", "spread", "Lions −3.5", "+105", 1.0, 4),
    demoPick(3, "Seattle Seahawks @ Los Angeles Rams", "total", "Over 44.5", "-110", 1.0, 3),
    demoPick(4, "Dallas Cowboys @ Philadelphia Eagles", "spread", "Eagles −2.5", "-105", 1.5, 4),
)

private fun demoPick(i: Int, matchup: String, type: String, title: String, odds: String, units: Double, confidence: Int) =
    AgentPick(id = "demo-$i", avatarId = "tour-$i", gameId = "demo-$i", matchup = matchup, betType = type,
        pickSelection = title, odds = odds, units = units, confidence = confidence)

/** Each agent in turn, with its pick card sliding into view below. */
@Composable
private fun Roster(selection: Int, motion: Boolean) {
    // The last card stops at the trailing inset, as the live scroller does.
    val target = 18f - selection * 284 + if (selection == demoPicks.lastIndex) 80 else 0
    val offset by animateFloatAsState(target, if (motion) spring(dampingRatio = .88f, stiffness = 170f) else snap(), label = "Card")
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp)) {
            demoAgents.forEachIndexed { i, name ->
                val on = i == selection
                val tint = AgentColorPalette.primary(colors[i])
                val size by animateFloatAsState(if (on) 1.06f else .9f, if (motion) spring(dampingRatio = .88f) else snap(), label = "Agent")
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    Box(Modifier.graphicsLayer { scaleX = size; scaleY = size }.size(52.dp)
                        .background(tint.copy(alpha = if (on) .18f else 0f), CircleShape)
                        .border(2.dp, tint.copy(alpha = if (on) .85f else 0f), CircleShape), contentAlignment = Alignment.Center) {
                        AgentMascot(i, colors[i], 46.dp, identity = "tour-$i", floating = on)
                    }
                }
            }
        }
        Row(Modifier.padding(horizontal = 18.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Box(Modifier.size(8.dp).background(AgentColorPalette.primary(colors[selection]), CircleShape))
            Text(demoAgents[selection], color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Text("· NFL", color = AppColors.appTextSecondary, fontSize = 15.sp)
        }
        Row(Modifier.wrapContentWidth(Alignment.Start, unbounded = true).offset(x = offset.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            demoPicks.forEachIndexed { i, pick ->
                AgentSlateCard(pick, AgentColorPalette.primary(colors[i]), Modifier.size(274.dp, 134.dp), time = demoTimes[i])
            }
        }
    }
}
