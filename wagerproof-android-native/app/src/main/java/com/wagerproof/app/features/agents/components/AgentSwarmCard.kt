package com.wagerproof.app.features.agents.components

import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.PriorityHigh
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalContext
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
import com.wagerproof.app.features.agents.ReviewOutcome
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.services.AgentSwarmService
import com.wagerproof.core.services.SwarmReport
import com.wagerproof.core.services.TriggerV3RunStatus
import java.time.Duration
import java.time.ZoneId
import java.time.ZonedDateTime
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
    Info("How Agent Swarm works"), Games("Games covered"), Props("Player props screened"), Picks("Picks shortlisted"), Activity("This review")
}

internal val LocalPreviewResearch = staticCompositionLocalOf<SwarmReport?> { null }

private val stamp = DateTimeFormatter.ofPattern("MMM d, h:mm a z").withZone(ZoneId.systemDefault())

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AgentGenerationCard(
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
    /** What the last finished run left. A failure stays on the card until the next review. */
    outcome: ReviewOutcome? = null,
    /** Automatic runs never claim to come from the owner. */
    automatic: Boolean = false,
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
    var previous by remember(weekly) { mutableStateOf(ReviewStage()) }
    val stage = previous.update(state)
    SideEffect { previous = stage }
    val finished = outcome.takeIf { !isGenerating && !reviewOpen }
        ?: ReviewOutcome.Passed.takeIf { compact && !hasPicks && conclusion != null }
    val problem = finished == ReviewOutcome.Failed || finished == ReviewOutcome.Delayed
    val research = result?.takeIf { it.games != null }
    val reload = { report = null; request++ }

    Column(
        modifier.fillMaxWidth().padding(top = 4.dp, bottom = 10.dp).swarmSurface(problem).animateContentSize()
            .padding(if (compact && hasPicks && finished == null) 13.dp else 16.dp),
    ) {
        when {
            isGenerating -> Reviewing(name, weekly, automatic, stage, research, onMetric = { page = it }, onDetails = { page = SwarmPage.Activity })
            finished != null -> Finished(finished, name, conclusion, research, hasPicks, onOpenReview) { page = SwarmPage.Activity }
            else -> {
                SwarmLabel(result, canLoad) { page = SwarmPage.Info }
                if (compact) {
                    if (!hasPicks) {
                        Text("Today’s review is complete. No current tickets.", Modifier.padding(top = 12.dp), color = swarmCopy, fontSize = 15.sp, lineHeight = 21.sp)
                        if (canGenerate) SwarmFooter("No picks added", "Check again", onOpenReview)
                    }
                } else {
                    if (result?.partial == true) Row(Modifier.fillMaxWidth().padding(top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            if (research == null) "The research didn’t load." else "Some research didn’t load, so these counts are incomplete.",
                            Modifier.weight(1f), color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp,
                        )
                        TextButton(onClick = { reload() }) { Text("Try again", color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 13.sp) }
                    }
                    if (research != null && !weekly) {
                        Text(research.summary(name), Modifier.padding(top = 12.dp), color = swarmCopy, fontSize = 15.sp, lineHeight = 21.sp)
                        HorizontalDivider(Modifier.padding(vertical = 12.dp), color = Color.White.copy(alpha = .08f))
                        Metrics(research, continues = false) { page = it }
                    }
                    HorizontalDivider(Modifier.padding(vertical = 14.dp), color = Color.White.copy(alpha = .08f))
                    if (canGenerate) Row(Modifier.padding(bottom = 16.dp), horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                        AgentMascot(spriteIndex, tint, 31.dp, identity = "review-$spriteIndex")
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(if (repeat) "Check again with $name" else "One last check from $name",
                                fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                            Text(if (repeat) "This uses one more review. I’ll check for new opportunities at the latest prices."
                                else "Odds can change. I’ll check the latest prices and only share picks that still fit your strategy.",
                                color = swarmCopy, fontSize = 15.sp, lineHeight = 21.sp)
                        }
                    }
                    SwipeToGeneratePill(
                        title = when { !canGenerate -> lockedLabel; repeat -> "Swipe to check again"; else -> "Swipe to review today’s picks" },
                        accent = swarmGreen, isEnabled = canGenerate, onCommit = onGenerate, filled = true,
                    )
                    if (canGenerate && remaining != null) {
                        val suffix = if (includesWeekly) " · Includes a weekly parlay check" else ""
                        Text("$remaining manual " + (if (remaining == 1) "review" else "reviews") + " left today$suffix",
                            Modifier.align(Alignment.CenterHorizontally).padding(top = 10.dp), color = AppColors.appTextSecondary, fontSize = 13.sp)
                    }
                    if (remaining == 0) ResetCountdown(Modifier.align(Alignment.CenterHorizontally).padding(top = 4.dp))
                }
            }
        }
    }

    page?.let { selected ->
        ModalBottomSheet(onDismissRequest = { page = null }, containerColor = Color(0xFF161C22),
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(if (selected == SwarmPage.Activity && weekly) "Weekly parlay review" else selected.title, color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Bold)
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
                } else if (selected == SwarmPage.Activity) {
                    ReviewLog(stage, weekly, research, finished, state?.startedAt.takeIf { isGenerating })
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
                Text(if (selected == SwarmPage.Info) "Got it" else "Done", fontWeight = FontWeight.Bold)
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

// MARK: - Pieces

private val swarmGreen = Color(0xFF52E89A)
private val swarmCopy = Color(0xFFBFCEC9)

/** The research card's own dark green, so it never reads as another list row. Amber marks a run that stopped. */
private fun Modifier.swarmSurface(problem: Boolean): Modifier {
    val shape = RoundedCornerShape(20.dp)
    val glow = Color(if (problem) 0xFF4A3318 else 0xFF184130).copy(alpha = .6f)
    return clip(shape).drawBehind {
        drawRect(Brush.linearGradient(listOf(Color(0xFF14231F), Color(0xFF11181A)), Offset.Zero, Offset(size.width, size.height)))
        drawRect(Brush.radialGradient(listOf(glow, Color.Transparent), Offset(size.width, 0f), 260.dp.toPx()))
    }.border(1.dp, Color(if (problem) 0xFFFFD08A else 0xFF83FFC0).copy(alpha = .1f), shape)
}

@Composable
private fun SwarmLabel(result: SwarmReport?, canLoad: Boolean, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(onClickLabel = "How Agent Swarm works", onClick = onClick),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
        SwarmMark(Modifier.size(38.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(result?.headline() ?: "Agent Swarm", fontWeight = FontWeight.SemiBold, color = Color.White, fontSize = 17.sp, lineHeight = 22.sp)
            Text(result?.asOf?.let { "As of ${stamp.format(it)}" } ?: when {
                !canLoad -> "How it works"
                result == null -> "Loading research…"
                result.games == null -> "Research unavailable"
                result.games == 0 -> "No upcoming games"
                else -> "Waiting for published lines"
            }, color = Color(0xFFAABFB7), fontSize = 13.sp)
        }
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(20.dp), tint = Color(0xFFACC2BA))
    }
}

private enum class RailState { Past, Now, Future }

/** One stop on the vertical track, joined to the next by a line. */
@Composable
private fun RailRow(state: RailState, isLast: Boolean, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val line = if (state == RailState.Past) Color(0xFF3DBD7C).copy(alpha = .55f) else Color.White.copy(alpha = .1f)
    Row(
        modifier.fillMaxWidth().drawBehind {
            val x = 10.5.dp.toPx()
            if (!isLast) drawLine(line, Offset(x, 28.dp.toPx()), Offset(x, size.height + 7.dp.toPx()), 1.5.dp.toPx())
        },
        horizontalArrangement = Arrangement.spacedBy(11.dp),
    ) {
        Box(
            Modifier.padding(top = 6.5.dp).size(21.dp)
                .background(Color(when (state) { RailState.Past -> 0xFF1E4D37; RailState.Now -> 0xFF1A3A2D; RailState.Future -> 0xFF182620 }), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            when (state) {
                RailState.Past -> Icon(Icons.Rounded.Check, null, Modifier.size(13.dp), tint = Color(0xFF65F2A8))
                RailState.Now -> {
                    CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 1.7.dp, color = swarmGreen, trackColor = swarmGreen.copy(alpha = .25f))
                    Box(Modifier.size(7.dp).background(swarmGreen, CircleShape))
                }
                RailState.Future -> Box(Modifier.size(6.dp).background(Color(0xFF586962), CircleShape))
            }
        }
        Box(Modifier.weight(1f)) { content() }
    }
}

/** The finished research. Each row opens its breakdown. */
@Composable
private fun Metrics(report: SwarmReport, continues: Boolean, onOpen: (SwarmPage) -> Unit) {
    val rows = listOf(SwarmPage.Games to report.games, SwarmPage.Props to report.props, SwarmPage.Picks to report.shortlisted)
    rows.forEachIndexed { index, (metric, count) ->
        RailRow(RailState.Past, isLast = !continues && index == rows.lastIndex) {
            Row(Modifier.fillMaxWidth().heightIn(min = 34.dp).clickable(onClickLabel = "Shows the breakdown") { onOpen(metric) },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(metric.title, Modifier.weight(1f), color = Color(0xFFC6D5CE), fontSize = 15.sp)
                Text(count?.let { "%,d".format(it) } ?: "—", color = if (metric == SwarmPage.Picks) swarmGreen else Color.White,
                    fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(16.dp), tint = Color(0xFF82988C))
            }
        }
    }
}

private fun stepTitle(step: Int, stage: ReviewStage): String {
    val done = step < stage.step
    return when (step) {
        0 -> if (done) "Odds reviewed" else if (stage.started) "Reviewing current odds" else "Starting the review"
        1 -> if (done) "Strategy applied" else "Applying your strategy"
        else -> if (done) "Review complete" else "Finalizing recommendations"
    }
}

@Composable
private fun Reviewing(
    name: String, weekly: Boolean, automatic: Boolean, stage: ReviewStage, research: SwarmReport?,
    onMetric: (SwarmPage) -> Unit, onDetails: () -> Unit,
) {
    var collapsed by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().heightIn(min = 36.dp).clickable(onClickLabel = if (collapsed) "Shows all steps" else "Shows only the current step") { collapsed = !collapsed },
        horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        SwarmBars(Modifier.size(15.dp))
        Text(if (automatic) "Autopilot review" else "$name is reviewing",
            Modifier.weight(1f), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 2)
        Text("${stage.step + 1} of 3", color = AppColors.appTextSecondary, fontSize = 13.sp)
        Icon(if (collapsed) Icons.Rounded.KeyboardArrowDown else Icons.Rounded.KeyboardArrowUp, null, Modifier.size(20.dp), tint = AppColors.appTextSecondary)
    }
    if (!collapsed) {
        Text(
            when {
                weekly -> "Today’s review is done. $name is now looking for a weekly parlay."
                // A review can run before a board is posted or when none of its rows qualify.
                (research?.shortlisted ?: 0) <= 0 -> "$name is checking the available games and prices against your strategy."
                automatic -> "This review started on its own. $name is checking the shortlist."
                else -> "$name is checking the shortlisted picks against your strategy."
            },
            Modifier.padding(top = 5.dp, bottom = 10.dp), color = swarmCopy, fontSize = 15.sp, lineHeight = 21.sp,
        )
        if (research != null && !weekly) Metrics(research, continues = true, onMetric)
    }
    repeat(3) { step ->
        if (collapsed && step != stage.step) return@repeat
        val state = when { step < stage.step -> RailState.Past; step == stage.step -> RailState.Now; else -> RailState.Future }
        RailRow(state, isLast = collapsed || step == 2) {
            Column {
                Box(Modifier.heightIn(min = 34.dp), contentAlignment = Alignment.CenterStart) {
                    Text(
                        stepTitle(step, stage),
                        Modifier.semantics { if (state == RailState.Now) liveRegion = LiveRegionMode.Polite },
                        color = Color(when (state) { RailState.Now -> 0xFFFFFFFF; RailState.Past -> 0xFFC6D5CE; RailState.Future -> 0xFF87949F }),
                        fontWeight = if (state == RailState.Now) FontWeight.SemiBold else FontWeight.Normal, fontSize = 15.sp,
                    )
                }
                if (state == RailState.Now) Thought(stage, weekly)
            }
        }
    }
    SwarmFooter("You can leave this screen.", "Review details", onDetails)
}

@Composable
private fun Finished(
    outcome: ReviewOutcome, name: String, conclusion: String?, research: SwarmReport?, hasPicks: Boolean, onOpenReview: () -> Unit, onDetails: () -> Unit,
) {
    val problem = outcome != ReviewOutcome.Passed
    Row(Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
        Box(Modifier.size(32.dp).background(Color(if (problem) 0xFF453224 else 0xFF284336), CircleShape), contentAlignment = Alignment.Center) {
            Icon(
                when (outcome) { ReviewOutcome.Passed -> Icons.Rounded.Remove; ReviewOutcome.Failed -> Icons.Rounded.PriorityHigh; ReviewOutcome.Delayed -> Icons.Rounded.Schedule },
                null, Modifier.size(17.dp), tint = if (problem) AppColors.appAccentAmber else swarmGreen,
            )
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(outcome.title, color = Color.White, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold)
            Text(
                when (outcome) {
                    ReviewOutcome.Passed -> conclusion ?: if ((research?.shortlisted ?: 0) > 0) "None of the shortlisted picks fit your strategy at the available odds."
                        else "No pick fit your strategy at the available odds."
                    ReviewOutcome.Failed -> "$name couldn’t finish the review." + if (hasPicks) " Your earlier picks are safe." else ""
                    ReviewOutcome.Delayed -> "$name may still be working. Any new picks will appear here."
                },
                color = swarmCopy, fontSize = 15.sp, lineHeight = 21.sp,
            )
        }
    }
    when (outcome) {
        ReviewOutcome.Failed -> SwarmFooter(if (hasPicks) "Your picks are unchanged" else "No picks added", "Try again", onOpenReview)
        ReviewOutcome.Delayed -> SwarmFooter("Pull down to refresh", "Review details", onDetails)
        ReviewOutcome.Passed -> SwarmFooter("No picks added", "Review details", onDetails)
    }
}

private val ReviewOutcome.title: String
    get() = when (this) {
        ReviewOutcome.Passed -> "Nothing made the cut"
        ReviewOutcome.Failed -> "Review interrupted"
        ReviewOutcome.Delayed -> "Taking longer than usual"
    }

@Composable
private fun SwarmFooter(text: String, action: String, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(top = 11.dp)
            .drawBehind { drawLine(Color.White.copy(alpha = .07f), Offset.Zero, Offset(size.width, 0f), 1.dp.toPx()) },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, Modifier.weight(1f), color = Color(0xFFA8B7B1), fontSize = 13.sp)
        Row(Modifier.heightIn(min = 44.dp).clickable(onClick = onClick), verticalAlignment = Alignment.CenterVertically) {
            Text(action, color = swarmGreen, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(18.dp), tint = swarmGreen)
        }
    }
}

