import Foundation
import OSLog
import WidgetKit
import WagerproofModels
import WagerproofServices

/// App-target wrapper around the two Home Screen widget sync services.
/// `WidgetCenter` reload calls intentionally live here rather than inside
/// `WagerproofServices`. Only the main app performs network fetches; the
/// lightweight widget extension reads the resulting App Group snapshot.
@MainActor
enum WidgetSyncCoordinator {
    private static let logger = Logger(
        subsystem: "com.wagerproof.mobile",
        category: "WidgetSync"
    )

    private static let ownerKey = "agentWidgetOwner"
    private static var activeUser: String?
    private static var revision = 0

    /// Invalidate prior requests before the new account starts any network
    /// work. Preserve unrelated widgets and a returning user's offline cache.
    static func bind(userId: String?) {
        revision &+= 1
        activeUser = userId?.lowercased()
        let defaults = UserDefaults.standard
        guard activeUser == nil || defaults.string(forKey: ownerKey) != activeUser else { return }
        // Revoke the old widget snapshot and access before the file write.
        // A disk error must not leave the previous viewer's picks on screen.
        PicksWidgetCache.reset(isSignedIn: activeUser != nil)
        for kind in [PicksWidgetCache.widgetKind, "TopOutliersWidget", "AgentMonitorWidget"] {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        if var payload = TopAgentsWidgetService.readPayload(), !payload.topAgentPicks.isEmpty {
            payload.topAgentPicks = []
            do {
                try TopAgentsWidgetService.writePayload(payload)
            } catch {
                logger.error("Failed to clear agent widget data: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
        defaults.set(activeUser, forKey: ownerKey)
        WidgetCenter.shared.reloadTimelines(ofKind: "AgentMonitorWidget")
    }

    /// Fetch fresh data for both widgets, merge it with the last-known-good
    /// payload, then write once. A single write is important: the two widget
    /// services share one JSON blob, so concurrent read-modify-write syncs can
    /// otherwise erase whichever result finishes first.
    static func syncAll(userId: String) async {
        guard activeUser == userId.lowercased() else { return }
        revision &+= 1
        let request = revision
        async let agentsTask = fetchAgents(userId: userId)
        async let outliersTask = fetchOutliers()
        let (agents, outliers) = await (agentsTask, outliersTask)

        guard revision == request, !Task.isCancelled else { return }
        guard agents != nil || outliers != nil else {
            logger.error("Widget sync failed before any data could be fetched")
            return
        }

        var payload = TopAgentsWidgetService.readPayload() ?? WidgetDataPayload.empty()
        if let agents { payload.topAgentPicks = agents }
        if let alerts = outliers?.alerts { payload.topOutliers = alerts }
        if let markets = outliers?.markets { payload.outlierMarkets = markets }
        payload.lastUpdated = nowISO()

        do {
            try TopAgentsWidgetService.writePayload(payload)
        } catch {
            logger.error("Failed to persist widget payload: \(error.localizedDescription, privacy: .public)")
            return
        }

        logger.info(
            "Synced widget payload: \(payload.topAgentPicks.count) agents, \(payload.outlierMarkets.count) markets"
        )

        WidgetCenter.shared.reloadTimelines(ofKind: "AgentMonitorWidget")
        WidgetCenter.shared.reloadTimelines(ofKind: "TopOutliersWidget")
    }

    private static func fetchAgents(userId: String) async -> [TopAgentWidgetData]? {
        do {
            return try await TopAgentsWidgetService.fetchTopAgents(userId: userId)
        } catch {
            logger.error("Failed to fetch agent widget data: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func fetchOutliers() async -> OutliersWidgetService.Snapshot? {
        let snapshot = await OutliersWidgetService.fetchSnapshot()
        guard snapshot.alerts != nil || snapshot.markets != nil else {
            logger.error("Failed to fetch every outlier widget source")
            return nil
        }
        return snapshot
    }

    private static func nowISO() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}
