package com.wagerproof.app.features.settings

import com.wagerproof.app.BuildConfig
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.components.AgentGenerationCard
import com.wagerproof.app.features.chat.WagerBotVoiceScreen
import com.wagerproof.app.features.paywall.PaywallScreen
import com.wagerproof.app.features.paywall.PostOnboardingPaywall
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.AppTypography
import com.wagerproof.core.design.tokens.Spacing
import com.wagerproof.core.services.BuildFlags
import com.wagerproof.core.services.NotificationService
import com.wagerproof.core.stores.AgentV3SettingsStore
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.OnboardingStore
import com.wagerproof.core.stores.PlatformStatsStore
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay

private data class DiagMessage(val title: String, val body: String)

/**
 * Developer / Secret settings — port of iOS `Features/Settings/SecretSettingsView`.
 * Reached via the double-tap shortcut on the Settings footer version row.
 *
 * Sections: Testing Toggles, Platform Analytics, Agent V3 Engine, Diagnostics,
 * Info (User ID). Admin Mode is hidden unless `adminMode.canEnableAdminMode`.
 *
 * // FIDELITY-WAIVER #053 (carried from iOS): WagerBot admin rows deferred.
 * // FIDELITY-WAIVER #055 (carried from iOS): Meta SDK event-test rows not surfaced.
 */
