import CryptoKit
import Foundation
import Mixpanel

/// Mixpanel fan-out + Apple-native event sinks. Mirrors the RN
/// `services/analytics.ts` surface so event names stay 1:1 across platforms.
public final class AnalyticsService: @unchecked Sendable {
    public static let shared = AnalyticsService()

    /// Same project token as the RN app (`wagerproof-mobile/services/analytics.ts`)
    /// and web (`index.html`), so all three platforms land in one Mixpanel
    /// project. Not a secret — Mixpanel project tokens are write-only and ship
    /// inside every client bundle by design.
    public static let mixpanelToken = "1346df53bbd034722047aa8a96d5321e"

    // Mixpanel queues super property registration in the same order as events.
    public static func selectionKey(_ id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    public func setTier(_ tier: String) {
        guard initialized else { return }
        Mixpanel.mainInstance().registerSuperProperties(["subscription_tier": tier])
    }

    @MainActor private var pendingPush: (id: String, route: String, expires: Date)?

    @MainActor public func notification(_ info: [AnyHashable: Any], opened: Bool) {
        guard let id = info["wp_message_id"] as? String, UUID(uuidString: id) != nil else { return }
        let destination = info["route"] as? String ?? "feed"
        let route = ["agents", "outliers", "story", "feed"].contains(destination) ? destination : "other"
        let type = info["type"] as? String ?? ""
        let kind = ["agent_wins", "auto_pick_ready", "admin_broadcast"].contains(type) ? type : "other"
        track(opened ? "Notification Opened" : "Notification Received", properties: [
            "message_id": id, "notification_type": kind, "destination": route,
        ])
        if opened { pendingPush = (id, route, Date().addingTimeInterval(60)) }
    }

    @MainActor public func reached(_ destination: String) {
        guard let push = pendingPush, push.route == destination else { return }
        pendingPush = nil
        if push.expires > Date() {
            track("Notification Destination Viewed", properties: ["message_id": push.id, "destination": destination])
        }
    }

    private var initialized = false

    private init() {}

    /// Call once from `WagerproofApp.init`. Until this runs, every method below
    /// early-returns, so a missing bootstrap silently discards the entire funnel.
    public func bootstrap(token: String) {
        guard !initialized else { return }
        Mixpanel.initialize(token: token, trackAutomaticEvents: false)
        initialized = true
    }

    public func track(_ event: String, properties: [String: any MixpanelType] = [:]) {
        guard initialized else { return }
        var fields = properties
        fields["platform"] = "ios"
        fields["event_source"] = "client"
        fields["app_version"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        fields["build"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        #if DEBUG
        fields["environment"] = "development"
        #else
        fields["environment"] = "production"
        #endif
        Mixpanel.mainInstance().track(event: event, properties: fields)
    }

    public func identify(userId: String) {
        guard initialized else { return }
        Mixpanel.mainInstance().identify(distinctId: userId)
    }

    @MainActor public func reset() {
        pendingPush = nil
        guard initialized else { return }
        Mixpanel.mainInstance().reset()
    }
}
