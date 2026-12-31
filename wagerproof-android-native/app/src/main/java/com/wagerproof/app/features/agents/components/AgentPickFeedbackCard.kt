package com.wagerproof.app.features.agents.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.services.AgentPickFeedbackNotSignedIn
import com.wagerproof.core.services.AgentPickFeedbackService
import kotlinx.coroutines.CancellationException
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
    var showError by remember { mutableStateOf(false) }
    var isSubmitting by remember { mutableStateOf(false) }

    Row(
        modifier.fillMaxWidth().clickable(enabled = !isSubmitting, role = Role.Button) { showReportDialog = true }.heightIn(min = 52.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(Icons.Outlined.ChatBubbleOutline, null, Modifier.size(20.dp), tint = AppColors.appTextPrimary)
        Text("Report a mistake", Modifier.weight(1f), fontSize = 15.sp, fontWeight = FontWeight.Medium, color = AppColors.appTextPrimary)
        if (isSubmitting) CircularProgressIndicator(Modifier.size(18.dp), color = AppColors.appTextSecondary, strokeWidth = 2.dp)
        else Icon(Icons.Rounded.ChevronRight, null, Modifier.size(18.dp), tint = AppColors.appTextSecondary)
    }

    if (showError) {
        AlertDialog(
            onDismissRequest = { showError = false },
            title = { Text("Couldn’t send feedback") },
            confirmButton = { TextButton(onClick = { showError = false; showReportDialog = true }) { Text("Try again") } },
            dismissButton = { TextButton(onClick = { showError = false }) { Text("Cancel") } },
            containerColor = AppColors.appSurfaceElevated,
        )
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
                        scope.launch {
                            try {
                                val uid = userId ?: throw AgentPickFeedbackNotSignedIn()
                                AgentPickFeedbackService.submit(
                                    userId = uid,
                                    agent = agent,
                                    items = items,
                                    userDescription = description,
                                )
                                reportDescription = ""
                                showThanksDialog = true
                            } catch (e: CancellationException) {
                                throw e
                            } catch (_: Exception) {
                                // The typed text stays, so Try again doesn't start over.
                                showError = true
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
