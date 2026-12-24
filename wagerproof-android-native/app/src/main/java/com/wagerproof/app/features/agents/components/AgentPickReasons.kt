package com.wagerproof.app.features.agents.components

import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Assignment
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.rounded.TrendingUp
import androidx.compose.material.icons.rounded.BarChart
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.DragHandle
import androidx.compose.material.icons.rounded.EventAvailable
import androidx.compose.material.icons.rounded.Exposure
import androidx.compose.material.icons.rounded.Groups
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.LocalOffer
import androidx.compose.material.icons.rounded.MedicalServices
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.NorthEast
import androidx.compose.material.icons.rounded.People
import androidx.compose.material.icons.rounded.Percent
import androidx.compose.material.icons.rounded.SouthEast
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.SportsBaseball
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.SwapHoriz
import androidx.compose.material.icons.rounded.WbCloudy
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.PickFactor
import com.wagerproof.core.models.PickReasoning
import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.max
import kotlin.math.roundToInt

// The reasons an agent saved with a ticket: the list on the ticket, and the page
// each reason opens inside the ticket sheet. `PickReasoning` decides what a saved
// number means. These views only draw it. Port of iOS `AgentPickReasons.swift`.

/** Everything the reasons need to know about the agent who made the pick. */
internal data class TicketAgent(val name: String, val sprite: Int, val avatarColor: String, val identity: String) {
    companion object {
        fun of(agent: Agent?) = TicketAgent(
            agent?.name?.takeIf { it.isNotBlank() } ?: "this agent",
            agent?.spriteIndex ?: 0, agent?.avatarColor ?: "#3B82F6", agent?.id.orEmpty(),
        )
    }
}

/** Color repeats the written role. It never carries the role alone. */
private val PickFactor.tone: Color
    get() = when (role) {
        PickFactor.Role.SUPPORTS -> AppColors.appPrimary
        PickFactor.Role.CAUTION -> Color(0xFFFFBE69)
        PickFactor.Role.CONTEXT -> Color(0xFFB7C5D7)
    }

private val PickFactor.icon: ImageVector
    get() = when (kind) {
        PickFactor.Kind.SIGNAL -> Icons.Rounded.EventAvailable
        PickFactor.Kind.BACKTEST -> Icons.Rounded.History
        PickFactor.Kind.PROJECTION -> Icons.Rounded.MonitorHeart
        PickFactor.Kind.EDGE -> Icons.Rounded.Exposure
        PickFactor.Kind.PROBABILITY -> Icons.Rounded.Percent
        PickFactor.Kind.MARKET -> Icons.Rounded.LocalOffer
        PickFactor.Kind.MOVEMENT -> Icons.Rounded.SwapHoriz
        PickFactor.Kind.PUBLIC_BETTING -> Icons.Rounded.Groups
        PickFactor.Kind.RECORD -> Icons.AutoMirrored.Rounded.Assignment
        PickFactor.Kind.INJURIES -> Icons.Rounded.MedicalServices
        PickFactor.Kind.WEATHER -> Icons.Rounded.WbCloudy
        PickFactor.Kind.PACE -> Icons.Rounded.Speed
        PickFactor.Kind.RATING -> Icons.Rounded.BarChart
        PickFactor.Kind.FORM -> Icons.AutoMirrored.Rounded.TrendingUp
        PickFactor.Kind.HEAD_TO_HEAD -> Icons.Rounded.People
        PickFactor.Kind.PITCHING -> Icons.Rounded.SportsBaseball
        PickFactor.Kind.NOTE -> Icons.Rounded.Checklist
    }

internal val TicketCard = Color(0xFF1B1C1F)
internal val TicketDivider = Color.White.copy(alpha = 0.1f)
internal val TabularFigures = TextStyle(fontFeatureSettings = "tnum")

/** Above this, side-by-side text no longer fits a phone. */
@Composable
internal fun usesLargeText(): Boolean = LocalDensity.current.fontScale >= 1.5f

