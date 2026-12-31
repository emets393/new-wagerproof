package com.wagerproof.core.services

import android.annotation.SuppressLint
import android.content.Context
import com.mixpanel.android.mpmetrics.MixpanelAPI
import org.json.JSONObject

/**
 * Mixpanel wrapper — mirrors iOS `AnalyticsService.swift` / RN
 * `services/analytics.ts` so event names stay 1:1 across platforms.
 *
 * Until [bootstrap] runs every method below is a no-op, so a missing bootstrap
 * silently discards the entire product funnel. It is called from
 * `AppGraph.bootstrap()`, the Android equivalent of iOS `WagerproofApp.init`.
 */
object AnalyticsService {

    /**
     * Same project token as iOS (`AnalyticsService.swift`), the RN app
     * (`wagerproof-mobile/services/analytics.ts`) and web (`index.html`), so all
     * platforms land in one Mixpanel project. Not a secret — Mixpanel project
     * tokens are write-only and ship inside every client bundle by design.
     */
    const val MIXPANEL_TOKEN = "1346df53bbd034722047aa8a96d5321e"

    // bootstrap() always passes applicationContext; the SDK instance is
    // intentionally process-scoped and never retains an Activity.
    @SuppressLint("StaticFieldLeak")
    @Volatile
    private var mixpanel: MixpanelAPI? = null

    private var contextFields: Map<String, String> = emptyMap()
    @Volatile private var tier = "unknown"
    fun selectionKey(id: String): String =
        java.security.MessageDigest.getInstance("SHA-256").digest(id.toByteArray())
            .take(16).joinToString("") { "%02x".format(it) }

    fun setTier(value: String) { tier = value }

    /** Call once at app launch. Idempotent. Automatic events stay off (parity with iOS/RN). */
    @Synchronized
    fun bootstrap(context: Context, token: String = MIXPANEL_TOKEN) {
        if (mixpanel != null) return
        if (token.isBlank()) return
        val info = runCatching { context.packageManager.getPackageInfo(context.packageName, 0) }.getOrNull()
        contextFields = mapOf(
            "platform" to "android", "event_source" to "client",
            "app_version" to (info?.versionName ?: "unknown"),
            "build" to (info?.longVersionCode?.toString() ?: "unknown"),
            "environment" to if (context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) "development" else "production",
        )
        mixpanel = runCatching {
            MixpanelAPI.getInstance(
                context.applicationContext,
                token,
                /* trackAutomaticEvents = */ false,
            )
        }.getOrNull()
    }

    fun track(event: String, properties: Map<String, Any?> = emptyMap()) {
        val instance = mixpanel ?: return
        runCatching {
            val json = JSONObject(contextFields).put("subscription_tier", tier)
            for ((key, value) in properties) {
                if (value != null) json.put(key, value)
            }
            instance.track(event, json)
        }
    }

    private data class Push(val id: String, val route: String, val expires: Long)
    @Volatile private var pendingPush: Push? = null

    fun notification(id: String?, type: String?, route: String?, opened: Boolean) {
        if (id == null || runCatching { java.util.UUID.fromString(id) }.isFailure) return
        val destination = route?.takeIf { it in listOf("feed", "agents", "outliers", "story") } ?: "other"
        val kind = type?.takeIf { it in listOf("agent_wins", "auto_pick_ready", "admin_broadcast") } ?: "other"
        track(if (opened) "Notification Opened" else "Notification Received", mapOf(
            "message_id" to id, "notification_type" to kind, "destination" to destination,
        ))
        if (opened) pendingPush = Push(id, destination, android.os.SystemClock.elapsedRealtime() + 60_000)
    }

    fun reached(destination: String) {
        val push = pendingPush?.takeIf { it.route == destination } ?: return
        pendingPush = null
        if (android.os.SystemClock.elapsedRealtime() < push.expires) track("Notification Destination Viewed",
            mapOf("message_id" to push.id, "destination" to destination))
    }

    /** distinctId = the Supabase user id (lowercased, matching every other platform). */
    fun identify(userId: String) {
        runCatching { mixpanel?.identify(userId) }
    }

    /** Clear identity on sign-out so the next user doesn't inherit the previous profile. */
    fun reset() {
        tier = "unknown"
        pendingPush = null
        runCatching { mixpanel?.reset() }
    }
}
