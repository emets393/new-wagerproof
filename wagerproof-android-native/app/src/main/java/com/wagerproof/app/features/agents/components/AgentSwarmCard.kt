package com.wagerproof.app.features.agents.components

import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.services.AgentSwarmService
import com.wagerproof.core.services.SwarmReport
import com.wagerproof.core.services.TriggerV3RunStatus
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.delay

/** Phases can repeat after an invalid submission. A review only advances within a run. */
internal data class ReviewStage(val id: String? = null, val step: Int = 0, val started: Boolean = false, val checks: Int = 0) {
    fun update(run: TriggerV3RunStatus?): ReviewStage {
        run ?: return this
        val previous = if (id == run.id) this else ReviewStage(run.id)
        val calls = maxOf(previous.checks, run.metadata.toolCalls ?: 0)
        val next = when (run.metadata.phase) {
            "loading_slate" -> 0
            "analyzing" -> if (calls > 0) 1 else 0
            "submitting", "finalizing", "done" -> 2
            else -> return previous.copy(checks = calls)
        }
        return ReviewStage(run.id, maxOf(next, previous.step), true, calls)
    }
}

private enum class SwarmPage(val title: String) {
    Info("How Agent Swarm works"), Games("Games covered"), Props("Player props screened"), Picks("Picks shortlisted")
}

internal val LocalPreviewResearch = staticCompositionLocalOf<SwarmReport?> { null }

