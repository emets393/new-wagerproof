package com.wagerproof.app.features.home

import com.wagerproof.core.services.AnalyticsService

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.core.spring
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.draw.alpha
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.wagerproof.app.di.appGraph
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.CustomAccessibilityAction
import com.wagerproof.core.design.components.AppModalBottomSheet
import com.wagerproof.core.design.components.shimmering
import com.wagerproof.app.features.agents.components.AgentGradeStamp
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.zIndex
import com.wagerproof.app.features.shared.InitialsDisc
import com.wagerproof.app.features.shared.RemoteImage
import com.wagerproof.app.features.gamecards.GameCardTeamAvatar
import com.wagerproof.app.features.gamecards.defaultColors
import com.wagerproof.app.features.gamecards.resolveLogo
import com.wagerproof.app.features.nfl.NFLTeamColors
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.HomePick
import kotlinx.coroutines.delay

/**
 * One pick in the Home feed: paired team avatars, the pick with its market mark,
 * price and game time, then one real reason at a time. The trailing slot shows
 * the user's own agents that made this exact pick, or a chevron.
 * iOS `HomePickRow`.
 */
@Composable
fun HomePickRow(pick: HomePick, onTap: () -> Unit, modifier: Modifier = Modifier) {
    var showAgents by remember(pick.id) { mutableStateOf(false) }
    val motion = LocalMatchMotion.current
    fun openPick() {
        AnalyticsService.track("Pick Opened", mapOf("source" to "feed",
            "selection_id" to AnalyticsService.selectionKey(com.wagerproof.core.stores.homefeed.SavedPick.from(pick, null).id),
            "sport" to pick.sport.name.lowercase(), "market" to pick.market.name.lowercase()))
        onTap()
    }
    if (showAgents && pick.agents.isNotEmpty()) {
        androidx.compose.runtime.LaunchedEffect(pick.id) { AnalyticsService.track("Consensus Opened") }
        DisposableEffect(motion) {
            motion?.presenting = true
            onDispose { motion?.presenting = false }
        }
        val graph = appGraph()
        AppModalBottomSheet(onDismissRequest = { showAgents = false }) {
            LazyColumn(Modifier.fillMaxWidth().padding(horizontal = 20.dp)) {
                item {
                    Text(pick.title, fontWeight = FontWeight.Bold, fontSize = 20.sp)
                    Text("${pick.away.abbr} @ ${pick.home.abbr} · ${pick.timeLabel}", color = AppColors.appTextSecondary)
                    Text("Agents on this pick (${pick.agents.size})", Modifier.padding(vertical = 12.dp), fontWeight = FontWeight.SemiBold)
                }
                itemsIndexed(pick.agents, key = { _, agent -> agent.id }) { index, agent ->
                    val performance = graph.agents.agents.firstOrNull { it.id.equals(agent.id, true) }?.performance
                    Row(Modifier.fillMaxWidth().padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        MatchPortrait(pick, agent, graph.agentsLeaderboard.crownRanks[agent.id.lowercase()], index, false, Modifier, inFeed = false)
                        Column(Modifier.weight(1f)) {
                            Text(agent.name, fontWeight = FontWeight.SemiBold)
                            AgentVoice.line(pick, agent.id)?.let {
                                AgentSpeechBubble(it, pick.peerFor(agent.id), agent.color, Modifier.padding(vertical = 6.dp), tailAtStart = true)
                            }
                            agent.confidence?.let { Text("$it/5 confidence", color = AppColors.appPrimary) }
                            agent.rationale?.let { Text(it, fontSize = 14.sp) }
                            if (performance != null) {
                                Text("${performance.recordLabel} · ${performance.netUnitsLabel}", color = AppColors.appTextSecondary)
                            }
                        }
                        AgentGradeStamp(performance)
                    }
                    HorizontalDivider(color = AppColors.appBorder)
                }
            }
        }
    }
    Column(
        modifier
            .fillMaxWidth()
            .testTag("home.pick.${pick.id}")
            .clickable(onClickLabel = "Open the matchup", onClick = ::openPick)
            // TalkBack reads the pick once, with every reason, however far the
            // rotating line has got.
            .clearAndSetSemantics {
                contentDescription = pick.accessibilityText
                if (pick.agents.isNotEmpty()) {
                    customActions = listOf(CustomAccessibilityAction("Show agents on this pick") { showAgents = true; true })
                }
                role = Role.Button
                onClick("Open the matchup") { openPick(); true }
            }
            .padding(horizontal = 16.dp),
    ) {
        Row(Modifier.padding(vertical = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            HomeTeamPair(pick)
            val hasAgents = pick.agents.isNotEmpty()
            val largeText = LocalDensity.current.fontScale >= 1.3f
            val lead = pick.agents.firstOrNull()
            val speech = motion?.speech?.takeIf { !largeText && lead != null && it.first == pick.id + "|" + lead.id }?.second
            // Keeps the words on screen while the bubble scales away.
            val lastSpeech = remember(pick.id) { mutableStateOf("") }
            if (speech != null) lastSpeech.value = speech
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    HomeMarketMark(pick, Modifier.padding(top = 2.dp))
                    Text(pick.title, color = AppColors.appTextPrimary, fontSize = 16.sp, lineHeight = 21.sp,
                        fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                    pick.price?.let { Odds(it, 16) }
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Box(Modifier.weight(1f)) {
                        Column(Modifier.fillMaxWidth().alpha(if (speech != null) 0f else 1f)) {
                            Text(
                                listOf(pick.matchup, pick.sport.label, pick.timeLabel.replace(" ", "\u00a0")).filter { it.isNotEmpty() }.joinToString(" · "),
                                color = AppColors.appTextSecondary, fontSize = 12.sp, lineHeight = 16.sp,
                                maxLines = if (largeText) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.padding(top = 3.dp),
                            )
                            if (pick.reasons.isNotEmpty()) ReasonLine(pick.reasons, seed = pick.id, modifier = Modifier.padding(top = 6.dp))
                        }
                        if (lead != null) {
                            val reduced = motion?.reduced == true
                            androidx.compose.animation.AnimatedVisibility(
                                visible = speech != null, modifier = Modifier.matchParentSize().wrapContentSize(Alignment.CenterEnd, unbounded = false),
                                enter = if (reduced) fadeIn(tween(0)) else fadeIn(tween(160)) + scaleIn(spring(0.8f, 420f), 0.7f, TransformOrigin(1f, .5f)),
                                exit = fadeOut(tween(if (reduced) 0 else 180)),
                            ) {
                                AgentSpeechBubble(lastSpeech.value, pick.peerFor(lead.id), lead.color, Modifier.offset(x = 6.dp, y = 2.dp), compact = true)
                            }
                        }
                    }
                    if (!hasAgents) {
                        Icon(AppIcon.CHEVRON_RIGHT.imageVector, contentDescription = null, tint = AppColors.appTextMuted, modifier = Modifier.size(18.dp))
                    } else if (!largeText) {
                        AgentStack(pick) { showAgents = true }
                    }
                }
                if (hasAgents && largeText) AgentStack(pick, Modifier.align(Alignment.End)) { showAgents = true }
            }
        }
        HorizontalDivider(color = AppColors.appBorder, thickness = 0.5.dp)
    }
}

