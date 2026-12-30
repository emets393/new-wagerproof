import SwiftUI
import WagerproofModels
import WagerproofStores

/// A name request only uses structured choices. Changes to the name, color or
/// free-text rules cannot leak into the prompt.
private struct NameRequest: Equatable {
    let sports: [AgentSport]
    let style: AgentArchetype?
    let risk: Int

    init(_ draft: AgentCreationStore.Draft) {
        sports = draft.preferredSports
        style = draft.archetype
        risk = draft.personalityParams.riskTolerance
    }

    var local: [String] {
        let sport: [String]
        switch sports.first {
        case .nfl, .cfb: sport = ["Blitz", "Pocket", "Huddle"]
        case .nba, .ncaab: sport = ["Baseline", "Rim", "Pivot"]
        case .mlb: sport = ["Dugout", "Bullpen", "Slider"]
        case nil: sport = ["Scout", "Replay", "Tempo"]
        }
        let callSign: String
        switch style {
        case .contrarian: callSign = "Maverick"
        case .chalkGrinder: callSign = "Anchor"
        case .plusMoneyHunter: callSign = "Hawk"
        case .modelTruther: callSign = "Vector"
        case .polymarketProphet: callSign = "Echo"
        case .momentumRider: callSign = "Dash"
        case .weatherWatcher: callSign = "Storm"
        case .theAnalyst: callSign = "Cipher"
        case nil: callSign = risk < 3 ? "Sage" : risk > 3 ? "Rocket" : "Compass"
        }
        return ["\(sport[0]) \(callSign)", "\(sport[1]) Fox", "\(sport[2]) Scout",
                "Coach \(callSign)", "Atlas", "Night Owl", "Radar", "Box Score"]
    }

    func generate() async -> [String] {
        let leagues = sports.map(\.label).joined(separator: ", ")
        let text = await AgentVoice.complete("""
            Invent three distinct, playful nicknames for an imaginary sports mascot.
            Leagues: \(leagues). Style: \(style?.displayName ?? "custom"). Boldness: \(risk) out of 5.
            Use one or two words per nickname. Avoid real people, teams, betting claims and advice.
            Return only three names, one per line, no punctuation or numbering.
            """, tokenLimit: 50)
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let name = line.trimmingCharacters(in: .whitespaces)
            guard (3...22).contains(name.count), name.split(separator: " ").count <= 2,
                  name.allSatisfy({ $0.isLetter || $0 == " " }) else { return nil }
            return name
        }
    }
}

private extension EnvironmentValues {
    @Entry var suggestedAgentNames: [String] = []
}

/// Keep the task on the wizard so it survives the transition from rules to
/// identity. A fast tap through the rules still gets immediate local ideas.
struct AgentNamePreparation: ViewModifier {
    let creation: AgentCreationStore
    let enabled: Bool
    @State private var prepared: NameRequest?
    @State private var names: [String] = []

    func body(content: Content) -> some View {
        let request = enabled && creation.draft.name.isEmpty ? NameRequest(creation.draft) : nil
        content
            .environment(\.suggestedAgentNames, prepared == request ? names : [])
            .task(id: request) {
                guard let request, request != prepared else { return }
                let result = await request.generate()
                guard !Task.isCancelled else { return }
                names = result
                prepared = request
            }
    }
}

struct AgentNameSuggestions: View {
    let creation: AgentCreationStore
    @Environment(AgentsStore.self) private var roster: AgentsStore?
    @Environment(\.suggestedAgentNames) private var suggestions
    @State private var initial: [String]?

    private var choices: [String] {
        let existing = creation.existingAgentNames + (roster?.agents.map(\.agent.name) ?? [])
        var used = Set(existing.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        // Append late results without moving a suggestion under the user's finger.
        let local = NameRequest(creation.draft).local.filter { !used.contains($0.lowercased()) }
        let candidates = (initial ?? suggestions) + Array(local.prefix(3)) + suggestions
        return Array(candidates.filter { used.insert($0.lowercased()).inserted }.prefix(6))
    }

    var body: some View {
        if creation.draft.name.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(choices.enumerated()), id: \.element) { index, name in
                        Button {
                            guard creation.draft.name.isEmpty else { return }
                            creation.draft.name = name
                        } label: {
                            Text(name)
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 13).padding(.vertical, 8)
                                .background(.primary.opacity(0.08), in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .modifier(SuggestionEntrance(index: index))
                        .accessibilityLabel("Use name \(name)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onAppear { initial = suggestions }
        }
    }
}

/// Late suggestions animate independently without replaying the local names.
private struct SuggestionEntrance: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    func body(content: Content) -> some View {
        content
            .offset(y: arrived || reduceMotion ? 0 : 7)
            .scaleEffect(arrived || reduceMotion ? 1 : 0.92)
            .opacity(arrived || reduceMotion ? 1 : 0)
            .onAppear {
                guard !arrived else { return }
                withAnimation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.22)
                    .delay(Double(index % 3) * 0.06)) {
                    arrived = true
                }
            }
    }
}
