package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.rounded.ShowChart
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentDay
import com.wagerproof.app.features.agents.AgentMarket
import com.wagerproof.app.features.agents.AgentTally
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPerformanceHighlight
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Keep the first and last points and bound path work for long histories. */
private const val MAX_RENDERED_POINTS = 160

internal enum class PerformanceSpan(val label: String, private val daysAgo: Int?) {
    Week("7 days", 6), Month("30 days", 29), All("All time", null);

    /**
     * Seven days means today and the previous six game days, the same window as
     * the Picks tab.
     */
    fun of(settled: List<AgentBetItem>, day: AgentDay = AgentDay.slate): List<AgentBetItem> {
        val start = daysAgo?.let { day.key(daysAgo = it) } ?: return settled
        return settled.filter { it.gameDate >= start }
    }
}

/** Multi-sport parlays belong to no single league, so they get their own row, last. */
internal fun performanceBySport(items: List<AgentBetItem>, preferred: List<AgentSport>): List<Pair<AgentSport?, List<AgentBetItem>>> {
    val groups = items.groupBy { it.sportForFilter }
    val order: List<AgentSport?> = preferred.distinct() + AgentSport.entries.filter { it !in preferred } + null
    return order.mapNotNull { sport -> groups[sport]?.let { sport to it } }
}

/**
 * Net units over time, then record and units by sport and market. One point per
 * settled ticket. Picking a sport narrows the curve, markets and returns.
 */
@Composable
internal fun AgentPerformanceCharts(
    items: List<AgentBetItem>,
    preferredSports: List<AgentSport>,
    modifier: Modifier = Modifier,
    /** The agent's achievements, between the curve and its best runs. */
    medals: @Composable () -> Unit = {},
) {
    val settled = remember(items) {
        items.filter { it.result != AgentPick.PickResultStatus.PENDING }.sortedWith(AgentTally.chronological)
    }
    var chosen by rememberSaveable { mutableStateOf<PerformanceSpan?>(null) }
    var sport by rememberSaveable { mutableStateOf<AgentSport?>(null) }
    Column(modifier.fillMaxWidth()) {
        if (settled.isEmpty()) {
            ProfileEmpty(Icons.AutoMirrored.Rounded.ShowChart, "No results yet", "This chart starts with the first graded pick.")
            medals()
            return@Column
        }
        // Open on the shortest range that has something to show.
        val today = AgentDay.slate.today
        val span = chosen ?: remember(settled, today) { PerformanceSpan.entries.first { it.of(settled).isNotEmpty() || it == PerformanceSpan.All } }
        val ranged = remember(settled, span, today) { span.of(settled) }
        ProfileSegments(PerformanceSpan.entries.map { it.label }, span.ordinal, Modifier.padding(top = 12.dp, bottom = 18.dp)) {
            chosen = PerformanceSpan.entries[it]
        }
        if (ranged.isEmpty()) {
            ProfileNote("No results in the last ${span.label}", 160)
            return@Column
        }
        val bySport = remember(ranged, preferredSports) { performanceBySport(ranged, preferredSports) }
        // A sport picked in one range may have nothing in another.
        val selected = sport?.let { wanted -> bySport.firstOrNull { it.first == wanted } }
        val shown = selected?.second ?: ranged
        val scope = selected?.first?.let { " · ${it.label}" }.orEmpty()
        val tally = remember(shown) { AgentTally(shown) }

        AgentUnitsCurve(shown, tally, "Net units$scope")
        HorizontalDivider(Modifier.padding(top = 18.dp), thickness = 0.5.dp, color = AppColors.appBorder)
        medals()
        AgentBestRuns(settled, selected?.first)

        SectionHeading("By sport", "Record · Net")
        bySport.forEach { (league, tickets) ->
            Measure(
                league?.label ?: "Multi-sport", tickets, selected = league != null && league == selected?.first,
                onClick = league?.let { { sport = if (selected?.first == it) null else it } },
            )
        }

        SectionHeading("By market$scope")
        val byMarket = remember(shown) { shown.groupBy(AgentMarket::of) }
        AgentMarket.entries.forEach { market -> byMarket[market]?.let { Measure(market.label, it) } }

        SectionHeading("Returns$scope")
        val roi = if (tally.risked > 0) String.format(Locale.US, "%+.1f%%", tally.net / tally.risked * 100).replace('-', '−') else "—"
        Figure("Return on investment", roi, AgentTally.tint(tally.net))
        Figure("Units risked", String.format(Locale.US, "%.2fu", tally.risked), AppColors.appTextPrimary)
    }
}

