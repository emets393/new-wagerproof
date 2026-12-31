import UIKit
import UserNotifications
import WagerproofServices
import WagerproofStores

/// Captures the APNs device token and notification taps. SwiftUI's `@main`
/// `App` never receives `didRegisterForRemoteNotificationsWithDeviceToken`,
/// so without this adaptor `NotificationService.cachedDeviceToken` stays nil
/// and Secret Settings shows `<none>`.
///
/// Created by `@UIApplicationDelegateAdaptor` *before* `WagerproofApp.init()`,
/// so `didFinishLaunching` must not touch stores.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Buffered until `WagerproofApp` attaches a handler. Cold-start taps can
    /// arrive in `didReceive` before the SwiftUI scene exists. Do not
    /// `UIApplication.open` the URL — Meta / GoogleSignIn claim `.onOpenURL`
    /// first, so a synthetic open would never reach `RootRouter`.
    static var pendingPushURL: URL?
    static var onPushURL: ((URL) -> Void)?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-localStoryTest") {
                _ = await Self.scheduleLocalStory()
            }
            #endif
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                await MainActor.run {
                    application.registerForRemoteNotifications()
                }
            default:
                break
            }
        }
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        NotificationService.shared.setDeviceToken(hex)
        Task {
            let client = await MainSupabase.shared.client
            guard let userId = client.auth.currentSession?.user.id else { return }
            await NotificationService.shared.registerPushToken(userId: userId)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        // Simulator always fails — expected. Device failures surface in Secret Settings.
        NotificationService.shared.recordRegistrationFailure(error.localizedDescription)
        print("[push] didFailToRegister: \(error.localizedDescription)")
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        AnalyticsService.shared.notification(notification.request.content.userInfo, opened: false)
        return [.banner, .list, .sound, .badge]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let userInfo = response.notification.request.content.userInfo
        AnalyticsService.shared.notification(userInfo, opened: true)
        let raw = (userInfo["route"] as? String) ?? "feed"
        // A story notification carries which story in its own key.
        if raw == "story", let id = (userInfo["story_id"] as? String).flatMap(UUID.init(uuidString:)) {
            deliverPushURL(DeepLinkRoute.story(id).url)
            return
        }
        guard let route = DeepLinkRoute(pushRoute: raw) else { return }
        deliverPushURL(route.url)
    }

    private func deliverPushURL(_ url: URL) {
        if let handler = Self.onPushURL {
            handler(url)
        } else {
            Self.pendingPushURL = url
        }
    }
}

#if DEBUG
extension AppDelegate {
    static func scheduleLocalStory() async -> String {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        let storyID: UUID
        let label: String
        do {
            if let latest = try await StoryReaderService.list(limit: 1).first {
                storyID = latest.id
                content.title = "Test · " + (latest.title ?? "Edge Story")
                content.body = latest.teaser ?? "Tap to open the latest article."
                label = "Latest article"
            } else if let preview = StoryWebSample.generated {
                storyID = preview.story.id
                content.title = "Test · " + preview.pushTitle
                content.body = preview.pushBody
                label = "Writer preview"
            } else {
                storyID = StoryWebSample.previewID
                content.title = "🏀 WagerProof test · Big Play"
                content.body = "All 28 agents who picked the Bucks–Thunder spread took the same side. 👀"
                label = "Sample article"
            }
        } catch {
            return "Couldn’t check for articles. Retry or open the test article below."
        }
        content.sound = .default
        content.userInfo = ["route": "story", "story_id": storyID.uuidString]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 8, repeats: false)
        let request = UNNotificationRequest(identifier: "localStoryTest", content: content, trigger: trigger)
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound, .badge]) else {
                print("StoryTest permission denied")
                return "Allow notifications in iOS Settings"
            }
            try await center.add(request)
            print("StoryTest scheduled \(label)")
            return "\(label) scheduled in 8 seconds · this iPhone only"
        } catch {
            print("StoryTest scheduling failed")
            return "Scheduling failed"
        }
    }
}
#endif