/** How far this run got. A run that stopped early shows nothing beyond its last step. */
@Composable
private fun ReviewLog(stage: ReviewStage, weekly: Boolean, research: SwarmReport?, outcome: ReviewOutcome?, startedAt: String?) {
    val passed = outcome == ReviewOutcome.Passed
    if (research != null && !weekly) LogRow(RailState.Past, "Agent Swarm research", research.asOf?.let { "Updated ${stamp.format(it)}" } ?: research.headline())
    val done = listOf("Odds reviewed", "Strategy applied", "Review complete")
    repeat(3) { step ->
        val state = when { passed || step < stage.step -> RailState.Past; step == stage.step && outcome == null -> RailState.Now; else -> return@repeat }
        val detail = if (step == 1 && stage.checks > 0) "${stage.checks} research ${if (stage.checks == 1) "check" else "checks"} so far"
            else "In progress".takeIf { state == RailState.Now }
        LogRow(state, if (state == RailState.Past) done[step] else stepTitle(step, stage), detail)
    }
    if (outcome != null) LogRow(if (passed) RailState.Past else RailState.Future, outcome.title, when (outcome) {
        ReviewOutcome.Passed -> null
        ReviewOutcome.Delayed -> "Still waiting for confirmation. Pull down on Picks to check again."
        ReviewOutcome.Failed -> "The run ended before it was complete."
    })
    startedAt?.let { ElapsedTimerText(it, AppColors.appTextSecondary) }
    Text("Earlier checks are in the Activity tab.", color = Color(0xFFA9B9B2), fontSize = 13.sp)
}

