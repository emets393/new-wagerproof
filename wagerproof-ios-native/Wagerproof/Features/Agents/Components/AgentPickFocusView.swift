import WagerproofServices
import SwiftUI
import CoreMotion
import WagerproofDesign
import WagerproofModels
import WagerproofStores
#if canImport(UIKit)
import UIKit
#endif

/// A native sheet with one vertically scrollable ticket per horizontal page.
/// Keep the set and its order fixed while a check adds tickets underneath.
struct AgentPickFocusView: View {
    let items: [AgentBetItem]
    let relationship: String
    let agentName: String
    let accent: Color
    let spriteIndex: Int
    let onAudit: (AgentPick) -> Void
    let onClose: () -> Void

    @State private var index: Int
    @State private var motion = PickTicketMotion()
    @State private var ticketIsScrolling = false
    @State private var path: [FactorRoute] = []
    @State private var reasons = ReasoningCache()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene

    init(items: [AgentBetItem], agentName: String, accent: Color, spriteIndex: Int,
         startIndex: Int, relationship: String = "unknown", onAudit: @escaping (AgentPick) -> Void, onClose: @escaping () -> Void) {
        self.items = items
        self.relationship = relationship
        self.agentName = agentName
        self.accent = accent
        self.spriteIndex = spriteIndex
        self.onAudit = onAudit
        self.onClose = onClose
        _index = State(initialValue: max(0, min(startIndex, items.count - 1)))
    }

    /// The page of one factor, pushed over the ticket inside the same drawer.
    private struct FactorRoute: Hashable {
        let ticket: AgentBetItem.ID
        let factor: PickFactor.ID
    }

    /// The set is fixed while the drawer is open, so each ticket is read once.
    @MainActor private final class ReasoningCache {
        private var saved: [AgentBetItem.ID: PickReasoning] = [:]

        func reasoning(for item: AgentBetItem, agentName: String) -> PickReasoning {
            if let found = saved[item.id] { return found }
            let made = switch item {
            case .pick(let pick): PickReasoning(pick: pick, agentName: agentName)
            case .parlay(let parlay): PickReasoning(parlay: parlay, agentName: agentName)
            }
            saved[item.id] = made
            return made
        }
    }

    private var agent: TicketAgent { TicketAgent(name: agentName, spriteIndex: spriteIndex, color: accent) }

