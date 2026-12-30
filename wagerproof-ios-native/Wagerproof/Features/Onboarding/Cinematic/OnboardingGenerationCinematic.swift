// The preview uses the draft appearance throughout the real create request
// and the timeline that introduces the example tickets.

import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

struct OnboardingGenerationCinematic: View {
    /// Created by OnboardingView on entry to `.generation`. Optional only
    /// for a direct preview, which can render the formation on its own.
    let model: OnboardingGenesisModel?
    var accent: Color = .appPrimary

    @Environment(OnboardingStore.self) private var store

    private var spriteIndex: Int {
        store.agentDraft.spriteIndex ?? AgentSpriteIndex.forSeed(store.agentDraft.name)
    }

    private var appearance: Color {
        AgentColorPalette.primary(for: store.agentDraft.avatarColor)
    }

    private var agentName: String {
        let name = store.agentDraft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Your agent" : name
    }

    var body: some View {
        GeometryReader { geometry in
            preview(compact: geometry.size.height < 720)
        }
        // Crossfade into the reveal on the same background.
        .opacity(model?.isFinale == true ? 0 : 1)
        .animation(.easeOut(duration: 0.45), value: model?.isFinale ?? false)
        .sensoryFeedback(.impact(weight: .light), trigger: model?.hapticTick ?? 0)
    }

    private var pose: AgentAction {
        // The face takes form on its own clock. Only the request's actual
        // outcome can trigger the completion expression.
        guard model?.progressFraction == 1 else { return .building }
        return model?.creationFailed == true ? .failed : .happy
    }

    private var heading: String {
        if model?.creationFailed == true { return "Setup unavailable" }
        if model?.createdAgent != nil { return "Preparing your preview" }
        return "Building \(agentName)"
    }

    private func preview(compact: Bool) -> some View {
        VStack(spacing: 0) {
            AgentMascot(index: spriteIndex, color: appearance, size: compact ? 134 : 168,
                        mode: .featured, identity: agentName, activity: pose)
                .pageAgent()
            Text(heading)
                .font(.system(size: 30, weight: .bold)).tracking(-0.6)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, compact ? 46 : 56)
                .accessibilityAddTraits(.isHeader)
            Text(model?.creationFailed == true
                 ? "You can still see a sample of how picks look."
                 : store.agentDraft.preferredSports.map { $0.rawValue.uppercased() }.joined(separator: "  ·  "))
                .font(.body)
                .foregroundStyle(.white.opacity(0.68))
                .multilineTextAlignment(.center)
                .padding(.top, 10)
            GenerationLoadingBar(fraction: model?.progressFraction ?? 0, accent: .white)
                .frame(width: 182)
                .padding(.top, 28)
                .accessibilityLabel("Setup")
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
