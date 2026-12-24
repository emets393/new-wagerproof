package com.wagerproof.app.features.agents.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.components.SkeletonBlock
import com.wagerproof.core.design.components.shimmering
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import java.util.Locale
import kotlin.math.hypot
import kotlin.math.roundToInt

/** One contribution per graded ticket, including a parlay's settled payout. */
private data class ChartPoint(val index: Int, val cumulative: Double)

private data class SportStats(
    val sport: AgentSport?,
    val label: String,
    val wins: Int,
    val losses: Int,
    val pushes: Int,
    val netUnits: Double,
    val points: List<ChartPoint>,
) {
    /**
     * Original x-index of the FINAL point — survives downsampling, so the "Now"
     * axis label stays anchored to the real last pick, not to `points.size`.
     */
    val lastIndex: Int get() = points.lastOrNull()?.index ?: 0
}

/** Keep the first and last points and bound path work for long histories. */
private const val MAX_RENDERED_POINTS = 160

@Composable
fun AgentPerformanceCharts(
    items: List<AgentBetItem>,
    preferredSports: List<AgentSport>,
    // Kept for API parity with iOS; the line color is win/loss-driven, not agent-driven.
    agentColor: Color,
    showsTitle: Boolean = true,
) {
    val settledItems = remember(items) {
        items.filter {
            it.result == AgentPick.PickResultStatus.WON ||
                it.result == AgentPick.PickResultStatus.LOST ||
                it.result == AgentPick.PickResultStatus.PUSH
        }.sortedBy { it.createdAt }
    }

    val overallStats = remember(settledItems) { compute("Overall", settledItems, null) }
    val sportStats = remember(settledItems, preferredSports) {
        // Multi-sport parlays (sportForFilter == null) count in Overall only.
        preferredSports.mapNotNull { sport ->
            val scoped = settledItems.filter { it.sportForFilter == sport }
            if (scoped.isNotEmpty()) compute(sport.label, scoped, sport) else null
        }
    }

    if (overallStats.points.size < 2) {
        Text("Performance appears after picks are graded.", Modifier.fillMaxWidth().padding(vertical = 32.dp),
            color = AppColors.appTextSecondary, fontSize = 15.sp, textAlign = TextAlign.Center)
        return
    }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        if (showsTitle) Text("Performance", color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Cumulative units", Modifier.weight(1f), color = AppColors.appTextPrimary,
                fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            Text(unitsLabel(overallStats.netUnits), color = overallStats.color, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
        }
        CumulativeLineChart(overallStats, Modifier.fillMaxWidth().height(138.dp))
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text("Start", color = AppColors.appTextSecondary, fontSize = 13.sp)
            Text("${overallStats.lastIndex} graded", color = AppColors.appTextSecondary, fontSize = 13.sp)
            Text("Now", color = AppColors.appTextSecondary, fontSize = 13.sp)
        }
        if (sportStats.isNotEmpty()) {
            Text("By sport", Modifier.padding(top = 8.dp), color = AppColors.appTextPrimary,
                fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            sportStats.forEach { stats ->
                Row(Modifier.fillMaxWidth().padding(vertical = 2.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Column(Modifier.weight(1f)) {
                        Text(stats.label, color = AppColors.appTextPrimary, fontWeight = FontWeight.Medium, fontSize = 16.sp)
                        val record = "${stats.wins}-${stats.losses}" + if (stats.pushes > 0) "-${stats.pushes}" else ""
                        Text(record, color = AppColors.appTextSecondary, fontSize = 14.sp)
                    }
                    CumulativeLineChart(stats, Modifier.size(76.dp, 28.dp), compact = true)
                    Text(unitsLabel(stats.netUnits), modifier = Modifier.widthIn(min = 76.dp),
                        textAlign = TextAlign.End, color = stats.color, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                }
            }
        }
    }
}

private val SportStats.color: Color
    get() = when {
        netUnits > 0 -> AppColors.appWin
        netUnits < 0 -> AppColors.appLoss
        else -> AppColors.appTextSecondary
    }

@Composable
private fun CumulativeLineChart(stats: SportStats, modifier: Modifier, compact: Boolean = false) {
    val points = stats.points
    val progress = remember(points) { Animatable(0f) }
    LaunchedEffect(points) { progress.animateTo(1f, tween(580)) }
    Box(modifier.semantics {
        contentDescription = "${stats.label}, ${stats.lastIndex} graded, ${unitsLabel(stats.netUnits)}"
    }.drawWithCache {
        val width = if (compact) 1.8.dp.toPx() else 2.5.dp.toPx()
        val low = points.minOf { it.cumulative }
        val high = points.maxOf { it.cumulative }
        val path = monotonePath(points.map { pt ->
            val x = width / 2 + (size.width - width) * pt.index / stats.lastIndex.coerceAtLeast(1)
            val y = if (low == high) size.height / 2 else {
                width / 2 + (size.height - width) * ((high - pt.cumulative) / (high - low)).toFloat()
            }
            Offset(x, y)
        })
        val stroke = Stroke(width = width, cap = StrokeCap.Round)
        onDrawBehind {
            clipRect(right = size.width * progress.value) {
                drawPath(path, stats.color, style = stroke)
            }
        }
    })
}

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

// MARK: - Stats compute

/** Cumulative-units series via Formula B (matches recalculate_avatar_performance). */
private fun compute(label: String, items: List<AgentBetItem>, sport: AgentSport?): SportStats {
    var cumulative = 0.0
    val points = mutableListOf(ChartPoint(index = 0, cumulative = 0.0))
    var wins = 0
    var losses = 0
    var pushes = 0

    items.forEachIndexed { idx, item ->
        when (item.result) {
            AgentPick.PickResultStatus.WON -> wins++
            AgentPick.PickResultStatus.LOST -> losses++
            AgentPick.PickResultStatus.PUSH -> pushes++
            AgentPick.PickResultStatus.PENDING -> return@forEachIndexed
        }
        cumulative += item.netUnitsContribution
        points.add(ChartPoint(index = idx + 1, cumulative = cumulative))
    }

    return SportStats(
        sport = sport,
        label = label,
        wins = wins,
        losses = losses,
        pushes = pushes,
        netUnits = cumulative,
        // Counts + net units always come from the FULL set; only the drawn
        // series is thinned.
        points = downsample(points, MAX_RENDERED_POINTS),
    )
}

/**
 * Evenly thin a series to at most [maxCount] points, always keeping the first
 * (seed) and last (its original index backs the "Now" axis label). No-op below
 * the threshold.
 */
private fun downsample(pts: List<ChartPoint>, maxCount: Int): List<ChartPoint> {
    if (pts.size <= maxCount || maxCount < 2) return pts
    val stride = (pts.size - 1).toDouble() / (maxCount - 1)
    val out = ArrayList<ChartPoint>(maxCount + 1)
    var lastPicked = -1
    for (i in 0 until maxCount) {
        val idx = minOf(pts.size - 1, (i * stride).roundToInt())
        if (idx != lastPicked) {
            out.add(pts[idx])
            lastPicked = idx
        }
    }
    val last = pts.last()
    if (out.lastOrNull()?.index != last.index) out.add(last)
    return out
}

private fun unitsLabel(n: Double): String {
    val sign = if (n >= 0) "+" else ""
    return String.format(Locale.US, "%s%.2fu", sign, n)
}

@Composable
fun AgentPerformanceChartSkeleton() {
    Column(Modifier.fillMaxWidth().shimmering(), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        SkeletonBlock(width = 130.dp, height = 17.dp)
        SkeletonBlock(height = 138.dp, cornerRadius = 12.dp, modifier = Modifier.fillMaxWidth())
    }
}
