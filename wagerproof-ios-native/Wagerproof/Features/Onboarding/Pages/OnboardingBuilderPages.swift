import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

// The same eight screens are used for onboarding, creation, and Copy build.
// Observe the value being edited so only a real change triggers a reaction.
enum AgentSetupEvent: Equatable {
    case sports([AgentSport])
    case style(String?)
    case tuning(AgentPersonalityParams, AgentCustomInsights, Int)
    case appearance(Int, String, String)
}

extension EnvironmentValues {
    // Odds can be halfway through an edit before a valid number reaches the draft.
    @Entry var agentSetupKeystrokes: Binding<Int>? = nil
}

private extension AgentPersonalityParams {
    var sliderPositions: [Int] {
        [riskTolerance, underdogLean, overUnderLean, confidenceThreshold,
         maxPicksPerDay, parlayAppetite, trustModel, trustPolymarket,
         publicThreshold ?? 3, weatherSensitivity ?? 3, trustTeamRatings ?? 3,
         weightRecentForm ?? 3, homeCourtBoost]
    }
}

struct AgentSetupPage<Content: View>: View {
    let creation: AgentCreationStore
    let title: String
    let subtitle: String
    var event: AgentSetupEvent? = nil
    var listening = false
    @ViewBuilder let content: () -> Content

    @Environment(\.onboardingPageIsActive) private var isActive
    @State private var scrolling = false
    @State private var keystrokes = 0

    var body: some View {
        GeometryReader { proxy in
            // Keep the face on screen when scrolling or using the keyboard.
            let size = event == nil
                ? min(96, max(44, proxy.size.height * 0.145))
                : min(128, max(44, proxy.size.height * 0.18))
            VStack(spacing: 0) {
                AgentAppearancePreview(
                    index: creation.draft.spriteIndex ?? 0, color: creation.draft.avatarColor,
                    listening: listening, saving: creation.submitState == .submitting,
                    size: size, event: event ?? .tuning(creation.draft.personalityParams,
                                                       creation.draft.customInsights, keystrokes),
                    scrolling: scrolling
                )
                .environment(\.rosterMotionEnabled, isActive)
                .padding(.vertical, 6)

                ScrollView {
                    VStack(spacing: 0) {
                        VStack(spacing: 8) {
                            Text(title)
                                .font(.title.bold())
                                .accessibilityAddTraits(.isHeader)
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 22)

                        content()
                            .environment(\.agentSetupControls, true)
                            .environment(\.agentSetupKeystrokes, $keystrokes)
                    }
                    .frame(maxWidth: 510)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 18)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .onScrollPhaseChange { _, phase in scrolling = phase.isScrolling }
            }
        }
    }
}

