import Foundation
import WagerproofModels
#if canImport(UserNotifications)
import UserNotifications
#endif
#if canImport(UIKit)
import UIKit
#endif

/// `NotificationService` is the iOS-native equivalent of
/// `wagerproof-mobile/services/notificationService.ts`. It owns the OS
/// permission flow and APNs token registration with Supabase.
///
/// Backend contract — byte-identical to the RN file:
/// - Upsert into `user_push_tokens` (cols: user_id, expo_push_token,
///   platform, device_name, is_active, last_used_at, updated_at, apns_env)
///   on conflict (user_id, expo_push_token).
/// - Ensure a row exists in `user_notification_preferences` (user_id,
///   auto_pick_ready=true) — onConflict user_id, ignoreDuplicates.
/// - Update `is_active=false` on all of a user's tokens on sign-out.
///
/// Wire format: RN stores `expo_push_token`. The native iOS port stores the
/// hex-encoded APNs device token in the same column. Either format is
/// accepted by the Supabase row (column is text). Transport
/// (`send-agent-pick-ready-notification` / `process-push-broadcast`) branches
/// on token shape — `ExponentPushToken[…]` → Expo, 64-hex → APNs HTTP/2,
/// else FCM v1. iOS also writes `apns_env` (`sandbox` in DEBUG, `production`
/// in Release) so the sender hits the matching APNs host per token.
// FIDELITY-WAIVER #051: Push token stored as raw APNs hex string; RN uses
// expo-tokens. Long-term migration plan in tickets/051-*.md.
public final class NotificationService: @unchecked Sendable {
    public static let shared = NotificationService()

    public enum PermissionStatus: String, Sendable {
        case granted
        case denied
        case undetermined
        case provisional
        case ephemeral
    }

    public enum Platform: String, Sendable {
        case ios
        case android
    }

    private var initialized = false
    // Set by AppDelegate after didRegisterForRemoteNotificationsWithDeviceToken.
    private var cachedDeviceToken: String?
    private var lastRegistrationFailureMessage: String?

    private init() {}

    /// Set the latest APNs device token. Called from the AppDelegate's
    /// `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
    public func setDeviceToken(_ token: String?) {
        cachedDeviceToken = token
        if token != nil { lastRegistrationFailureMessage = nil }
    }

    /// Last `didFailToRegisterForRemoteNotifications` message. Simulator
    /// always fails; a real device failure is the pass/fail signal in Secret
    /// Settings.
    public func recordRegistrationFailure(_ message: String) {
        lastRegistrationFailureMessage = message
    }

    public func lastAPNsRegistrationFailure() -> String? {
        lastRegistrationFailureMessage
    }

    /// Initialize the notification center delegate + foreground presentation
    /// options. Idempotent — safe to call from app launch.
    public func initialize() async {
        guard !initialized else { return }
        initialized = true
        // Foreground presentation options are configured by the AppDelegate's
        // UNUserNotificationCenterDelegate — see RN's
        // `Notifications.setNotificationHandler({ shouldShowAlert: true, … })`.
    }

