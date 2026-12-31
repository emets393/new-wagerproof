import Foundation
import Observation
import WagerproofServices

/// Backs the win alert switch in Settings. The server preserves explicit choices across device registrations.
@Observable @MainActor
public final class AgentWinAlertStore {
    public enum ChangeResult: Equatable, Sendable { case saved, permissionDenied, failed }

    /// Nil hides the setting: still loading, signed out, or not live on the server.
    public private(set) var isEnabled: Bool?
    public private(set) var isSaving = false

    @ObservationIgnored private let service: any AgentWinAlertServing
    @ObservationIgnored private let prepareDevice: @MainActor (UUID) async -> Bool
    @ObservationIgnored private var userId: UUID?

    public init(
        service: any AgentWinAlertServing = AgentWinAlertService(),
        prepareDevice: @escaping @MainActor (UUID) async -> Bool = AgentWinAlertStore.registerDevice
    ) {
        self.service = service
        self.prepareDevice = prepareDevice
    }

    public func load(userId: UUID?) async {
        if userId != self.userId { isEnabled = nil; isSaving = false }
        self.userId = userId
        guard let userId, !isSaving, let settings = try? await service.fetch(), self.userId == userId, !isSaving else { return }
        isEnabled = settings.available ? settings.enabled : nil
    }

    /// Asks for notification permission only when the user turns alerts on.
    public func setEnabled(_ enabled: Bool) async -> ChangeResult {
        guard let uid = userId, let previous = isEnabled, !isSaving else { return .failed }
        isSaving = true
        isEnabled = enabled
        defer { if userId == uid { isSaving = false } }
        if enabled, await !prepareDevice(uid) {
            if userId == uid { isEnabled = previous }
            return .permissionDenied
        }
        guard userId == uid else { return .failed }
        do {
            let saved = try await service.setEnabled(enabled)
            guard userId == uid else { return .failed }
            isEnabled = saved.available ? saved.enabled : nil
            AnalyticsService.shared.track("Push Preference Changed", properties: ["notification_type": "agent_wins", "enabled": enabled])
            return .saved
        } catch {
            if userId == uid { isEnabled = previous }
            return .failed
        }
    }

    /// True when iOS allows notifications and this device is registered for them.
    public static func registerDevice(userId: UUID) async -> Bool {
        var status = await NotificationService.shared.permissionStatus()
        if status == .undetermined { status = await NotificationService.shared.requestPermission() }
        guard status == .granted || status == .provisional || status == .ephemeral else { return false }
        await NotificationService.shared.registerPushToken(userId: userId)
        return true
    }
}
