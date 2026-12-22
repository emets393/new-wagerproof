import SwiftUI
import WagerproofDesign
import WagerproofStores

// Shared primitives for the onboarding carousel pages: entrance choreography
// gated on page activation, and the chip/card/feature-row building blocks
// every survey page composes. Pages own NO chrome — the carousel container's
// single shell provides progress/back/CTA.

// MARK: - Entrance choreography

extension View {
    /// Staggered fade+lift that fires when the page becomes the ACTIVE
    /// carousel page. With the button-driven pager that's mount time (the
    /// slide-in), but gating on `\.onboardingPageIsActive` keeps this
    /// correct if a pre-mounting pager ever returns.
    func pageEntrance(index: Int) -> some View {
        modifier(OnboardingPageEntrance(index: index))
    }
}

private struct OnboardingPageEntrance: ViewModifier {
    @Environment(\.onboardingPageIsActive) private var isActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int

    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .onChange(of: isActive, initial: true) { _, active in
                guard active, !shown else { return }
                guard !reduceMotion else {
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { shown = true }
                    return
                }
                withAnimation(
                    .spring(response: 0.45, dampingFraction: 0.85)
                        .delay(Double(min(index, 8)) * 0.06)
                ) {
                    shown = true
                }
            }
    }
}

// MARK: - Stamp entrance

extension View {
    /// Rubber-stamp entrance: the element slams in from a larger, blurred,
    /// transparent state down to rest with a springy thud + haptic, staggered
    /// per index. Like `pageEntrance` it fires when the page becomes ACTIVE.
    func stampEntrance(index: Int) -> some View {
        modifier(OnboardingStampEntrance(index: index))
    }
}

private struct OnboardingStampEntrance: ViewModifier {
    @Environment(\.onboardingPageIsActive) private var isActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int

    @State private var stamped = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(stamped ? 1 : 1.35)
            .opacity(stamped ? 1 : 0)
            .blur(radius: stamped ? 0 : 6)
            // Each row thuds as it lands — staggered, so the stamps read as a
            // rhythmic cadence rather than one buzz.
            .sensoryFeedback(.impact(weight: .medium), trigger: stamped)
            .onChange(of: isActive, initial: true) { _, active in
                guard active, !stamped else { return }
                guard !reduceMotion else {
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { stamped = true }
                    return
                }
                // Under-damped spring gives the slight overshoot that sells the
                // "stamp pressing down" feel.
                withAnimation(
                    .spring(response: 0.34, dampingFraction: 0.62)
                        .delay(Double(min(index, 8)) * 0.12)
                ) {
                    stamped = true
                }
            }
    }
}

// MARK: - Page scaffold

/// Survey responses drive the same one-shot poses used by the roster.
/// The first page wakes the lead. Later pages inherit its live pose.
struct OnboardingFace: View {
    var size: CGFloat = 80
    @Environment(OnboardingStore.self) private var store: OnboardingStore?
    @Environment(\.onboardingPageIsActive) private var isActive
    @State private var step: OnboardingStep?
    @State private var reactions = 0

    private var appearance: (Int, String) {
        switch step ?? store?.currentStep {
        case .terms: (0, "#15BC79")
        case .bettorType: (3, "#FF7810")
        case .bettingPitfalls: (2, "#18B9D2")
        case .acquisitionSource: (1, "#437BFA")
        case .primaryGoal: (4, "#F261A1")
        case .researchTime, .researchCost: (7, "#945CFF")
        case .weeklyStakes, .researchReclaim: (5, "#15BC79")
        default: (0, "#437BFA")
        }
    }

    private var expression: AgentAction {
        if reactions == 0 { return (step ?? store?.currentStep) == .terms ? .waking : .idle }
        return [AgentAction.bounce, .wink, .nod][reactions % 3]
    }

    var body: some View {
        let (shape, color) = appearance
        Button { reactions += 1 } label: {
            AgentMascot(index: shape, color: AgentColorPalette.primary(for: color), size: size,
                        mode: .featured, identity: "onboarding-\(shape)", activity: expression, reaction: reactions)
                .pageAgent()
                .frame(width: size * 1.4, height: size * 1.4)
                .environment(\.rosterMotionEnabled, isActive)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play agent animation")
        .onAppear { step = store?.currentStep }
        .onChange(of: store?.hasCheckedTerms) { reactions += 1 }
        .onChange(of: store?.survey) { reactions += 1 }
    }
}

struct OnboardingPageScaffold<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var showFace = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if showFace {
                    OnboardingFace().padding(.bottom, 6)
                }
                Text(title)
                    .font(.system(size: 30, weight: .bold)).tracking(-0.6)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .accessibilityAddTraits(.isHeader)
                    .pageEntrance(index: 0)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 16))
                        .foregroundStyle(Color.white.opacity(0.67))
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .padding(.horizontal, 26)
                        .padding(.top, 8)
                        .pageEntrance(index: 1)
                }
                VStack(spacing: 16) { content() }
                    .padding(.top, 18)
            }
            .frame(maxWidth: 580).frame(maxWidth: .infinity)
            .padding(.vertical, showFace ? 8 : 14)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

// MARK: - Press feedback

struct OnboardingPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Selectable chip (icon + label pill)

struct OnboardingChip: View {
    let label: String
    var icon: String? = nil
    let isSelected: Bool
    var accent: Color = .appPrimary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 15, weight: .medium))
                }
                Text(label)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(2)
                    .minimumScaleFactor(0.88)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(isSelected ? .black : Color.white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 8)
            .background(isSelected ? .white : Color.white.opacity(0.075), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(OnboardingPressStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(.appQuick, value: isSelected)
    }
}

// MARK: - Selectable option card (title + detail)

struct OnboardingOptionCard: View {
    let title: String
    var detail: String? = nil
    var icon: String? = nil
    let isSelected: Bool
    var accent: Color = .appPrimary
    /// Uniform card height for lists where some titles wrap and some don't
    /// (e.g. the goals page) — keeps every card in the stack the same size.
    var minHeight: CGFloat? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(isSelected ? .white : Color.white.opacity(0.70))
                        .frame(width: 25)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 17, weight: .semibold))
                    if let detail {
                        Text(detail)
                            .font(.system(size: 15))
                            .foregroundStyle(Color.white.opacity(0.67))
                    }
                }
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? .white : Color.white.opacity(0.24))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: minHeight ?? 56, alignment: .leading)
            .overlay(alignment: .bottom) { Divider().opacity(0.55) }
            .contentShape(Rectangle())
        }
        .buttonStyle(OnboardingPressStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(.appQuick, value: isSelected)
    }
}

// MARK: - Feature row (icon + title + copy)

struct OnboardingFeatureRow: View {
    let icon: String
    let title: String
    let text: String
    var accent: Color = .appPrimary

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(Color.white.opacity(0.84))
                .frame(width: 26, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                Text(text)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }
}
