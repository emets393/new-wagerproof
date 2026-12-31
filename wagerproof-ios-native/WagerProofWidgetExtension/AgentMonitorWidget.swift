import WidgetKit
import SwiftUI
import WagerproofModels

struct AgentMonitorEntry: TimelineEntry {
    enum Content {
        case agents([TopAgentWidgetData])
        case message(WidgetMessage)
    }

    let date: Date
    let content: Content
}

/// Reads the App Group payload the main app writes. No in-extension fallback fetch, same
/// reasoning as `TopOutliersProvider` — keeps the extension process light
/// and avoids needing an authenticated Supabase session inside the
/// extension.
struct AgentMonitorProvider: TimelineProvider {
    func placeholder(in context: Context) -> AgentMonitorEntry { sample }

    func getSnapshot(in context: Context, completion: @escaping (AgentMonitorEntry) -> Void) {
        let current = AgentMonitorEntry(date: Date(), content: readContent())
        if context.isPreview, case .message = current.content { return completion(sample) }
        completion(current)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AgentMonitorEntry>) -> Void) {
        let now = Date()
        let content = readContent()
        // An open pick stops being current at midnight Eastern.
        completion(Timeline(
            entries: WidgetTimeline.dates(from: now, changes: []).map { AgentMonitorEntry(date: $0, content: content) },
            policy: .after(WidgetTimeline.nextRead(after: now))
        ))
    }

    private var sample: AgentMonitorEntry {
        AgentMonitorEntry(date: Date(), content: .agents(WidgetSampleData.topAgents))
    }

    private func readContent() -> AgentMonitorEntry.Content {
        let access = PicksWidgetCache.access()
        if access?.isSignedIn == false { return .message(.signIn("your agents")) }
        if access?.agents == false { return .message(.locked("Agents", plan: "Pro")) }
        let agents = WidgetPayloadCache.read()?.topAgentPicks ?? []
        if !agents.isEmpty { return .agents(agents) }
        // Empty can mean no active agents or a sync that has not finished, and
        // the payload cannot tell them apart. This is true either way.
        return .message(WidgetMessage(title: "No agents to show", detail: "Open WagerProof to load your active agents or create one."))
    }
}

struct AgentMonitorWidget: Widget {
    /// Never rename: widgets already on Home Screens are tied to this string.
    let kind = "AgentMonitorWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AgentMonitorProvider()) { entry in
            AgentMonitorEntryView(entry: entry)
                .widgetURL(URL(string: "wagerproof://agents?wp_source=widget"))
                .containerBackground(for: .widget) { WidgetPalette.background }
        }
        .configurationDisplayName("Agents")
        .description("Your agents' record, units and latest pick.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct AgentMonitorEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AgentMonitorEntry

    var body: some View {
        switch entry.content {
        case .agents(let agents): AgentsWidgetCard(agents: agents, date: entry.date, size: WidgetCardSize(family))
        case .message(let message): WidgetMessageCard(title: "Agents", message: message)
        }
    }
}

#Preview("Small", as: .systemSmall) { AgentMonitorWidget() } timeline: {
    AgentMonitorEntry(date: .now, content: .agents(WidgetSampleData.topAgents))
    AgentMonitorEntry(date: .now, content: .message(.signIn("your agents")))
}

#Preview("Medium", as: .systemMedium) { AgentMonitorWidget() } timeline: {
    AgentMonitorEntry(date: .now, content: .agents(WidgetSampleData.topAgents))
}

#Preview("Large", as: .systemLarge) { AgentMonitorWidget() } timeline: {
    AgentMonitorEntry(date: .now, content: .agents(WidgetSampleData.topAgents))
}
