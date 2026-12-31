package com.wagerproof.app.features.settings

import com.wagerproof.core.services.AnalyticsService

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.AppTypography
import com.wagerproof.core.design.tokens.Spacing
import com.wagerproof.core.services.NotificationService
import com.wagerproof.core.stores.AgentWinAlertStore
import kotlinx.coroutines.launch

/**
 * Settings switch for grouped win alerts, off by default. Draws nothing, not
 * even its divider, until the server says it can send them to Android.
 */
@Composable
internal fun AgentWinAlertsRow(
    userId: String?,
    /** Whether push notifications are on for this device. */
    notificationsAllowed: Boolean,
    onPermissionDenied: () -> Unit,
    /** Turning alerts on may have just granted the notification permission. */
    onSaved: () -> Unit,
) {
    val store = remember { AgentWinAlertStore() }
    val scope = rememberCoroutineScope()
    var problem by remember { mutableStateOf<AgentWinAlertStore.ChangeResult?>(null) }

    fun save(enabled: Boolean) {
        scope.launch {
            when (val result = store.setEnabled(enabled)) {
                AgentWinAlertStore.ChangeResult.SAVED -> onSaved()
                AgentWinAlertStore.ChangeResult.PERMISSION_DENIED -> onPermissionDenied()
                AgentWinAlertStore.ChangeResult.PUSH_DISABLED, AgentWinAlertStore.ChangeResult.FAILED -> problem = result
            }
        }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        AnalyticsService.track("Push Permission Result", mapOf("granted" to granted))
        if (granted) save(true) else onPermissionDenied()
    }

    LaunchedEffect(userId) { store.load(userId) }

    store.isEnabled?.let { isEnabled ->
        Row(
            Modifier.fillMaxWidth()
                .toggleable(isEnabled, enabled = !store.isSaving, role = Role.Switch) { enabled ->
                    val granted = NotificationService.permissionStatus() == NotificationService.PermissionStatus.GRANTED
                    if (enabled && !granted && Build.VERSION.SDK_INT >= 33) {
                        AnalyticsService.track("Push Permission Requested")
                        permission.launch(Manifest.permission.POST_NOTIFICATIONS)
                    } else {
                        save(enabled)
                    }
                }
                .padding(horizontal = Spacing.lg, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Spacing.lg),
        ) {
            Icon(AppIcon.TROPHY.imageVector, null, Modifier.width(SettingsIconColumnWidth), tint = AppColors.appTextSecondary)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text("Win Alerts", fontSize = 17.sp, color = AppColors.appTextPrimary)
                Text(winAlertsSubtitle(isEnabled, notificationsAllowed), style = AppTypography.caption, color = AppColors.appTextMuted)
            }
            Switch(
                checked = isEnabled, onCheckedChange = null, enabled = !store.isSaving,
                colors = SwitchDefaults.colors(checkedTrackColor = AppColors.appPrimary, checkedThumbColor = Color.White),
            )
        }
        RowDivider()
    }

    problem?.let {
        val pushOff = it == AgentWinAlertStore.ChangeResult.PUSH_DISABLED
        AlertDialog(
            onDismissRequest = { problem = null },
            confirmButton = { TextButton(onClick = { problem = null }) { Text("OK", color = AppColors.appPrimary) } },
            title = { Text(if (pushOff) "Push notifications are off" else "Couldn’t save") },
            text = { Text(if (pushOff) "Turn on Push Notifications first, then turn on Win Alerts." else "Check your connection and try again.") },
            containerColor = AppColors.appSurfaceElevated,
            titleContentColor = AppColors.appTextPrimary,
            textContentColor = AppColors.appTextSecondary,
        )
    }
}

internal fun winAlertsSubtitle(isEnabled: Boolean, notificationsAllowed: Boolean): String = when {
    !isEnabled -> "One grouped alert when your agents win"
    !notificationsAllowed -> "On, but notifications are off for this device"
    else -> "On. Wins are grouped, and never sent overnight"
}
