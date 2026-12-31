import SwiftUI
import WagerproofModels
import WidgetKit

struct PicksFeedEntry: TimelineEntry {
    enum Content {
        case picks([PicksWidgetItem], updatedAt: Date?)
        case message(WidgetMessage)
    }

    let date: Date
    let content: Content
}

/// Reads the feed the app last built. Nothing is fetched here, so a pick can
/// only appear if it was on the user's own Home feed.
struct PicksFeedProvider: TimelineProvider {
    func placeholder(in context: Context) -> PicksFeedEntry { sample }

    func getSnapshot(in context: Context, completion: @escaping (PicksFeedEntry) -> Void) {
        let current = entry(at: Date(), snapshot: PicksWidgetCache.picks(), access: PicksWidgetCache.access())
        // The widget picker shows the user's own picks when there are any.
        if context.isPreview, case .message = current.content { return completion(sample) }
        completion(current)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PicksFeedEntry>) -> Void) {
        let now = Date()
        let snapshot = PicksWidgetCache.picks()
        let access = PicksWidgetCache.access()
        // One entry per start time, so a game leaves the widget as it begins.
        let dates = WidgetTimeline.dates(from: now, changes: snapshot?.items.compactMap(\.startsAt) ?? [])
        completion(Timeline(
            entries: dates.map { entry(at: $0, snapshot: snapshot, access: access) },
            policy: .after(WidgetTimeline.nextRead(after: now))
        ))
    }

    private var sample: PicksFeedEntry {
        PicksFeedEntry(date: Date(), content: .picks(WidgetSampleData.picks, updatedAt: nil))
    }

    private func entry(at date: Date, snapshot: PicksWidgetSnapshot?, access: WidgetAccess?) -> PicksFeedEntry {
        PicksFeedEntry(date: date, content: content(at: date, snapshot: snapshot, access: access))
    }

    private func content(at date: Date, snapshot: PicksWidgetSnapshot?, access: WidgetAccess?) -> PicksFeedEntry.Content {
        if access?.isSignedIn == false { return .message(.signIn("your picks")) }
        let upcoming = snapshot?.upcoming(at: date) ?? []
        if !upcoming.isEmpty { return .picks(upcoming, updatedAt: snapshot?.updatedAt) }
        // The feed already leaves out what the plan does not include, so the
        // plan only matters once there is nothing to show.
        if access?.picks == false { return .message(.locked("Model picks", plan: "Premium")) }
        guard let snapshot else { return .message(.notLoaded("your picks")) }
        return .message(snapshot.items.isEmpty
            ? WidgetMessage(title: "No picks right now", detail: "New picks show up as games are posted.")
            : WidgetMessage(title: "Those games have started", detail: "Open WagerProof for the next picks."))
    }
}

struct PicksFeedWidget: Widget {
    let kind = PicksWidgetCache.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PicksFeedProvider()) { entry in
            PicksFeedEntryView(entry: entry)
                .containerBackground(for: .widget) { WidgetPalette.background }
        }
        .configurationDisplayName("Picks")
        .description("Your top picks from the Picks feed, before the games start.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct PicksFeedEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PicksFeedEntry

    var body: some View {
        switch entry.content {
        case .picks(let items, let updatedAt):
            PicksWidgetCard(items: items, updatedAt: updatedAt, date: entry.date, size: WidgetCardSize(family))
                // A small widget is one tap target. On larger ones this covers
                // the space around the rows, which have links of their own.
                .widgetURL(family == .systemSmall ? items.first?.destination : URL(string: "wagerproof://feed?wp_source=widget"))
        case .message(let message):
            WidgetMessageCard(title: "Picks", message: message)
                .widgetURL(URL(string: "wagerproof://feed?wp_source=widget"))
        }
    }
}

extension WidgetCardSize {
    init(_ family: WidgetFamily) {
        switch family {
        case .systemSmall: self = .small
        case .systemLarge: self = .large
        default: self = .medium
        }
    }
}

/// Timelines for widgets that only re-read a cache the app writes.
enum WidgetTimeline {
    /// Now, every moment in the next day when something should leave the widget,
    /// and both midnights: Eastern ("Today") and local ("Updated 9:41 AM").
    static func dates(from now: Date, changes: [Date]) -> [Date] {
        let end = now.addingTimeInterval(86_400)
        let localMidnight = Calendar.current.dateInterval(of: .day, for: now)?.end
        let later = Set(changes + [WidgetClock.nextEasternMidnight(after: now)] + [localMidnight].compactMap { $0 })
            .filter { $0 > now && $0 <= end }
            .sorted()
        // Slates share start times, so this is far more than a real day needs.
        return [now] + later.prefix(40)
    }

    /// The app reloads the widgets when it writes new data. This is only the
    /// fallback, so it stays well inside the daily refresh budget.
    static func nextRead(after now: Date) -> Date { now.addingTimeInterval(6 * 3600) }
}

#Preview("Small", as: .systemSmall) { PicksFeedWidget() } timeline: {
    PicksFeedEntry(date: .now, content: .picks(WidgetSampleData.picks, updatedAt: .now))
    PicksFeedEntry(date: .now, content: .message(.notLoaded("your picks")))
}

#Preview("Medium", as: .systemMedium) { PicksFeedWidget() } timeline: {
    PicksFeedEntry(date: .now, content: .picks(WidgetSampleData.picks, updatedAt: .now))
    PicksFeedEntry(date: .now, content: .message(.locked("Model picks", plan: "Premium")))
}

#Preview("Large", as: .systemLarge) { PicksFeedWidget() } timeline: {
    PicksFeedEntry(date: .now, content: .picks(WidgetSampleData.picks, updatedAt: .now))
}
