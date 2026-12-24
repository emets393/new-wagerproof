package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.services.AgentPickFeedbackNotSignedIn
import com.wagerproof.core.services.AgentPickFeedbackService
import kotlinx.coroutines.launch

@Composable
fun AgentPickFeedbackCard(
    userId: String?,
    agent: Agent,
    items: List<AgentBetItem>,
    modifier: Modifier = Modifier,
) {
    val scope = rememberCoroutineScope()
    var showReportDialog by remember { mutableStateOf(false) }
    var showThanksDialog by remember { mutableStateOf(false) }
    var reportDescription by remember { mutableStateOf("") }
    var isSubmitting by remember { mutableStateOf(false) }

    TextButton(onClick = { showReportDialog = true }, modifier = modifier.fillMaxWidth()) {
        Icon(Icons.Outlined.Flag, null, Modifier.size(16.dp), tint = AppColors.appTextSecondary)
        Spacer(Modifier.width(7.dp))
        Text("Report an issue", fontSize = 14.sp, color = AppColors.appTextSecondary)
    }

    if (showReportDialog) {
        AlertDialog(
            onDismissRequest = {
                showReportDialog = false
                reportDescription = ""
            },
            title = { Text("Report an Issue") },
            text = {
                Column {
                    Text("What went wrong with this agent's picks?")
                    Spacer(Modifier.height(12.dp))
                    OutlinedTextField(
                        value = reportDescription,
                        onValueChange = { reportDescription = it },
                        placeholder = { Text("Describe the issue (optional)...") },
                        singleLine = false,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !isSubmitting,
                    onClick = {
                        if (isSubmitting) return@TextButton
                        isSubmitting = true
                        showReportDialog = false
                        val description = reportDescription.trim()
                        reportDescription = ""
                        scope.launch {
                            try {
                                val uid = userId ?: throw AgentPickFeedbackNotSignedIn()
                                AgentPickFeedbackService.submit(
                                    userId = uid,
                                    agent = agent,
                                    items = items,
                                    userDescription = description,
                                )
                                showThanksDialog = true
                            } catch (_: Exception) {
                                // Match Honeydew — no explicit error when the write fails.
                            } finally {
                                isSubmitting = false
                            }
                        }
                    },
                ) { Text("Submit") }
            },
            dismissButton = {
                TextButton(onClick = {
                    showReportDialog = false
                    reportDescription = ""
                }) { Text("Cancel") }
            },
            containerColor = AppColors.appSurfaceElevated,
        )
    }

    if (showThanksDialog) {
        AlertDialog(
            onDismissRequest = { showThanksDialog = false },
            title = { Text("Thanks for the feedback.") },
            text = { Text("We will review this agent's picks ASAP and implement fixes for next time.") },
            confirmButton = {
                TextButton(onClick = { showThanksDialog = false }) { Text("Ok") }
            },
            containerColor = AppColors.appSurfaceElevated,
        )
    }
}