    var body: some View {
        NavigationStack(path: $path) {
            tickets
                .navigationTitle("Ticket")
                .toolbar(.hidden, for: .navigationBar)
                .containerBackground(Color.appSurface, for: .navigation)
                .navigationDestination(for: FactorRoute.self) { route in
                    factorPage(route)
                        .containerBackground(Color.appSurface, for: .navigation)
                }
        }
        .tint(Color.appTextPrimary)
        .preferredColorScheme(.dark)
        .presentationDetents([.fraction(0.84), .large])
        .presentationContentInteraction(.scrolls)
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.appSurface)
        .sensoryFeedback(.selection, trigger: index)
        // The ticket can't be seen behind a factor, so it stops leaning there.
        .onChange(of: index, initial: true) { _, page in
            guard items.indices.contains(page) else { return }
            let item = items[page]
            switch item {
            case .pick(let pick):
                AnalyticsService.shared.track("Pick Opened", properties: [
                    "run_id": pick.aiAuditPayload?["run_id"]?.stringValue ?? "unknown",
                    "relationship": relationship, "source": "agent", "pick_id": pick.id, "agent_id": pick.avatarId,
                    "sport": pick.sport.rawValue, "market": pick.betType, "result": pick.result.rawValue,
                ])
            case .parlay(let ticket):
                AnalyticsService.shared.track("Parlay Opened", properties: [
                    "relationship": relationship, "source": "agent", "parlay_id": ticket.id, "agent_id": ticket.avatarId,
                ])
            }
            if item.result != .pending {
                AnalyticsService.shared.track("Pick Result Viewed", properties: [
                    "ticket_id": item.id, "result": item.result.rawValue,
                ])
            }
        }
        .onChange(of: path.count) { old, new in
            if new > old { AnalyticsService.shared.track("Pick Reasoning Expanded") }
        }
        .onChange(of: scene == .active && !reduceMotion && path.isEmpty, initial: true) { _, active in
            if active { motion.start(); motion.goLive() } else { motion.stop() }
        }
        .onDisappear { motion.stop() }
    }

    @ViewBuilder
    private func factorPage(_ route: FactorRoute) -> some View {
        if let item = items.first(where: { $0.id == route.ticket }) {
            let factors = reasons.reasoning(for: item, agentName: agentName).factors.filter(\.hasDetail)
            TicketFactorDetail(factors: factors, start: factors.firstIndex { $0.id == route.factor } ?? 0,
                               agent: agent, selection: selection(item), onAudit: audit(item))
        }
    }

    private func selection(_ item: AgentBetItem) -> String {
        switch item {
        case .pick(let pick): pick.pickSelection
        case .parlay(let parlay): "\(parlay.displayLegsCount)-leg parlay"
        }
    }

    /// Only single picks have an audit.
    private func audit(_ item: AgentBetItem) -> (() -> Void)? {
        guard case .pick(let pick) = item else { return nil }
        return { onAudit(pick) }
    }

    private var tickets: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                AgentMascot(index: spriteIndex, color: accent, size: 34)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(agentName).font(.headline).lineLimit(1)
                    Text("Ticket \(index + 1) of \(items.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(Color.appTextSecondary)
                        .contentTransition(.numericText())
                }
                Spacer()
                Button(action: shareCurrentCard) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share ticket")
                Button(action: onClose) { Image(systemName: "xmark") }
                    .accessibilityLabel("Close ticket")
            }
            .buttonStyle(TicketToolStyle())
            .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 12)

            if items.count > 1 {
                GeometryReader { proxy in
                    let width = proxy.size.width / CGFloat(items.count)
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(accent).frame(width: max(5, width))
                        .offset(x: min(proxy.size.width - 5, width * CGFloat(index)))
                        .animation(reduceMotion ? nil : .snappy, value: index)
                }
                .frame(height: 3).padding(.horizontal, 22)
                .accessibilityHidden(true)
            }
            GeometryReader { geo in
                // Let the scrolling card reach the sheet edge. The footer still
                // stops clear of the home indicator when scrolled to the end.
                pager(regionSize: geo.size, cardW: min(560, geo.size.width - 32),
                      bottomInset: geo.safeAreaInsets.bottom)
            }
        }
        .foregroundStyle(Color.appTextPrimary)
    }

    /// Reads the sensor in its own body, so 60 updates a second only turn the
    /// card and never lay out the ticket again.
    private struct TicketTilt: ViewModifier {
        let motion: PickTicketMotion
        let active: Bool
        private let maxDegrees: Double = 2

        func body(content: Content) -> some View {
            content
                .rotation3DEffect(.degrees(active ? motion.normalizedPitch * maxDegrees : 0),
                                  axis: (x: 1, y: 0, z: 0), perspective: 0.5)
                .rotation3DEffect(.degrees(active ? -motion.normalizedRoll * maxDegrees : 0),
                                  axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        }
    }

    private struct TicketToolStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.body.weight(.medium))
                .frame(width: 44, height: 44)
                .background(.white.opacity(configuration.isPressed ? 0.18 : 0.08), in: Circle())
        }
    }

    private func pager(regionSize: CGSize, cardW: CGFloat, bottomInset: CGFloat) -> some View {
        TabView(selection: $index) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                ScrollView(.vertical, showsIndicators: false) {
                    ticketView(item, width: cardW)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 16)
                        .padding(.bottom, max(24, bottomInset + 10))
                        .modifier(TicketTilt(motion: motion, active: i == index && !ticketIsScrolling))
                }
                .contentMargins(.bottom, 0, for: .scrollContent)
                .onScrollPhaseChange { _, phase in
                    let isScrolling = phase.isScrolling
                    guard ticketIsScrolling != isScrolling else { return }
                    ticketIsScrolling = isScrolling
                    motion.setInteractionPaused(isScrolling)
                }
                .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(width: regionSize.width, height: regionSize.height + bottomInset)
        // The page style centers its expanded viewport. Anchor the top below
        // the progress bar so the extra height lands entirely at the bottom.
        .offset(y: bottomInset / 2)
    }

    @ViewBuilder
    private func ticketView(_ item: AgentBetItem, width: CGFloat, forSharing: Bool = false) -> some View {
        let reasoning = reasons.reasoning(for: item, agentName: agentName)
        let open: ((PickFactor) -> Void)? = forSharing ? nil : { factor in
            // A second tap during the push must not stack another page.
            if path.isEmpty { path = [FactorRoute(ticket: item.id, factor: factor.id)] }
        }
        Group {
            switch item {
            case .pick(let pick):
                ExpandedAgentPickTicket(
                    pick: pick, reasoning: reasoning, agent: agent, forSharing: forSharing,
                    onFactor: open,
                    onAudit: forSharing ? nil : audit(item),
                    showsBranding: true
                )
            case .parlay(let parlay):
                ExpandedAgentParlayTicket(parlay: parlay, reasoning: reasoning, agent: agent, forSharing: forSharing,
                                          onFactor: open, showsBranding: true)
            }
        }
        .frame(width: width)
    }

    /// Render JUST the current card (its own cardstock; transparent everywhere
    /// else — no darkened backdrop) to an image and open the share sheet, so
    /// the user shares the card alone. Works for picks AND parlay tickets.
    ///
    /// Present from the visible sheet so dismissing Share preserves the page.
    @MainActor private func shareCurrentCard() {
        guard items.indices.contains(index) else { return }
        // Keep the team name and line legible at phone width. At 3× the
        // image is 1200 px wide regardless of the device used to share it.
        let card = ticketView(items[index], width: 400, forSharing: true)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        renderer.isOpaque = false      // keep the area outside the card transparent
        guard let image = renderer.uiImage else { return }
        #if DEBUG && targetEnvironment(simulator)
        // Let the screenshot harness inspect the exact share asset without
        // granting Photos access or depending on simulator paste permissions.
        if ScreenshotHarness.isActive, ProcessInfo.processInfo.environment["WP_QA_TICKET_EXPORT"] == "1" {
            let output = FileManager.default.temporaryDirectory.appendingPathComponent("ticket-export.png")
            try? image.pngData()?.write(to: output, options: .atomic)
        }
        #endif
        presentActivityShare(items: [image]) { completed in
            if completed {
                AnalyticsService.shared.track("Pick Shared")
                ReviewPromptCoordinator.shared.recordContentShared()
            }
        }
    }
}

