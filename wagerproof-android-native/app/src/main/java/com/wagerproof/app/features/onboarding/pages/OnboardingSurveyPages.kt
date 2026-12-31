package com.wagerproof.app.features.onboarding.pages

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.core.graphics.drawable.toBitmap
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentAction
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentMotionProvider
import com.wagerproof.app.features.onboarding.LocalOnboardingPageIsActive
import com.wagerproof.app.features.onboarding.LocalOnboardingReduceMotion
import com.wagerproof.app.features.onboarding.OnboardingChip
import com.wagerproof.app.features.onboarding.OnboardingOptionCard
import com.wagerproof.app.features.onboarding.OnboardingPageScaffold
import com.wagerproof.app.features.onboarding.components.onboardingIcon
import com.wagerproof.app.features.onboarding.onboardingPressable
import com.wagerproof.app.features.onboarding.pageEntrance
import com.wagerproof.app.features.outliers.OutliersTrendCard
import com.wagerproof.app.features.outliers.OutliersTrendCardMode
import com.wagerproof.core.models.OutliersTrendsBettingLine
import com.wagerproof.core.models.OutliersTrendsCard
import com.wagerproof.core.models.OutliersTrendsCardRow
import com.wagerproof.core.models.OutliersTrendsSubjectKind
import com.wagerproof.core.stores.OnboardingStore
import kotlin.math.exp
import kotlinx.coroutines.delay

@Composable
fun OnboardingBettorTypePage(modifier: Modifier = Modifier) {
    val store = appGraph().onboarding
    val options = listOf(
        BettorOption(OnboardingStore.BettorType.Casual, "Casual", "I bet for fun and like a quick read.", "face.smiling"),
        BettorOption(OnboardingStore.BettorType.Serious, "Serious", "I research lines and trends before I play", "chart.line.uptrend.xyaxis"),
        BettorOption(OnboardingStore.BettorType.Professional, "Professional", "I track units, ROI, and closing-line value", "target"),
    )
    OnboardingPageScaffold(
        title = "What kind of bettor are you?",
        subtitle = "Choose the one that sounds most like you.",
        modifier = modifier,
    ) {
        Column(Modifier.padding(horizontal = 24.dp)) {
            options.forEachIndexed { index, option ->
                OnboardingOptionCard(
                    title = option.title,
                    detail = option.detail,
                    icon = option.icon,
                    isSelected = store.survey.bettorType == option.id,
                    modifier = Modifier.pageEntrance(2 + index),
                ) { store.setBettorType(option.id) }
            }
        }
    }
}

private data class BettorOption(
    val id: OnboardingStore.BettorType,
    val title: String,
    val detail: String,
    val icon: String,
)

private val pitfalls = listOf(
    "Chasing Losses", "Tilt Betting", "Too Many Parlays", "No Bankroll Plan",
    "FOMO Bets", "Team Bias", "Ignoring Odds", "Overbetting",
    "Skipping Research", "Emotional Bets", "Chalk Only", "Missed Injuries",
)

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun OnboardingBettingPitfallsPage(modifier: Modifier = Modifier) {
    val store = appGraph().onboarding
    val haptics = LocalHapticFeedback.current
    OnboardingPageScaffold(
        title = "What trips you up?",
        subtitle = "Choose any that sound familiar, or skip this question.",
        modifier = modifier,
    ) {
        FlowRow(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
            verticalArrangement = Arrangement.spacedBy(10.dp),
            maxItemsInEachRow = 2,
        ) {
            pitfalls.forEachIndexed { index, option ->
                OnboardingChip(
                    label = option,
                    isSelected = option in store.survey.bettingPitfalls,
                    modifier = Modifier.weight(1f).pageEntrance(2 + index),
                ) {
                    haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    store.toggleBettingPitfall(option)
                }
            }
        }
    }
}

// The `personalizedValue` page (casual time-bar chart / sharp "2× value, +30%
// hit rate, +40 units" benefit list) was DELETED to match iOS, which retired it
// because that performance copy is unsupported on a gambling-adjacent surface.
// iOS replaced it with the self-reported research-time value arc; that arc is a
// separate port (AND-003) and there is no placeholder in the meantime.

