import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// Reuses the setup pages from onboarding with an independent draft.
/// A copied build starts on its selected style, with Sports one step back.
struct AgentBuilderView: View {
    private enum Step: Int, CaseIterable {
        case sports, archetype, mindset, betStyle, dataTrust, sportRules, insights, identity
    }

    let initialDraft: AgentCreationStore.Draft?
    let copySourceAgent: Agent?
    let onCreated: (Agent) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var creation: AgentCreationStore
    @State private var builderState = OnboardingStore()
    @State private var dock = AgentSetupDock()
    @State private var step: Step
    @State private var isCopySelected: Bool
    @State private var slideEdge: Edge = .trailing
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    init(
        initialDraft: AgentCreationStore.Draft? = nil,
        copySourceAgent: Agent? = nil,
        startAtStartingPoint: Bool = false,
        onCreated: @escaping (Agent) -> Void = { _ in }
    ) {
        self.initialDraft = initialDraft
        self.copySourceAgent = copySourceAgent
        self.onCreated = onCreated
        let store = AgentCreationStore()
        if let initialDraft { store.draft = initialDraft }
        if store.draft.spriteIndex == nil {
            store.draft.spriteIndex = Int.random(in: 0...7)
            #if DEBUG
            if ScreenshotHarness.isActive { store.draft.spriteIndex = 2 }
            #endif
        }
        _creation = State(initialValue: store)
        _step = State(initialValue: startAtStartingPoint ? .archetype : .sports)
        _isCopySelected = State(initialValue: copySourceAgent != nil && initialDraft != nil)
    }

    private var canContinue: Bool {
        guard !isSubmitting else { return false }
        switch step {
        case .sports: return !creation.draft.preferredSports.isEmpty
        case .archetype: return builderState.hasChosenArchetype
        case .identity:
            let name = creation.draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return !name.isEmpty && name.count <= 50
        default: return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                page
                    .environment(\.agentPageID, step.rawValue)
                    .environment(\.agentSetupDock, dock)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .move(edge: slideEdge),
                        removal: .move(edge: slideEdge == .trailing ? .leading : .trailing)
                    ))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? .linear(duration: 0.15) : .appCarousel, value: step)
            .agentStage(page: step.rawValue)
            .disabled(isSubmitting)
            ContinueCTAButton(
                label: step == .identity ? "Create my agent" : "Continue",
                isEnabled: canContinue,
                isLoading: isSubmitting,
                tint: .primary,
                foreground: .appSurface,
                action: advance
            )
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .frame(maxWidth: 580)
        }
        .background(AgentSetupBackground(tint: AgentColorPalette.primary(for: creation.draft.avatarColor)))
        .environment(builderState)
        .environment(\.solidContinueButton, true)
        .toolbar(.hidden, for: .navigationBar, .tabBar)
        .modifier(AgentNamePreparation(creation: creation, enabled: step == .insights || step == .identity))
        .interactiveDismissDisabled(isSubmitting)
        .sensoryFeedback(.impact(weight: .light), trigger: step)
        .onAppear {
            AnalyticsService.shared.track("Agent Builder Started", properties: ["source": "agents"])
            if initialDraft != nil { builderState.setArchetypeChosen() }
        }
        .task {
            #if DEBUG
            if ScreenshotHarness.isActive {
                creation.seedBuilderPreview()
                return
            }
            #endif
            await creation.loadArchetypesIfNeeded()
        }
        .alert("Couldn’t create agent", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        ZStack {
            SetupProgress(dock: dock, step: step.rawValue, count: Step.allCases.count)
            HStack {
                Button(action: back) {
                    Image(systemName: "chevron.backward")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Back")
                Spacer()
            }
            .buttonStyle(.plain)
            .font(.body.weight(.medium))
        }
        .frame(maxWidth: 580)
        .padding(.horizontal, 10)
        // Room for the docked face above the progress bar.
        .padding(.bottom, 9)
        .disabled(isSubmitting)
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .sports: OnboardingBuilderSportsPage(creation: creation)
        case .archetype:
            OnboardingBuilderArchetypePage(
                creation: creation,
                copySourceAgent: copySourceAgent,
                copiedDraft: initialDraft,
                copySelection: $isCopySelected
            )
        case .mindset: OnboardingBuilderMindsetPage(creation: creation)
        case .betStyle: OnboardingBuilderBetStylePage(creation: creation)
        case .dataTrust: OnboardingBuilderDataTrustPage(creation: creation)
        case .sportRules: OnboardingBuilderSportRulesPage(creation: creation)
        case .insights: OnboardingBuilderInsightsPage(creation: creation)
        case .identity: OnboardingBuilderIdentityPage(creation: creation)
        }
    }

    private func advance() {
        guard canContinue else { return }
        if step == .identity {
            #if DEBUG
            if ScreenshotHarness.isActive {
                dismiss()
                return
            }
            #endif
            isSubmitting = true
            Task {
                defer { isSubmitting = false }
                if let agent = await creation.submit(autoModeForcedOff: false) {
                    onCreated(agent)
                } else if case .failed(let reason) = creation.submitState {
                    errorMessage = reason
                } else {
                    errorMessage = "Please try again."
                }
            }
        } else {
            slideEdge = .trailing
            step = Step.allCases[step.rawValue + 1]
        }
    }

    private func back() {
        guard !isSubmitting else { return }
        guard step != .sports else { dismiss(); return }
        slideEdge = .leading
        step = Step.allCases[step.rawValue - 1]
    }
}

/// Moves to the header's lower edge as the page's face docks above it. Reading
/// the scroll here keeps the rest of the builder out of each frame.
private struct SetupProgress: View {
    let dock: AgentSetupDock
    let step: Int
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let docked = dock.progress[step] ?? 0
        ProgressView(value: Double(step + 1) / Double(count))
            .tint(.primary)
            .frame(maxWidth: 176 - 56 * docked)
            .offset(y: 26 * docked)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: step)
            .accessibilityLabel("Agent setup")
            .accessibilityValue("Step \(step + 1) of \(count)")
    }
}

/// Shared by in-app creation, copying and the agent steps of onboarding.
struct AgentSetupBackground: View {
    let tint: Color

    var body: some View {
        Color.appSurface
            .overlay {
                RadialGradient(
                    colors: [tint.opacity(0.055), .clear],
                    center: UnitPoint(x: 0.5, y: 0.24),
                    startRadius: 0, endRadius: 340
                )
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}