@Composable
private fun Odds(price: Int, size: Int) {
    Text(HomeFeedFormat.price(price), color = AppColors.appTextPrimary, fontSize = size.sp,
        lineHeight = (size + 4).sp, fontWeight = FontWeight.Medium, style = TabularFigures)
}

private val TabularFigures = TextStyle(fontFeatureSettings = "tnum")

/** Away badge above, home badge below and to the right. */
@Composable
internal fun HomeTeamPair(pick: HomePick, modifier: Modifier = Modifier, size: Dp = 30.dp) {
    Box(modifier.size(width = size * 4 / 3, height = size * 5 / 3)) {
        val prop = pick.prop
        if (prop == null) {
            TeamBadge(pick, pick.away, size)
            TeamBadge(pick, pick.home, size, Modifier.offset(x = size / 3, y = size * 2 / 3))
        } else {
            val diameter = size * 1.23f
            val initials = prop.playerName.split(" ").mapNotNull { it.firstOrNull() }.take(2).joinToString("").uppercase()
            RemoteImage(
                url = prop.headshotUrl, contentDescription = prop.playerName,
                modifier = Modifier.size(diameter).clip(CircleShape).background(AppColors.appSurfaceMuted),
                contentScale = ContentScale.Crop,
                loading = { InitialsDisc(initials, diameter) },
                error = { InitialsDisc(initials, diameter) },
            )
            prop.team?.let { TeamBadge(pick, it, size * .73f, Modifier.offset(x = size * .60f, y = size * .88f)) }
        }
    }
}

