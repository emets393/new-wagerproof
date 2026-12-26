package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.components.AppModalBottomSheet
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.AppTypography
import com.wagerproof.core.models.AgentGrade
import com.wagerproof.core.models.AgentGradeStatus
import com.wagerproof.core.models.AgentPerformance
import com.wagerproof.core.stores.AgentGradeStore

/**
 * A letter grade that looks stamped by hand. It has no action, so it's safe
 * inside a clickable row. Use [AgentGradeButton] where a tap should explain it.
 *
 * Reads the shared [AgentGradeStore], so every screen shows the same grade.
 */
@Composable
internal fun AgentGradeStamp(performance: AgentPerformance?, modifier: Modifier = Modifier, size: Dp = 26.dp) {
    LaunchedEffect(performance) { AgentGradeStore.shared.request(performance) }
    AgentGradeMark(rememberGradeStatus(performance), modifier, size)
}

/** Derived, so a batch of ledgers for other agents doesn't redraw this stamp. */
@Composable
private fun rememberGradeStatus(performance: AgentPerformance?): AgentGradeStatus {
    val status by remember(performance) { derivedStateOf { AgentGradeStore.shared.status(performance) } }
    return status
}

/** The stamp drawing on its own, for a status that is already known. */
@Composable
internal fun AgentGradeMark(status: AgentGradeStatus, modifier: Modifier = Modifier, size: Dp = 26.dp) {
    if (status is AgentGradeStatus.Unrated) return
    val density = LocalDensity.current
    val height = size * density.fontScale.coerceAtMost(1.6f)
    val grade = (status as? AgentGradeStatus.Graded)?.grade
    val ink = grade?.letter?.ink ?: AppColors.appTextSecondary
    val text = grade?.letter?.display.orEmpty()
    val loading = status == AgentGradeStatus.Loading
    // Keeps its space while loading so names don't move, and says nothing.
    val semantics = Modifier.clearAndSetSemantics { if (!loading) contentDescription = status.spoken }
    Box(
        modifier
            .then(semantics)
            .size(height * 1.24f, height)
            .rotate(if (grade != null) -8f else 0f)
            .drawBehind { if (!loading) drawStamp(ink, graded = grade != null, dashed = grade?.isStale ?: true) },
        contentAlignment = Alignment.Center,
    ) {
        // The stamp already grew with the text size, so convert back from dp.
        val fontSize = with(density) { (height * if (grade != null) .6f else .42f).toSp() }
        Text(
            text, color = ink, maxLines = 1, softWrap = false,
            style = TextStyle(fontFamily = AppTypography.RoundedFontFamily, fontWeight = FontWeight.Black,
                fontSize = fontSize, lineHeight = fontSize),
        )
    }
}

private fun DrawScope.drawStamp(ink: Color, graded: Boolean, dashed: Boolean) {
    val h = size.height
    fun border(inset: Float, width: Float, color: Color, effect: PathEffect?) {
        val edge = inset + width / 2
        drawRoundRect(color, Offset(edge, edge), Size(size.width - edge * 2, h - edge * 2),
            CornerRadius((h * .24f - edge).coerceAtLeast(0f)), Stroke(width, pathEffect = effect))
    }
    val corner = CornerRadius(h * .24f)
    drawRoundRect(AppColors.appSurface, cornerRadius = corner)
    drawRoundRect(ink.copy(alpha = if (graded) .12f else .05f), cornerRadius = corner)
    // Dashed when there is no grade or the results behind it are old.
    border(0f, h * if (graded) .075f else .05f, ink.copy(alpha = if (graded) 1f else .55f),
        if (dashed) PathEffect.dashPathEffect(floatArrayOf(h * .12f, h * .09f)) else null)
    if (graded) border(h * .125f, h * .03f, ink.copy(alpha = .4f), null)
}

/** The same stamp with a tap that explains the score. For the detail screen. */
@Composable
internal fun AgentGradeButton(performance: AgentPerformance?, modifier: Modifier = Modifier, size: Dp = 32.dp) {
    LaunchedEffect(performance) { AgentGradeStore.shared.request(performance) }
    val status = rememberGradeStatus(performance)
    if (status is AgentGradeStatus.Unrated) return
    var showsDetails by rememberSaveable(performance?.avatarId) { mutableStateOf(false) }
    Box(
        modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp)
            .clickable(enabled = status != AgentGradeStatus.Loading, role = Role.Button, onClickLabel = "Explain the score") {
                showsDetails = true
            },
        contentAlignment = Alignment.Center,
    ) { AgentGradeMark(status, size = size) }
    if (showsDetails) {
        AppModalBottomSheet(onDismissRequest = { showsDetails = false }) { AgentGradeDetails(status) }
    }
}

@Composable
internal fun AgentGradeDetails(status: AgentGradeStatus) {
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding()
            .padding(horizontal = 20.dp).padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (status is AgentGradeStatus.Graded) {
            val grade = status.grade
            Row(
                Modifier.clearAndSetSemantics { contentDescription = status.spoken; heading() },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                AgentGradeMark(status, size = 34.dp)
                Text("${grade.score} out of 100", color = AppColors.appTextPrimary, style = AppTypography.headline)
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                GradeLine("Return on units risked", AgentGrade.signed(grade.ledger.roi ?: 0.0))
                GradeLine("Net units", AgentGrade.units(grade.ledger.net))
                GradeLine("Win rate", AgentGrade.percent(grade.ledger.winRate ?: 0.0))
                GradeLine("Needed at its odds", AgentGrade.percent(grade.ledger.breakEven ?: 0.0))
                GradeLine("Wins and losses", "${grade.ledger.decided}")
            }
            grade.note?.let { Text(it, color = AppColors.appTextPrimary, fontSize = 13.sp, lineHeight = 18.sp) }
            Text(
                "Winning 55% of 100 equal picks at −110 scores about 90. Pushes and pending picks don’t count. " +
                    "Past results don’t predict future ones.",
                color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp,
            )
        } else {
            Text("Not rated", Modifier.semantics { heading() }, color = AppColors.appTextPrimary, style = AppTypography.headline)
            Text(status.explanation, color = AppColors.appTextSecondary, fontSize = 15.sp, lineHeight = 20.sp)
        }
    }
}

@Composable
private fun GradeLine(title: String, value: String) {
    // Two lines at large text sizes, where a row would squeeze the label.
    val stacked = LocalDensity.current.fontScale >= 1.6f
    val label = @Composable { Text(title, color = AppColors.appTextSecondary, fontSize = 15.sp) }
    val amount = @Composable {
        Text(value, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.End, style = TextStyle(fontFeatureSettings = "tnum"))
    }
    val merged = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}
    if (stacked) {
        Column(merged) { label(); amount() }
    } else {
        Row(merged) { label(); Spacer(Modifier.weight(1f)); amount() }
    }
}

/** The letter carries the meaning, and the color only supports it. */
private val AgentGrade.Letter.ink: Color
    get() = when (raw.first()) {
        'A' -> Color(0xFF4ADE80)
        'B' -> Color(0xFF60A5FA)
        'C' -> Color(0xFFFBBF24)
        'D' -> Color(0xFFFB923C)
        else -> Color(0xFFF87171)
    }
