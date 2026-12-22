import SwiftUI
import CoreMotion
import WagerproofDesign
import WagerproofModels
import WagerproofStores
#if canImport(UIKit)
import UIKit
#endif

/// A single, scrollable ticket per page. New results open with a brief mascot reaction.
struct AgentPickFocusView: View {
    /// Straight picks + parlay tickets, interleaved — parlays page, print, and
    /// share exactly like picks (their card is `ExpandedAgentParlayTicket`).
    let items: [AgentBetItem]
    var accent: Color = .appPrimary
    let spriteIndex: Int
    /// Only show a reaction when opening fresh picks. It can be skipped immediately.
    var printIntro: Bool = false
    /// Surfaces the per-pick data audit (the card's "View data audit" button).
    /// Parlay cards have no audit — the audit sheet resolves by pick id.
    var onAudit: (AgentPick) -> Void = { _ in }
    /// Owner-only delete affordance. This is the only delete entry point — the
    /// rail's mini tickets no longer carry a swipe gesture (it fought the
    /// rail's horizontal ScrollView, since a `.gesture()` on a rail item claims
    /// the touch before the ScrollView's own pan can recognize it). Nil hides
    /// the button entirely.
    var onDelete: ((AgentBetItem) -> Void)? = nil
    let onClose: () -> Void

    @State private var index: Int
    @State private var motion = PickTicketMotion()
    @State private var appeared = false
    @State private var printed: Bool
    @State private var closing = false
    /// CoreMotion transforms pause while the user scrolls the ticket. Rotating
    /// the scroll container at 60 Hz while its content offset changes produces
    /// visible vertical jitter even though each system is smooth in isolation.
    @State private var ticketIsScrolling = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene

    private let cardMaxTiltDeg: Double = 4
    /// Beyond this many picks, the dot row would get noisy — drop to the "n/N"
    /// text alone.
    private let maxDots = 8