@Composable
private fun SectionHeading(title: String, note: String? = null) {
    Row(Modifier.fillMaxWidth().padding(top = 22.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        ProfileHeading(title, Modifier.weight(1f))
        if (note != null) Text(note, color = AppColors.appTextSecondary, fontSize = 12.sp)
    }
}

@Composable
private fun Measure(title: String, items: List<AgentBetItem>, selected: Boolean = false, onClick: (() -> Unit)? = null) {
    val tally = remember(items) { AgentTally(items) }
    val haptics = LocalHapticFeedback.current
    val large = usesLargeText()
    val action = if (onClick == null) Modifier else Modifier.selectable(selected, role = Role.Button) {
        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        onClick()
    }
    Column(action.semantics(mergeDescendants = true) {}) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, if (large) Modifier.weight(1f) else Modifier.width(96.dp), color = AppColors.appTextPrimary, fontSize = 13.sp,
                fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal, maxLines = 2)
            if (!large) {
                // Share of decided tickets that won. All pushes leaves it empty.
                val share = tally.winShare
                Box(Modifier.weight(1f).height(6.dp).clip(CircleShape)
                    .background(if (share == null) AppColors.appSurfaceMuted else AppColors.appLoss.copy(alpha = .18f))) {
                    if (share != null) Box(Modifier.fillMaxWidth(share.toFloat()).fillMaxHeight().background(AppColors.appWin, CircleShape))
                }
            }
            Text(tally.record, Modifier.widthIn(min = 54.dp), color = AppColors.appTextSecondary, fontSize = 13.sp,
                textAlign = TextAlign.End, style = TabularFigures, maxLines = 1)
            Text(AgentTally.units(tally.net), Modifier.widthIn(min = 66.dp), color = AgentTally.tint(tally.net), fontSize = 13.sp,
                textAlign = TextAlign.End, style = TabularFigures, maxLines = 1)
        }
        HorizontalDivider(thickness = 0.5.dp, color = AppColors.appBorder)
    }
}

@Composable
private fun Figure(title: String, value: String, tint: Color) {
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp).semantics(mergeDescendants = true) {}) {
        Text(title, Modifier.weight(1f), color = AppColors.appTextSecondary, fontSize = 15.sp)
        Text(value, color = tint, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, style = TabularFigures)
    }
}