private struct AgentSetupChoice: View {
    let icon: String
    let title: String
    var detail: String? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.body.weight(.medium))
                    .foregroundStyle(selected ? Color.primary : .secondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.medium))
                    if let detail {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.primary : Color.secondary.opacity(0.45))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, detail == nil ? 16 : 12)
            .frame(maxWidth: .infinity, minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct OnboardingBuilderSportsPage: View {
    @Bindable var creation: AgentCreationStore

    var body: some View {
        AgentSetupPage(
            creation: creation,
            title: "Choose your sports",
            subtitle: "Select one or more leagues for your agent to follow.",
            event: .sports(creation.draft.preferredSports)
        ) {
            VStack(spacing: 0) {
                ForEach(AgentSport.allCases, id: \.self) { sport in
                    if sport != AgentSport.allCases.first { Divider().padding(.leading, 38) }
                    AgentSetupChoice(icon: sport.sfSymbol, title: sport.label,
                                     selected: creation.draft.preferredSports.contains(sport)) {
                        creation.toggleSport(sport)
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: creation.draft.preferredSports)
        }
    }
}

struct OnboardingBuilderArchetypePage: View {
    @Environment(OnboardingStore.self) private var store
    @Bindable var creation: AgentCreationStore
    var copySourceAgent: Agent? = nil
    var copiedDraft: AgentCreationStore.Draft? = nil
    var copySelection: Binding<Bool>? = nil

    private var selectedID: String? {
        if copySelection?.wrappedValue == true { return "copy" }
        guard store.hasChosenArchetype else { return nil }
        return creation.draft.archetype?.rawValue ?? "custom"
    }

    var body: some View {
        AgentSetupPage(
            creation: creation,
            title: "Pick a style",
            subtitle: "Choose how your agent evaluates bets.",
            event: .style(selectedID)
        ) {
            VStack(spacing: 0) {
                if let source = copySourceAgent, let copiedDraft {
                    AgentSetupChoice(icon: "doc.on.doc", title: "Copy this build",
                                     detail: "Start with \(source.name)’s strategy.", selected: selectedID == "copy") {
                        guard selectedID != "copy" else { return }
                        creation.draft = copiedDraft
                        creation.hasCustomizedAppearance = false
                        copySelection?.wrappedValue = true
                        store.setArchetypeChosen()
                    }
                    Divider().padding(.leading, 38)
                }
                // Custom stays available during loading, on an empty response
                // and on failure. No network preset is needed to start.
                AgentSetupChoice(icon: "slider.horizontal.3", title: "Custom",
                                 detail: "Start with balanced settings.", selected: selectedID == "custom") {
                    guard selectedID != "custom" else { return }
                    copySelection?.wrappedValue = false
                    creation.clearArchetype()
                    store.setArchetypeChosen()
                }
                presets
            }
            .sensoryFeedback(.selection, trigger: selectedID)
        }
    }

    @ViewBuilder private var presets: some View {
        switch creation.archetypesLoadState {
        case .idle, .loading:
            ProgressView("Loading presets")
                .font(.subheadline)
                .padding(.vertical, 20)
        case .failed:
            Divider().padding(.leading, 38)
            HStack {
                Text("Couldn’t load presets.").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Retry") { Task { await creation.loadArchetypesIfNeeded() } }
                    .font(.body.weight(.semibold))
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
            }
            .padding(.leading, 38)
        case .loaded:
            ForEach(Array(creation.archetypeRows.prefix(3).enumerated()), id: \.element.id) { index, row in
                let style = summary(for: row)
                Divider().padding(.leading, 38)
                AgentSetupChoice(icon: style.icon, title: row.name, detail: style.detail,
                                 selected: selectedID == row.id) {
                    apply(row, index: index)
                }
            }
        }
    }

    private func summary(for row: PresetArchetypeRow) -> (icon: String, detail: String) {
        switch row.id {
        case "contrarian": ("arrow.left.arrow.right", "Looks for value against the crowd.")
        case "chalk_grinder": ("shield", "Favors teams expected to win.")
        case "plus_money_hunter": ("scope", "Looks for underdogs and plus odds.")
        default: ("chart.xyaxis.line", row.description)
        }
    }

    private func apply(_ row: PresetArchetypeRow, index: Int) {
        // Revisiting a preset after tuning must not reset its custom settings.
        guard selectedID != row.id else { return }
        copySelection?.wrappedValue = false
        let sports = creation.draft.preferredSports
        creation.applyArchetype(row)
        if !creation.hasCustomizedAppearance {
            creation.draft.spriteIndex = index
            creation.draft.avatarColor = row.color
        }
        if !sports.isEmpty { creation.draft.preferredSports = sports }
        store.setArchetypeChosen()
    }
}

struct OnboardingBuilderIdentityPage: View {
    @Bindable var creation: AgentCreationStore
    @FocusState private var nameFocused: Bool

    var body: some View {
        AgentSetupPage(
            creation: creation,
            title: "Meet your agent",
            subtitle: "Give your agent a name, shape, and color.",
            event: .appearance(creation.draft.spriteIndex ?? 0, creation.draft.avatarColor, creation.draft.name),
            listening: nameFocused
        ) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Agent name").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(creation.draft.name.count)/50")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(creation.draft.name.count > 50 ? Color.appLoss : .secondary)
                    }
                    TextField("e.g. Sharp Signal", text: $creation.draft.name)
                        .accessibilityLabel("Agent name")
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .onSubmit { nameFocused = false }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(nameFocused ? Color.primary : .clear, lineWidth: 1)
                        }
                    if creation.draft.name.count > 50 {
                        Text("Name must be 50 characters or less")
                            .font(.caption)
                            .foregroundStyle(Color.appLoss)
                    }
                }
                AgentAppearancePicker(
                    index: Binding(get: { creation.draft.spriteIndex ?? 0 }, set: {
                        creation.hasCustomizedAppearance = true
                        creation.draft.spriteIndex = $0
                    }),
                    color: Binding(get: { creation.draft.avatarColor }, set: {
                        creation.hasCustomizedAppearance = true
                        creation.draft.avatarColor = $0
                    })
                )
            }
        }
    }
}