    init(
        items: [AgentBetItem],
        accent: Color = .appPrimary,
        spriteIndex: Int = 0,
        startIndex: Int = 0,
        printIntro: Bool = false,
        onAudit: @escaping (AgentPick) -> Void = { _ in },
        onDelete: ((AgentBetItem) -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.items = items
        self.accent = accent
        self.spriteIndex = spriteIndex
        self.printIntro = printIntro
        self.onAudit = onAudit
        self.onDelete = onDelete
        self.onClose = onClose
        _index = State(initialValue: max(0, min(startIndex, max(0, items.count - 1))))
        _printed = State(initialValue: !printIntro)
    }

    /// Picks-only convenience — callers without parlay data keep their shape.
    init(
        picks: [AgentPick],
        accent: Color = .appPrimary,
        startIndex: Int = 0,
        printIntro: Bool = false,
        onAudit: @escaping (AgentPick) -> Void = { _ in },
        onClose: @escaping () -> Void
    ) {
        self.init(
            items: picks.map(AgentBetItem.pick),
            accent: accent,
            startIndex: startIndex,
            printIntro: printIntro,
            onAudit: onAudit,
            onClose: onClose
        )
    }

    var body: some View {
        ZStack {
            backdrop
            if printed {
                VStack(spacing: 12) {
                    header.padding(.top, 8)
                    GeometryReader { geo in
                        pager(regionSize: geo.size, cardW: geo.size.width - 12, topInset: 10)
                    }
                }
                .padding(.horizontal, 10)
                .transition(reduceMotion ? .identity : .scale(scale: 0.96).combined(with: .opacity))
            } else {
                Button(action: showTickets) {
                    VStack(spacing: 32) {
                        AgentMascot(index: spriteIndex, color: accent, size: 138, mode: .featured, activity: .done)
                        Text(items.count == 1 ? "Your pick is ready" : "\(items.count) picks ready")
                            .font(.title2.bold())
                        Text(items.count == 1 ? "Show pick" : "Show picks")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.appSurface)
                            .padding(.horizontal, 24)
                            .frame(minHeight: 48)
                            .background(Color.appTextPrimary, in: Capsule())
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
            // Keep the back button as the top-most hit-testing layer so it's never
            // swallowed by the backdrop field or the pager.
            topBar.zIndex(10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The full-screen cover owns the whole display; extend its ticket
        // region beneath the home indicator so there is no bottom strip.
        .ignoresSafeArea(.container, edges: .bottom)
        .presentationBackground(.black)
        .opacity(appeared ? 1 : 0)
        .task(id: scene == .active ? reduceMotion : nil) { await present() }
        .onDisappear { motion.stop() }
    }

    // MARK: Backdrop

    private var backdrop: some View {
        Color.appSurface
            .overlay {
                RadialGradient(colors: [accent.opacity(0.15), .clear], center: .center,
                               startRadius: 0, endRadius: 310)
            }
            .ignoresSafeArea().onTapGesture {
                if printed { close() } else { showTickets() }
            }
    }

    private var header: some View {
        VStack(spacing: 8) {
            // "Play" not "Pick" — the pager can hold parlay tickets too.
            Text("Play \(index + 1)/\(items.count)")
                .font(.system(size: 13, weight: .heavy))
                .tracking(0.5)
                .foregroundStyle(Color.appTextSecondary)
                .contentTransition(.numericText())
                .monospacedDigit()
            if items.count > 1 && items.count <= maxDots {
                HStack(spacing: 6) {
                    ForEach(items.indices, id: \.self) { i in
                        Circle()
                            .fill(i == index ? accent : Color.white.opacity(0.25))
                            .frame(width: 6, height: 6)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: index)
            }
        }
    }

    // MARK: Ticket actions

    private var topBar: some View {
        VStack {
            HStack {
                Button { close() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.09), in: Circle())

                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close play")
                Spacer()
                // Share JUST the pick card (no backdrop). Hidden during the feed.
                Button { shareCurrentCard() } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.09), in: Circle())

                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share play")
                .disabled(!printed)
                .accessibilityHidden(!printed)
                .opacity(printed ? 1 : 0)
                // The delete entry point (owner-only) — a button, not a gesture,
                // so it's VoiceOver-reachable and doesn't compete with scrolling.
                if let onDelete, items.indices.contains(index) {
                    Button { onDelete(items[index]) } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color.appLoss)
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.09), in: Circle())

                    }
                    .buttonStyle(.plain)
                    .opacity(printed ? 1 : 0)
                    .disabled(!printed)
                    .accessibilityHidden(!printed)
                    .accessibilityLabel("Delete this play")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            Spacer()
        }
    }

    /// Printed picks as a horizontal pager of VERTICALLY-SCROLLABLE tickets: the
    /// tall full-width ticket scrolls so the whole thing is reachable, and swiping
    /// left/right pages between picks (native `TabView` paging, orthogonal to the
    /// scroll so they don't fight). `selection` keeps the header "Pick n/N" + dots
    /// in sync; the current page leans with the accelerometer.
    private func pager(regionSize: CGSize, cardW: CGFloat, topInset: CGFloat) -> some View {
        TabView(selection: $index) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                ScrollView(.vertical, showsIndicators: false) {
                    ticketView(item, width: cardW)
                        .frame(maxWidth: .infinity)
                        .padding(.top, topInset)
                        .rotation3DEffect(
                            .degrees(i == index && !ticketIsScrolling
                                ? motion.normalizedPitch * cardMaxTiltDeg
                                : 0),
                            axis: (x: 1, y: 0, z: 0),
                            perspective: 0.5
                        )
                        .rotation3DEffect(
                            .degrees(i == index && !ticketIsScrolling
                                ? -motion.normalizedRoll * cardMaxTiltDeg
                                : 0),
                            axis: (x: 0, y: 1, z: 0),
                            perspective: 0.5
                        )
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
        .frame(width: regionSize.width, height: regionSize.height)
    }

    @ViewBuilder
    private func ticketView(_ item: AgentBetItem, width: CGFloat, forSharing: Bool = false) -> some View {
        Group {
            switch item {
            case .pick(let pick):
                ExpandedAgentPickTicket(
                    pick: pick,
                    onAudit: forSharing ? nil : { onAudit(pick) },
                    showsBranding: true
                )
            case .parlay(let parlay):
                ExpandedAgentParlayTicket(parlay: parlay, showsBranding: true)
            }
        }
        .frame(width: width)
    }

    private func present() async {
        guard scene == .active, !closing else {
            motion.stop()
            if appeared { printed = true }
            return
        }
        appeared = true
        if reduceMotion {
            motion.stop()
            printed = true
            return
        }
        if !printed {
            try? await Task.sleep(for: .milliseconds(3_900))
            guard !Task.isCancelled else { return }
            showTickets()
        } else if !closing {
            motion.start()
            motion.goLive()
        }
    }

    private func showTickets() {
        guard !printed, !closing else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.35)) { printed = true }
        guard !reduceMotion else { return }
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
        motion.start()
        motion.goLive()
    }

    private func close() {
        guard !closing else { return }
        closing = true
        motion.stop()
        withAnimation(.easeOut(duration: 0.2)) { appeared = false }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            onClose()
        }
    }

    /// Render JUST the current card (its own cardstock; transparent everywhere
    /// else — no darkened backdrop) to an image and open the share sheet, so
    /// the user shares the card alone. Works for picks AND parlay tickets.
    ///
    /// Present via UIKit on the topmost VC — not a SwiftUI `.sheet`. This focus
    /// UI lives inside a `.fullScreenCover`; nesting a sheet that wraps
    /// `UIActivityViewController` dismisses the cover (share "makes the page
    /// disappear").
    @MainActor private func shareCurrentCard() {
        guard items.indices.contains(index) else { return }
        let card = ticketView(items[index], width: 340, forSharing: true)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        renderer.isOpaque = false      // keep the area outside the card transparent
        guard let image = renderer.uiImage else { return }
        presentActivityShare(items: [image]) { completed in
            if completed {
                ReviewPromptCoordinator.shared.recordContentShared()
            }
        }
    }
}

// MARK: - Share helpers

/// Present `UIActivityViewController` from the topmost UIKit VC so it works
/// inside a SwiftUI `.fullScreenCover` without tearing that cover down.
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