@Composable
fun DeveloperSettingsScreen(onDismiss: () -> Unit, modifier: Modifier = Modifier) {
    val graph = appGraph()
    val revenueCat = graph.revenueCat
    val adminMode = graph.adminMode
    val auth = graph.auth
    val onboarding = graph.onboarding
    val router = graph.rootRouter
    val v3 = remember { AgentV3SettingsStore() }
    val platformStats = remember { PlatformStatsStore() }
    val scope = rememberCoroutineScope()

    var diag by remember { mutableStateOf<DiagMessage?>(null) }
    var showStats by remember { mutableStateOf(false) }
    var showTieredPaywall by remember { mutableStateOf(false) }
    var showPaywall by remember { mutableStateOf(false) }
    var showCustomPaywall by remember { mutableStateOf(false) }
    var showGenerationPreview by remember { mutableStateOf(false) }
    var showVoice by remember { mutableStateOf(false) }

    var showStories by remember(auth.phase) { mutableStateOf(false) }
    if (showStories && adminMode.isAdmin && adminMode.adminModeEnabled) {
        StoryReviewScreen { showStories = false }
        return
    }
    BackHandler(onBack = onDismiss)

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(AppColors.appSurface)
            .padding(top = Spacing.sm),
    ) {
        SettingsSubScreenBar(title = "Developer", onDismiss = onDismiss, large = true)

        Column(modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = Spacing.xl)) {
            if (BuildFlags.isDebugBuild) {
                ProfileSectionHeader("UI Previews")
                DeveloperRow(
                    icon = AppIcon.RECTANGLE_STACK_FILL.imageVector,
                    iconColor = Color(0xFF8B5CF6),
                    iconBackground = Color(0xFFF3EEFF),
                    title = "Generation Card Preview",
                    subtitle = "Watch the pick-generation animation without a run",
                    onClick = { showGenerationPreview = true },
                )
            }
            DeveloperRow(
                icon = AppIcon.WAVEFORM.imageVector,
                iconColor = Color(0xFF16A34A),
                iconBackground = Color(0xFFE9F8F2),
                title = "WagerBot Voice",
                subtitle = "Talk picks out loud",
                onClick = { showVoice = true },
            )

            // --- Testing Toggles ---
            if (BuildConfig.DEBUG) {
                ProfileSectionHeader("Subscription preview")
                com.wagerproof.core.models.EntitlementPreview.entries.forEach { mode ->
                    DeveloperRow(icon = AppIcon.CHECKMARK_SHIELD_FILL.imageVector,
                        iconColor = AppColors.appPrimary, iconBackground = AppColors.appPrimary.copy(alpha = .12f),
                        title = mode.title, subtitle = "Local UI preview only",
                        onClick = { graph.proAccess.previewMode = mode },
                        trailing = { androidx.compose.material3.RadioButton(selected = graph.proAccess.previewMode == mode,
                            onClick = { graph.proAccess.previewMode = mode }) })
                }
                DeveloperRow(icon = AppIcon.CHECKMARK_SHIELD_FILL.imageVector,
                    iconColor = AppColors.appPrimary, iconBackground = AppColors.appPrimary.copy(alpha = .12f),
                    title = "Preview Pro paywall", subtitle = "Monthly and annual. No purchase starts.",
                    onClick = { showTieredPaywall = true })
            }
            ProfileSectionHeader("Testing Toggles")
            DeveloperRow(
                icon = AppIcon.PERSON_CROP_CIRCLE_BADGE_EXCLAMATION.imageVector,
                iconColor = Color(0xFFF59E0B),
                iconBackground = Color(0xFFFFF8E6),
                title = "Simulate Freemium",
                subtitle = if (revenueCat.forceFreemiumMode) "Viewing as non-subscriber" else "Test the app as a non-subscriber",
                trailing = { AppSwitch(revenueCat.forceFreemiumMode) { revenueCat.forceFreemiumMode = it } },
            )
            if (adminMode.isAdmin && adminMode.adminModeEnabled) {
                DeveloperRow(
                    icon = AppIcon.RECTANGLE_STACK_FILL.imageVector,
                    iconColor = Color(0xFF22C55E), iconBackground = Color(0xFFE9F8F0),
                    title = "Edge Stories", subtitle = "Review triggers and drafts",
                    onClick = { showStories = true },
                )
            }
            if (adminMode.canEnableAdminMode) {
                DeveloperRow(
                    icon = AppIcon.CHECKMARK_SHIELD_FILL.imageVector,
                    iconColor = Color(0xFF22C55E),
                    iconBackground = Color(0xFFE9F8F0),
                    title = "Admin Mode",
                    subtitle = if (adminMode.adminModeEnabled) "Admin features enabled" else "Enable editor picks management",
                    trailing = { AppSwitch(adminMode.adminModeEnabled) { adminMode.toggleAdminMode() } },
                )
            }
            // AND-088 (owner decision): the "Dummy Data Mode" toggle was REMOVED
            // rather than finished. Only 1 of 8 iOS fixture branches was ever
            // ported, so the switch advertised a capability the build did not
            // have. Do not re-add it without porting the fixtures.

            // --- Platform Analytics ---
            ProfileSectionHeader("Platform Analytics")
            DeveloperRow(
                icon = AppIcon.CHART_BAR_XAXIS.imageVector,
                iconColor = Color(0xFF2A86FF),
                iconBackground = Color(0xFFEDF5FF),
                title = "Agents Platform Stats",
                subtitle = "Win-rate distribution across all agents",
                onClick = { showStats = true },
            )

            // --- Agent V3 Engine ---
            ProfileSectionHeader("Agent V3 Engine")
            DeveloperRow(
                icon = AppIcon.CHECKMARK_CIRCLE_FILL.imageVector,
                iconColor = Color(0xFF0EA5E9),
                iconBackground = Color(0xFFE6F6FE),
                title = "Dry Run",
                subtitle = if (v3.simulateOnly) "Runs the loop + records trace, writes NO picks" else "Writes picks normally",
                trailing = { AppSwitch(v3.simulateOnly) { v3.setSimulateOnly(it) } },
            )
            ModelPicker(v3)

            // --- Diagnostics ---
            ProfileSectionHeader("Diagnostics")
            DeveloperRow(
                icon = AppIcon.SCOPE.imageVector,
                iconColor = Color(0xFFF59E0B),
                iconBackground = Color(0xFFFFF8E6),
                title = "Push Diagnostics",
                subtitle = "Check device, permission, token, and DB status",
                onClick = { diag = runPushDiagnostics(auth) },
            )
            DeveloperRow(
                icon = AppIcon.BELL_BADGE_FILL.imageVector,
                iconColor = Color(0xFF22C55E),
                iconBackground = Color(0xFFE9F8F0),
                title = "Register & Test Push",
                subtitle = "Register token, send a local test notification",
                onClick = { scope.launch { diag = registerAndTestPush(auth) } },
            )
            DeveloperRow(
                icon = AppIcon.ARROW_CLOCKWISE.imageVector,
                iconColor = Color(0xFF2A86FF),
                iconBackground = Color(0xFFEDF5FF),
                title = "Sync Offerings",
                subtitle = "Force refresh from RevenueCat servers",
                onClick = {
                    scope.launch {
                        diag = try {
                            revenueCat.syncPurchases()
                            DiagMessage("Success", "Offerings refreshed from server.")
                        } catch (e: Throwable) {
                            DiagMessage("Error", "Failed to sync: ${e.message}")
                        }
                    }
                },
            )
            DeveloperRow(
                icon = AppIcon.SHIPPINGBOX_FILL.imageVector,
                iconColor = Color(0xFF2A86FF),
                iconBackground = Color(0xFFEDF5FF),
                title = "Check Offerings",
                subtitle = "Debug available RevenueCat offerings",
                onClick = {
                    scope.launch {
                        revenueCat.refreshOffering()
                        val offering = revenueCat.offering
                        diag = if (offering != null) {
                            DiagMessage("Offering Found", "Identifier: ${offering.identifier}\nPackages: ${offering.availablePackages.size}")
                        } else {
                            DiagMessage("No Offerings", "Check RevenueCat dashboard config.")
                        }
                    }
                },
            )
            DeveloperRow(
                icon = AppIcon.DOLLARSIGN_CIRCLE_FILL.imageVector,
                iconColor = Color(0xFF2A86FF),
                iconBackground = Color(0xFFEDF5FF),
                title = "Test Paywall",
                subtitle = "Present the dynamic paywall",
                onClick = { showPaywall = true },
            )
            DeveloperRow(
                icon = AppIcon.RECTANGLE_STACK_FILL.imageVector,
                iconColor = Color(0xFF22C55E),
                iconBackground = Color(0xFFE8F9EF),
                title = "Test Custom Paywall",
                subtitle = "Present the post-onboarding custom paywall",
                onClick = { showCustomPaywall = true },
            )
            DeveloperRow(
                icon = AppIcon.ARROW_CLOCKWISE.imageVector,
                iconColor = Color(0xFFD16A00),
                iconBackground = Color(0xFFFFF0E1),
                title = "Reset Onboarding",
                subtitle = "Go through the onboarding flow again",
                onClick = {
                    scope.launch {
                        when (val result = onboarding.resetRemoteAndLocal()) {
                            OnboardingStore.RemoteResetResult.Success -> {
                                val account = auth.phase as? AuthStore.Phase.Authenticated
                                if (account == null) {
                                    diag = DiagMessage("Error", "You must be logged in to reset onboarding")
                                    return@launch
                                }
                                router.forceOnboardingForTestingNow(account.userId)
                                onDismiss()
                            }
                            is OnboardingStore.RemoteResetResult.Failure -> {
                                diag = DiagMessage("Error", result.message)
                            }
                        }
                    }
                },
            )

            // --- Info ---
            (auth.phase as? AuthStore.Phase.Authenticated)?.let { authed ->
                ProfileSectionHeader("Info")
                Column(modifier = Modifier.padding(horizontal = Spacing.lg, vertical = Spacing.sm)) {
                    Text("User ID", style = AppTypography.captionEmphasized, color = AppColors.appTextSecondary)
                    Text(authed.userId, style = AppTypography.mono, color = AppColors.appTextPrimary, fontSize = 14.sp)
                }
            }
        }
    }

    diag?.let { msg ->
        AlertDialog(
            onDismissRequest = { diag = null },
            title = { Text(msg.title) },
            text = { Text(msg.body) },
            confirmButton = { TextButton(onClick = { diag = null }) { Text("OK") } },
            containerColor = AppColors.appSurfaceElevated,
        )
    }

    if (showTieredPaywall) {
        BackHandler { showTieredPaywall = false }
        com.wagerproof.app.features.paywall.ProPaywallScreen(preview = true, onDismiss = { showTieredPaywall = false })
    }

    if (showPaywall) {
        // PaywallScreen owns no BackHandler — without this one Back would fall
        // through to this screen's handler and close Developer Settings behind the
        // still-visible paywall.
        BackHandler { showPaywall = false }
        Box(Modifier.fillMaxSize()) {
            PaywallScreen(onDismiss = { showPaywall = false })
        }
    }

    if (showCustomPaywall) {
        // Dev shortcut for the post-onboarding custom paywall (AND-073) — seeing
        // it otherwise means resetting onboarding and walking the whole flow.
        // `isDebugPreview` forces the red DEBUG close on even though the real
        // gate ships hard, and this BackHandler is what stops Back from closing
        // Developer Settings behind the still-visible paywall.
        BackHandler { showCustomPaywall = false }
        Box(
            Modifier
                .fillMaxSize()
                .background(AppColors.appSurface)
                // No-op click sink so a tap on empty paywall chrome can't reach a
                // Developer Settings row underneath (e.g. "Reset Onboarding").
                // A clickable only claims taps children ignored, so it does NOT
                // break the paywall's own controls the way a consuming wrapper would.
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                ) {},
        ) {
            PostOnboardingPaywall(
                onUserDismissed = { showCustomPaywall = false },
                isDebugPreview = true,
            )
        }
    }

    if (showStats) {
        BackHandler { showStats = false }
        Column(modifier = Modifier.fillMaxSize().background(AppColors.appSurface)) {
            SettingsSubScreenBar(
                // iOS titles the screen "Agent Stats" while the launching row keeps the longer name.
                title = "Agent Stats",
                onDismiss = { showStats = false },
                large = true,
            )
            com.wagerproof.app.features.agents.AgentStatsScreen(
                store = platformStats,
                modifier = Modifier.weight(1f),
            )
        }
    }
    if (showGenerationPreview) {
        GenerationPreviewScreen(onDismiss = { showGenerationPreview = false })
    }
    if (showVoice) {
        WagerBotVoiceScreen(
            isPro = graph.proAccess.isPro,
            onBack = { showVoice = false },
            onUpgrade = {
                showVoice = false
                showPaywall = true
            },
        )
    }
}