@Composable
private fun LogRow(state: RailState, title: String, detail: String?) = RailRow(state, isLast = true) {
    Column(Modifier.padding(vertical = 6.dp)) {
        Text(title, color = Color.White, fontSize = 15.sp, lineHeight = 21.sp)
        detail?.let { Text(it, color = Color(0xFFA9B9B2), fontSize = 13.sp, lineHeight = 18.sp) }
    }
}

/** Three bars that move while a review runs. Still under reduced motion, where the clock never starts. */
@Composable
private fun SwarmBars(modifier: Modifier) {
    val context = LocalContext.current
    val turn = if (isReduceMotionEnabled(context)) null else rememberInfiniteTransition(label = "swarm bars")
        .animateFloat(0f, 1f, infiniteRepeatable(tween(1100, easing = LinearEasing)), label = "swarm bars")
    Canvas(modifier) {
        val phase = turn?.value ?: 0f
        repeat(3) { index ->
            val height = size.height * (.45f + .4f * kotlin.math.abs(kotlin.math.sin((phase + index * .28f) * Math.PI)).toFloat())
            val x = size.width * (.2f + index * .3f)
            drawLine(swarmGreen, Offset(x, (size.height - height) / 2), Offset(x, (size.height + height) / 2), 2.5.dp.toPx(), StrokeCap.Round)
        }
    }
}

