package com.wagerproof.app.features.agents.sheets

import android.content.Intent
import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentColorPalette
import com.wagerproof.app.features.agents.AgentDay
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentTally
import com.wagerproof.app.features.agents.components.AgentSportCircles
import com.wagerproof.app.features.agents.components.OffscreenCapture
import com.wagerproof.app.features.agents.components.ProfileSegments
import com.wagerproof.app.features.agents.components.TabularFigures
import com.wagerproof.app.features.agents.components.WagerproofTicketFooter
import com.wagerproof.app.features.agents.components.rememberShareResultSender
import com.wagerproof.app.features.agents.components.shareImage
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.AppTypography
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.app.features.agents.components.AgentGradeStamp
import com.wagerproof.core.models.AgentPerformance
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.launch

/** One style of the share card. Only totals reach it, never a ticket. */
internal sealed interface AgentShareDesign {
    val title: String

    data class Record(
        val record: String, val net: Double, val winRate: Double?, val streak: String?, val through: String?,
    ) : AgentShareDesign { override val title get() = "All time" }

    data class Week(
        val period: String, val record: String, val net: Double, val winShare: Double?, val graded: Int, val curve: List<Double>,
    ) : AgentShareDesign { override val title get() = "Last 7 days" }

    data object Portrait : AgentShareDesign { override val title get() = "Portrait" }
}

/**
 * Everything the share sheet may use. It holds no ticket, strategy or account,
 * and the agent's ID appears only inside a public profile's link.
 */
internal data class AgentSharePreview(
    val name: String, val sprite: Int, val avatarColor: String, val sports: List<AgentSport>,
    val designs: List<AgentShareDesign>, val profileUrl: String?, val performance: AgentPerformance?,
) {
    companion object {
        /** Pass null and an empty list when the viewer may not see results. */
        fun of(agent: Agent, performance: AgentPerformance?, history: List<AgentBetItem>, slate: AgentDay = AgentDay.slate): AgentSharePreview {
            val designs = buildList {
                performance?.takeIf {
                    it.avatarId.equals(agent.id, ignoreCase = true) && it.wins + it.losses + it.pushes > 0 && it.netUnits.isFinite()
                }?.let { stats ->
                    val decided = stats.wins + stats.losses
                    add(AgentShareDesign.Record(
                        record = stats.recordLabel, net = stats.netUnits,
                        winRate = if (decided > 0) stats.wins.toDouble() / decided else null,
                        streak = stats.currentStreakLabel.takeIf { stats.currentStreak != 0 },
                        through = AgentDay.instant(stats.lastCalculatedAt)?.let { at -> AgentDay.local.run { dated(key(at)) } },
                    ))
                }
                week(agent.id, history, slate)?.let(::add)
                add(AgentShareDesign.Portrait)
            }
            // Only the public web page understands a selected agent.
            val id = if (agent.isPublic) runCatching { UUID.fromString(agent.id) }.getOrNull() else null
            return AgentSharePreview(
                agent.name, agent.spriteIndex, agent.avatarColor, agent.preferredSports, designs,
                id?.let { "https://wagerproof.bet/agents?selected=${it.toString().lowercase()}" },
                performance?.takeIf { it.avatarId.equals(agent.id, ignoreCase = true) },
            )
        }

        /**
         * The Performance tab's Eastern game days, including today. Each parlay
         * counts once. Off days hold the previous total on the curve.
         */
        fun week(agentId: String, history: List<AgentBetItem>, slate: AgentDay = AgentDay.slate): AgentShareDesign.Week? {
            val days = (6 downTo 0).map { slate.key(daysAgo = it) }
            val graded = history.filter { item ->
                val owner = when (item) {
                    is AgentBetItem.Pick -> item.pick.avatarId
                    is AgentBetItem.Parlay -> item.parlay.avatarId
                }
                item.result != AgentPick.PickResultStatus.PENDING && item.gameDate in days && owner.equals(agentId, ignoreCase = true)
            }
            if (graded.isEmpty() || graded.any { !it.netUnitsContribution.isFinite() }) return null
            val byDay = graded.groupBy { it.gameDate }
            val curve = days.runningFold(0.0) { total, day -> total + byDay[day].orEmpty().sumOf { it.netUnitsContribution } }
            val tally = AgentTally(graded)
            return AgentShareDesign.Week(
                "${slate.short(days.first())} – ${slate.short(days.last())}", tally.record, tally.net, tally.winShare, tally.graded, curve,
            )
        }
    }

    fun spoken(design: AgentShareDesign): String = buildList {
        add(name)
        add(sports.joinToString(", ") { it.label })
        add(design.title)
        when (design) {
            is AgentShareDesign.Record -> {
                add("Record ${design.record}")
                add("Net units ${AgentTally.units(design.net)}")
                design.winRate?.let { add("Win rate ${percent(it)}") }
                design.streak?.let { add("Streak $it") }
                design.through?.let { add("Through $it") }
            }
            is AgentShareDesign.Week -> {
                add(design.period)
                add("Record ${design.record}")
                add("Net units ${AgentTally.units(design.net)}")
            }
            AgentShareDesign.Portrait -> Unit
        }
    }.filter(String::isNotBlank).joinToString(". ")
}

