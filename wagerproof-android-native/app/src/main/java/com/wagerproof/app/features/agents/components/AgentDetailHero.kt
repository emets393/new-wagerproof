package com.wagerproof.app.features.agents.components

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathOperation
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentAction
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentMessage
import com.wagerproof.app.features.agents.AgentTally
import com.wagerproof.app.features.agents.LocalAgentClock
import com.wagerproof.app.features.agents.agentTapAction
import com.wagerproof.app.features.agents.iconVector
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentPerformance
import com.wagerproof.core.models.AgentSport
import java.util.Locale
import kotlinx.coroutines.delay

/**
 * How far the hero has folded into the top bar. Both values are read while
 * drawing, so scrolling moves the mascot without recomposing the page.
 */
internal class ProfileCollapse(private val fraction: () -> Float) {
    /** 0 with the hero in full, 1 once its mascot has scrolled away. */
    val collapse: Float get() = fraction().coerceIn(0f, 1f)
    /** The last third, when the top bar takes over the face and the name. */
    val handoff: Float get() = ((collapse - .68f) / .32f).coerceIn(0f, 1f)
    val compact: Boolean get() = collapse >= .95f
}

/** Avatar, name, sports, status and the four headline numbers. */
@Composable
internal fun AgentDetailHero(
    agent: Agent,
    performance: AgentPerformance?,
    accent: Color,
    canSeePicks: Boolean,
    /** What the agent is really doing. Null when it is idle. */
    activity: AgentAction?,
    celebrate: Boolean,
    collapse: ProfileCollapse,
    /** The first review of the day gets a larger face. */
    large: Boolean,
    message: AgentMessage?,
    /** Sits beside the name. */
    grade: @Composable () -> Unit,
    /** Sits beside the sports, on the same line. */
    status: (@Composable () -> Unit)?,
    /** Sits under the four numbers. */
    controls: @Composable () -> Unit,
) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        HeroFace(agent, accent, activity, celebrate, collapse, large, message)
        val context = LocalContext.current
        val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
        Row(
            Modifier.graphicsLayer {
                val progress = if (reduceMotion) 0f else collapse.collapse
                scaleX = 1f - .38f * progress
                scaleY = scaleX
                translationX = 14.dp.toPx() * progress
                alpha = 1f - collapse.handoff
            },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                agent.name, Modifier.weight(1f, fill = false).semantics { heading() }, color = AppColors.appTextPrimary,
                fontSize = 28.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
            )
            if (performance != null) grade()
        }
        val hasSports = agent.preferredSports.isNotEmpty()
        if (hasSports || status != null) {
            val spacing = Arrangement.spacedBy(11.dp, Alignment.CenterHorizontally)
            if (usesLargeText()) {
                Column(Modifier.padding(top = 2.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    if (hasSports) ActiveSports(agent.preferredSports)
                    status?.invoke()
                }
            } else {
                Row(Modifier.padding(top = 2.dp).heightIn(min = 44.dp), spacing, Alignment.CenterVertically) {
                    if (hasSports) ActiveSports(agent.preferredSports)
                    status?.invoke()
                }
            }
        }
        AgentStats(performance, locked = !canSeePicks, modifier = Modifier.padding(top = 12.dp, bottom = 14.dp))
        controls()
    }
}

// MARK: - Face

/** How long each tap reaction plays, in the order [agentTapAction] cycles them. */
private val tapDurations = longArrayOf(1_300, 950, 850, 1_600, 6_200)

private val reviewingActions = setOf(
    AgentAction.Waiting, AgentAction.Working, AgentAction.Searching, AgentAction.Reading, AgentAction.Streaming,
)