/** A compact segmented choice. Also picks the card style in the share sheet. */
@Composable
internal fun ProfileSegments(labels: List<String>, selected: Int, modifier: Modifier = Modifier, onSelect: (Int) -> Unit) {
    val haptics = LocalHapticFeedback.current
    Row(modifier.fillMaxWidth().background(AppColors.appSurfaceMuted, RoundedCornerShape(10.dp)).padding(2.dp).selectableGroup()) {
        labels.forEachIndexed { index, label ->
            val active = index == selected
            Box(
                Modifier.weight(1f).clip(RoundedCornerShape(8.dp))
                    .background(if (active) AppColors.appBorderStrong else Color.Transparent)
                    .selectable(active, role = Role.Tab) {
                        if (!active) haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onSelect(index)
                    }.heightIn(min = 44.dp).padding(horizontal = 4.dp, vertical = 8.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(label, color = AppColors.appTextPrimary, fontSize = 13.sp, textAlign = TextAlign.Center,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium)
            }
        }
    }
}

// MARK: - Curve

private class CurvePoint(val index: Int, val value: Double)

/** Scrubbing stays inside this composable, so moving a finger never regroups a long history. */
@Composable
internal fun AgentUnitsCurve(items: List<AgentBetItem>, tally: AgentTally, title: String) {
    // Running total after each ticket. Index 0 is the starting zero. `items` are oldest first.
    val values = remember(items) { items.runningFold(0.0) { total, item -> total + item.netUnitsContribution } }
    val points = remember(values) { downsample(values.mapIndexed { index, value -> CurvePoint(index, value) }, MAX_RENDERED_POINTS) }
    val last = values.lastIndex
    var cursor by remember(items) { mutableStateOf<Int?>(null) }
    val at = (cursor ?: last).coerceIn(0, last)
    val value = values[at]
    val tint = if (tally.net == 0.0) AppColors.appTextSecondary else AgentTally.tint(tally.net)
    val haptics = LocalHapticFeedback.current
    val measurer = rememberTextMeasurer()
    val slate = AgentDay.slate
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(
            when {
                cursor == null -> title
                at == 0 -> "Start"
                else -> "${slate.label(items[at - 1].gameDate)} · $at of $last"
            },
            color = AppColors.appTextSecondary, fontSize = 13.sp,
        )
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(AgentTally.units(value), Modifier.weight(1f).alignByBaseline(), color = AgentTally.tint(value), fontSize = 28.sp,
                lineHeight = 34.sp, fontWeight = FontWeight.SemiBold, style = TabularFigures)
            val wins = tally.winShare?.let { String.format(Locale.US, "%.1f%% wins", it * 100) }
            Text(listOfNotNull(tally.record, wins).joinToString(" · "), Modifier.alignByBaseline(), color = AppColors.appTextPrimary,
                fontSize = 13.sp, fontWeight = FontWeight.Medium, style = TabularFigures)
        }
        val ticks = remember(values) { unitTicks(values.min(), values.max()) }
        Box(
            Modifier.fillMaxWidth().padding(top = 8.dp).height(158.dp)
                .semantics { contentDescription = "Cumulative ${title.lowercase()}, $last graded, ${AgentTally.units(values.last())}" }
                .pointerInput(items) {
                    val plot = size.width - AXIS_WIDTH.dp.toPx()
                    fun pick(x: Float) {
                        val next = (x / plot * last).roundToInt().coerceIn(0, last)
                        if (cursor != null && cursor != next) haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        cursor = next
                    }
                    detectHorizontalDragGestures(
                        onDragStart = { pick(it.x) }, onDragEnd = { cursor = null }, onDragCancel = { cursor = null },
                    ) { change, _ -> change.consume(); pick(change.position.x) }
                }
                .drawWithCache {
                    val inset = 5.dp.toPx()
                    val plot = size.width - AXIS_WIDTH.dp.toPx()
                    val low = minOf(values.min(), ticks.first())
                    val high = maxOf(values.max(), ticks.last())
                    fun y(units: Double): Float =
                        if (high <= low) size.height / 2 else inset + (size.height - inset * 2) * ((high - units) / (high - low)).toFloat()
                    fun x(index: Int): Float = plot * index / last.coerceAtLeast(1)
                    val drawn = points.map { Offset(x(it.index), y(it.value)) }
                    val line = monotonePath(drawn)
                    val area = Path().apply {
                        addPath(line)
                        lineTo(drawn.last().x, y(0.0))
                        lineTo(drawn.first().x, y(0.0))
                        close()
                    }
                    val stroke = Stroke(2.3.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round)
                    val dashes = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 4.dp.toPx()))
                    val labels = ticks.map { it to measurer.measure(tickLabel(it), TextStyle(color = AppColors.appTextSecondary, fontSize = 11.sp)) }
                    onDrawBehind {
                        drawPath(area, tint.copy(alpha = .14f))
                        drawLine(AppColors.appTextSecondary.copy(alpha = .5f), Offset(0f, y(0.0)), Offset(plot, y(0.0)), 1.dp.toPx(), pathEffect = dashes)
                        labels.forEach { (tick, text) ->
                            val top = (y(tick) - text.size.height / 2f).coerceIn(0f, (size.height - text.size.height).coerceAtLeast(0f))
                            drawText(text, topLeft = Offset(size.width - text.size.width, top))
                        }
                        drawPath(line, tint, style = stroke)
                        val mark = (cursor ?: last).coerceIn(0, last)
                        if (cursor != null) {
                            drawLine(AppColors.appTextSecondary.copy(alpha = .42f), Offset(x(mark), 0f), Offset(x(mark), size.height), 1.dp.toPx())
                        }
                        drawCircle(tint, 4.dp.toPx(), Offset(x(mark), y(values[mark])))
                    }
                },
        )
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(items.firstOrNull()?.let { slate.short(it.gameDate) }.orEmpty(), color = AppColors.appTextSecondary, fontSize = 12.sp)
            Text("$last graded", color = AppColors.appTextSecondary, fontSize = 12.sp)
            Text(items.lastOrNull()?.let { slate.label(it.gameDate) }.orEmpty(), color = AppColors.appTextSecondary, fontSize = 12.sp)
        }
    }
}

/** Room for the unit labels beside the plot. */
private const val AXIS_WIDTH = 34

private fun tickLabel(value: Double): String =
    (if (value == value.roundToInt().toDouble()) value.roundToInt().toString() else String.format(Locale.US, "%.1f", value)).replace('-', '−')