private fun percent(value: Double): String = String.format(Locale.US, "%.1f%%", value * 100)

private val cardWidth = 360.dp
private val cardHeight = 450.dp

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AgentShareSheet(preview: AgentSharePreview, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val graph = appGraph()
    val scope = rememberCoroutineScope()
    val pager = rememberPagerState { preview.designs.size }
    val sender = rememberShareResultSender { graph.reviewPrompts.recordContentShared() }
    var exporting by remember { mutableStateOf<AgentShareDesign?>(null) }
    var failed by remember { mutableStateOf(false) }

    ModalBottomSheet(
        onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = AppColors.appSurface,
    ) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 20.dp).padding(bottom = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            Text("Share agent", Modifier.semantics { heading() }, color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            if (preview.designs.size > 1) {
                ProfileSegments(preview.designs.map { it.title }, pager.currentPage, Modifier.widthIn(max = 380.dp)) { page ->
                    scope.launch { pager.animateScrollToPage(page) }
                }
            }
            HorizontalPager(pager, Modifier.widthIn(max = 380.dp).fillMaxWidth(), pageSpacing = 12.dp) { page ->
                val design = preview.designs[page]
                val shape = RoundedCornerShape(24.dp)
                BoxWithConstraints(
                    Modifier.fillMaxWidth().aspectRatio(4f / 5f).clip(shape).border(1.dp, Color.White.copy(alpha = .12f), shape)
                        .clearAndSetSemantics { contentDescription = preview.spoken(design) },
                    contentAlignment = Alignment.Center,
                ) {
                    // Draw the export's exact layout, scaled to the space here.
                    val density = LocalDensity.current
                    val scale = maxWidth / cardWidth
                    CompositionLocalProvider(LocalDensity provides Density(density.density * scale, 1f)) {
                        AgentShareCard(preview, design)
                    }
                }
            }
            Row(
                Modifier.widthIn(max = 380.dp).fillMaxWidth().clip(CircleShape).background(AppColors.appWin)
                    .clickable(enabled = exporting == null, role = Role.Button) { exporting = preview.designs[pager.currentPage] }
                    .heightIn(min = 50.dp).padding(horizontal = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically,
            ) {
                if (exporting != null) CircularProgressIndicator(Modifier.size(18.dp), color = Color.Black, strokeWidth = 2.dp)
                else Icon(Icons.Rounded.Share, null, Modifier.size(19.dp), tint = Color.Black)
                Text("Share card", color = Color.Black, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            }
            if (preview.profileUrl != null) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Row(
                        Modifier.clip(CircleShape).clickable(role = Role.Button) {
                            val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, preview.profileUrl)
                            runCatching { context.startActivity(Intent.createChooser(send, "Share public profile link", sender())) }
                        }.heightIn(min = 44.dp).padding(horizontal = 14.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Rounded.Link, null, Modifier.size(20.dp), tint = AppColors.appTextPrimary)
                        Text("Share public profile link", color = AppColors.appTextPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                    }
                    Text("Viewing the profile requires WagerProof Pro.", color = AppColors.appTextSecondary, fontSize = 13.sp, textAlign = TextAlign.Center)
                }
            } else {
                Row(Modifier.widthIn(max = 380.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Lock, null, Modifier.size(15.dp), tint = AppColors.appTextSecondary)
                    Text("Only this image is shared. Your profile visibility stays the same.", color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp)
                }
            }
        }
        exporting?.let { design ->
            OffscreenCapture(design, cardWidth, onCaptured = { bitmap: Bitmap? ->
                if (bitmap == null) {
                    exporting = null
                    failed = true
                } else scope.launch {
                    try { shareImage(context, bitmap, "WagerProof agent", null, sender()) } finally { exporting = null }
                }
            }) { AgentShareCard(preview, design) }
        }
    }
    if (failed) {
        AlertDialog(
            onDismissRequest = { failed = false },
            title = { Text("Couldn’t prepare the card") },
            confirmButton = { TextButton(onClick = { failed = false }) { Text("OK") } },
            containerColor = AppColors.appSurfaceElevated,
        )
    }
}