@Composable
private fun HeroFace(
    agent: Agent, accent: Color, activity: AgentAction?, celebrate: Boolean,
    collapse: ProfileCollapse, large: Boolean, message: AgentMessage?,
) {
    val faceHeight = heroFaceHeight(large)
    val faceSize = if (large) 118.dp else 104.dp
    val clock = LocalAgentClock.current
    val haptics = LocalHapticFeedback.current
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val compact by remember(collapse) { derivedStateOf { collapse.compact } }
    val moves by remember(clock) { derivedStateOf { clock.time.longValue >= 0 } }
    var taps by remember(agent.id) { mutableIntStateOf(0) }
    var messageTaps by remember(agent.id) { mutableIntStateOf(0) }
    var reacting by remember(agent.id) { mutableStateOf(false) }
    val canReact = activity == null && agent.isActive && !celebrate && !compact && !reduceMotion && moves
    val hasMessage = message != null && !compact
    // Live status, new picks or scrolling away end a reaction at once.
    LaunchedEffect(taps, canReact) {
        if (!canReact) reacting = false
        if (!reacting) return@LaunchedEffect
        delay(tapDurations[(taps - 1) % tapDurations.size])
        reacting = false
    }
    BoxWithConstraints(
        Modifier.fillMaxWidth().drawBehind {
            val radius = 155.dp.toPx()
            val glow = .14f * (1f - collapse.collapse)
            drawCircle(Brush.radialGradient(listOf(accent.copy(alpha = glow), Color.Transparent), center, radius), radius, center)
        },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier.size(156.dp, faceHeight)
                .graphicsLayer { alpha = 1f - collapse.handoff }
                .clickable(
                    interactionSource = remember { MutableInteractionSource() }, indication = null,
                    enabled = canReact || hasMessage, role = Role.Button,
                    onClickLabel = if (hasMessage) "Another message from ${agent.name}" else "Animate ${agent.name}",
                ) {
                    if (hasMessage) messageTaps++
                    if (canReact) {
                        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        reacting = true
                        taps++
                    }
                }
                .semantics { contentDescription = agent.name },
            contentAlignment = Alignment.Center,
        ) {
            Box(Modifier.graphicsLayer {
                val progress = if (reduceMotion) 0f else collapse.collapse
                scaleX = 1f - .69f * progress
                scaleY = scaleX
                translationX = -56.dp.toPx() * progress
                translationY = size.height * .45f * progress
            }) {
                AgentMascot(
                    agent.spriteIndex, agent.avatarColor, faceSize, identity = agent.id, floating = true, reaction = taps,
                    action = activity ?: if (celebrate) AgentAction.Done else if (reacting && canReact) agentTapAction(taps) else null,
                    heroId = agent.id, paused = !agent.isActive && activity == null,
                    crownRank = com.wagerproof.app.di.appGraph().agentsLeaderboard.crownRanks[agent.id.lowercase()],
                )
                // A failed or refreshing profile has its own face, and is not thinking.
                if (activity in reviewingActions) {
                    com.wagerproof.app.features.home.AgentThinkingBubble(
                        Modifier.align(Alignment.TopEnd).offset(y = (-2).dp),
                    )
                }
            }
        }
        if (message != null) {
            // Left of the face, without moving it or the numbers below.
            val space = (maxWidth / 2 - faceSize * .45f).coerceAtLeast(0.dp)
            Box(
                Modifier.align(Alignment.CenterStart).width(space).height(faceHeight).offset(y = (-8).dp)
                    .graphicsLayer { alpha = (1f - 2f * collapse.collapse).coerceAtLeast(0f) },
                contentAlignment = Alignment.CenterEnd,
            ) {
                AgentProfileBubble(message, accent, messageTaps, reduceMotion, Modifier.widthIn(max = 175.dp))
            }
        }
    }
}

internal fun heroFaceHeight(large: Boolean): Dp = if (large) 158.dp else 134.dp

// MARK: - Speech bubble

/** A rounded body with a small tail on the right, pointing at the agent. */
private object SpeechShape : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val tail = with(density) { 7.dp.toPx() }
        val body = size.width - tail
        val radius = with(density) { 17.dp.toPx() }.coerceAtMost(size.height / 2)
        val rect = Path().apply { addRoundRect(RoundRect(0f, 0f, body, size.height, CornerRadius(radius))) }
        val middle = size.height / 2
        val half = with(density) { 7.dp.toPx() }.coerceAtMost(middle)
        val point = Path().apply {
            moveTo(body - 1f, middle - half)
            quadraticTo(body + tail * .35f, middle - half * .15f, size.width, middle + half * .1f)
            quadraticTo(body + tail * .35f, middle + half * .35f, body - 1f, middle + half)
            close()
        }
        return Outline.Generic(Path.combine(PathOperation.Union, rect, point))
    }
}