    public func permissionStatus() async -> PermissionStatus {
        #if canImport(UserNotifications)
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized: return .granted
        case .denied: return .denied
        case .notDetermined: return .undetermined
        case .provisional: return .provisional
        case .ephemeral: return .ephemeral
        @unknown default: return .undetermined
        }
        #else
        return .undetermined
        #endif
    }

    /// Triggers the OS authorization dialog. Mirrors RN's
    /// `requestNotificationPermission()`.
    public func requestPermission() async -> PermissionStatus {
        #if canImport(UserNotifications)
        do {
            let prompt = await permissionStatus() == .undetermined
            if prompt { AnalyticsService.shared.track("Push Permission Requested") }
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
            #if canImport(UIKit)
            if granted {
                await MainActor.run {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
            #endif
            if prompt { AnalyticsService.shared.track("Push Permission Result", properties: ["granted": granted]) }
            return granted ? .granted : .denied
        } catch {
            return .denied
        }
        #else
        return .denied
        #endif
    }

    /// APNs permission can remain granted when someone disables push in
    /// Settings. Keep that choice across foreground refreshes and token rotation.
    /// Absence means the user has never explicitly opted out on this device.
    public static func pushDisabled(for userId: UUID, defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: "push.disabled." + userId.uuidString.lowercased())
    }

    public static func setPushDisabled(_ disabled: Bool, for userId: UUID, defaults: UserDefaults = .standard) {
        if pushDisabled(for: userId, defaults: defaults) != disabled {
            AnalyticsService.shared.track("Push Preference Changed", properties: ["enabled": !disabled])
        }
        defaults.set(disabled, forKey: "push.disabled." + userId.uuidString.lowercased())
    }

    /// Register the device's APNs token with Supabase. Mirrors the RN
    /// `registerPushToken(userId)` upsert byte-for-byte. The push-token write
    /// is best-effort: if the token isn't ready yet (registerForRemote in
    /// flight) we ask APNs again and skip the upsert — `didRegister` will
    /// retry once the hex token lands.
    public func registerPushToken(userId: UUID) async {
        guard !Self.pushDisabled(for: userId) else { return }
        guard let token = cachedDeviceToken else {
            await requestRemoteNotificationRegistrationIfPermitted()
            return
        }
        await PushTokenRegistrar.register(
            userId: userId,
            token: token,
            platform: .ios,
            deviceName: PushTokenRegistrar.deviceModelName()
        )
        // The user could switch off while the registration was in flight.
        if Self.pushDisabled(for: userId) { await deactivatePushTokens(userId: userId) }
    }

    /// Re-ask APNs (token rotation) and upsert if a token is already cached.
    /// Called on sign-in and every foreground `.active`.
    public func refreshRegistrationIfPermitted(userId: UUID) async {
        guard !Self.pushDisabled(for: userId) else { return }
        await requestRemoteNotificationRegistrationIfPermitted()
        await registerPushToken(userId: userId)
    }

    private func requestRemoteNotificationRegistrationIfPermitted() async {
        let status = await permissionStatus()
        guard status == .granted || status == .provisional || status == .ephemeral else { return }
        #if canImport(UIKit)
        await MainActor.run {
            UIApplication.shared.registerForRemoteNotifications()
        }
        #endif
    }

    /// Deactivate all push tokens for a user. Called on sign-out per RN.
    public func deactivatePushTokens(userId: UUID) async {
        await PushTokenRegistrar.deactivate(userId: userId)
    }

    /// Cached APNs token in hex form — useful for the secret-settings push
    /// diagnostics action.
    public func currentDeviceToken() -> String? {
        cachedDeviceToken
    }

    /// Post a LOCAL "pick generation finished" notification for a manual run.
    ///
    /// Fires only when the app is NOT foreground-active: on-screen the detail
    /// page already shows the result live (and with no
    /// UNUserNotificationCenterDelegate the OS wouldn't present a foreground
    /// banner anyway). Undetermined permission quietly upgrades to PROVISIONAL
    /// (delivers to Notification Center without ever showing the OS dialog).
    ///
    /// Delivery window caveat: this posts when the app OBSERVES the run finish
    /// (the client-side poll). If iOS suspends the app mid-run, the poll — and
    /// so the banner — waits for the next foreground, where the page itself
    /// shows the picks. True locked-phone delivery needs the server push path
    /// (see .claude/docs/agents/11_PUSH_NOTIFICATIONS.md) extended to manual runs.
    public func postGenerationFinishedNotification(
        agentId: String,
        agentName: String,
        picksGenerated: Int,
        parlaysGenerated: Int,
        succeeded: Bool,
        note: String? = nil
    ) async {
        #if canImport(UserNotifications) && canImport(UIKit)
        let isActive = await MainActor.run { UIApplication.shared.applicationState == .active }
        if isActive { return }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .denied:
            return
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(
                options: [.alert, .sound, .badge, .provisional]
            )) ?? false
            if !granted { return }
        default:
            break
        }

        let content = UNMutableNotificationContent()
        if succeeded {
            var parts: [String] = []
            if picksGenerated > 0 { parts.append("\(picksGenerated) pick\(picksGenerated == 1 ? "" : "s")") }
            if parlaysGenerated > 0 { parts.append("\(parlaysGenerated) parlay\(parlaysGenerated == 1 ? "" : "s")") }
            content.title = "\(agentName) finished its research"
            content.body = parts.isEmpty
                ? (note ?? "No plays today — the agent passed on the slate.")
                : "\(parts.joined(separator: " + ")) ready to view."
        } else {
            content.title = "\(agentName) hit a snag"
            content.body = note ?? "Pick generation failed. Tap to try again."
        }
        content.sound = .default
        content.threadIdentifier = "agent-generation-\(agentId)"
        content.userInfo = ["avatar_id": agentId, "type": "generation_finished"]

        // Per-agent identifier: a rapid re-run replaces the stale banner
        // instead of stacking duplicates.
        let request = UNNotificationRequest(
            identifier: "generation-finished-\(agentId)",
            content: content,
            trigger: nil // deliver immediately
        )
        try? await center.add(request)
        #endif
    }
}

