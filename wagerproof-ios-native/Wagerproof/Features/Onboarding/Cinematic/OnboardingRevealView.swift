// The actual agent or an unsaved preview, with separate locked sample picks.

import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

struct OnboardingRevealView: View {
    let model: OnboardingGenesisModel?
    var accent: Color = .appPrimary

    @Environment(OnboardingStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var elementsOpacity: Double = 0
    @State private var revealComplete = false
    @State private var celebrate = false
    @State private var shownTickets = 0

    // MARK: Display values (real agent → draft fallback)

    private var displayAgent: Agent {
        if let created = model?.createdAgent { return created }
        // Draft fallback — display-only shape for the row card when creation
        // failed or the harness landed here directly.
        let draft = store.agentDraft
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Agent(
            id: "onboarding-draft",
            userId: "onboarding-draft",
            name: name.isEmpty ? "Your Agent" : name,
            avatarEmoji: draft.avatarEmoji,
            avatarColor: draft.avatarColor,
            preferredSports: draft.preferredSports.compactMap { AgentSport(rawValue: $0.rawValue) },
            archetype: draft.archetype.flatMap { AgentArchetype(rawValue: $0) },
            personalityParams: draft.personalityParams,
            customInsights: draft.customInsights,
            createdAt: "",
            updatedAt: "",
            autoGenerate: draft.autoGenerate,
            spriteIndexOverride: draft.spriteIndex
        )
    }

    private var agentName: String { displayAgent.name }

    private var tickets: [AgentPick] {
        if let picks = model?.teaserPicks, !picks.isEmpty { return picks }
        return OnboardingGenesisModel.fixturePicks(sports: [])
    }

    private var heading: String {
        if model?.creationFailed == true { return "Meet \(agentName)" }
        if model?.createdAgent != nil { return "\(agentName) is ready" }
        return "Meet \(agentName)"
    }

    private var nextStep: String {
        if model?.creationFailed == true {
            return "We couldn’t save your agent. You can try again in Agents."
        }
        if model?.createdAgent == nil {
            return "Once your agent appears in Agents, swipe to request picks."
        }
        return "Open your agent in Agents and swipe to request picks."
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    AgentMascot(
                        index: displayAgent.spriteIndex,
                        color: AgentColorPalette.primary(for: displayAgent.avatarColor),
                        size: 116, mode: .featured, identity: agentName,
                        activity: model?.creationFailed == true ? .failed : (celebrate ? .done : .idle)
                    )
                    .pageAgent()
                    .modifier(AgentReaction(playing: $celebrate))
                    .frame(height: 170)
                    Text(heading)
                        .font(.system(size: 30, weight: .bold)).tracking(-0.6)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text(displayAgent.preferredSports.map { $0.rawValue.uppercased() }.joined(separator: "  ·  "))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.appTextSecondary)
                        .padding(.top, 6)
                    Text(nextStep)
                        .font(.body)
                        .foregroundStyle(Color.white.opacity(0.72))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 14)

                    Text("Sample picks")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 26)
                        .padding(.bottom, 12)
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: 14) {
                        ForEach(Array(tickets.enumerated()), id: \.element.id) { index, pick in
                            AgentPickTicket(pick: pick, accent: accent, teaserBlur: true)
                                .opacity(shownTickets > index ? 1 : 0)
                                .offset(y: shownTickets > index ? 0 : 22)
                                .accessibilityHidden(shownTickets <= index)
                        }
                    }
                }
                .frame(maxWidth: 540)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .sensoryFeedback(.success, trigger: revealComplete && model?.creationFailed != true)
            ContinueCTAButton(
                label: "See everything",
                trailingGlyph: "→",
                tint: .white,
                foreground: .black,
                surfaceOpacity: 0.92
            ) { finish() }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .opacity(elementsOpacity)
        .task(id: reduceMotion) { await runRevealTimeline() }
    }

    // MARK: - Timeline

    private func runRevealTimeline() async {
        if reduceMotion || revealComplete {
            elementsOpacity = 1
            revealComplete = true
            shownTickets = tickets.count
            return
        }

        withAnimation(.easeInOut(duration: 0.65)) { elementsOpacity = 1 }
        try? await Task.sleep(for: .milliseconds(700))
        guard !Task.isCancelled else { return }
        revealComplete = true
        celebrate = model?.creationFailed != true
        for i in 1...max(1, tickets.count) {
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            withAnimation(.appBouncy) { shownTickets = i }
        }
    }

    private func finish() {
        #if DEBUG
        // A preview must not arm a Live Activity for a sample ticket.
        if ProcessInfo.processInfo.arguments.contains("-uiScreenshotMode") {
            store.advance()
            return
        }
        #endif
        // Arm the 3-hour hold on exactly the tickets rendered above — this is
        // the only place that knows the real count and the real agent name, and
        // the paywall's pill plus the Lock Screen Live Activity both read it.
        // See .claude/docs/19_picks_expiry_hold.md
        PicksExpiryService.shared.arm(pickCount: tickets.count, agentName: agentName)

        // Tracking comes after the agent is created. The following summary
        // still completes onboarding on the fist bump.
        store.advance()
    }
}