@Composable
fun OnboardingPrimaryGoalPage(modifier: Modifier = Modifier) {
    val store = appGraph().onboarding
    val goals = listOf(
        "Find profitable edges faster" to "bolt.fill",
        "Analyze data to improve strategy" to "chart.line.uptrend.xyaxis",
        "Track my performance over time" to "chart.bar.fill",
        "Get timely alerts for model picks" to "bell.badge.fill",
    )
    OnboardingPageScaffold(title = "What’s your main goal?", modifier = modifier) {
        Column(Modifier.padding(horizontal = 24.dp)) {
            goals.forEachIndexed { index, (goal, icon) ->
                OnboardingOptionCard(
                    title = goal,
                    icon = icon,
                    isSelected = store.survey.mainGoal == goal,
                    modifier = Modifier.pageEntrance(2 + index),
                ) { store.setMainGoal(goal) }
            }
        }
    }
}

@Composable
fun OnboardingAgentPitchIntroPage(modifier: Modifier = Modifier) {
    val store = appGraph().onboarding
    val accent = ResearchAccent
    val pagerState = rememberPagerState(initialPage = store.agentPitchSlide) {
        OnboardingStore.agentPitchSlideCount
    }

    // The shared Continue CTA advances the store's slide; a finger swipe advances
    // the pager. Keep both directions in lockstep so neither input can drift.
    LaunchedEffect(store.agentPitchSlide) {
        if (pagerState.currentPage != store.agentPitchSlide) {
            pagerState.animateScrollToPage(store.agentPitchSlide)
        }
    }
    LaunchedEffect(pagerState.currentPage) {
        if (store.agentPitchSlide != pagerState.currentPage) {
            store.setAgentPitchSlide(pagerState.currentPage)
        }
    }

    val slide = store.agentPitchSlide
    val title = if (slide == 0) "Give each agent a strategy" else "Not another chatbot"
    OnboardingPageScaffold(title = title, modifier = modifier, showFace = false) {
        // Keep this view outside the pager so a swipe can morph the same face.
        ResearchAgent(
            shape = when (slide) { 0 -> 0; 1 -> 1; else -> 3 },
            action = when (slide) {
                0 -> AgentAction.Working
                1 -> AgentAction.Reading
                else -> AgentAction.Notifying
            },
            size = 96.dp,
            modifier = Modifier.pageEntrance(1),
        )
        val active = LocalOnboardingPageIsActive.current
        BoxWithConstraints(Modifier.fillMaxWidth().padding(top = 8.dp)) {
            val scale = LocalDensity.current.fontScale.coerceAtLeast(1f)
            val height = when {
                slide == 2 -> if (maxWidth / scale < 350.dp) 550.dp else 475.dp
                maxWidth / scale < 350.dp -> 470.dp
                else -> 388.dp
            }
            HorizontalPager(
                state = pagerState,
                modifier = Modifier.fillMaxWidth().height(height * scale).pageEntrance(2),
            ) { page ->
                CompositionLocalProvider(LocalOnboardingPageIsActive provides (active && pagerState.currentPage == page)) {
                    when (page) {
                        0 -> StrategyExamples()
                        1 -> HistoricalWinRates()
                        else -> PickAlertPreview()
                    }
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(0.dp), modifier = Modifier.pageEntrance(3)) {
            repeat(OnboardingStore.agentPitchSlideCount) { index ->
                val isSelected = store.agentPitchSlide == index
                Box(
                    Modifier
                        .size(48.dp)
                        .semantics {
                            contentDescription = "Reason ${index + 1} of ${OnboardingStore.agentPitchSlideCount}"
                            selected = isSelected
                        }
                        .onboardingPressable(
                            onClickLabel = "Show reason ${index + 1}",
                            onClick = { store.setAgentPitchSlide(index) },
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Box(
                        Modifier
                            .size(width = if (isSelected) 18.dp else 6.dp, height = 6.dp)
                            .background(if (isSelected) accent else Color.White.copy(alpha = 0.25f), CircleShape),
                    )
                }
            }
        }
    }
}

@Composable
private fun StrategyExamples() {
    Column(
        Modifier.fillMaxSize().padding(horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            "They research games for you 24/7.", color = Color.White, fontSize = 19.sp,
            lineHeight = 24.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center,
            modifier = Modifier.padding(bottom = 18.dp),
        )
        AgentMotionProvider(enabled = LocalOnboardingPageIsActive.current && !LocalOnboardingReduceMotion.current) {
            StrategyRow("The Contrarian", "Look for value against the crowd.", 1, "#F261A1", Modifier.pageEntrance(0))
            HorizontalDivider(color = Color.White.copy(alpha = 0.09f))
            StrategyRow("Chalk Grinder", "Focus on favorites.", 3, "#15BC79", Modifier.pageEntrance(1))
            HorizontalDivider(color = Color.White.copy(alpha = 0.09f))
            StrategyRow("Plus Money Hunter", "Find underdogs at plus odds.", 4, "#FF981F", Modifier.pageEntrance(2))
        }
    }
}

@Composable
private fun StrategyRow(name: String, strategy: String, shape: Int, tint: String, modifier: Modifier) {
    Row(
        modifier.fillMaxWidth().padding(vertical = 17.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AgentMascot(shape, tint, 44.dp, identity = name, action = AgentAction.Idle)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(name, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            Text(strategy, fontSize = 16.sp, lineHeight = 21.sp, color = Color.White.copy(alpha = 0.7f))
        }
    }
}

@Composable
private fun HistoricalWinRates() {
    Column(
        Modifier.fillMaxSize().padding(horizontal = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            "Historical Win Rates", fontSize = 19.sp, fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center, color = Color.White,
        )
        WinRateChartCard(ResearchAccent)
        Column(Modifier.padding(top = 10.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Benefit("cylinder.split.1x2", "They access exclusive pro data")
            Benefit("trophy.fill", "They LEARN from the winners")
        }
    }
}

@Composable
private fun Benefit(icon: String, text: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(onboardingIcon(icon), null, tint = ResearchAccent, modifier = Modifier.size(22.dp))
        Text(text, fontSize = 17.sp, lineHeight = 21.sp, fontWeight = FontWeight.Medium, color = Color.White)
    }
}

@Composable
private fun WinRateChartCard(accent: Color) {
    BoxWithConstraints(Modifier.fillMaxWidth().height(194.dp * LocalDensity.current.fontScale.coerceAtLeast(1f))) {
        Canvas(Modifier.fillMaxSize()) {
            fun curve(mean: Float, sigma: Float, color: Color, width: Float) {
                val line = Path()
                val area = Path()
                val baseline = size.height * 0.86f
                area.moveTo(0f, baseline)
                for (i in 0..100) {
                    val xValue = 15f + i / 100f * 75f
                    val z = (xValue - mean) / sigma
                    val yValue = exp((-0.5f * z * z).toDouble()).toFloat()
                    val x = i / 100f * size.width
                    val y = baseline - yValue * size.height * 0.56f
                    if (i == 0) line.moveTo(x, y) else line.lineTo(x, y)
                    area.lineTo(x, y)
                }
                area.lineTo(size.width, baseline)
                area.close()
                drawPath(area, color.copy(alpha = 0.17f))
                drawPath(line, color, style = Stroke(width = width, cap = StrokeCap.Round))
            }
            val dash = PathEffect.dashPathEffect(floatArrayOf(8f, 8f))
            listOf(40f to Color.White.copy(alpha = 0.25f), 65f to accent.copy(alpha = 0.5f)).forEach { (value, color) ->
                val x = (value - 15f) / 75f * size.width
                drawLine(color, start = androidx.compose.ui.geometry.Offset(x, 38.sp.toPx()), end = androidx.compose.ui.geometry.Offset(x, size.height * 0.88f), strokeWidth = 2f, pathEffect = dash)
            }
            curve(40f, 9f, Color.White.copy(alpha = 0.45f), 2.dp.toPx())
            curve(65f, 6.5f, accent, 2.5.dp.toPx())
        }
        Text(
            "Civilian\n~40%", color = Color.White.copy(alpha = 0.7f),
            fontSize = 12.sp, lineHeight = 15.sp, fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
            modifier = Modifier.align(Alignment.TopCenter).offset(x = -maxWidth / 6),
        )
        Text(
            "Sports Agent\n~65%", color = accent,
            fontSize = 12.sp, lineHeight = 15.sp, fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
            modifier = Modifier.align(Alignment.TopCenter).offset(x = maxWidth / 6),
        )
        Text("40%", color = Color.White.copy(alpha = 0.62f), fontSize = 11.sp,
            modifier = Modifier.align(Alignment.BottomCenter).offset(x = -maxWidth / 6))
        Text("65%", color = Color.White.copy(alpha = 0.62f), fontSize = 11.sp,
            modifier = Modifier.align(Alignment.BottomCenter).offset(x = maxWidth / 6))
    }
}

// A local example. The banner and pick share one expanding surface.
@Composable
private fun PickAlertPreview() {
    val active = LocalOnboardingPageIsActive.current
    val reduced = LocalOnboardingReduceMotion.current
    var expanded by remember(active, reduced) { mutableStateOf(reduced) }
    var reply by remember(active, reduced) { mutableStateOf(reduced) }
    LaunchedEffect(active, reduced) {
        if (!active || reduced) return@LaunchedEffect
        delay(2_100)
        expanded = true
        delay(750)
        reply = true
    }

    Column(
        Modifier.fillMaxSize().padding(horizontal = 24.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        SlideHeading("Edges served daily")
        AnimatedContent(
            targetState = expanded,
            transitionSpec = {
                (fadeIn(tween(320)) togetherWith fadeOut(tween(170)))
                    .using(SizeTransform { _, _ -> tween(430) })
            },
            contentAlignment = Alignment.TopCenter,
            label = "Expand pick notification",
        ) { opened ->
            if (opened) {
                OutliersTrendCard(
                    card = exampleTrendCard,
                    displayMode = OutliersTrendCardMode.Expanded,
                    modifier = Modifier.fillMaxWidth(),
                )
            } else {
                val context = LocalContext.current
                val appIcon = remember(context) {
                    context.applicationInfo.loadIcon(context.packageManager).toBitmap(144, 144).asImageBitmap()
                }
                Row(
                    Modifier.fillMaxWidth()
                        .background(Color(0xFF292A2E), RoundedCornerShape(26.dp))
                        .padding(16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Image(appIcon, contentDescription = null, modifier = Modifier.size(42.dp))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text("WagerProof  ·  now", fontSize = 13.sp, color = Color.White.copy(alpha = 0.72f))
                        Text("New pick from your agent", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                        Text("Buffalo at Kansas City", fontSize = 15.sp, color = Color.White.copy(alpha = 0.82f))
                    }
                }
            }
        }
        AnimatedVisibility(
            reply, enter = slideInVertically(tween(340)) { it / 3 } + fadeIn(tween(340)),
        ) {
            Row(
                verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                ResearchAgent(shape = 3, action = AgentAction.Nod, size = 28.dp)
                Text(
                    "I like KC −2.5. They’ve covered their last six as favorites.",
                    color = Color.White, fontSize = 16.sp, lineHeight = 22.sp,
                    modifier = Modifier.weight(1f)
                        .background(ResearchAccent.copy(alpha = 0.17f), RoundedCornerShape(19.dp, 19.dp, 19.dp, 5.dp))
                        .padding(15.dp),
                )
            }
        }
    }
}

private val exampleTrendCard = OutliersTrendsCard(
    id = "onboarding-trend-example",
    gameId = "onboarding-trend-example",
    matchupLabel = "BUF @ KC",
    subjectKind = OutliersTrendsSubjectKind.TEAM,
    subjectName = "Kansas City Chiefs",
    subjectDetail = "Team trends",
    teamAbbr = "KC",
    playerId = null,
    marketKey = "spread",
    betTypeLabel = "Spread",
    trendValue = 0.8,
    trendSampleN = 5,
    lineContext = null,
    bettingLines = listOf(
        OutliersTrendsBettingLine("onb-line-1", "Spread", "KC -2.5", "-108", teamAbbr = "KC"),
    ),
    rows = listOf(
        OutliersTrendsCardRow("onb-r1", "Won 5 of last 5 vs this opponent", null, 1.0, 5),
        OutliersTrendsCardRow("onb-r2", "Covered 6 of last 6 as favorite", null, 1.0, 6),
        OutliersTrendsCardRow("onb-r3", "Won 4 of last 4 road games", null, 1.0, 4),
        OutliersTrendsCardRow("onb-r4", "Covered 5 of last 5 in division", null, 1.0, 5),
        OutliersTrendsCardRow("onb-r5", "Covered 7 of last 8 primetime games", null, 0.88, 8),
        OutliersTrendsCardRow("onb-r6", "Over hit in 6 of last 7 at home", null, 0.86, 7),
    ),
)

@Composable
private fun SlideHeading(text: String) {
    Text(text, color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
}

// The `attPriming` page was DELETED. It mocked up iOS's App Tracking
// Transparency system alert ("Allow WagerProof to track your activity…", Allow /
// Ask App Not to Track, "Tap Allow when the pop-up appears") but Android has no
// ATT: nothing was ever requested, so every user was told to answer a prompt
// that could never appear. Play's advertising-ID access is a manifest
// permission with no runtime dialog, so there is nothing to prime for.
