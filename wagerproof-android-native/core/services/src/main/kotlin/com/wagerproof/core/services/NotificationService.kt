package com.wagerproof.core.services

import android.Manifest
import android.annotation.SuppressLint
import android.app.ActivityManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Process
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.os.bundleOf
import com.wagerproof.core.shared.AppGroup
import io.github.jan.supabase.postgrest.from
import java.time.Instant
import kotlinx.serialization.Serializable

/**
 * Port of iOS `NotificationService.swift` / RN `services/notificationService.ts`:
 * push-token registration with Supabase + the local "generation finished" banner.
 *
 * The FCM token itself is supplied from outside — Firebase is not a dependency
 * of this module; the app's `FirebaseMessagingService` calls [cacheToken] on
 * `onNewToken`, and [registerPushToken] picks it up best-effort.
 *
 * Permission flow: this service only *checks* POST_NOTIFICATIONS. The actual
 * runtime request needs an Activity — the UI layer launches
 * `ActivityResultContracts.RequestPermission()` and re-checks [permissionStatus].
 */
object NotificationService {

    enum class PermissionStatus { GRANTED, DENIED }

    /**
     * LOCAL banners only (manual-run "generation finished"). Created lazily by
     * [ensureChannel] right before the first notify() — never addressed by the
     * server, because a channel that may not exist yet would make Android 8+
     * silently drop a remote push.
     */
    private const val CHANNEL_ID = "agent_generation"

    /**
     * The channel every REMOTE push must target. Single source of truth for the
     * three places that have to agree, or Android 8+ drops the notification:
     *  - `WagerproofMessagingService.CHANNEL_ID` (creates it at process launch)
     *  - `default_notification_channel_id` in AndroidManifest.xml
     *  - `android.notification.channel_id` sent by the edge function
     *    `supabase/functions/send-agent-pick-ready-notification`
     */
    const val REMOTE_CHANNEL_ID = "wagerproof_updates"

    @Volatile
    private var cachedDeviceToken: String? = null

    /** Called from the app's FirebaseMessagingService (onNewToken / getToken). */
    fun cacheToken(token: String) {
        cachedDeviceToken = token
    }

    // Android permission can outlive the user's in-app opt-out. Keep it across
    // token rotation, app resumes and sign-ins without blocking other accounts.
    private val pushPrefs get() = AppGroup.context.getSharedPreferences("push", Context.MODE_PRIVATE)
    fun pushDisabled(userId: String) = pushPrefs.getBoolean("disabled.${userId.lowercase()}", false)
    fun setPushDisabled(userId: String, disabled: Boolean) {
        if (disabled != pushDisabled(userId)) AnalyticsService.track("Push Preference Changed", mapOf("enabled" to !disabled))
        pushPrefs.edit().putBoolean("disabled.${userId.lowercase()}", disabled).apply()
    }

    /** Cached FCM token — for the secret-settings push diagnostics action. */
    fun currentDeviceToken(): String? = cachedDeviceToken

    // FIDELITY-WAIVER #051 analog: the column is named `expo_push_token` for
    // RN-era compatibility but holds a bare FCM registration token. The
    // dispatcher (supabase/functions/send-agent-pick-ready-notification) sniffs
    // the shape — `ExponentPushToken[…]` → Expo, 64-hex → APNs, else FCM v1 —
    // so writing the raw token is correct. That branching landed 2026-07-31 and
    // needs the function redeployed with FCM_SERVICE_ACCOUNT_JSON set before
    // Android devices actually receive the auto-pick-ready push.
    @Serializable
    private data class TokenUpsert(
        val user_id: String,
        val expo_push_token: String,
        val platform: String,
        val device_name: String,
        val is_active: Boolean,
        val last_used_at: String,
        val updated_at: String,
    )

    @Serializable
    private data class PreferenceInsert(
        val user_id: String,
        val auto_pick_ready: Boolean,
    )

    /**
     * Register the cached FCM token with Supabase. No-op if no token cached
     * yet (best-effort — retried on the next call). Mirrors the RN upsert
     * byte-for-byte; all failures are non-fatal (retried next foreground).
     */
    suspend fun registerPushToken(userId: String): Boolean {
        val token = cachedDeviceToken ?: return false
        if (pushDisabled(userId)) {
            deactivateThisDevice(userId, token)
            return false
        }
        val now = Instant.now().toString()
        return runCatching {
            SupabaseClients.main.from("user_push_tokens").upsert(
                TokenUpsert(
                    user_id = userId,
                    expo_push_token = token,
                    platform = "android",
                    device_name = Build.MODEL,
                    is_active = true,
                    last_used_at = now,
                    updated_at = now,
                ),
            ) {
                onConflict = "user_id,expo_push_token"
            }

            if (pushDisabled(userId)) {
                deactivateThisDevice(userId, token)
                return false
            }

            // Ensure a notification-preferences row exists. ignoreDuplicates +
            // swallowed failure — the row may already exist (matches RN).
            runCatching {
                SupabaseClients.main.from("user_notification_preferences").upsert(
                    PreferenceInsert(user_id = userId, auto_pick_ready = true),
                ) {
                    onConflict = "user_id"
                    ignoreDuplicates = true
                }
            }
            true
        }.getOrDefault(false)
    }