@Composable
private fun GenerationPreviewScreen(onDismiss: () -> Unit) {
    var playing by remember { mutableStateOf(false) }
    BackHandler(onBack = onDismiss)
    androidx.compose.runtime.LaunchedEffect(playing) {
        if (playing) {
            delay(8_000)
            playing = false
        }
    }
    Column(Modifier.fillMaxSize().background(AppColors.appSurface)) {
        SettingsSubScreenBar(title = "Generation Preview", onDismiss = onDismiss)
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(Spacing.lg),
            verticalArrangement = Arrangement.spacedBy(Spacing.lg),
        ) {
            Text(
                "Use the card exactly as it appears on an agent page. The preview runs locally and writes no picks.",
                style = AppTypography.body,
                color = AppColors.appTextSecondary,
            )
            AgentGenerationCard(
                spriteIndex = 0,
                accent = AppColors.brandGreenBright,
                state = null,
                isGenerating = playing,
                canGenerate = !playing,
                lockedLabel = if (playing) "Previewing research…" else "Preview Generation",
                conclusion = null,
                onGenerate = { playing = true },
            )
        }
    }
}

@Composable
private fun AppSwitch(checked: Boolean, onChange: (Boolean) -> Unit) {
    Switch(
        checked = checked,
        onCheckedChange = onChange,
        colors = SwitchDefaults.colors(
            checkedTrackColor = AppColors.appPrimary,
            checkedThumbColor = Color.White,
        ),
    )
}