/// Keep one animation clock as the draft changes. A new choice interrupts
/// the current expression, while typing and saving have their own states.
struct AgentAppearancePreview: View {
    let index: Int
    let color: String
    var listening = false
    var saving = false
    var reactToChanges = true
    var size: CGFloat = 98
    var event: AgentSetupEvent? = nil

    var scrolling = false
    @State private var sequence = 0
    @State private var reaction: AgentAction?
    @State private var tapIndex = 0
    @Environment(\.rosterMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene

    private var active: Bool { !saving && motionEnabled && !reduceMotion && scene == .active }
    private var activity: AgentAction {
        if saving { return .working }
        if let reaction { return reaction }
        if scrolling { return .watchControls }
        return listening ? .listening : .idle
    }

    var body: some View {
        Button {
            let responses: [AgentAction] = [.wink, .bounce, .nod, .spin, .done]
            react(responses[tapIndex])
            tapIndex = (tapIndex + 1) % responses.count
        } label: {
            AgentMascot(index: index, color: AgentColorPalette.primary(for: color),
                        size: size, mode: .featured, identity: "appearance", activity: activity, reaction: sequence)
                .pageAgent()
                .frame(width: event == nil ? 130 : size * 1.4, height: event == nil ? 118 : size * 1.3)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!active)
        .accessibilityLabel("Animate agent preview")
        .accessibilityHidden(reduceMotion)
        .frame(maxWidth: .infinity)
        .onChange(of: event ?? .appearance(index, color, "")) { previous, current in
            guard reactToChanges else { return }
            switch (previous, current) {
            case let (.sports(old), .sports(sports)):
                if sports.count < old.count { react(.nod) }
                else { react(sports.count.isMultiple(of: 2) ? .bounce : .wink) }
            case (_, .style):
                react(.spin)
            case let (.tuning(before, oldText, oldKeys), .tuning(after, text, keys)):
                if oldText != text || oldKeys != keys {
                    reactToTyping()
                } else if let (old, new) = zip(before.sliderPositions, after.sliderPositions)
                    .first(where: { $0.0 != $0.1 }) {
                    react(new > old ? .tuneUp : .tuneDown)
                } else {
                    react([.bounce, .wink, .excited, .nod][sequence % 4])
                }
            case let (.appearance(old, tint, _), .appearance(shape, next, _)):
                if shape != old { react(.bounce) }
                else if tint != next { react(.wink) }
                else { reactToTyping() }
            default: react(.bounce)
            }
        }
        .onChange(of: active) { _, enabled in if !enabled { reaction = nil } }
        .onDisappear { reaction = nil }
        .task(id: sequence) {
            guard let current = reaction else { return }
            let duration: Duration = switch current {
            case .done: .milliseconds(6_200)
            case .spin: .milliseconds(1_600)
            case .wink: .milliseconds(1_300)
            case .nod: .milliseconds(850)
            case .tuneUp, .tuneDown: .milliseconds(450)
            case .typingLeft, .typingRight: .milliseconds(310)
            default: .milliseconds(950)
            }
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, reaction == current else { return }
            reaction = nil
        }
    }

    private func reactToTyping() {
        react(sequence.isMultiple(of: 2) ? .typingLeft : .typingRight)
    }

    private func react(_ response: AgentAction) {
        guard active else { return }
        sequence &+= 1
        // Settings and the legacy identity form use the compact preview.
        reaction = event == nil ? .done : response
    }
}

#if DEBUG
extension AgentCreationStore {
    /// Offline examples for the screenshot harness. Matches the first three
    /// styles in the seed migration and never writes to the service.
    func seedBuilderPreview() {
        func example(_ id: String, _ name: String, _ color: String, _ order: Int,
                     risk: Int, lean: Int, threshold: Int) -> PresetArchetypeRow {
            var params = AgentPersonalityParamsPartial()
            params.riskTolerance = risk
            params.underdogLean = lean
            params.confidenceThreshold = threshold
            return PresetArchetypeRow(
                id: id, name: name, emoji: "", description: "", color: color, recommendedSports: [.nfl],
                personalityParams: params, customInsights: .empty, displayOrder: order
            )
        }
        archetypeRows = [
            example("contrarian", "The Contrarian", "#ef4444", 1, risk: 4, lean: 4, threshold: 3),
            example("chalk_grinder", "Chalk Grinder", "#22c55e", 2, risk: 2, lean: 1, threshold: 5),
            example("plus_money_hunter", "Plus Money Hunter", "#f59e0b", 3, risk: 5, lean: 5, threshold: 2)
        ]
        archetypesLoadState = .loaded
    }
}
#endif

struct AgentAppearancePicker: View {
    @Binding var index: Int
    @Binding var color: String
    @State private var previousColor: String?

