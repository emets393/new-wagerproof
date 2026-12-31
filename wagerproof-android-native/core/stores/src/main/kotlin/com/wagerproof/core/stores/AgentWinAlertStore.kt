package com.wagerproof.core.stores

import com.wagerproof.core.services.AnalyticsService

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.services.AgentWinAlertService
import com.wagerproof.core.services.AgentWinAlertServing
import com.wagerproof.core.services.AgentWinAlertSettings
import com.wagerproof.core.services.NotificationService
import com.wagerproof.core.services.runCatchingCancellable

/** Backs the win alert switch in Settings. The server preserves explicit choices across device registrations. */
@Stable
class AgentWinAlertStore(
    private val service: AgentWinAlertServing = AgentWinAlertService,
    /** Takes the user ID. Returns null when this device is ready for alerts. */
    private val prepareDevice: suspend (String) -> ChangeResult? = ::registerDevice,
) {
    enum class ChangeResult {
        SAVED,

        /** Android doesn't let the app notify. */
        PERMISSION_DENIED,

        /** The user switched push notifications off in the app. */
        PUSH_DISABLED,
        FAILED,
    }

    /**
     * Null hides the setting: still loading, signed out, or the server can't
     * send to Android. See [AgentWinAlertSettings.platforms].
     */
    var isEnabled by mutableStateOf<Boolean?>(null)
        private set
    var isSaving by mutableStateOf(false)
        private set
    private var userId: String? = null

    suspend fun load(userId: String?) {
        if (userId != this.userId) {
            isEnabled = null
            isSaving = false
        }
        this.userId = userId
        if (userId == null || isSaving) return
        val settings = runCatchingCancellable { service.fetch() }.getOrNull() ?: return
        if (this.userId == userId && !isSaving) isEnabled = shown(settings)
    }

    /**
     * Ask for the notification permission before turning alerts on, since only
     * the UI can. Turning them off never needs it.
     */
    suspend fun setEnabled(enabled: Boolean): ChangeResult {
        val uid = userId ?: return ChangeResult.FAILED
        val previous = isEnabled ?: return ChangeResult.FAILED
        if (isSaving) return ChangeResult.FAILED
        isSaving = true
        isEnabled = enabled
        // Until the server answers, the switch goes back to where it was. This
        // also covers leaving Settings halfway through a save.
        var settled: Boolean? = previous
        try {
            if (enabled) prepareDevice(uid)?.let { return it }
            if (userId != uid) return ChangeResult.FAILED
            val saved = runCatchingCancellable { service.setEnabled(enabled) }.getOrNull() ?: return ChangeResult.FAILED
            settled = shown(saved)
            AnalyticsService.track("Push Preference Changed", mapOf("notification_type" to "agent_wins", "enabled" to enabled))
            return if (userId == uid) ChangeResult.SAVED else ChangeResult.FAILED
        } finally {
            if (userId == uid) {
                isEnabled = settled
                isSaving = false
            }
        }
    }

    private fun shown(settings: AgentWinAlertSettings): Boolean? = settings.enabled.takeIf { settings.isOfferedHere }

    companion object {
        private suspend fun registerDevice(userId: String): ChangeResult? {
            if (NotificationService.permissionStatus() != NotificationService.PermissionStatus.GRANTED) {
                return ChangeResult.PERMISSION_DENIED
            }
            // Registering would switch every other push back on too.
            if (NotificationService.pushDisabled(userId)) return ChangeResult.PUSH_DISABLED
            // Don't confirm a subscription this phone cannot receive.
            return if (NotificationService.registerPushToken(userId)) null else ChangeResult.FAILED
        }
    }
}
