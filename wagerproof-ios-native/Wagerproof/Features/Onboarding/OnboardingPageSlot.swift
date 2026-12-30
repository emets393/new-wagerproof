import SwiftUI

extension EnvironmentValues {
    /// True while a page is the active carousel page. With the button-driven
    /// slide pager only the active page is mounted, so this defaults to true
    /// — pages gate their Lottie playback / chart grow-ins / entrances on it
    /// (`.pageEntrance(index:)`) and the trigger fires at
    /// mount, which is exactly when the page starts sliding in.
    @Entry var onboardingPageIsActive: Bool = true
}

/// During a slide both pages exist. Only the destination supplies a target.
/// The actual canvas lives outside the transitioning hierarchy.
extension EnvironmentValues {
    @Entry var agentPageID: Int? = nil
    /// True while a scroll moves the slot. The face then tracks the finger
    /// directly instead of chasing it with the page-change spring.
    @Entry var agentLeadTracksScroll = false
}

private struct Lead: Equatable {
    let sprite: Int
    let tint: Color
    let diameter: CGFloat
    let action: AgentAction
    let reaction: Int
    let tracksScroll: Bool
}

private struct LeadPositions: PreferenceKey {
    typealias Value = [Int: (Lead, Anchor<CGPoint>)]
    static var defaultValue: Value { [:] }
    static func reduce(value: inout Value, nextValue: () -> Value) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private struct LeadSlot: View {
    @Environment(\.agentPageID) var page
    @Environment(\.agentLeadTracksScroll) var tracksScroll
    let face: AgentMascot
    var body: some View {
        if let page {
            Color.clear.frame(width: face.size, height: face.size)
                .anchorPreference(key: LeadPositions.self, value: .center) { center in
                    [page: (Lead(sprite: face.index, tint: face.color, diameter: face.size,
                                 action: face.activity, reaction: face.reaction,
                                 tracksScroll: tracksScroll), center)]
                }
        } else {
            face
        }
    }
}

extension AgentMascot {
    @ViewBuilder func pageAgent(_ enabled: Bool = true) -> some View {
        if enabled { LeadSlot(face: self) } else { self }
    }
}

extension View {
    func agentStage(page: Int) -> some View {
        overlayPreferenceValue(LeadPositions.self) { positions in
            GeometryReader { area in
                let target = positions[page]
                // All lead slots are centered. Ignore horizontal pager translation.
                LeadCanvas(lead: target?.0, y: target.map { area[$0.1].y } ?? 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct LeadCanvas: View {
    let lead: Lead?
    let y: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var previous: Lead?
    @State private var previousY: CGFloat = 0
    @State private var introduced = false

    var body: some View {
        let face = lead ?? previous
        let center = lead == nil ? previousY : y
        let size = face?.diameter ?? 80
        let spring: Animation? = reduced || lead?.tracksScroll == true ? nil : .spring(duration: 0.42, bounce: 0.06)
        AgentMascot(index: face?.sprite ?? 0, color: face?.tint ?? .clear,
                    size: 100, mode: .featured, identity: "setup-lead",
                    activity: face?.action == .waking && introduced ? .idle : face?.action ?? .idle,
                    reaction: face?.reaction ?? 0, continuous: true)
            .environment(\.rosterMotionEnabled, lead != nil)
            .scaleEffect(size / 100 * (lead == nil ? 0.7 : 1))
            .opacity(lead == nil ? 0 : 1)
            .offset(y: center - 50)
            .animation(previous == nil ? nil : spring, value: center)
            .animation(previous == nil ? nil : spring, value: size)
            .animation(previous == nil ? nil : (reduced ? nil : .easeInOut(duration: 0.2)), value: lead == nil)
            .onChange(of: lead, initial: true) { _, next in
                if let next {
                    if next.action != .waking { introduced = true }
                    previous = next
                }
            }
            .onChange(of: y, initial: true) { _, next in
                if lead != nil { previousY = next }
            }
    }
}