@Composable
private fun TeamBadge(pick: HomePick, team: HomePick.Team, size: Dp, modifier: Modifier = Modifier) {
    // The surface ring keeps the two badges apart where they overlap.
    Box(modifier.offset(x = (-1).dp, y = (-1).dp).background(AppColors.appSurface, CircleShape).padding(1.dp)) {
        val sport = pick.sport.name
        GameCardTeamAvatar(
            sport = sport, team = team.name, diameter = size,
            colors = if (pick.sport == GamesStore.Sport.nfl) NFLTeamColors.colorPair(team.name) else defaultColors(sport, team.name),
            logoURL = team.logoUrl ?: resolveLogo(sport, team.name),
            showsTeamRing = false,
        )
    }
}

/**
 * ± for a spread, ML for a moneyline, ↑ or ↓ for over and under. A posted prop with
 * no side reads O/U, or TD for a touchdown.
 */
@Composable
internal fun HomeMarketMark(pick: HomePick, modifier: Modifier = Modifier) {
    val side = pick.side
    val isArrow = side == HomePick.Side.OVER || side == HomePick.Side.UNDER
    val isMoneyline = pick.market == HomePick.Market.MONEYLINE
    val text = when {
        side == HomePick.Side.UNDECIDED -> if (pick.prop?.marketKey == "player_anytime_td") "TD" else "O/U"
        isMoneyline -> "ML"
        else -> "±"
    }
    val tint: Color = when (side) {
        HomePick.Side.OVER -> AppColors.appPrimary
        HomePick.Side.UNDER -> AppColors.appAccentAmber
        HomePick.Side.UNDECIDED -> AppColors.appTextSecondary
        else -> if (isMoneyline) AppColors.appAccentPurple else AppColors.appAccentBlue
    }
    val shape = RoundedCornerShape(5.dp)
    Box(
        modifier
            .size(width = if (isArrow) 18.dp else 26.dp, height = if (isArrow) 18.dp else 17.dp)
            .background(tint.copy(alpha = 0.14f), shape)
            .border(0.5.dp, tint.copy(alpha = 0.28f), shape),
        contentAlignment = Alignment.Center,
    ) {
        if (isArrow) {
            val icon = if (side == HomePick.Side.OVER) AppIcon.ARROW_UP else AppIcon.ARROW_DOWN
            Icon(icon.imageVector, contentDescription = null, tint = tint, modifier = Modifier.size(13.dp))
        } else {
            val size = if (text == "±") 14.sp else 10.sp
            Text(text, color = tint, fontSize = size, lineHeight = size, fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
private fun AgentStack(pick: HomePick, modifier: Modifier = Modifier, onTap: () -> Unit) {
    val graph = appGraph()
    val crowns = graph.agentsLeaderboard.crownRanks
    val working = graph.agentActivity.activeIds
    val agents = pick.agents
    val motion = LocalMatchMotion.current
    Row(modifier.clickable(onClick = onTap).padding(top = if (pick.hasMassiveSignal) 14.dp else 5.dp), horizontalArrangement = Arrangement.spacedBy((-8).dp), verticalAlignment = Alignment.CenterVertically) {
        agents.take(MAX_FACES).forEachIndexed { index, agent ->
            key(agent.id) {
                MatchPortrait(pick, agent, crowns[agent.id.lowercase()], index, agent.id.lowercase() in working,
                    Modifier.zIndex((MAX_FACES - index).toFloat()))
            }
        }
        if (agents.size > MAX_FACES) {
            Text("+${agents.size - MAX_FACES}", color = AppColors.appTextSecondary, fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 12.dp)
                    .alpha(if (motion == null || motion.reduced || motion.revealed[pick.id + "|+more"] == true) 1f else 0f))
        }
    }
}

internal const val MAX_FACES = 3

/**
 * Shows up to four facts one at a time. Each line changes on its own beat, so the
 * screen never flips all at once. With animations turned off it stays on the
 * first, strongest fact. Lines off screen and a backgrounded app do not run.
 */
@Composable
private fun ReasonLine(reasons: List<HomePick.Reason>, seed: String, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val owner = LocalLifecycleOwner.current
    var index by remember(reasons) { mutableIntStateOf(0) }
    if (!reduceMotion && reasons.size > 1) {
        LaunchedEffect(reasons, owner) {
            owner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                // Lines start up to four seconds apart, from a stable hash of the row.
                delay(3_600L + (seed.hashCode() and 0xFFFF) % 40 * 100L)
                while (true) {
                    index = (index + 1) % reasons.size
                    delay(4_500)
                }
            }
        }
    }
    val maxLines = if (LocalDensity.current.fontScale >= 1.3f) 4 else 2
    Box(modifier.fillMaxWidth()) {
    // Reserve the tallest reason, so the next one never moves the rows below.
    reasons.forEach { Text(reasonText(it), Modifier.alpha(0f), fontSize = 12.sp, lineHeight = 17.sp, maxLines = maxLines, style = TabularFigures) }
    AnimatedContent(
        targetState = index.coerceIn(reasons.indices),
        transitionSpec = {
            (slideInVertically(tween(350, easing = FastOutSlowInEasing)) { it / 3 } + fadeIn(tween(350))) togetherWith fadeOut(tween(200))
        },
        label = "home-reason",
        modifier = Modifier.fillMaxWidth(),
    ) { shown ->
        Text(
            reasonText(reasons[shown]), color = AppColors.appTextSecondary, fontSize = 12.sp, lineHeight = 17.sp,
            maxLines = maxLines, overflow = TextOverflow.Ellipsis, style = TabularFigures,
        )
    }
    }
}

private fun reasonText(reason: HomePick.Reason) = buildAnnotatedString {
    withStyle(SpanStyle(color = AppColors.appPrimary, fontWeight = FontWeight.Medium)) { append(reason.highlight) }
    append("  ${reason.detail}")
}

@Composable
internal fun HomePickSkeleton() {
    @Composable
    fun Bar(height: Dp, modifier: Modifier) = Box(modifier.height(height).background(AppColors.appSkeleton, CircleShape))
    // Same frame as a real row: two overlapping logos, three lines, a price over a face.
    Row(
        Modifier.fillMaxWidth().shimmering().padding(horizontal = 16.dp, vertical = 14.dp).clearAndSetSemantics { },
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(Modifier.size(43.dp, 47.dp)) {
            Box(Modifier.size(29.dp).background(AppColors.appSkeleton, CircleShape))
            Box(Modifier.offset(14.dp, 18.dp).size(29.dp).background(AppColors.appSkeleton, CircleShape))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Bar(15.dp, Modifier.widthIn(max = 175.dp).fillMaxWidth())
            Bar(10.dp, Modifier.widthIn(max = 122.dp).fillMaxWidth())
            Bar(11.dp, Modifier.widthIn(max = 208.dp).fillMaxWidth())
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Bar(11.dp, Modifier.width(38.dp))
            Box(Modifier.size(31.dp).background(AppColors.appSkeleton, CircleShape))
        }
    }
}