/** Pops out toward the leading edge. Each tap on the agent moves to its next line. */
@Composable
private fun AgentProfileBubble(message: AgentMessage, accent: Color, taps: Int, reduceMotion: Boolean, modifier: Modifier = Modifier) {
    val shown = remember(message) { Animatable(0f) }
    var text by remember(message) { mutableStateOf(message.update) }
    val firstTap = remember(message) { taps }
    LaunchedEffect(message) {
        if (reduceMotion) { shown.snapTo(1f); return@LaunchedEffect }
        delay(360)
        shown.animateTo(1f, spring(dampingRatio = .7f, stiffness = 420f))
    }
    LaunchedEffect(message, taps) { if (taps != firstTap) text = message.after(text) }
    val density = LocalDensity.current
    // A long line at the largest text sizes would run under the face.
    androidx.compose.runtime.CompositionLocalProvider(
        LocalDensity provides Density(density.density, density.fontScale.coerceAtMost(1.3f)),
    ) {
        Text(
            text,
            modifier.graphicsLayer {
                val scale = if (reduceMotion) 1f else .45f + .55f * shown.value
                scaleX = scale
                scaleY = scale
                alpha = shown.value.coerceIn(0f, 1f)
                transformOrigin = TransformOrigin(1f, .5f)
            }.background(lerp(Color(0xFF242424), accent, .2f), SpeechShape).padding(start = 12.dp, top = 9.dp, end = 19.dp, bottom = 9.dp),
            color = AppColors.appTextPrimary, fontSize = 13.sp, lineHeight = 17.sp, fontWeight = FontWeight.Medium,
            maxLines = 5, overflow = TextOverflow.Ellipsis,
        )
    }
}

// MARK: - Sports

private val AgentSport.circleTint: Color
    get() = when (this) {
        AgentSport.NFL -> Color(0xFFB57A54)
        AgentSport.CFB -> Color(0xFFD54F61)
        AgentSport.NBA -> Color(0xFFE88832)
        AgentSport.NCAAB -> Color(0xFF7774DB)
        AgentSport.MLB -> Color(0xFF508FEC)
    }

@Composable
internal fun AgentSportCircles(sports: List<AgentSport>, size: Dp, modifier: Modifier = Modifier) {
    Row(
        modifier.clearAndSetSemantics { contentDescription = sports.joinToString(", ") { it.label } },
        horizontalArrangement = Arrangement.spacedBy((-5).dp),
    ) {
        sports.forEach { sport ->
            Box(
                Modifier.size(size).background(AppColors.appSurfaceMuted, CircleShape).border(1.5.dp, AppColors.appSurface, CircleShape),
                contentAlignment = Alignment.Center,
            ) { Icon(sport.iconVector(), null, Modifier.size(size * (13f / 22f)), tint = sport.circleTint) }
        }
    }
}

/** Icons only, so a tap names each league. */
@Composable
private fun ActiveSports(sports: List<AgentSport>) {
    var open by remember { mutableStateOf(false) }
    Box {
        Box(
            Modifier.heightIn(min = 44.dp).clickable(
                interactionSource = remember { MutableInteractionSource() }, indication = null,
                role = Role.Button, onClickLabel = "Show active sports",
            ) { open = true },
            contentAlignment = Alignment.Center,
        ) { AgentSportCircles(sports, 26.dp) }
        DropdownMenu(open, { open = false }, containerColor = AppColors.appSurfaceElevated) {
            Text("Active sports", Modifier.padding(horizontal = 12.dp, vertical = 6.dp), color = AppColors.appTextSecondary, fontSize = 13.sp)
            sports.forEach { sport ->
                DropdownMenuItem(
                    text = { Text(sport.label, color = AppColors.appTextPrimary) },
                    leadingIcon = { Icon(sport.iconVector(), null, Modifier.size(20.dp), tint = sport.circleTint) },
                    onClick = { open = false },
                )
            }
        }
    }
}