private val stamp = DateTimeFormatter.ofPattern("MMM d, h:mm a z").withZone(ZoneId.systemDefault())

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AgentGenerationCard(
    spriteIndex: Int,
    accent: Color,
    state: TriggerV3RunStatus?,
    isGenerating: Boolean,
    canGenerate: Boolean,
    lockedLabel: String,
    onGenerate: () -> Unit,
    modifier: Modifier = Modifier,
    conclusion: String? = null,
    remaining: Int? = null,
    includesWeekly: Boolean = false,
    weekly: Boolean = false,
    agent: Agent? = null,
    hasPicks: Boolean = false,
    reviewed: Boolean = false,
    reviewOpen: Boolean = false,
    onOpenReview: () -> Unit = {},
    preview: Boolean = false,
) {
    val name = agent?.name ?: "Your agent"
    val sports = agent?.preferredSports.orEmpty()
    val tint = agent?.avatarColor ?: "gradient:#22C55E,#0EA5E9"
    var report by remember(sports, preview) { mutableStateOf<SwarmReport?>(null) }
    var request by remember(sports) { mutableIntStateOf(0) }
    var page by remember(agent?.id) { mutableStateOf<SwarmPage?>(null) }
    val repeat = reviewed || hasPicks || conclusion != null
    val compact = repeat && !reviewOpen && !isGenerating
    val canLoad = !preview && sports.isNotEmpty() && (canGenerate || remaining == 0 || reviewed || hasPicks || isGenerating)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(sports, request, canLoad, lifecycle) {
        if (!canLoad) return@LaunchedEffect
        var refresh = request > 0
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                report = AgentSwarmService.load(sports, refresh)
                refresh = false
                delay(300_000L)
            }
        }
    }
    val result = if (preview) LocalPreviewResearch.current else report
    Column(
        modifier.fillMaxWidth().animateContentSize().padding(vertical = 8.dp)
            .background(AppColors.appSurfaceElevated, RoundedCornerShape(22.dp)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(Modifier.fillMaxWidth().clickable(onClickLabel = "How Agent Swarm works") { page = SwarmPage.Info },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            SwarmMark(Modifier.size(34.dp))
            Column(Modifier.weight(1f)) {
                Text(result?.headline() ?: "Agent Swarm", fontWeight = FontWeight.SemiBold, color = AppColors.appTextPrimary, fontSize = 16.sp)
                val stamped = result?.asOf?.let { "As of ${stamp.format(it)}" }
                Text(stamped ?: when {
                    !canLoad -> "How it works"
                    result == null -> "Loading research…"
                    result.games == null -> "Research unavailable"
                    result.games == 0 -> "No upcoming games"
                    else -> "Waiting for published lines"
                }, color = AppColors.appTextSecondary, fontSize = 12.sp)
            }
            Text("›", fontSize = 22.sp, color = AppColors.appTextSecondary)
        }
        if (result?.partial == true) {
            Text(if (result.games == null) "Research unavailable. Retry" else "Some boards couldn’t load. Retry",
                Modifier.clickable { report = null; request++ }.padding(vertical = 6.dp),
                color = AppColors.appTextSecondary, fontSize = 14.sp)
        }
        if (!compact && result?.games != null && !weekly) {
            if (!isGenerating) Text(
                result.summary(name),
                color = AppColors.appTextSecondary, fontSize = 14.sp, lineHeight = 20.sp)
            Column {
                listOf(SwarmPage.Games to result.games, SwarmPage.Props to result.props, SwarmPage.Picks to result.shortlisted)
                    .forEach { (metric, count) ->
                        Row(Modifier.fillMaxWidth().clickable { page = metric }.padding(vertical = 9.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                            Dot(if (count == null) null else "✓")
                            Text(metric.title, Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 14.sp)
                            Text(count?.let { "%,d".format(it) } ?: "—", color = AppColors.appTextPrimary, fontWeight = FontWeight.Bold)
                            Text("›", color = AppColors.appTextSecondary)
                        }
                    }
            }
        }
        when {
            isGenerating -> ReviewRail(name, weekly, state)
            compact -> if (!hasPicks) {
                Text(conclusion ?: "Today’s review is complete. No current tickets.",
                    color = AppColors.appTextSecondary, fontSize = 14.sp)
                if (canGenerate) TextButton(onClick = onOpenReview) { Text("Check again") }
            }
            else -> {
                HorizontalDivider(color = AppColors.appBorder)
                if (canGenerate) Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    AgentMascot(spriteIndex, tint, 34.dp, identity = "review-$spriteIndex")
                    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        Text(if (repeat) "Check again with $name" else "One last check from $name",
                            fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = AppColors.appTextPrimary)
                        Text(if (repeat) "I’ll check the latest prices and keep your earlier picks. This uses one manual review."
                            else "Odds can change. I’ll check the latest prices and only share picks that still fit your strategy.",
                            color = AppColors.appTextSecondary, fontSize = 14.sp, lineHeight = 20.sp)
                    }
                }
                SwipeToGeneratePill(
                    title = when { !canGenerate -> lockedLabel; repeat -> "Swipe to check again"; else -> "Swipe to review today’s picks" },
                    accent = accent, isEnabled = canGenerate, onCommit = onGenerate, filled = true,
                )
                if (canGenerate && remaining != null) {
                    val suffix = if (includesWeekly) " · Includes a weekly parlay check" else ""
                    Text("$remaining manual " + (if (remaining == 1) "review" else "reviews") + " left today$suffix",
                        Modifier.align(Alignment.CenterHorizontally), color = AppColors.appTextSecondary, fontSize = 12.sp)
                }
            }
        }
    }

    page?.let { selected ->
        ModalBottomSheet(onDismissRequest = { page = null }, containerColor = Color(0xFF161C22),
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(selected.title, color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Bold)
                if (selected == SwarmPage.Info) {
                    Text("WagerProof’s Agent Swarm watches the full board around the clock. It narrows the field to the strongest game picks and props for $name to review.", color = Color(0xFFCED5DA), fontSize = 15.sp)
                    Text("$name applies your strategy to the shortlist and can search the full board, test ideas against history, and check live data and news. Only picks that fit make it through. Sometimes that means passing.", color = Color(0xFFCED5DA), fontSize = 15.sp)
                    SwarmIllustration(name, spriteIndex, tint)
                    if (result?.games != null) {
                        Detail(SwarmPage.Games.title, result.games)
                        Detail(SwarmPage.Props.title, result.props)
                        Detail(SwarmPage.Picks.title, result.shortlisted)
                        if (result.partial) Text("Some boards didn’t load. These counts are incomplete.", color = Color.LightGray)
                    }
                } else {
                    Text(when (selected) {
                        SwarmPage.Games -> "Upcoming games in your agent’s sports. Football uses the next available week. Other sports use today’s games in Eastern time."
                        SwarmPage.Props -> "Each player and market counts once per game, even across multiple sportsbooks."
                        else -> "Qualifying game picks and player props combined. Your agent may pass on any of these."
                    }, color = Color.LightGray, fontSize = 15.sp)
                    result?.leagues?.forEach { league ->
                        Column(Modifier.fillMaxWidth().background(Color.White.copy(.06f), RoundedCornerShape(16.dp)).padding(14.dp)) {
                            Text(league.sport.label, fontWeight = FontWeight.Bold, color = Color.White)
                            when (selected) {
                                SwarmPage.Games -> {
                                    if (league.gamesByDay.isEmpty()) Detail("Upcoming games", league.games)
                                    league.gamesByDay.forEach { (day, count) -> Detail(day, count) }
                                }
                                SwarmPage.Props -> {
                                    if (league.propsByMarket.isEmpty()) Detail("Player props screened", league.props)
                                    league.propsByMarket.forEach { (label, count) -> Detail(label, count) }
                                }
                                else -> {
                                    Detail("Game picks", league.gamePicks, league.gameBreakdown)
                                    Detail("Player props", league.propPicks, league.propBreakdown)
                                }
                            }
                            if (selected == SwarmPage.Picks) league.gameUpdate?.let {
                                Text("Game picks updated ${stamp.format(it)}", color = Color.LightGray, fontSize = 12.sp)
                            }
                            if (selected != SwarmPage.Games) league.propUpdate?.let {
                                Text("Props updated ${stamp.format(it)}", color = Color.LightGray, fontSize = 12.sp)
                            }
                        }
                    }
                    Text("A dash means the board is unavailable or has no published entries.", color = Color.LightGray, fontSize = 13.sp)
                }
            }
            Button(modifier = Modifier.fillMaxWidth().padding(20.dp), onClick = { page = null },
                colors = ButtonDefaults.buttonColors(containerColor = AppColors.appWin, contentColor = Color.Black)) {
                Text("Got it", fontWeight = FontWeight.Bold)
            }
        }
    }
}