/** Five stars, filled to the saved confidence. */
@Composable
internal fun ConfidenceStars(confidence: Int, modifier: Modifier = Modifier) {
    val score = confidence.coerceIn(0, 5)
    val size = with(LocalDensity.current) { 14.sp.toDp() }
    Row(
        modifier.clearAndSetSemantics { contentDescription = "$score out of 5" },
        horizontalArrangement = Arrangement.spacedBy(1.dp),
    ) {
        repeat(5) { star ->
            Icon(Icons.Rounded.Star, null, Modifier.size(size), tint = if (star < score) Color(0xFFFFCF62) else Color(0xFF51585B))
        }
    }
}

/** The agent's own face, then "Why Frank picked it". A shared image uses a resting portrait. */
@Composable
private fun WhyPickedHeading(agent: TicketAgent, still: Boolean = false, size: Dp = 28.dp) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        Box(Modifier.clearAndSetSemantics {}) {
            AgentMascot(agent.sprite, agent.avatarColor, size, identity = agent.identity, static = still)
        }
        Text(
            "Why ${agent.name} picked it", Modifier.semantics { heading() },
            color = AppColors.appTextPrimary, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold,
        )
    }
}

// MARK: - Reasons on the ticket

/** [onFactor] is null in a shared image, which must not show controls that do nothing. */
@Composable
internal fun TicketReasons(
    reasoning: PickReasoning,
    agent: TicketAgent,
    modifier: Modifier = Modifier,
    forSharing: Boolean = false,
    onFactor: ((PickFactor) -> Unit)? = null,
) {
    var showsFullText by rememberSaveable(reasoning.summary) { mutableStateOf(false) }
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val factors = if (forSharing) reasoning.factors.take(5) else reasoning.factors
    val canExpand = reasoning.fullText != null && !forSharing
    Column(modifier.fillMaxWidth()) {
        WhyPickedHeading(agent, still = forSharing)
        if (reasoning.summary.isNotEmpty()) {
            val text = if (showsFullText) reasoning.fullText ?: reasoning.summary else reasoning.summary
            Text(
                // A word joiner on each side keeps "5–2" on one line.
                text.replace("–", "\u2060–\u2060"),
                Modifier.padding(top = 9.dp)
                    .then(if (forSharing || reduceMotion) Modifier else Modifier.animateContentSize(tween(220))),
                color = Color.White.copy(alpha = 0.84f), fontSize = 15.sp, lineHeight = 22.sp,
            )
        } else if (reasoning.factors.isEmpty()) {
            Text(
                "No reasons were saved with this pick.", Modifier.padding(top = 9.dp),
                color = AppColors.appTextSecondary, fontSize = 15.sp, lineHeight = 21.sp,
            )
        }
        if (canExpand) {
            Box(
                Modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(8.dp))
                    .clickable(role = Role.Button) { showsFullText = !showsFullText },
                contentAlignment = Alignment.CenterStart,
            ) {
                Text(
                    if (showsFullText) "Show less" else "Read full explanation",
                    color = AppColors.appPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium,
                )
            }
        }
        if (factors.isNotEmpty()) {
            Column(Modifier.padding(top = if (canExpand) 2.dp else 14.dp)) {
                factors.forEach { factor ->
                    HorizontalDivider(color = TicketDivider)
                    TicketFactorRow(factor, onFactor?.takeIf { factor.hasDetail }?.let { open -> { open(factor) } })
                }
            }
        }
    }
}