/** Manual reviews reset at midnight Eastern, whatever the phone's zone. */
@Composable
private fun ResetCountdown(modifier: Modifier) {
    val zone = ZoneId.of("America/New_York")
    var left by remember { mutableStateOf(Duration.ZERO) }
    LaunchedEffect(Unit) {
        while (true) {
            val now = ZonedDateTime.now(zone)
            left = Duration.between(now, now.toLocalDate().plusDays(1).atStartOfDay(zone))
            delay(1000)
        }
    }
    Text("Resets in %d:%02d:%02d at midnight ET".format(left.toHours(), left.toMinutes() % 60, left.seconds % 60),
        modifier, color = AppColors.appTextSecondary, fontSize = 13.sp)
}

@Composable
private fun Thought(stage: ReviewStage, weekly: Boolean) {
    // These are explanations of a phase. Only worker metadata can change the phase.
    val lines = when {
        !stage.started -> listOf("The review starts as soon as your agent is ready.")
        weekly -> listOf(listOf("Checking the lines across this week’s football games.", "Looking for legs that fit your strategy together.", "Weighing the whole ticket before deciding.")[stage.step])
        stage.step == 0 -> listOf("Comparing the game lines and props with the model’s estimates.", "Checking how much room the current line leaves for an edge.", "Weighing the price against the chance of winning.")
        stage.step == 1 -> listOf("Giving more weight to what your strategy asks for.", "Looking for other signals that support the model’s lean.", "Filtering out plays that fall outside your risk settings.")
        else -> listOf("Checking which plays still meet your criteria.", "Weighing the strongest case against each pick.", "Preparing the reasons behind the final decision.")
    }
    var i by remember(stage.step, stage.started, weekly) { mutableIntStateOf(0) }
    LaunchedEffect(lines) {
        while (lines.size > 1) { delay(3500); i = (i + 1) % lines.size }
    }
    val pulse by rememberInfiniteTransition(label = "review").animateFloat(.67f, 1f,
        infiniteRepeatable(tween(1150), RepeatMode.Reverse), label = "review thought")
    Crossfade(lines[i], label = "review explanation") { line ->
        Text(line, color = swarmCopy.copy(alpha = pulse), fontSize = 15.sp, lineHeight = 21.sp)
    }
}