@Composable
private fun Detail(label: String, count: Int?, breakdown: Map<String, Int> = emptyMap()) {
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
        Text(label, Modifier.weight(1f), color = Color.LightGray)
        Text(count?.toString() ?: "—", color = Color.White)
    }
    if (breakdown.isNotEmpty()) {
        Text(breakdown.entries.joinToString(" · ") { (key, value) -> "$value ${key.lowercase()}" },
            color = Color.LightGray, fontSize = 13.sp)
    }
}

@Composable
private fun Dot(label: String?, active: Boolean = false) {
    val color = if (label == null) AppColors.appTextSecondary else AppColors.appWin
    Box(Modifier.size(22.dp).background(color.copy(alpha = .16f), CircleShape), contentAlignment = Alignment.Center) {
        if (active) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = color)
        else Text(label ?: "·", color = color, fontWeight = FontWeight.Bold, fontSize = 13.sp, lineHeight = 16.sp)
    }
}

@Composable
private fun ReviewRail(name: String, weekly: Boolean, state: TriggerV3RunStatus?) {
    var previous by remember(weekly) { mutableStateOf(ReviewStage()) }
    val stage = previous.update(state)
    SideEffect { previous = stage }
    val headings = listOf(
        if (!stage.started) "Starting the review" else if (stage.step > 0) "Odds reviewed" else "Reviewing current odds",
        if (stage.step > 1) "Strategy applied" else "Applying your strategy",
        "Finalizing recommendations",
    )
    var collapsed by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clickable { collapsed = !collapsed }.padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(if (weekly) "$name is checking weekly parlays" else "$name is reviewing",
            Modifier.weight(1f), color = AppColors.appTextPrimary, fontWeight = FontWeight.Bold)
        Text("${stage.step + 1} of 3  ${if (collapsed) "⌄" else "⌃"}", color = AppColors.appTextSecondary, fontSize = 13.sp)
    }
    headings.forEachIndexed { i, title ->
        if (!collapsed || i == stage.step) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Dot(when { i < stage.step -> "✓"; i == stage.step -> ""; else -> null }, i == stage.step)
                Column(Modifier.weight(1f)) {
                    Text(title, Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                        color = if (i > stage.step) AppColors.appTextSecondary else AppColors.appTextPrimary, fontSize = 15.sp)
                    if (i == stage.step) Thought(stage, weekly)
                }
            }
        }
    }
    if (stage.checks > 0) {
        Text("${stage.checks} research " + if (stage.checks == 1) "check" else "checks",
            color = AppColors.appTextSecondary, fontSize = 13.sp)
    }
    state?.startedAt?.let { ElapsedTimerText(it, AppColors.appTextSecondary) }
}

@Composable
private fun Thought(stage: ReviewStage, weekly: Boolean) {
    // These are explanations of a phase. Only worker metadata can change the phase.
    val lines = when {
        !stage.started -> listOf("The review starts as soon as your agent is ready.")
        weekly -> listOf(listOf("Checking this week’s football lines.", "Finding legs that fit together.", "Weighing the whole ticket.")[stage.step])
        stage.step == 0 -> listOf("Comparing lines and props with model estimates.", "Checking how much room the price leaves.", "Weighing price against probability.")
        stage.step == 1 -> listOf("Checking which signals support the model.", "Applying your risk settings.", "Filtering plays against your preferences.")
        else -> listOf("Checking which plays still fit.", "Weighing the case against each pick.", "Preparing the reasons for the final decision.")
    }
    var i by remember(stage.step, stage.started, weekly) { mutableIntStateOf(0) }
    LaunchedEffect(lines) {
        while (lines.size > 1) { delay(3500); i = (i + 1) % lines.size }
    }
    val pulse by rememberInfiniteTransition(label = "review").animateFloat(.67f, 1f,
        infiniteRepeatable(tween(1150), RepeatMode.Reverse), label = "review thought")
    Crossfade(lines[i], label = "review explanation") { line ->
        Text(line, color = AppColors.appTextSecondary.copy(alpha = pulse), fontSize = 14.sp, lineHeight = 19.sp)
    }
}
