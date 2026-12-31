import AppIntents
import WidgetKit
import SwiftUI
import WagerproofModels

struct TopOutliersEntry: TimelineEntry {
    enum Content {
        case rows([OutliersWidgetItem], updatedAt: Date?)
        case message(WidgetMessage)
    }

    let date: Date
    let marketTitle: String
    let content: Content
}

/// Reads the App Group payload the main app writes. Deliberately does NOT run
/// the trends fetch pipeline itself as a cold-start fallback — that pipeline
/// runs several parallel Supabase queries per sport, which risks exceeding the
/// extension process's CPU/memory/time budget.
struct TopOutliersProvider: AppIntentTimelineProvider {
    typealias Intent = OutliersWidgetConfigurationIntent

    func placeholder(in context: Context) -> TopOutliersEntry { sample }

    func snapshot(for configuration: Intent, in context: Context) async -> TopOutliersEntry {
        let current = entry(at: Date(), configuration: configuration, markets: readMarkets(), access: PicksWidgetCache.access())
        if context.isPreview, case .message = current.content { return sample }
        return current
    }

    func timeline(for configuration: Intent, in context: Context) async -> Timeline<TopOutliersEntry> {
        let now = Date()
        let markets = readMarkets()
        let access = PicksWidgetCache.access()
        let dates = WidgetTimeline.dates(from: now, changes: markets?.flatMap(\.items).compactMap(\.expiresAt) ?? [])
        return Timeline(
            entries: dates.map { entry(at: $0, configuration: configuration, markets: markets, access: access) },
            policy: .after(WidgetTimeline.nextRead(after: now))
        )
    }

    private var sample: TopOutliersEntry {
        let market = WidgetSampleData.outlierMarkets[0]
        return TopOutliersEntry(date: Date(), marketTitle: market.title, content: .rows(market.items, updatedAt: nil))
    }

    /// Nil until the app has synced once.
    private func readMarkets() -> [OutliersWidgetMarketData]? {
        guard let payload = WidgetPayloadCache.read(), !payload.lastUpdated.isEmpty else { return nil }
        return payload.outlierMarkets
    }

    private func entry(
        at date: Date, configuration: Intent, markets: [OutliersWidgetMarketData]?, access: WidgetAccess?
    ) -> TopOutliersEntry {
        let chosen = configuration.market
        func message(_ message: WidgetMessage) -> TopOutliersEntry {
            TopOutliersEntry(date: date, marketTitle: chosen?.title ?? "Outliers", content: .message(message))
        }
        if access?.isSignedIn == false { return message(.signIn("outliers")) }
        if access?.outliers == false { return message(.locked("Outliers", plan: "Premium Plus")) }
        guard let markets else { return message(.notLoaded("outliers")) }

        // A chosen market with nothing left says so. Showing another market in
        // its place would mislabel what the user asked to follow.
        let market = chosen.map { chosen in markets.first { $0.id == chosen.id } }
            ?? markets.first { !$0.upcoming(at: date).isEmpty }
        if let market {
            let rows = market.upcoming(at: date)
            if !rows.isEmpty {
                return TopOutliersEntry(date: date, marketTitle: market.title, content: .rows(rows, updatedAt: market.updatedAt))
            }
        }
        return message(WidgetMessage(
            title: "Nothing standing out",
            detail: chosen == nil ? "New outliers show up as games are posted." : "Check back later, or edit the widget to follow another market."
        ))
    }
}

struct TopOutliersWidget: Widget {
    /// Never rename: widgets already on Home Screens are tied to this string.
    let kind = "TopOutliersWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: OutliersWidgetConfigurationIntent.self,
            provider: TopOutliersProvider()
        ) { entry in
            TopOutliersEntryView(entry: entry)
                .widgetURL(URL(string: "wagerproof://outliers?wp_source=widget"))
                .containerBackground(for: .widget) { WidgetPalette.background }
        }
        .configurationDisplayName("Outliers")
        .description("The strongest trends today, or in one market you choose.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct TopOutliersEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TopOutliersEntry

    var body: some View {
        switch entry.content {
        case .rows(let items, let updatedAt):
            OutliersWidgetCard(
                marketTitle: entry.marketTitle, items: items, updatedAt: updatedAt, date: entry.date, size: WidgetCardSize(family)
            )
        case .message(let message):
            WidgetMessageCard(title: entry.marketTitle, message: message)
        }
    }
}

#Preview("Small", as: .systemSmall) { TopOutliersWidget() } timeline: {
    TopOutliersEntry(date: .now, marketTitle: "Total", content: .rows(WidgetSampleData.outlierMarkets[0].items, updatedAt: .now))
}

#Preview("Medium", as: .systemMedium) { TopOutliersWidget() } timeline: {
    TopOutliersEntry(date: .now, marketTitle: "Total", content: .rows(WidgetSampleData.outlierMarkets[0].items, updatedAt: .now))
    TopOutliersEntry(date: .now, marketTitle: "Outliers", content: .message(.locked("Outliers", plan: "Premium Plus")))
}

#Preview("Large", as: .systemLarge) { TopOutliersWidget() } timeline: {
    TopOutliersEntry(date: .now, marketTitle: "Total", content: .rows(WidgetSampleData.outlierMarkets[0].items, updatedAt: .now))
}
