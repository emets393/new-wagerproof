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
import androidx.compose.ui.graphics.Brush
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
private val ink = Color(0xFF142038)
private val green = Color(0xFF087948)
private val blue = Color(0xFF2169E3)
private val purple = Color(0xFF6941C6)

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
        Column(Modifier.fillMaxWidth().heightIn(max = (580 * LocalDensity.current.fontScale.coerceAtLeast(1f)).dp)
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
    val accent = listOf(green, blue, purple)[page]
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
    BoxWithConstraints(Modifier.widthIn(max = 370.dp).fillMaxWidth().aspectRatio(330f / 212)
        .clip(RoundedCornerShape(24.dp)).background(Brush.linearGradient(listOf(
            listOf(0xFFCBF7DE, 0xFFCCE8FF, 0xFFE7D9FF)[page].let { Color(it) }, Color(0xFFF5FAFF))))) {
        val scale = maxWidth.value / 330
        val density = LocalDensity.current.density
        CompositionLocalProvider(LocalDensity provides Density(density * scale, 1f), LocalLayoutDirection provides LayoutDirection.Ltr,
            LocalContentColor provides ink) {
            Box(Modifier.fillMaxSize().clearAndSetSemantics { }, contentAlignment = Alignment.Center) {
                Canvas(Modifier.fillMaxSize()) {
                    for (i in 1..6) drawCircle(accent.copy(.09f), (i * 29).dp.toPx(), style = androidx.compose.ui.graphics.drawscope.Stroke(1.dp.toPx()))
                }
                when (page) {
                    0 -> Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        repeat(3) { i ->
                            val progress by animateFloatAsState(if (step > i) 1f else 0f, tween(350), label = "Pick")
                            Box(Modifier.graphicsLayer {
                                translationY = (1 - progress) * 40.dp.toPx()
                                alpha = progress
                            }) { Pick(i) }
                        }
                    }
                    1 -> SwipeExample(step, motion)
                    else -> Roster(step)
                }
            }
            if (motion && step == 3) IconButton({ replay++ }, Modifier.align(Alignment.BottomEnd).size(42.dp)) {
                Icon(Icons.Rounded.Replay, "Replay demo", Modifier.size(26.dp).background(Color.White, CircleShape).padding(4.dp), tint = accent)
            }
        }
    }
}

@Composable
private fun Pick(index: Int) {
    Row(Modifier.width(252.dp).height(49.dp).background(Color.White, RoundedCornerShape(14.dp)).padding(horizontal = 11.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        Text(listOf("🏀", "🏈", "⚾")[index], fontSize = 24.sp)
        Column(Modifier.weight(1f)) {
            Text(listOf("NBA  •  SPREAD", "NFL  •  PLAYER PROP", "MLB  •  TOTAL")[index],
                color = listOf(green, purple, blue)[index], fontSize = 9.sp, lineHeight = 12.sp, fontWeight = FontWeight.Bold)
            Text(listOf("Boston +3.5", "Allen 245+ yds", "Over 8.5 runs")[index], fontSize = 14.sp, lineHeight = 17.sp, fontWeight = FontWeight.Bold)
        }
        Text(listOf("−110", "+105", "−115")[index], Modifier.background(Color(0xFFF1F5F9), CircleShape).padding(7.dp, 3.dp),
            fontSize = 12.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun SwipeExample(step: Int, motion: Boolean) {
    val reveal by animateFloatAsState(if (step == 1 || !motion) 1f else 0f, tween(if (step == 1) 700 else 340), label = "Swipe")
    val saved = step >= 2
    Box(Modifier.offset(y = (-15).dp).width(272.dp).height(67.dp).clip(RoundedCornerShape(17.dp)).background(blue),
        contentAlignment = Alignment.CenterEnd) {
        Column(Modifier.width(64.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Rounded.Bolt, null, tint = Color.White)
            Text("Save", color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.Bold)
        }
        Row(Modifier.offset(x = (-64 * reveal).dp).fillMaxSize().background(Color.White).padding(horizontal = 18.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("🏀", fontSize = 30.sp, modifier = Modifier.width(36.dp))
            Column(Modifier.weight(1f).offset(x = (12 * reveal).dp)) {
                Text("NBA  •  SPREAD", color = green, fontSize = 10.sp, lineHeight = 14.sp, fontWeight = FontWeight.Bold)
                Text("Boston +3.5", fontSize = 16.sp, lineHeight = 20.sp, fontWeight = FontWeight.Bold)
            }
            Text("−110", fontSize = 14.sp, fontWeight = FontWeight.Bold)
        }
    }
    if (!saved) Icon(Icons.Rounded.TouchApp, null, Modifier.offset((93 - 90 * reveal).dp, 25.dp)
        .size(42.dp).background(ink, CircleShape).padding(8.dp), tint = Color.White)
    else Row(Modifier.offset(y = 52.dp).background(ink, CircleShape).padding(15.dp, 8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.CheckCircle, null, Modifier.size(17.dp), tint = AppColors.appPrimary)
        Text("  Saved to Watchlist", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 13.sp)
    }
}

@Composable
private fun Roster(step: Int) {
    val count = listOf(0, 5, 8, 10)[step]
    Column(Modifier.width(252.dp).background(Color.White, RoundedCornerShape(20.dp)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text("My agents", fontWeight = FontWeight.ExtraBold, fontSize = 16.sp)
            Text("$count active", color = green, fontSize = 13.sp, fontWeight = FontWeight.Bold)
        }
        repeat(2) { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                repeat(5) { col ->
                    val i = row * 5 + col
                    val live = i < count
                    val size by animateFloatAsState(if (live) 1f else .78f, spring(dampingRatio = .55f), label = "Active")
                    Box(Modifier.size(36.dp).graphicsLayer { scaleX = size; scaleY = size; alpha = if (live) 1f else .32f }
                        .background(listOf(purple, blue, green)[i % 3].copy(.12f), CircleShape), contentAlignment = Alignment.Center) {
                        Text(listOf("🦊","🤖","🐺","🦉","🐯","🐻","🦁","🐼","🦅","🦈")[i], fontSize = 21.sp)
                        if (live) Box(Modifier.align(Alignment.BottomEnd).size(11.dp).background(AppColors.appPrimary, CircleShape).border(2.dp, Color.White, CircleShape))
                    }
                }
            }
        }
        Text(if (count == 10) "✓  Reviewing today’s games" else "Activating agents…", color = purple, fontSize = 13.sp, fontWeight = FontWeight.Bold)
    }
}
