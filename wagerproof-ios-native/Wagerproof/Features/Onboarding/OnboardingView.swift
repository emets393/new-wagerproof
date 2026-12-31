import SwiftUI
import WagerproofDesign
import WagerproofStores
import WagerproofServices

struct OnboardingView: View {
    @Environment(OnboardingStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The agent wizard draft — owned here (not in the carousel) so it
    /// survives the carousel → cinematic swap and the genesis model can
    /// submit it.
    @State private var creationStore = AgentCreationStore()
    /// Generation theater + real agent creation + teaser picks. Created on
    /// entry to `.generation`; survives into `.reveal`.
    @Environment(\.scenePhase) private var scenePhase
    @State private var genesis: OnboardingGenesisModel?

    private enum Phase: Equatable { case carousel, generation, reveal, privacy, summary }

    private var phase: Phase {
        switch store.currentStep {
        case .generation: .generation
        case .reveal: .reveal
        case .attPriming: .privacy
        case .timeSummary: .summary
        default: .carousel
        }
    }

    private var agentStage: Bool {
        switch store.currentStep {
        case .agentHQ, .agentValueIntro, .agentLeaderboard,
             .builderSports, .builderArchetype, .builderMindset, .builderBetStyle,
             .builderDataTrust, .builderSportRules, .builderInsights, .builderIdentity,
             .generation, .reveal:
            return true
        default:
            return false
        }
    }

    /// Agent setup uses the selected color. Survey and summary keep their
    /// original theme, including the summary's archetype accent.
    private var accentTarget: Color {
        if agentStage, store.currentStep >= .builderSports {
            return AgentColorPalette.primary(for: store.agentDraft.avatarColor)
        }
        var base = OnboardingTheme.accent(for: store.survey.bettorType)
        if store.hasChosenArchetype,
           let id = store.agentDraft.archetype,
           let hex = creationStore.archetypeRows.first(where: { $0.id == id })?.color,
           let archetypeColor = Color(hexString: hex) {
            base = archetypeColor
        }
        return base
    }

    var body: some View {
        ZStack {
            AgentSetupBackground(tint: accentTarget)
                .animation(reduceMotion ? nil : .appSlow, value: accentTarget)

            // Layer 1 — foreground content, cross-faded per phase.
            Group {
                switch phase {
                case .carousel:
                    OnboardingCarouselContainer(
                        creationStore: creationStore,
                        accent: accentTarget,
                        initialSlot: store.currentStep.carouselIndex ?? 0
                    )
                    .transition(.opacity)
                case .generation:
                    OnboardingGenerationCinematic(model: genesis, accent: accentTarget)
                        .environment(\.agentPageID, OnboardingStep.generation.rawValue)
                        .transition(.opacity)
                case .reveal:
                    OnboardingRevealView(model: genesis, accent: accentTarget)
                        .environment(\.agentPageID, OnboardingStep.reveal.rawValue)
                        .transition(.opacity)
                case .privacy:
                    privacyPage.transition(.opacity)
                case .summary:
                    OnboardingTimeSummaryView(accent: accentTarget)
                        .environment(\.agentPageID, OnboardingStep.timeSummary.rawValue)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? .linear(duration: 0.001) : .appSlow, value: phase)
        }
        .agentStage(page: store.currentStep.rawValue)
        .preferredColorScheme(.dark)
        .environment(\.solidContinueButton, true)
        // Trigger on the step (not advanceCount) so BACK navigation gets the
        // same light tick as forward.
        .sensoryFeedback(.impact(weight: .light), trigger: store.currentStep)
        .onChange(of: scenePhase) { _, phase in store.setOnboardingActive(phase == .active) }
        .onChange(of: store.agentPitchSlide) { _, _ in store.trackVisibleStep() }
        .onChange(of: store.currentStep) { _, step in
            store.trackVisibleStep()
            if step == .reveal {
                AnalyticsService.shared.track("Agent Reveal Viewed", properties: [
                    "confirmed": genesis?.createdAgent != nil, "is_teaser": true,
                ])
            }
            startGenesisIfNeeded(for: step)
        }
        .onAppear {
            store.trackOnboardingStartedIfNeeded()
            store.trackVisibleStep()
            // Harness/debug can land directly on a cinematic step.
            startGenesisIfNeeded(for: store.currentStep)
        }
        // Archetype presets load early so the builder page never opens to a
        // spinner (same pre-warm the standalone wizard does).
        .task {
            #if DEBUG
            if let mode = UserDefaults.standard.string(forKey: "uiScreenshotMode"),
               ["onboardingPage", "onboardingIntro"].contains(mode) {
                creationStore.seedBuilderPreview()
                return
            }
            #endif
            await creationStore.loadArchetypesIfNeeded()
        }
    }

    /// Setup has already run. Re-entering the builder from here could
    /// submit the draft twice, so this phase uses the one-way reveal chrome.
    private var privacyPage: some View {
        let spec = OnboardingPageSpec.spec(for: .attPriming)
        return OnboardingPageShell(
            progress: nil,
            continueTitle: spec.ctaTitle,
            isCTAEnabled: spec.isCTAEnabled(store) && !store.isTransitioning,
            isCTALoading: TrackingAuthorizationService.shared.isRequesting,
            canGoBack: false,
            useNativeChrome: false,
            ctaButtonColor: .white,
            ctaButtonForeground: .black,
            background: { Color.clear },
            content: { OnboardingATTPage() },
            onContinue: { spec.onContinue(store) }
        )
    }

    private func startGenesisIfNeeded(for step: OnboardingStep) {
        guard step == .generation || step == .reveal, genesis == nil else { return }
        let model = OnboardingGenesisModel(
            onboarding: store,
            creation: creationStore
        )
        genesis = model
        // Landing directly on .reveal (harness) skips the theater — the
        // reveal falls back to rendering the draft card.
        if step == .generation {
            model.start()
        }
    }
}

#if DEBUG
#Preview("Onboarding — terms") {
    OnboardingView()
        .environment(OnboardingStore())
}
#endif
