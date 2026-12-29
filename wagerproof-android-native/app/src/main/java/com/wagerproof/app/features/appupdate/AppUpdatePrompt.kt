package com.wagerproof.app.features.appupdate

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.install.model.UpdateAvailability
import com.google.android.play.core.ktx.requestAppUpdateInfo
import com.wagerproof.core.design.tokens.AppColors

/**
 * "A new version is ready" card. Asks Google Play whether a newer build is
 * published, so there is no backend flag to bump on each release. Shows on
 * every launch until the user updates or taps "Stop showing this to me", which
 * silences that one release only. See .claude/docs/37_app_update_prompt.md.
 */
object AppUpdateCheck {
    private const val PREFS = "app_update_prompt"
    private const val SUPPRESSED = "suppressed_version_code"

    /** The newer Play versionCode, or null when current, silenced, or Play can't say. */
    suspend fun availableVersionCode(context: Context): Int? = try {
        val info = AppUpdateManagerFactory.create(context).requestAppUpdateInfo()
        val code = info.availableVersionCode()
        if (info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE && code != suppressed(context)) code else null
    } catch (_: Exception) {
        // Sideloaded and debug builds have no Play record; an update prompt is
        // never worth an error on launch.
        null
    }

    fun stopShowing(context: Context, versionCode: Int) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putInt(SUPPRESSED, versionCode).apply()
    }

    private fun suppressed(context: Context): Int =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getInt(SUPPRESSED, -1)

    fun openStore(context: Context) {
        val pkg = context.packageName
        try {
            context.startActivity(
                Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$pkg"))
                    .setPackage("com.android.vending").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (_: ActivityNotFoundException) {
            context.startActivity(
                Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$pkg"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }
}

@Composable
fun AppUpdatePromptHost() {
    val context = LocalContext.current
    var versionCode by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(Unit) { versionCode = AppUpdateCheck.availableVersionCode(context.applicationContext) }
    versionCode?.let { code ->
        AppUpdatePrompt(
            onUpdate = { AppUpdateCheck.openStore(context) },
            onNotNow = { versionCode = null },
            onStopShowing = {
                AppUpdateCheck.stopShowing(context, code)
                versionCode = null
            },
        )
    }
}

@Composable
fun AppUpdatePrompt(onUpdate: () -> Unit, onNotNow: () -> Unit, onStopShowing: () -> Unit) {
    val haptics = LocalHapticFeedback.current
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        shown = true
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
    }
    val scale by animateFloatAsState(if (shown) 1f else 0.9f, spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMediumLow), label = "card-scale")
    val alpha by animateFloatAsState(if (shown) 1f else 0f, tween(220), label = "card-alpha")
    val pulse by rememberInfiniteTransition(label = "pulse")
        .animateFloat(0f, 1f, infiniteRepeatable(tween(1600), RepeatMode.Reverse), label = "pulse")
    val green = AppColors.appPrimary
    val card = RoundedCornerShape(30.dp)

    BackHandler(onBack = onNotNow)
    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = 0.62f * alpha))
            .clickable(remember { MutableInteractionSource() }, indication = null, onClick = onNotNow),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier
                .padding(horizontal = 22.dp)
                .widthIn(max = 360.dp)
                .graphicsLayer { scaleX = scale; scaleY = scale; this.alpha = alpha }
                .clip(card)
                .background(AppColors.appSurfaceElevated)
                // Soft green light falling from the badge.
                .background(Brush.verticalGradient(listOf(green.copy(alpha = 0.22f), Color.Transparent), endY = 520f))
                .border(1.dp, Brush.verticalGradient(listOf(green.copy(alpha = 0.7f), AppColors.appBorder)), card)
                // Swallow taps so touching the card does not close it.
                .clickable(remember { MutableInteractionSource() }, indication = null) {}
                .padding(horizontal = 22.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.height(30.dp))
            Box(contentAlignment = Alignment.Center) {
                Box(
                    Modifier.size(96.dp)
                        .graphicsLayer { scaleX = 0.96f + 0.18f * pulse; scaleY = scaleX; this.alpha = 0.9f * (1f - pulse) }
                        .border(1.5.dp, green.copy(alpha = 0.35f), CircleShape),
                )
                Box(
                    Modifier.size(84.dp).clip(CircleShape).background(green.copy(alpha = 0.14f)).border(2.dp, green, CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Filled.ArrowDownward, contentDescription = null, tint = green,
                        modifier = Modifier.size(36.dp).offset(y = (-3 + 6 * pulse).dp))
                }
            }
            Spacer(Modifier.height(20.dp))
            Text("A new version is ready", color = AppColors.appTextPrimary, fontSize = 24.sp, fontWeight = FontWeight.ExtraBold, textAlign = TextAlign.Center)
            Spacer(Modifier.height(6.dp))
            Text("Update to get the latest picks tools and fixes.", color = AppColors.appTextSecondary, fontSize = 14.5.sp, textAlign = TextAlign.Center)
            Spacer(Modifier.height(24.dp))
            Box(
                Modifier.fillMaxWidth().heightIn(min = 54.dp).clip(RoundedCornerShape(16.dp))
                    .background(Brush.verticalGradient(listOf(Color(0xFF4ADE80), green)))
                    .clickable(role = Role.Button) {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        onUpdate()
                    },
                contentAlignment = Alignment.Center,
            ) { Text("Update now", color = Color.Black, fontSize = 16.5.sp, fontWeight = FontWeight.ExtraBold) }
            Spacer(Modifier.height(6.dp))
            Box(
                Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(14.dp)).clickable(role = Role.Button, onClick = onNotNow),
                contentAlignment = Alignment.Center,
            ) { Text("Not now", color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold) }
            Box(
                Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(14.dp)).clickable(role = Role.Button, onClick = onStopShowing),
                contentAlignment = Alignment.Center,
            ) { Text("Stop showing this to me", color = AppColors.appTextSecondary, fontSize = 13.sp) }
            Spacer(Modifier.height(12.dp))
        }
    }
}