@Composable
private fun AgentShareCard(preview: AgentSharePreview, design: AgentShareDesign) {
    val accent = remember(preview.avatarColor) { AgentColorPalette.primary(preview.avatarColor) }
    Column(
        Modifier.requiredSize(cardWidth, cardHeight).clipToBounds().background(Color(0xFF0B0D12)).drawBehind {
            // Full strength to 12 dp, then out to nothing at 245 dp.
            drawRect(Brush.radialGradient(
                12f / 245f to accent.copy(alpha = .46f), 1f to Color.Transparent,
                center = Offset(size.width / 2, size.height * .28f), radius = 245.dp.toPx(),
            ))
        }.padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            WagerproofTicketFooter()
            Spacer(Modifier.weight(1f))
            Text(if (design == AgentShareDesign.Portrait) "AGENT" else design.title.uppercase(), color = Color.White.copy(alpha = .72f),
                fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.3.sp)
        }
        Spacer(Modifier.weight(1f))
        when (design) {
            is AgentShareDesign.Record -> {
                Box {
                    Face(preview, 116.dp)
                    if (preview.performance != null) Box(Modifier.align(Alignment.BottomEnd).offset(x = 8.dp)) {
                        AgentGradeStamp(preview.performance)
                    }
                }
                Identity(preview)
                Spacer(Modifier.weight(1f))
                Result(design.net)
                HorizontalDivider(Modifier.padding(vertical = 15.dp), thickness = 0.5.dp, color = Color.White.copy(alpha = .18f))
                Metrics(listOfNotNull(
                    design.record to "Record", design.winRate?.let { percent(it) to "Win rate" }, design.streak?.let { it to "Streak" },
                ))
                design.through?.let { Caption("Through $it") }
            }
            is AgentShareDesign.Week -> {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Face(preview, 66.dp)
                    Identity(preview, Modifier.weight(1f, fill = false))
                }
                Spacer(Modifier.weight(1f))
                Result(design.net)
                WeekCurve(design, Modifier.padding(vertical = 20.dp))
                Metrics(listOfNotNull(
                    design.record to "Record", design.winShare?.let { percent(it) to "Win rate" }, design.graded.toString() to "Graded",
                ))
                Caption(design.period)
            }
            AgentShareDesign.Portrait -> {
                Box(Modifier.drawBehind {
                    repeat(4) { ring ->
                        drawCircle(accent.copy(alpha = .25f - ring * .05f), size.width / 2 + ring * 21.dp.toPx(), style = Stroke(1.dp.toPx()))
                    }
                }) { Face(preview, 195.dp) }
                Spacer(Modifier.weight(1f))
                Identity(preview)
            }
        }
    }
}

/** Held still, so the preview and the exported image match. */
@Composable
private fun Face(preview: AgentSharePreview, size: Dp) =
    AgentMascot(preview.sprite, preview.avatarColor, size, identity = preview.name, floating = true, static = true)

@Composable
private fun Identity(preview: AgentSharePreview, modifier: Modifier = Modifier) {
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        // A long name steps down instead of losing its end.
        val size = if (preview.name.length > 34) 20.sp else if (preview.name.length > 22) 24.sp else 28.sp
        Text(preview.name, color = Color.White, fontSize = size, lineHeight = size * 1.15f, fontWeight = FontWeight.Bold,
            fontFamily = AppTypography.RoundedFontFamily, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
        if (preview.sports.isNotEmpty()) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                AgentSportCircles(preview.sports, 19.dp)
                Text(preview.sports.joinToString(" · ") { it.label }, color = Color.White.copy(alpha = .6f), fontSize = 12.sp,
                    fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun Result(net: Double) {
    val text = AgentTally.units(net)
    val size = if (text.length > 9) 42.sp else 52.sp
    Text(text, color = if (net == 0.0) Color.White else AgentTally.tint(net), fontSize = size, lineHeight = 58.sp,
        fontWeight = FontWeight.Bold, fontFamily = AppTypography.RoundedFontFamily, maxLines = 1, softWrap = false)
    Text("Net units", color = Color.White.copy(alpha = .6f), fontSize = 13.sp)
}

@Composable
private fun Metrics(values: List<Pair<String, String>>) {
    Row(Modifier.fillMaxWidth()) {
        values.forEach { (value, title) ->
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(value.replace('-', '–'), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, style = TabularFigures, maxLines = 1, softWrap = false)
                Text(title, color = Color.White.copy(alpha = .6f), fontSize = 12.sp)
            }
        }
    }
}

@Composable
private fun Caption(text: String) =
    Text(text, Modifier.padding(top = 18.dp), color = Color.White.copy(alpha = .6f), fontSize = 12.sp)

/** The dashed guide always marks break-even. */
@Composable
private fun WeekCurve(week: AgentShareDesign.Week, modifier: Modifier = Modifier) {
    val tint = if (week.net == 0.0) Color.White else AgentTally.tint(week.net)
    Canvas(modifier.fillMaxWidth().height(88.dp)) {
        val inset = 5.dp.toPx()
        val low = week.curve.min()
        val high = week.curve.max()
        fun y(value: Double): Float =
            if (high <= low) size.height / 2 else inset + (size.height - inset * 2) * ((high - value) / (high - low)).toFloat()
        val points = week.curve.mapIndexed { index, value -> Offset(inset + (size.width - inset * 2) * index / week.curve.lastIndex, y(value)) }
        drawLine(Color.White.copy(alpha = .4f), Offset(0f, y(0.0)), Offset(size.width, y(0.0)), 1.dp.toPx(),
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 5.dp.toPx())))
        val line = Path().apply { points.forEachIndexed { index, point -> if (index == 0) moveTo(point.x, point.y) else lineTo(point.x, point.y) } }
        drawPath(line, tint, style = Stroke(3.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        drawCircle(tint, 4.dp.toPx(), points.last())
    }
}