    /** The in-app toggle belongs to this installation, unlike account sign-out. */
    suspend fun deactivateThisDevice(userId: String, token: String? = cachedDeviceToken) {
        if (token.isNullOrBlank()) return
        runCatchingCancellable {
            SupabaseClients.main.from("user_push_tokens").update(
                { set("is_active", false) },
            ) {
                filter {
                    eq("user_id", userId)
                    eq("platform", "android")
                    eq("expo_push_token", token)
                }
            }
        }
    }

    /** Deactivate all of a user's push tokens on sign-out. Errors swallowed (matches RN). */
    suspend fun deactivatePushTokens(userId: String) {
        runCatching {
            SupabaseClients.main.from("user_push_tokens").update(
                { set("is_active", false) },
            ) {
                filter { eq("user_id", userId) }
            }
        }
    }

    fun permissionStatus(): PermissionStatus {
        val context = AppGroup.context
        // Android 13+ needs the runtime permission AND channel-level enablement;
        // pre-13 only the app-level toggle exists.
        val runtimeGranted = Build.VERSION.SDK_INT < 33 ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        val enabled = NotificationManagerCompat.from(context).areNotificationsEnabled()
        return if (runtimeGranted && enabled) PermissionStatus.GRANTED else PermissionStatus.DENIED
    }

    /**
     * Post the LOCAL "pick generation finished" notification for a manual run.
     * Only fires when the app is NOT foreground — on-screen the agent detail
     * page already shows the result live. [isAppForeground] is injectable so
     * callers with lifecycle awareness (ProcessLifecycleOwner) can pass truth.
     */
    @SuppressLint("MissingPermission") // Permission is checked immediately before notify().
    fun postGenerationFinishedNotification(
        agentId: String,
        agentName: String,
        picksGenerated: Int,
        parlaysGenerated: Int,
        succeeded: Boolean,
        note: String? = null,
        isAppForeground: Boolean = isAppInForeground(),
    ) {
        if (isAppForeground) return
        if (permissionStatus() != PermissionStatus.GRANTED) return

        val context = AppGroup.context
        // Keep the permission check in the same call frame as notify() so lint
        // and the platform both see the runtime guard. permissionStatus() also
        // checks the app/channel toggle; this closes the revocation race.
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val (title, body) = if (succeeded) {
            val parts = buildList {
                if (picksGenerated > 0) add("$picksGenerated pick${if (picksGenerated == 1) "" else "s"}")
                if (parlaysGenerated > 0) add("$parlaysGenerated parlay${if (parlaysGenerated == 1) "" else "s"}")
            }
            "$agentName finished its research" to if (parts.isEmpty()) {
                note ?: "No plays today — the agent passed on the slate."
            } else {
                "${parts.joinToString(" + ")} ready to view."
            }
        } else {
            "$agentName hit a snag" to (note ?: "Pick generation failed. Tap to try again.")
        }

        val manager = NotificationManagerCompat.from(context)
        ensureChannel(manager)
        val contentIntent = PendingIntent.getActivity(
            context,
            agentId.hashCode(),
            Intent(Intent.ACTION_VIEW, Uri.parse("wagerproof://agents")).apply {
                setPackage(context.packageName)
                addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            // No drawable resources in this module — borrow the app icon.
            .setSmallIcon(context.applicationInfo.icon.takeIf { it != 0 } ?: android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setDefaults(NotificationCompat.DEFAULT_SOUND)
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
            .addExtras(bundleOf("avatar_id" to agentId, "type" to "generation_finished"))
            .build()

        // Stable per-agent id: a rapid re-run replaces the stale banner instead
        // of stacking duplicates (iOS threadIdentifier/request-id equivalent).
        runCatching {
            manager.notify("generation-finished-$agentId".hashCode(), notification)
        }
    }

    private fun ensureChannel(manager: NotificationManagerCompat) {
        manager.createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_DEFAULT)
                .setName("Agent pick generation")
                .build(),
        )
    }

    // Coarse foreground check without a lifecycle dependency — matches the
    // iOS `applicationState == .active` gate closely enough for this banner.
    private fun isAppInForeground(): Boolean {
        val activityManager = AppGroup.context
            .getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return false
        val myPid = Process.myPid()
        return activityManager.runningAppProcesses?.any {
            it.pid == myPid &&
                it.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
        } == true
    }
}