// MARK: - Share helpers

/// Present `UIActivityViewController` from the topmost UIKit VC so it works
/// above both the profile drawer and its nested history variant.
@MainActor
private func presentActivityShare(items: [Any], onComplete: @escaping @MainActor (Bool) -> Void) {
    let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
    controller.completionWithItemsHandler = { _, completed, _, _ in
        Task { @MainActor in
            onComplete(completed)
        }
    }

    guard let presenter = topMostViewController() else { return }
    if let popover = controller.popoverPresentationController {
        popover.sourceView = presenter.view
        popover.sourceRect = CGRect(
            x: presenter.view.bounds.midX,
            y: presenter.view.bounds.midY,
            width: 0,
            height: 0
        )
        popover.permittedArrowDirections = []
    }
    presenter.present(controller, animated: true)
}

@MainActor
private func topMostViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes
    let windowScene = scenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        ?? scenes.first as? UIWindowScene
    guard let window = windowScene?.windows.first(where: \.isKeyWindow)
            ?? windowScene?.windows.first,
          var top = window.rootViewController else {
        return nil
    }
    while let presented = top.presentedViewController {
        top = presented
    }
    return top
}

// =====================================================================
// MARK: - PickTicketMotion (accelerometer parallax)
//
// Ported from orbital-focus TicketMotion. Reads device attitude (CoreMotion)
// and publishes a small, heavily smoothed, self-centering lean the focused
// ticket tilts into — "hold the boarding pass up to the light". Emits a
// normalized [-1, 1] lean; the view scales it to its max tilt.
// =====================================================================

