import Foundation
import Observation
import WagerproofServices
import WagerproofSharedKit

/// `SettingsStore` mirrors `wagerproof-mobile/contexts/SettingsContext.tsx`
/// and the screen-local state inside `app/(drawer)/(tabs)/settings.tsx`.
///
/// The RN side keeps very little global state under SettingsContext (it was
/// emptied during a refactor) but the Settings screen itself owns:
///   - notification permission status (granted/denied/undetermined)
///   - dark-mode toggle (from ThemeContext — owned by `ThemeStore` here)
///
/// We collect these into `SettingsStore` so the SettingsView can stay
/// declarative.
@Observable
@MainActor
public final class SettingsStore {
    public enum NotificationPermission: String, Sendable {
        case granted
        case denied
        case undetermined
        case provisional
        case ephemeral

        public init(_ status: NotificationService.PermissionStatus) {
            switch status {
            case .granted: self = .granted
            case .denied: self = .denied
            case .undetermined: self = .undetermined
            case .provisional: self = .provisional
            case .ephemeral: self = .ephemeral
            }
        }

        public var isEnabled: Bool {
            self == .granted || self == .provisional || self == .ephemeral
        }
    }

    public private(set) var notificationPermission: NotificationPermission = .undetermined
    public private(set) var isCheckingNotificationPermission: Bool = true

    public init() {}

    /// Refresh the notification permission cache. Called whenever the
    /// settings view appears so a user who changed the system setting
    /// outside the app sees the right toggle state on return.
    public func refreshNotificationPermission(userId: UUID? = nil) async {
        isCheckingNotificationPermission = true
        let status = await NotificationService.shared.permissionStatus()
        let disabled = userId.map { NotificationService.pushDisabled(for: $0) } ?? false
        notificationPermission = disabled ? .denied : NotificationPermission(status)
        isCheckingNotificationPermission = false
    }

    /// User flipped the toggle ON. If permission is undetermined we ask,
    /// otherwise we just register the token. Returns the resulting permission
    /// state so the view can decide whether to surface a "denied — open
    /// Settings" alert.
    @discardableResult
    public func enableNotifications(userId: UUID?) async -> NotificationPermission {
        let current = await NotificationService.shared.permissionStatus()
        switch current {
        case .granted, .provisional, .ephemeral:
            notificationPermission = NotificationPermission(current)
            if let userId {
                NotificationService.setPushDisabled(false, for: userId)
                await NotificationService.shared.registerPushToken(userId: userId)
            }
            return notificationPermission
        case .undetermined:
            let next = await NotificationService.shared.requestPermission()
            notificationPermission = NotificationPermission(next)
            if next == .granted, let userId {
                NotificationService.setPushDisabled(false, for: userId)
                await NotificationService.shared.registerPushToken(userId: userId)
            }
            return notificationPermission
        case .denied:
            notificationPermission = .denied
            return .denied
        }
    }

    /// User flipped the toggle OFF — deactivate every push token row for
    /// this user. Matches RN's `deactivatePushTokens(user.id)` byte-for-byte.
    public func disableNotifications(userId: UUID?) async {
        notificationPermission = .denied
        if let userId {
            NotificationService.setPushDisabled(true, for: userId)
            await NotificationService.shared.deactivatePushTokens(userId: userId)
        }
    }

    // MARK: - DEBUG

    #if DEBUG
    public func debugSet(notificationPermission: NotificationPermission) {
        self.notificationPermission = notificationPermission
        self.isCheckingNotificationPermission = false
    }
    #endif
}
