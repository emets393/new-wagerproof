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
import androidx.compose.material.icons.filled.BookmarkAdd
import androidx.compose.ui.input.pointer.pointerInput
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentMotionProvider
import com.wagerproof.app.features.home.HomePickRow
import com.wagerproof.app.features.home.PillButton
import com.wagerproof.app.features.watchlist.SaveResult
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
    "Swipe left on a pick to add it to your Watchlist and track the line.",
    "See how your agents research picks. With Pro, build unlimited agents and keep up to 10 active each day.",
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
        step = if (motion) 0 else 3
        if (!active || !motion) return@LaunchedEffect
        val pauses = when (page) {
            0 -> listOf(200L, 380L, 380L)
            1 -> listOf(650L, 1250L, 400L)
            else -> listOf(350L, 620L, 620L)
        }
        for (pause in pauses) { delay(pause); step++ }
    }
    val shape = RoundedCornerShape(22.dp)
    BoxWithConstraints(Modifier.widthIn(max = 370.dp).fillMaxWidth().aspectRatio(390f / 288)
        .clip(shape).background(AppColors.appSurface).border(1.dp, AppColors.appBorder, shape)) {
        val scale = maxWidth.value / 390
        val density = LocalDensity.current.density
        val count = listOf(0, 5, 8, 10)[step]
        CompositionLocalProvider(LocalDensity provides Density(density * scale, 1f), LocalLayoutDirection provides LayoutDirection.Ltr) {
            Column(Modifier.fillMaxSize()) {
                Row(Modifier.padding(start = 16.dp, end = 5.dp).height(48.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(if (page == 2) "My Agents" else "Picks", Modifier.weight(1f), color = AppColors.appTextPrimary,
                        fontWeight = FontWeight.Bold, fontSize = 22.sp)
                    if (page == 2) Text("$count active", color = AppColors.appPrimary, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                    if (motion && step == 3) IconButton({ replay++ }) {
                        Icon(Icons.Rounded.Replay, "Replay demo", tint = AppColors.appTextPrimary)
                    }
                }
                Box(Modifier.fillMaxSize().clearAndSetSemantics { }) {
                    AgentMotionProvider(active && motion) {
                        Column {
                            val labels = if (page == 2) listOf("All", "Active", "Paused", "Following")
                                else listOf("All", "Games", "Props", "My agents", "NFL")
                            Row(Modifier.padding(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                labels.forEach { PillButton(it, it == "All", it, isAll = it == "All", namespace = "tour") {} }
                            }
                            if (page == 2) Roster(count) else Feed(page == 1, step, motion)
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
                        Icon(Icons.Filled.BookmarkAdd, null, tint = AppColors.appTextPrimary)
                        Text("Save", color = AppColors.appTextPrimary, fontWeight = FontWeight.Bold)
                    }
                    HomePickRow(pick, {}, Modifier.offset(x = if (i == 0) (-86 * reveal).dp else 0.dp).background(AppColors.appSurface))
                }
            }
        }
        if (swipe && step < 2) Icon(Icons.Rounded.TouchApp, null, Modifier.offset((291 - 94 * reveal).dp, 42.dp)
            .size(40.dp).background(AppColors.appTextPrimary, CircleShape).padding(8.dp), tint = AppColors.appSurface)
        if (swipe && step >= 2) Text(SaveResult.SAVED.message, Modifier.align(Alignment.BottomCenter).padding(bottom = 12.dp)
            .background(Color(0xFF113D29), CircleShape).padding(12.dp, 7.dp), color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun Roster(count: Int) {
    Column(Modifier.fillMaxWidth().padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        repeat(2) { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally)) {
                repeat(5) { col ->
                    val i = row * 5 + col
                    val live = i < count
                    val opacity by animateFloatAsState(if (live) 1f else .45f, label = "Active")
                    Box(Modifier.size(58.dp).graphicsLayer { alpha = opacity }) {
                        AgentMascot(i % 8, colors[i], 58.dp, paused = !live, identity = "tour-$i", floating = true)
                        if (live) Box(Modifier.align(Alignment.TopEnd).size(10.dp).background(AppColors.appPrimary, CircleShape)
                            .border(1.dp, AppColors.appSurface, CircleShape))
                    }
                }
            }
        }
    }
}