@MainActor
@Observable
final class PickTicketMotion {
    /// Smoothed left/right lean, range [-1, 1] (multiply by the view's max tilt).
    var normalizedRoll: Double = 0
    /// Smoothed forward/back lean, range [-1, 1].
    var normalizedPitch: Double = 0

    // Apple recommends ONE CMMotionManager per app; kept static so repeated
    // focus presentations share the single subscription.
    @ObservationIgnored private static let manager = CMMotionManager()
    @ObservationIgnored private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "bet.wagerproof.pick-ticket-tilt"
        q.qualityOfService = .userInteractive
        q.maxConcurrentOperationCount = 1
        return q
    }()
    /// Drifting neutral reference (raw radians). nil until the first sample.
    @ObservationIgnored private var baselineRoll: Double?
    @ObservationIgnored private var baselinePitch: Double?
    /// While false the sensor RUNS but the lean stays pinned flat — lets the
    /// Motion only becomes visible once the ticket has appeared.
    @ObservationIgnored private var live = false
    @ObservationIgnored private var interactionPaused = false

    /// Attitude delta (radians) that maps to a full ±1 lean. Bigger = subtler.
    private let maxRadians = 0.35
    /// Per-frame low-pass toward the latest reading — gentle, so no jitter.
    private let smoothing = 0.09
    /// How fast the neutral baseline chases the held attitude (< smoothing, so a
    /// flick reads fully before the card recenters).
    private let baselineDrift = 0.04

    /// Begin sampling. Leans stay pinned flat until `goLive()`.
    func start() {
        guard Self.manager.isDeviceMotionAvailable, !Self.manager.isDeviceMotionActive else { return }
        live = false
        baselineRoll = nil
        baselinePitch = nil
        Self.manager.deviceMotionUpdateInterval = 1.0 / 60.0
        Self.manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let attitude = motion?.attitude else { return }
            let roll = attitude.roll, pitch = attitude.pitch
            Task { @MainActor in self?.apply(roll: roll, pitch: pitch) }
        }
    }

    /// Switch leans on once the ticket has settled (cheap — no sensor work).
    func goLive() { live = !interactionPaused }

    /// Flatten the ticket while its vertical ScrollView is moving, then
    /// re-prime the neutral attitude before restoring parallax at rest.
    func setInteractionPaused(_ paused: Bool) {
        guard interactionPaused != paused else { return }
        interactionPaused = paused

        if paused {
            live = false
            withAnimation(.easeOut(duration: 0.12)) {
                normalizedRoll = 0
                normalizedPitch = 0
            }
        } else {
            baselineRoll = nil
            baselinePitch = nil
            live = true
        }
    }

    func stop() {
        live = false
        interactionPaused = false
        Self.manager.stopDeviceMotionUpdates()
        queue.cancelAllOperations()
        baselineRoll = nil
        baselinePitch = nil
        withAnimation(.easeOut(duration: 0.3)) {
            normalizedRoll = 0
            normalizedPitch = 0
        }
    }

    private func apply(roll: Double, pitch: Double) {
        // Prime the baseline on the first sample → starts perfectly flat wherever
        // the phone is held, no gravity offset to fight.
        guard let bRoll = baselineRoll, let bPitch = baselinePitch else {
            baselineRoll = roll
            baselinePitch = pitch
            normalizedRoll = 0
            normalizedPitch = 0
            return
        }
        let targetRoll = clamp(roll - bRoll) / maxRadians
        let targetPitch = clamp(pitch - bPitch) / maxRadians
        // Drift neutral toward the held attitude → a sustained tilt recenters.
        baselineRoll = bRoll + (roll - bRoll) * baselineDrift
        baselinePitch = bPitch + (pitch - bPitch) * baselineDrift
        guard live else {
            normalizedRoll = 0
            normalizedPitch = 0
            return
        }
        normalizedRoll += (targetRoll - normalizedRoll) * smoothing
        normalizedPitch += (targetPitch - normalizedPitch) * smoothing
    }

    private func clamp(_ v: Double) -> Double { min(max(v, -maxRadians), maxRadians) }
}