/** Three to five round numbers that cover the range and always include zero. */
internal fun unitTicks(low: Double, high: Double): List<Double> {
    val from = minOf(low, 0.0)
    val to = maxOf(high, 0.0)
    if (!(to - from).isFinite() || to - from < 1e-6) return listOf(0.0)
    val rough = (to - from) / 3
    val scale = 10.0.pow(floor(log10(rough)))
    val step = listOf(1.0, 2.0, 5.0, 10.0).map { it * scale }.first { it >= rough * .999 }
    return (floor(from / step + 1e-9).toInt()..ceil(to / step - 1e-9).toInt()).map { it * step }
}

/** Fritsch–Carlson monotone cubic, so the curve never overshoots a real total. */
private fun monotonePath(pts: List<Offset>): Path {
    val path = Path()
    if (pts.isEmpty()) return path
    path.moveTo(pts.first().x, pts.first().y)
    val n = pts.size
    if (n < 2) return path
    if (n == 2) {
        path.lineTo(pts[1].x, pts[1].y)
        return path
    }

    val dx = FloatArray(n - 1)
    val slope = FloatArray(n - 1)
    for (i in 0 until n - 1) {
        dx[i] = pts[i + 1].x - pts[i].x
        slope[i] = if (dx[i] == 0f) 0f else (pts[i + 1].y - pts[i].y) / dx[i]
    }

    val m = FloatArray(n)
    m[0] = slope[0]
    m[n - 1] = slope[n - 2]
    for (i in 1 until n - 1) {
        // A sign flip is a local extremum: flatten the tangent so the spline
        // touches it instead of overshooting through it.
        m[i] = if (slope[i - 1] * slope[i] <= 0f) 0f else (slope[i - 1] + slope[i]) / 2f
    }
    for (i in 0 until n - 1) {
        if (slope[i] == 0f) {
            m[i] = 0f
            m[i + 1] = 0f
            continue
        }
        val a = m[i] / slope[i]
        val b = m[i + 1] / slope[i]
        val h = hypot(a, b)
        if (h > 3f) {
            val t = 3f / h
            m[i] = t * a * slope[i]
            m[i + 1] = t * b * slope[i]
        }
    }
    for (i in 0 until n - 1) {
        val third = dx[i] / 3f
        path.cubicTo(
            pts[i].x + third, pts[i].y + m[i] * third,
            pts[i + 1].x - third, pts[i + 1].y - m[i + 1] * third,
            pts[i + 1].x, pts[i + 1].y,
        )
    }
    return path
}

/** Evenly thin a series to at most [maxCount], keeping both ends and every original index. */
private fun downsample(pts: List<CurvePoint>, maxCount: Int): List<CurvePoint> {
    if (pts.size <= maxCount || maxCount < 2) return pts
    val stride = (pts.size - 1).toDouble() / (maxCount - 1)
    return (0 until maxCount).map { minOf(pts.lastIndex, (it * stride).roundToInt()) }.distinct().map(pts::get)
}

// MARK: - Best runs

private val AgentPerformanceHighlight.title: String
    get() = kind.days?.let { "Best $it days" } ?: "${AgentTally(items).wins} wins in a row"

private val AgentPerformanceHighlight.period: String
    get() {
        val slate = AgentDay.slate
        return if (start == end) slate.dated(start) else "${slate.dated(start)} – ${slate.dated(end)}"
    }

/**
 * Highlights cover the selected sport across all history, even while the chart
 * shows a short range.
 */
@Composable
private fun AgentBestRuns(history: List<AgentBetItem>, sport: AgentSport?) {
    val runs by produceState(emptyList<AgentPerformanceHighlight>(), history, sport) {
        value = emptyList()
        value = withContext(Dispatchers.Default) { AgentPerformanceHighlight.history(history, sport) }
    }
    var inspected by remember(sport) { mutableStateOf<AgentPerformanceHighlight?>(null) }
    if (runs.isNotEmpty()) {
        Column(Modifier.fillMaxWidth()) {
            ProfileHeading("Best runs", Modifier.padding(top = 22.dp))
            Text("Graded history · ${sport?.label ?: "All sports"}", Modifier.padding(top = 2.dp, bottom = 6.dp),
                color = AppColors.appTextSecondary, fontSize = 12.sp)
            runs.forEach { run -> BestRunRow(run) { inspected = run } }
        }
    }
    inspected?.let { AgentRunDetail(it, sport) { inspected = null } }
}