@Composable
private fun TicketFactorRow(factor: PickFactor, onOpen: (() -> Unit)?) {
    val tile = with(LocalDensity.current) { 32.sp.toDp() }.coerceIn(32.dp, 48.dp)
    val large = usesLargeText()
    Row(
        Modifier.fillMaxWidth()
            .then(
                if (onOpen != null) Modifier.clickable(onClickLabel = "show the details", role = Role.Button, onClick = onOpen)
                else Modifier,
            )
            .semantics(mergeDescendants = true) { contentDescription = factor.spoken }
            .heightIn(min = 56.dp).padding(vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp),
    ) {
        Box(
            Modifier.size(tile).background(factor.tone.copy(alpha = 0.1f), RoundedCornerShape(10.dp)),
            contentAlignment = Alignment.Center,
        ) { Icon(factor.icon, null, Modifier.size(tile * 0.56f), tint = factor.tone) }
        // The merged description above already reads the row in full.
        val words = Modifier.weight(1f).clearAndSetSemantics {}
        if (large) {
            Column(words, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                FactorTitle(factor)
                factor.value?.let { FactorValue(it, factor.tone) }
            }
        } else {
            Row(words, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FactorTitle(factor, Modifier.weight(1f))
                factor.value?.let { FactorValue(it, factor.tone) }
            }
        }
        if (onOpen != null) {
            Icon(
                Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(18.dp),
                tint = Color.White.copy(alpha = 0.38f),
            )
        }
    }
}

@Composable
private fun FactorValue(value: String, tone: Color) {
    Text(value, color = tone, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, style = TabularFigures)
}

@Composable
private fun FactorTitle(factor: PickFactor, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(factor.title, color = AppColors.appTextPrimary, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Medium)
        // The role is written out. Amber and green alone would exclude some readers.
        val role = when (factor.role) {
            PickFactor.Role.SUPPORTS -> "Supports"
            PickFactor.Role.CAUTION -> "Caution"
            PickFactor.Role.CONTEXT -> null
        }
        if (role != null || factor.context != null) {
            Text(
                buildAnnotatedString {
                    role?.let { withStyle(SpanStyle(color = factor.tone)) { append(it) } }
                    factor.context?.let { append(if (role == null) it else " · $it") }
                },
                color = AppColors.appTextSecondary, fontSize = 12.sp, lineHeight = 16.sp,
            )
        }
    }
}

// MARK: - Factor page

/** One factor at a time, with the rest a tap away in the header. */
@Composable
internal fun TicketFactorDetail(
    factors: List<PickFactor>,
    start: Int,
    agent: TicketAgent,
    /** What was bet, so the page still makes sense away from the ticket. */
    selection: String,
    onAudit: (() -> Unit)?,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (factors.isEmpty()) return
    var index by rememberSaveable(start) { mutableIntStateOf(start.coerceIn(factors.indices)) }
    val haptics = LocalHapticFeedback.current
    val context = LocalContext.current
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    // Wraps, so either button works from every page.
    fun move(step: Int) {
        index = (index + step + factors.size) % factors.size
        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
    }
    Column(modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            SheetTool(Icons.AutoMirrored.Rounded.ArrowBack, "Back to ticket", onClick = onBack)
            val factor = factors[index]
            Text(
                "Factor ${index + 1} of ${factors.size}",
                Modifier.weight(1f).semantics {
                    liveRegion = LiveRegionMode.Polite
                    contentDescription = "Factor ${index + 1} of ${factors.size}. ${factor.title}. ${factor.headline}"
                },
                color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
                textAlign = TextAlign.Center, style = TabularFigures,
            )
            if (factors.size > 1) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    SheetTool(Icons.AutoMirrored.Rounded.KeyboardArrowLeft, "Previous factor") { move(-1) }
                    SheetTool(Icons.AutoMirrored.Rounded.KeyboardArrowRight, "Next factor") { move(1) }
                }
            } else {
                Spacer(Modifier.size(44.dp))
            }
        }
        Column(
            Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Column(
                Modifier.widthIn(max = 560.dp).fillMaxWidth().padding(horizontal = 22.dp).padding(top = 12.dp, bottom = 28.dp)
                    .navigationBarsPadding(),
            ) {
                WhyPickedHeading(agent, size = 32.dp)
                Text(selection, Modifier.padding(top = 5.dp), color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp)
                if (factors.size > 1) {
                    Row(
                        Modifier.fillMaxWidth().padding(vertical = 16.dp).clearAndSetSemantics {},
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        factors.indices.forEach { i ->
                            Box(
                                Modifier.weight(1f).height(4.dp)
                                    .background(if (i == index) factors[index].tone else Color.White.copy(alpha = 0.1f), CircleShape),
                            )
                        }
                    }
                } else {
                    Spacer(Modifier.height(24.dp))
                }
                Crossfade(index, animationSpec = if (reduceMotion) snap() else tween(200), label = "factor") { shown ->
                    FactorPage(factors[shown.coerceIn(factors.indices)], agent, onAudit)
                }
            }
        }
    }
}