/// Supabase row-level writer for push tokens. Split out of the main service
/// so we can keep `NotificationService` Sendable while the Supabase client
/// itself is an actor.
private enum PushTokenRegistrar {
    struct TokenUpsert: Encodable {
        let user_id: UUID
        let expo_push_token: String
        let platform: String
        let device_name: String
        let is_active: Bool
        let last_used_at: String
        let updated_at: String
        let apns_env: String
    }

    struct PreferenceInsert: Encodable {
        let user_id: UUID
        let auto_pick_ready: Bool
    }

    static func register(
        userId: UUID,
        token: String,
        platform: NotificationService.Platform,
        deviceName: String
    ) async {
        let now = isoNow()
        let payload = TokenUpsert(
            user_id: userId,
            expo_push_token: token,
            platform: platform.rawValue,
            device_name: deviceName,
            is_active: true,
            last_used_at: now,
            updated_at: now,
            apns_env: apnsEnv
        )
        do {
            let client = await MainSupabase.shared.client
            try await client
                .from("user_push_tokens")
                .upsert(payload, onConflict: "user_id,expo_push_token")
                .execute()

            // Ensure notification preferences row exists. RN uses
            // ignoreDuplicates so failures here are non-fatal.
            do {
                try await client
                    .from("user_notification_preferences")
                    .upsert(
                        PreferenceInsert(user_id: userId, auto_pick_ready: true),
                        onConflict: "user_id",
                        ignoreDuplicates: true
                    )
                    .execute()
            } catch {
                // Non-fatal — preferences row may already exist with different
                // columns; RN's ignoreDuplicates short-circuits any conflict.
            }
        } catch {
            // Non-fatal — token sync retries on next foreground.
            _ = error
        }
    }

    static func deactivate(userId: UUID) async {
        struct Update: Encodable { let is_active: Bool }
        do {
            let client = await MainSupabase.shared.client
            try await client
                .from("user_push_tokens")
                .update(Update(is_active: false))
                .eq("user_id", value: userId)
                .execute()
        } catch {
            // Non-fatal — RN's deactivatePushTokens swallows the error too.
        }
    }

    /// DEBUG builds ship the `development` entitlement (sandbox host);
    /// Release / TestFlight / App Store ship `production`.
    private static var apnsEnv: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }

    static func deviceModelName() -> String {
        #if canImport(UIKit)
        return UIDevice.current.model
        #else
        return "Unknown"
        #endif
    }

    private static func isoNow() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}
