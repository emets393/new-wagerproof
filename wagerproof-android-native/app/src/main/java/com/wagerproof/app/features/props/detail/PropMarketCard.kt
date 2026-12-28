package com.wagerproof.app.features.props.detail

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.NFLPropProjection
import com.wagerproof.core.models.PropLineAdjustment
import com.wagerproof.core.models.PropLinePrice
import com.wagerproof.core.models.PropLineScale
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import kotlinx.coroutines.launch

/** Results against one line. A push counts for neither side. */
internal data class PropRecord(val over: Int, val graded: Int) {
    companion object {
        fun of(values: List<Double>, line: Double?): PropRecord =
            if (line == null) PropRecord(0, 0) else PropRecord(values.count { it > line }, values.count { it != line })
    }
}

/**
 * One market: its offer, last ten games and a sheet with the full analysis.
 * Each card keeps its own slider position. Published research stays tied to the
 * published line unless [analyzesAlternates], when the source can recompute all
 * of it at another posted line. Port of iOS `PropMarketWidget`.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PropMarketCard(
    label: String,
    /** Oldest first. */
    values: List<Double>,
    threshold: Double?,
    initialLine: Double? = null,
    projection: NFLPropProjection? = null,
    signals: Int = 0,
    isTouchdown: Boolean = false,
    canAdjust: Boolean = true,
    overs: List<PropLinePrice> = emptyList(),
    unders: List<PropLinePrice> = emptyList(),
    analyzesAlternates: Boolean = false,
    offer: @Composable (adjustment: PropLineAdjustment?, slider: @Composable () -> Unit) -> Unit,
    analysis: @Composable (alternate: Double?) -> Unit,
) {
    val recent = values.takeLast(10)
    val base = threshold.takeIf { canAdjust && !isTouchdown }
    val scale = remember(base, recent, overs, unders) { PropLineScale(base, recent, overs, unders) }
    // Remember which line the choice was made against: when the market moves, the
    // choice lapses, including for a card that was off screen at the time.
    var chosen by rememberSaveable { mutableStateOf<Double?>(null) }
    var chosenBase by rememberSaveable { mutableStateOf<Double?>(null) }
    // A routed alternate can arrive before the book response. Only restore it
    // when a live quote confirms the line, and never override a user's reset.
    val routed = initialLine?.takeIf { chosenBase == null && scale.adjustment(it)?.isPreview == false }
    val adjustment = scale.adjustment(chosen.takeIf { chosenBase == threshold } ?: routed)
    val alternate = adjustment?.line.takeIf { analyzesAlternates && adjustment?.isPreview == false }
    val reference = if (adjustment == null) null else (alternate ?: threshold)?.let(HomeFeedFormat::number)
    var showingAnalysis by rememberSaveable { mutableStateOf(false) }

    Column(
        Modifier.fillMaxWidth().background(AppColors.appSurfaceElevated.copy(alpha = 0.82f), RoundedCornerShape(22.dp))
            .padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 4.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        offer(adjustment) {
            PropLineScrubber(label, scale, adjustment?.line) { chosen = it; chosenBase = threshold }
        }
        if (recent.isNotEmpty()) FormChart(recent, adjustment?.line ?: threshold, isTouchdown)
        HorizontalDivider(color = AppColors.appBorder)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            val note = when {
                adjustment == null && projection?.isModel == true -> "WagerProof " + when (projection) {
                    is NFLPropProjection.Point -> HomeFeedFormat.number(projection.value)
                    is NFLPropProjection.Rate -> HomeFeedFormat.percent(projection.scoreRate)
                }
                adjustment == null && signals > 0 -> if (signals == 1) "1 signal" else "$signals signals"
                recent.isNotEmpty() && !isTouchdown -> "Avg ${HomeFeedFormat.number(recent.average())}"
                else -> ""
            }
            Text(note, Modifier.weight(1f), color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            Row(
                Modifier.heightIn(min = 48.dp).clickable(role = Role.Button, onClickLabel = "View $label analysis") { showingAnalysis = true },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Text(listOfNotNull("Analysis", reference).joinToString(" · "), color = AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Icon(AppIcon.CHEVRON_RIGHT.imageVector, null, tint = AppColors.appTextPrimary, modifier = Modifier.size(13.dp))
            }
        }
    }

    if (showingAnalysis) {
        val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        val scope = rememberCoroutineScope()
        ModalBottomSheet(onDismissRequest = { showingAnalysis = false }, sheetState = sheet, containerColor = AppColors.appSurface) {
            Column(Modifier.fillMaxWidth().fillMaxHeight(0.94f), horizontalAlignment = Alignment.CenterHorizontally) {
                Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(listOfNotNull(label, reference).joinToString(" · "), Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                    TextButton(onClick = { scope.launch { sheet.hide() }.invokeOnCompletion { if (!sheet.isVisible) showingAnalysis = false } }) {
                        Text("Done", color = AppColors.appPrimary, fontWeight = FontWeight.Bold)
                    }
                }
                Column(
                    Modifier.weight(1f).verticalScroll(rememberScrollState()).widthIn(max = 570.dp).fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 8.dp).navigationBarsPadding(),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) { analysis(alternate) }
            }
        }
    }
}

