import WidgetKit
import SwiftUI

/// Three Home Screen widgets, one per thing people open the app for: the Picks
/// feed, their agents, and outliers. The order here is the order in the iOS
/// widget picker. Kinds never change, so widgets already placed keep working.
///
/// Plus one Live Activity (`PicksExpiryLiveActivity`) — not gallery-visible;
/// the app starts it on demand when a user leaves the paywall.
@main
struct WagerProofWidgetBundle: WidgetBundle {
    var body: some Widget {
        PicksFeedWidget()
        AgentMonitorWidget()
        TopOutliersWidget()
        PicksExpiryLiveActivity()
    }
}