@Composable
private fun FactorPage(factor: PickFactor, agent: TicketAgent, onAudit: (() -> Unit)?) {
    Column(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(factor.icon, null, Modifier.size(16.dp), tint = factor.tone)
            Text(factor.roleLabel, color = factor.tone, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
        Text(
            factor.headline, Modifier.padding(top = 8.dp).semantics { heading() },
            color = AppColors.appTextPrimary, fontSize = 22.sp, lineHeight = 28.sp, letterSpacing = (-0.4).sp, fontWeight = FontWeight.Bold,
        )
        factor.detail?.let {
            Text(it, Modifier.padding(top = 5.dp), color = Color.White.copy(alpha = 0.72f), fontSize = 15.sp, lineHeight = 21.sp)
        }
        FactorCard(factor, agent.name, Modifier.padding(vertical = 18.dp))
        factor.explanation?.let {
            Column(Modifier.padding(bottom = 18.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    "Why it mattered", Modifier.semantics { heading() },
                    color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
                )
                Text(it, color = Color.White.copy(alpha = 0.84f), fontSize = 15.sp, lineHeight = 22.sp)
            }
        }
        if (factor.source != null || onAudit != null) {
            HorizontalDivider(color = TicketDivider)
            Row(
                Modifier.fillMaxWidth()
                    .then(if (onAudit != null) Modifier.clickable(onClickLabel = "open the data audit", role = Role.Button, onClick = onAudit) else Modifier)
                    .semantics(mergeDescendants = true) {}
                    .heightIn(min = 48.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text("Source", color = AppColors.appTextSecondary, fontSize = 13.sp)
                Text(
                    factor.source ?: "Data audit", Modifier.weight(1f),
                    color = Color.White.copy(alpha = 0.86f), fontSize = 13.sp, lineHeight = 18.sp, textAlign = TextAlign.End,
                )
                if (onAudit != null) {
                    Icon(
                        Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(16.dp),
                        tint = Color.White.copy(alpha = 0.38f),
                    )
                }
            }
        }
    }
}

@Composable
internal fun SheetTool(icon: ImageVector, label: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    Box(
        modifier.defaultMinSize(44.dp, 44.dp).size(44.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.08f))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) { Icon(icon, label, Modifier.size(20.dp), tint = AppColors.appTextPrimary.copy(alpha = if (enabled) 1f else 0.4f)) }
}

// MARK: - Factor visuals

/** A picture of the number when it has a shape, otherwise the number as saved. */
@Composable
private fun FactorCard(factor: PickFactor, agentName: String, modifier: Modifier = Modifier) {
    val shape = RoundedCornerShape(18.dp)
    Column(
        modifier.fillMaxWidth().clip(shape).background(TicketCard)
            .background(Brush.linearGradient(listOf(factor.tone.copy(alpha = 0.07f), Color.Transparent)))
            .border(1.dp, Color.White.copy(alpha = 0.06f), shape).padding(17.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        when (val visual = factor.visual) {
            is PickFactor.Visual.Record -> RecordVisual(factor, visual)
            is PickFactor.Visual.Backtest -> {
                Figures(factor.tone, "Backtest hit rate" to percent(visual.hitRate), visual.roi?.let { "Historical ROI" to it })
                Bar(visual.hitRate, factor.tone)
                Note(
                    visual.sample?.let { "Across $it past cases. " }.orEmpty() +
                        "This rate describes the history of the signal, not the chance this pick wins.",
                )
            }
            is PickFactor.Visual.Comparison -> {
                Figures(factor.tone, "Line" to number(visual.line), "Projection" to number(visual.projection))
                ProjectionScale(visual.line, visual.projection, factor.tone)
                factor.context?.let {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        val icon = when {
                            visual.projection > visual.line -> Icons.Rounded.NorthEast
                            visual.projection < visual.line -> Icons.Rounded.SouthEast
                            else -> Icons.Rounded.DragHandle
                        }
                        Icon(icon, null, Modifier.size(15.dp), tint = factor.tone)
                        Text(it, color = factor.tone, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    }
                }
            }
            is PickFactor.Visual.Share -> {
                Figures(factor.tone, factor.title to percent(visual.percent), null)
                Bar(visual.percent, factor.tone)
                Note("This was the model’s estimate when $agentName made the pick.")
            }
            is PickFactor.Visual.Price -> {
                val line = visual.line
                if (line != null) Figures(factor.tone, "Line" to line, "Odds" to visual.odds)
                else Figures(factor.tone, "Odds" to visual.odds, null)
                HorizontalDivider(color = TicketDivider)
                Note("Recorded when $agentName made the pick. The current price may have changed.")
            }
            null -> Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Text(factor.title, color = Color.White.copy(alpha = 0.72f), fontSize = 12.sp)
                val long = factor.savedValue.length > 24
                Text(
                    factor.savedValue, color = AppColors.appTextPrimary, style = TabularFigures,
                    fontSize = if (long) 17.sp else 22.sp, lineHeight = if (long) 23.sp else 28.sp,
                    fontWeight = if (long) FontWeight.Medium else FontWeight.SemiBold,
                )
            }
        }
    }
}

@Composable
private fun RecordVisual(factor: PickFactor, record: PickFactor.Visual.Record) {
    val (wins, losses, pushes) = record
    val decided = wins + losses
    val share = if (decided > 0) wins * 100.0 / decided else null
    Figures(
        factor.tone,
        (if (factor.kind == PickFactor.Kind.SIGNAL) "This season" else "Record") to "$wins–$losses" + if (pushes > 0) "–$pushes" else "",
        share?.let { "Win rate" to percent(it) },
    )
    if (share == null) return
    if (decided + pushes <= 24) {
        Row(Modifier.fillMaxWidth().height(12.dp).clearAndSetSemantics {}, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            repeat(decided + pushes) { i ->
                val color = if (i < wins) factor.tone else if (i < decided) Color(0xFF7C858E) else Color.White.copy(alpha = 0.14f)
                Box(Modifier.weight(1f).height(12.dp).background(color, RoundedCornerShape(4.dp)))
            }
        }
    } else {
        Bar(share, factor.tone)
    }
    fun count(n: Int, one: String, many: String) = "$n ${if (n == 1) one else many}"
    Note(
        "${count(wins, "win", "wins")} and ${count(losses, "loss", "losses")}" +
            (if (pushes > 0) ", with ${count(pushes, "push", "pushes")}." else ".") +
            if (decided < 20) " That is still a small sample." else "",
    )
}

@Composable
private fun Figures(tone: Color, first: Pair<String, String>, second: Pair<String, String>?) {
    if (usesLargeText()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Figure(first, AppColors.appTextPrimary, Alignment.Start)
            second?.let { Figure(it, tone, Alignment.Start) }
        }
    } else {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Figure(first, AppColors.appTextPrimary, Alignment.Start, Modifier.weight(1f))
            second?.let { Figure(it, tone, Alignment.End, Modifier.weight(1f)) }
        }
    }
}