@Composable
private fun ModelPicker(v3: AgentV3SettingsStore) {
    Column(modifier = Modifier.padding(horizontal = Spacing.lg, vertical = Spacing.sm)) {
        Text("Model", style = AppTypography.captionEmphasized, color = AppColors.appTextSecondary)
        Row(
            modifier = Modifier.fillMaxWidth().padding(top = Spacing.sm),
            horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
        ) {
            AgentV3SettingsStore.models.forEach { model ->
                val selected = v3.model == model
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(999.dp))
                        .background(if (selected) AppColors.appPrimary else AppColors.appSurfaceMuted)
                        .clickable { v3.setModel(model) }
                        .padding(horizontal = Spacing.md, vertical = Spacing.sm),
                ) {
                    Text(
                        text = model,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (selected) Color.White else AppColors.appTextSecondary,
                    )
                }
            }
        }
    }
}

private fun runPushDiagnostics(auth: AuthStore): DiagMessage {
    val lines = buildList {
        add("Platform: Android")
        add("Device model: ${Build.MODEL}")
        add("Permission: ${NotificationService.permissionStatus()}")
        val token = NotificationService.currentDeviceToken() ?: "<none>"
        add("FCM token: ${token.take(30)}…")
        val userId = (auth.phase as? AuthStore.Phase.Authenticated)?.userId
        add(if (userId != null) "User ID: $userId" else "User: not logged in")
    }
    return DiagMessage("Push Diagnostics", lines.joinToString("\n"))
}

private suspend fun registerAndTestPush(auth: AuthStore): DiagMessage {
    val userId = (auth.phase as? AuthStore.Phase.Authenticated)?.userId
        ?: return DiagMessage("Error", "Must be logged in")
    if (NotificationService.permissionStatus() != NotificationService.PermissionStatus.GRANTED) {
        return DiagMessage("Permission Denied", "Notifications are blocked. Enable them in system settings, then retry.")
    }
    NotificationService.registerPushToken(userId)
    // FIDELITY-WAIVER #256: iOS schedules a bespoke 3s local test notification;
    // Android reuses the existing local "generation finished" banner (forced to
    // show) as the delivery test.
    NotificationService.postGenerationFinishedNotification(
        agentId = "test",
        agentName = "Test Agent",
        picksGenerated = 3,
        parlaysGenerated = 0,
        succeeded = true,
        isAppForeground = false,
    )
    return DiagMessage("Test Sent", "Token registered with Supabase and a local test notification was posted.")
}
