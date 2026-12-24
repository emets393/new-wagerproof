import SwiftUI
import WagerproofDesign
import WagerproofStores

/// Settings switch for grouped win alerts. Hidden until the server offers them.
struct AgentWinAlertsRow: View {
    let userId: UUID?
    /// Whether iOS currently allows this app to notify.
    let notificationsAllowed: Bool
    let onPermissionDenied: () -> Void
    /// Turning alerts on may have just granted notification permission.
    let onSaved: () -> Void
    @State private var store = AgentWinAlertStore()
    @State private var saveFailed = false

    var body: some View {
        VStack(spacing: 0) {
            // Keeps the loading task alive while the row is hidden.
            Color.clear.frame(height: 0)
            if let isEnabled = store.isEnabled {
                HStack(spacing: Spacing.lg) {
                    Image(systemName: "trophy")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(Color.appTextSecondary)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    Toggle(isOn: Binding(get: { isEnabled }, set: change)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Win Alerts")
                                .font(.system(size: 17, weight: .regular))
                                .foregroundStyle(Color.appTextPrimary)
                            Text(subtitle(isEnabled))
                                .font(AppFont.caption)
                                .foregroundStyle(Color.appTextMuted)
                        }
                    }
                    .tint(Color.appPrimary)
                    .disabled(store.isSaving)
                    .accessibilityIdentifier("settings.winAlerts")
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, 14)
                Rectangle()
                    .fill(Color.appBorder)
                    .frame(height: 0.5)
                    .padding(.leading, Spacing.lg + 26 + Spacing.lg)
            }
        }
        .task(id: userId) { await store.load(userId: userId) }
        .alert("Couldn’t save", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check your connection and try again.")
        }
    }

    private func subtitle(_ isEnabled: Bool) -> String {
        if isEnabled && !notificationsAllowed { return "On, but notifications are off for this device" }
        return isEnabled ? "On. Wins are grouped, and never sent overnight" : "One grouped alert when your agents win"
    }

    private func change(_ enabled: Bool) {
        Task {
            switch await store.setEnabled(enabled) {
            case .saved: onSaved()
            case .permissionDenied: onPermissionDenied()
            case .failed: saveFailed = true
            }
        }
    }
}