// MARK: - Status controls

/**
 * Pausing and scheduling are separate settings. The switch only pauses or
 * resumes, and the label opens the schedule. An agent without a schedule can
 * still check when the app opens.
 */
@Composable
internal fun AgentAutopilotControl(agent: Agent, busy: Boolean, onSchedule: () -> Unit, onSetActive: (Boolean) -> Unit) {
    val haptics = LocalHapticFeedback.current
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
        if (agent.preferredSports.isNotEmpty()) Box(Modifier.size(1.dp, 15.dp).background(Color.White.copy(alpha = .14f)))
        val (icon, label) = when {
            !agent.isActive -> Icons.Rounded.Bedtime to "Paused"
            agent.autoGenerate -> Icons.Rounded.Bolt to "Autopilot"
            else -> Icons.Rounded.PlayArrow to "Active"
        }
        Row(
            Modifier.heightIn(min = 44.dp).clickable(role = Role.Button, onClickLabel = "Open the schedule", onClick = onSchedule),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Icon(icon, null, Modifier.size(16.dp), tint = if (agent.isActive) AppColors.appWin else AppColors.appTextSecondary)
            Text(label, color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
        }
        CompactSwitch(agent.isActive, enabled = !busy, label = "Agent active") {
            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            onSetActive(it)
        }
    }
}

/** The Material switch is too tall for this line. Same behavior, with a 44 dp touch area. */
@Composable
private fun CompactSwitch(checked: Boolean, enabled: Boolean, label: String, onChange: (Boolean) -> Unit) {
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val knob by animateDpAsState(if (checked) 16.dp else 2.dp, if (reduceMotion) snap() else spring(.85f, 900f), label = "switch-knob")
    val track by animateColorAsState(
        if (checked) AppColors.appWin else Color.White.copy(alpha = .22f), if (reduceMotion) snap() else tween(180), label = "switch-track",
    )
    Box(
        Modifier.size(44.dp).toggleable(
            value = checked, interactionSource = remember { MutableInteractionSource() }, indication = null,
            enabled = enabled, role = Role.Switch, onValueChange = onChange,
        ).semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Box(Modifier.size(35.dp, 21.dp).background(track, CircleShape), contentAlignment = Alignment.CenterStart) {
            Box(Modifier.offset { androidx.compose.ui.unit.IntOffset(knob.roundToPx(), 0) }.size(17.dp).background(Color.White, CircleShape))
        }
    }
}

/** Read-only status for someone else's paused agent. */
@Composable
internal fun AgentPausedLabel() {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        Icon(Icons.Rounded.Bedtime, null, Modifier.size(16.dp), tint = AppColors.appTextSecondary)
        Text("Paused", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
    }
}

// MARK: - Numbers

@Composable
private fun AgentStats(performance: AgentPerformance?, locked: Boolean, modifier: Modifier = Modifier) {
    val net = performance?.netUnits ?: 0.0
    val streak = performance?.currentStreak ?: 0
    val decided = performance?.let { it.wins + it.losses } ?: 0
    val winRate = performance?.takeIf { decided > 0 }?.let { it.winRate ?: (it.wins.toDouble() / decided) }
    val fields = listOf(
        Triple("Record", (performance?.recordLabel ?: "0-0").replace('-', '–'), AppColors.appTextPrimary),
        Triple("Net units", if (locked) null else AgentTally.units(net), AgentTally.tint(net)),
        Triple("Win rate", winRate?.let { String.format(Locale.US, "%.1f%%", it * 100) } ?: "—", AppColors.appTextPrimary),
        Triple("Streak", if (streak == 0) "—" else performance?.currentStreakLabel ?: "—", AgentTally.tint(streak.toDouble())),
    )
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        fields.chunked(if (LocalDensity.current.fontScale >= 1.3f) 2 else 4).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                row.forEach { (title, value, tint) ->
                    Column(
                        Modifier.weight(1f).semantics(mergeDescendants = true) {},
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        if (value == null) {
                            Box(Modifier.height(with(LocalDensity.current) { 22.sp.toDp() }), contentAlignment = Alignment.Center) {
                                Icon(Icons.Rounded.Lock, "Locked", Modifier.size(17.dp), tint = AppColors.appTextPrimary)
                            }
                        } else {
                            Text(value, color = tint, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold,
                                style = TabularFigures, maxLines = 1, softWrap = false)
                        }
                        Text(title, color = AppColors.appTextSecondary, fontSize = 12.sp, lineHeight = 16.sp, maxLines = 1)
                    }
                }
            }
        }
    }
}