    private static let shapes = ["Circle", "Drop", "Cloud", "Square", "Flower", "Capsule", "Plus", "Arch"]
    private static let palette: [(hex: String, label: String)] = [
        ("#ef4444", "Red"), ("#f97316", "Orange"), ("#f59e0b", "Amber"),
        ("#22c55e", "Green"), ("#14b8a6", "Teal"), ("#06b6d4", "Cyan"),
        ("#3b82f6", "Blue"), ("#6366f1", "Indigo"), ("#8b5cf6", "Violet"), ("#ec4899", "Pink")
    ]
    private var selectedHex: String { AgentColorPalette.primaryHex(for: color).lowercased() }
    private var originalHex: String { AgentColorPalette.primaryHex(for: previousColor ?? color).lowercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Shape").font(.subheadline.weight(.semibold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Self.shapes.indices, id: \.self) { i in
                    let selected = index == i
                    let tint = selected ? AgentColorPalette.primary(for: color) : Color(hex: 0x8F939C)
                    Button {
                        if !selected { index = i }
                    } label: {
                        AgentMascot(index: i, color: tint, size: 36)
                            .environment(\.rosterMotionEnabled, false)
                            .frame(width: 54, height: 54)
                            .overlay {
                                Circle().strokeBorder(selected ? Color.primary : .clear, lineWidth: 1.5)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.shapes[i])
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text("Color").font(.subheadline.weight(.semibold)).padding(.top, 8)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
                ForEach(Self.palette, id: \.hex) { swatch in
                    colorButton(hex: swatch.hex, label: swatch.label)
                }
                if !Self.palette.contains(where: { $0.hex == originalHex }) {
                    colorButton(hex: originalHex, label: "Custom color")
                }
            }
        }
        .sensoryFeedback(.selection, trigger: index)
        .sensoryFeedback(.selection, trigger: color)
    }

    private func colorButton(hex: String, label: String) -> some View {
        let selected = selectedHex == hex
        return Button {
            // A legacy gradient keeps its original wire value until the user
            // deliberately changes to another color.
            guard !selected else { return }
            if previousColor == nil { previousColor = color }
            color = hex == originalHex ? (previousColor ?? hex) : hex
        } label: {
            Circle()
                .fill(AgentColorPalette.primary(for: hex))
                .frame(width: 34, height: 34)
                .frame(width: 42, height: 42)
                .overlay(Circle().strokeBorder(selected ? Color.primary : .clear, lineWidth: 2))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