/** A titled block inside the analysis sheet. */
@Composable
internal fun PropSection(title: String, help: String, headline: String? = null, content: @Composable () -> Unit) {
    Column(
        Modifier.fillMaxWidth().background(AppColors.appSurfaceElevated, RoundedCornerShape(20.dp)).padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        PropHeading(title, help)
        if (!headline.isNullOrBlank()) Text(headline, color = AppColors.appTextSecondary, fontSize = 15.sp, lineHeight = 20.sp)
        content()
    }
}

/** A title with its explanation one tap away. */
@Composable
internal fun PropHeading(title: String, help: String) {
    var open by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 18.sp, lineHeight = 23.sp, fontWeight = FontWeight.Bold)
        if (help.isNotEmpty()) {
            Box(Modifier.size(44.dp).clip(CircleShape).clickable(role = Role.Button) { open = true }, contentAlignment = Alignment.Center) {
                Icon(AppIcon.INFO_CIRCLE.imageVector, "About $title", tint = AppColors.appTextSecondary, modifier = Modifier.size(17.dp))
            }
        }
    }
    if (open) NFLPropMetricHelpSheet(NFLPropMetricHelp(title, title, help)) { open = false }
}

@Composable
private fun FormChart(values: List<Double>, line: Double?, isTouchdown: Boolean) {
    val peak = maxOf(1.0, values.max(), line ?: 0.0)
    val record = PropRecord.of(values, line)
    val rate = if (record.graded > 0) "${record.over}/${record.graded} ${if (isTouchdown) "scored" else "over"}" else ""
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth()) {
            Text("Last ${values.size}", color = AppColors.appTextSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.weight(1f))
            Text(rate, color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
        Column(
            Modifier.clearAndSetSemantics { contentDescription = "Oldest to newest: " + values.joinToString(transform = HomeFeedFormat::number) },
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(
                Modifier.fillMaxWidth().height(48.dp).drawWithContent {
                    drawContent()
                    if (line != null && line > 0) {
                        val y = size.height * (1 - line / peak).toFloat()
                        drawLine(
                            AppColors.appTextPrimary.copy(alpha = 0.6f), Offset(0f, y), Offset(size.width, y), 1.dp.toPx(),
                            pathEffect = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx())),
                        )
                    }
                },
                horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.Bottom,
            ) {
                values.forEach { value ->
                    val tint = when {
                        line == null || value == line -> AppColors.appTextSecondary
                        value > line -> AppColors.appWin
                        else -> AppColors.appLoss
                    }
                    Box(Modifier.weight(1f), contentAlignment = Alignment.BottomCenter) {
                        // Rushing yards can be negative; the bar bottoms out while its label keeps the sign.
                        Box(
                            Modifier.widthIn(max = 20.dp).fillMaxWidth().height((48 * value / peak).coerceAtLeast(2.0).dp)
                                .background(tint.copy(alpha = 0.86f), RoundedCornerShape(3.dp)),
                        )
                    }
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                values.forEach {
                    Text(HomeFeedFormat.number(it), Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 1)
                }
            }
        }
    }
}