// MARK: - Actions and tabs

@Composable
internal fun AgentDetailAction(
    label: String,
    icon: ImageVector,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    busy: Boolean = false,
    primary: Boolean = false,
) {
    val fg = if (primary) Color.Black else Color.White
    Row(
        modifier.fillMaxWidth().clip(CircleShape)
            .background(if (primary) Color.White else Color.White.copy(alpha = .1f))
            .clickable(enabled = enabled && !busy, role = Role.Button, onClick = onClick)
            .heightIn(min = 46.dp).padding(horizontal = 10.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(7.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (busy) CircularProgressIndicator(Modifier.size(17.dp), color = fg, strokeWidth = 2.dp)
        else Icon(icon, null, Modifier.size(18.dp), tint = fg)
        Text(label, Modifier.weight(1f, fill = false), color = fg, fontWeight = FontWeight.SemiBold,
            fontSize = 15.sp, lineHeight = 19.sp, textAlign = TextAlign.Center)
    }
}

internal enum class DetailTab { Picks, Performance, Activity }

@Composable
internal fun AgentDetailTabs(tab: DetailTab, onSelect: (DetailTab) -> Unit) {
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val density = LocalDensity.current
    // Three equal tabs must keep fitting on one line, so their text stops growing.
    androidx.compose.runtime.CompositionLocalProvider(
        LocalDensity provides Density(density.density, density.fontScale.coerceAtMost(1.35f)),
    ) {
        BoxWithConstraints(Modifier.fillMaxWidth().background(AppColors.appSurface)) {
            val cell = maxWidth / DetailTab.entries.size
            var widths by remember { mutableStateOf(emptyMap<DetailTab, Int>()) }
            Row(Modifier.fillMaxWidth().selectableGroup()) {
                DetailTab.entries.forEach { value ->
                    val selected = tab == value
                    Box(
                        Modifier.weight(1f).heightIn(min = 48.dp)
                            .selectable(selected = selected, role = Role.Tab, onClick = { onSelect(value) }).padding(vertical = 15.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            value.name, color = if (selected) AppColors.appTextPrimary else AppColors.appTextSecondary,
                            fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false,
                            onTextLayout = { result -> if (widths[value] != result.size.width) widths = widths + (value to result.size.width) },
                        )
                    }
                }
            }
            val lineWidth = widths[tab]?.let { with(LocalDensity.current) { it.toDp() } } ?: 40.dp
            val start = cell * tab.ordinal + (cell - lineWidth) / 2
            val spec = if (reduceMotion) snap<Dp>() else spring(.9f, 600f)
            val x by animateDpAsState(start, spec, label = "tab-line")
            val width by animateDpAsState(lineWidth, spec, label = "tab-line-width")
            HorizontalDivider(Modifier.align(Alignment.BottomStart), thickness = 0.5.dp, color = AppColors.appBorder)
            Box(Modifier.align(Alignment.BottomStart).offset { androidx.compose.ui.unit.IntOffset(x.roundToPx(), 0) }
                .size(width.coerceAtLeast(0.dp), 2.dp).background(AppColors.appTextPrimary, CircleShape))
        }
    }
}