@Composable
private fun Figure(figure: Pair<String, String>, color: Color, alignment: Alignment.Horizontal, modifier: Modifier = Modifier) {
    val align = if (alignment == Alignment.End) TextAlign.End else TextAlign.Start
    Column(modifier.semantics(mergeDescendants = true) {}, horizontalAlignment = alignment, verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(figure.first, color = Color.White.copy(alpha = 0.72f), fontSize = 12.sp, textAlign = align)
        Text(
            figure.second, color = color, fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.SemiBold,
            textAlign = align, style = TabularFigures,
        )
    }
}

@Composable
private fun Bar(percent: Double, tone: Color) {
    Box(
        Modifier.fillMaxWidth().height(9.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.12f)).drawBehind {
            val share = (percent / 100).coerceIn(0.0, 1.0).toFloat()
            drawRoundRect(tone, size = Size(size.width * share, size.height), cornerRadius = CornerRadius(size.height / 2))
        },
    )
}

@Composable
private fun Note(text: String) {
    Text(text, color = Color.White.copy(alpha = 0.76f), fontSize = 13.sp, lineHeight = 19.sp)
}

/** The bet line as a pin and the projection as a point on one honest scale. */
@Composable
private fun ProjectionScale(line: Double, projection: Double, tone: Color) {
    val scale = PickFactor.scale(line, projection)
    val span = max(scale.upper - scale.lower, 0.001)
    val measurer = rememberTextMeasurer()
    val label = TabularFigures.copy(color = AppColors.appTextSecondary, fontSize = 11.sp)
    val height = with(LocalDensity.current) { 38.dp + 14.sp.toDp() }
    Canvas(Modifier.fillMaxWidth().height(height).clearAndSetSemantics {}) {
        val axis = 20.dp.toPx()
        fun x(value: Double) = ((value - scale.lower) / span).toFloat() * size.width
        drawLine(Color.White.copy(alpha = 0.17f), Offset(0f, axis), Offset(size.width, axis), 2.dp.toPx(), StrokeCap.Round)
        repeat(17) { tick ->
            val half = (if (tick % 4 == 0) 11.dp else 6.dp).toPx() / 2
            val at = size.width * tick / 16f
            drawLine(Color.White.copy(alpha = 0.3f), Offset(at, axis - half), Offset(at, axis + half), 1.dp.toPx())
        }
        drawLine(tone, Offset(x(line), axis), Offset(x(projection), axis), 4.dp.toPx(), StrokeCap.Round)
        drawLine(
            Color.White.copy(alpha = 0.92f), Offset(x(line), axis - 14.dp.toPx()), Offset(x(line), axis + 14.dp.toPx()),
            2.5.dp.toPx(), StrokeCap.Round,
        )
        val dot = Offset(x(projection), axis)
        drawCircle(tone.copy(alpha = 0.18f), 10.5.dp.toPx(), dot)
        drawCircle(TicketCard, 6.5.dp.toPx(), dot)
        drawCircle(tone, 5.25.dp.toPx(), dot, style = Stroke(2.5.dp.toPx()))
        // Middle labels center on their ticks. The outer two stay inside the card.
        repeat(5) { mark ->
            val text = measurer.measure(number(scale.lower + scale.step * mark, 1), label, maxLines = 1)
            val at = size.width * mark / 4f - when (mark) { 0 -> 0f; 4 -> text.size.width.toFloat(); else -> text.size.width / 2f }
            drawText(text, topLeft = Offset(at, axis + 18.dp.toPx()))
        }
    }
}

private fun percent(value: Double): String = number((value * 10).roundToInt() / 10.0) + "%"

private fun number(value: Double, places: Int = 2): String =
    if (!value.isFinite()) "—" else BigDecimal(value).setScale(places, RoundingMode.HALF_EVEN).stripTrailingZeros().toPlainString()