@Composable
private fun BestRunRow(run: AgentPerformanceHighlight, onClick: () -> Unit) {
    val tally = remember(run) { AgentTally(run.items) }
    val large = usesLargeText()
    Column(Modifier.clickable(role = Role.Button, onClickLabel = "Show the curve and graded tickets", onClick = onClick).semantics(mergeDescendants = true) {}) {
        Row(Modifier.fillMaxWidth().padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (!large) Box(Modifier.size(34.dp).background(AppColors.appWin.copy(alpha = .1f), CircleShape), contentAlignment = Alignment.Center) {
                val icon = if (run.kind == AgentPerformanceHighlight.Kind.STREAK) Icons.Rounded.LocalFireDepartment else Icons.Rounded.CalendarMonth
                Icon(icon, null, Modifier.size(18.dp), tint = AppColors.appWin)
            }
            val title: @Composable () -> Unit = {
                Text(run.title, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                Text(run.period, color = AppColors.appTextSecondary, fontSize = 12.sp)
            }
            val result: @Composable () -> Unit = {
                Text(AgentTally.units(tally.net), color = AgentTally.tint(tally.net), fontSize = 15.sp, fontWeight = FontWeight.SemiBold, style = TabularFigures)
                Text(tally.record, color = AppColors.appTextSecondary, fontSize = 12.sp, style = TabularFigures)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) { title(); if (large) result() }
            if (!large) Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) { result() }
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(18.dp), tint = AppColors.appTextSecondary)
        }
        HorizontalDivider(thickness = 0.5.dp, color = AppColors.appBorder)
    }
}

private val AgentPerformanceHighlight.explanation: String
    get() = kind.days?.let { days ->
        "Highest net units over $days consecutive days with at least ${kind.minimumDecisions} decided tickets across ${kind.minimumActiveDays} or more game days."
    } ?: "Longest winning streak in game-date order. Pushes keep the streak alive without adding a win."

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AgentRunDetail(run: AgentPerformanceHighlight, sport: AgentSport?, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = AppColors.appSurface) {
        LazyColumn(Modifier.fillMaxWidth().padding(horizontal = 18.dp).navigationBarsPadding()) {
            item {
                ProfileHeading(run.title)
                Text(run.period, Modifier.padding(top = 4.dp, bottom = 14.dp), color = AppColors.appTextSecondary, fontSize = 15.sp)
                AgentUnitsCurve(run.items, remember(run) { AgentTally(run.items) }, "Net units · ${sport?.label ?: "All sports"}")
                Text(run.explanation, Modifier.padding(vertical = 16.dp), color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp)
                ProfileHeading("Graded tickets")
            }
            items(run.items, key = { it.id }) { GradedTicket(it) }
            item { Spacer(Modifier.height(18.dp)) }
        }
    }
}

@Composable
private fun GradedTicket(item: AgentBetItem) {
    val (title, detail) = when (item) {
        is AgentBetItem.Pick -> item.pick.pickSelection.ifBlank { AgentMarket.of(item.pick).label } to
            listOf(item.pick.sport.label, item.pick.matchup).filter(String::isNotBlank).joinToString(" · ")
        is AgentBetItem.Parlay -> "${item.parlay.displayLegsCount}-leg parlay" to item.parlay.legs.joinToString(", ") { it.pickSelection }
    }
    val net = item.netUnitsContribution
    val result = when (item.result) {
        AgentPick.PickResultStatus.WON -> "Won"
        AgentPick.PickResultStatus.LOST -> "Lost"
        AgentPick.PickResultStatus.PUSH -> "Push"
        AgentPick.PickResultStatus.PENDING -> "Pending"
    }
    Column(Modifier.semantics(mergeDescendants = true) {}) {
        Column(Modifier.padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(Modifier.fillMaxWidth()) {
                Text(AgentDay.slate.label(item.gameDate), Modifier.weight(1f), color = AppColors.appTextSecondary, fontSize = 12.sp)
                Text("$result · ${AgentTally.units(net)}", color = AgentTally.tint(net), fontSize = 12.sp, style = TabularFigures)
            }
            Text(title, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            if (detail.isNotBlank()) Text(detail, color = AppColors.appTextSecondary, fontSize = 12.sp, lineHeight = 16.sp)
        }
        HorizontalDivider(thickness = 0.5.dp, color = AppColors.appBorder)
    }
}

/** An icon, a line and what it means, for a tab with nothing to show. */
@Composable
internal fun ProfileEmpty(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, detail: String? = null) {
    Column(
        Modifier.fillMaxWidth().padding(vertical = 34.dp, horizontal = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(icon, null, Modifier.size(36.dp).padding(bottom = 4.dp), tint = AppColors.appTextSecondary)
        Text(title, color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        if (detail != null) Text(detail, color = AppColors.appTextSecondary, fontSize = 14.sp, lineHeight = 19.sp, textAlign = TextAlign.Center)
    }
}
