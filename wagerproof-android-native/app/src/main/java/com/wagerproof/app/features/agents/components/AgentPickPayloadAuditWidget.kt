package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentPickAuditPayload

private val auditAmber = AppColors.appPending

@Composable
fun AgentPickPayloadAuditWidget(
    pick: AgentPick,
    payload: AgentPickAuditPayload,
    modifier: Modifier = Modifier,
) {
    val clipboard = LocalClipboardManager.current
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(pick.pickSelection, color = AppColors.appTextPrimary, fontSize = 19.sp, fontWeight = FontWeight.SemiBold)
            Text(pick.matchup, color = AppColors.appTextSecondary, fontSize = 15.sp)
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("#${pick.id.take(8)}", Modifier.weight(1f), color = AppColors.appTextSecondary, fontSize = 14.sp)
            TextButton(onClick = { clipboard.setText(AnnotatedString(payload.fullTraceJSON)) }) {
                Text("Copy full trace", color = AppColors.appTextPrimary, fontSize = 14.sp)
            }
        }

        // LEANED METRICS.
        AuditSection("LEANED METRICS") {
            if (payload.leanedMetrics.isEmpty()) {
                Text("No explicit leaned metrics were returned for this pick.", color = AppColors.appTextSecondary, fontSize = 13.sp)
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    payload.leanedMetrics.forEach { metric ->
                        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text("${metric.metricKey} = ${metric.metricValue}", color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                            Text(metric.whyItMattered, color = AppColors.appTextSecondary, fontSize = 12.sp)
                            Text("trait: ${metric.personalityTrait}", color = AppColors.appTextSecondary.copy(alpha = 0.7f), fontSize = 13.sp)
                        }
                    }
                }
            }
        }

        AuditSection("WHY THIS PICK") {
            Text(payload.rationaleText, color = AppColors.appTextSecondary, fontSize = 13.sp)
        }
        AuditSection("PERSONALITY ALIGNMENT") {
            Text(payload.personalityAlignmentText, color = AppColors.appTextSecondary, fontSize = 13.sp)
        }

        PayloadSection("MODEL INPUT GAME PAYLOAD", payload.modelInputGameJSON, clipboard)
        if (!payload.payloadIsFormatted) {
            Text(
                "Note: This appears to be a legacy raw snapshot. New picks store the exact formatted model input payload.",
                color = auditAmber, fontSize = 13.sp,
            )
        }
        PayloadSection("AGENT PERSONALITY PAYLOAD", payload.modelInputPersonalityJSON, clipboard)
        PayloadSection("AGENT RESPONSE PAYLOAD", payload.modelResponseJSON, clipboard)

        if (payload.toolTrace.isNotEmpty()) {
            Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                    SectionTitle("TOOL CALLS")
                    Spacer(Modifier.weight(1f))
                    CopyButton { clipboard.setText(AnnotatedString(payload.toolTraceJSON)) }
                }
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    payload.toolTrace.forEach { entry ->
                        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(
                                "${entry.name} · ${entry.ms}ms · ${if (entry.ok) "ok" else "FAIL"}",
                                color = if (entry.ok) AppColors.appTextPrimary else auditAmber,
                                fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                            )
                            if (entry.resultExcerpt.isNotEmpty()) {
                                JsonBlock(entry.resultExcerpt)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SectionTitle(title: String) {
    Text(title.lowercase().replaceFirstChar { it.uppercase() }, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
}

@Composable
private fun AuditSection(title: String, content: @Composable () -> Unit) {
    Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        SectionTitle(title)
        content()
    }
}

@Composable
private fun PayloadSection(
    title: String,
    json: String,
    clipboard: androidx.compose.ui.platform.ClipboardManager,
) {
    Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
            SectionTitle(title)
            Spacer(Modifier.weight(1f))
            CopyButton { clipboard.setText(AnnotatedString(json)) }
        }
        JsonBlock(json)
    }
}

@Composable
private fun CopyButton(onClick: () -> Unit) {
    TextButton(onClick = onClick) {
        Text("Copy", color = AppColors.appTextPrimary, fontSize = 14.sp)
    }
}

@Composable
private fun JsonBlock(text: String) {
    Box(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(8.dp))
            .background(AppColors.appSurfaceMuted)
            .horizontalScroll(rememberScrollState())
            .padding(10.dp),
    ) {
        Text(text, color = AppColors.appTextSecondary, fontSize = 13.sp, fontFamily = FontFamily.Monospace)
    }
}
