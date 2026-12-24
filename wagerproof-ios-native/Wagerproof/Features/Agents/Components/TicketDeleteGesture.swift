import SwiftUI
import WagerproofModels
import WagerproofStores
import WagerproofDesign
#if canImport(UIKit)
import UIKit
#endif

/// Long-press deletion for legacy standalone weekly parlay cards.
struct TicketDeleteGestureModifier: ViewModifier {
    /// Off (nil-handler call sites) renders the plain content — public agent
    /// views, previews, and the history folder never get the gesture.
    var enabled: Bool
    /// Fired when the drag commits past the threshold. The HOST confirms
    /// (destructive dialog) before actually deleting.
    var onRequestDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var armed = false
    @State private var dragOffset: CGFloat = 0
    @State private var pastThreshold = false

    /// Upward travel (pt) that commits the delete request.
    private let commitThreshold: CGFloat = 56
    private let maxLift: CGFloat = 84

    func body(content: Content) -> some View {
        ZStack(alignment: .bottom) {
            trashZone
            content
                .offset(y: armed ? liftOffset : 0)
                .scaleEffect(armed ? 1.04 : 1)
                .shadow(color: .black.opacity(armed ? 0.35 : 0), radius: 12, y: 6)
        }
        .zIndex(armed ? 10 : 0)
        .gesture(enabled ? deleteGesture : nil)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.75), value: armed)
        .animation(reduceMotion ? nil : .interactiveSpring(response: 0.2, dampingFraction: 0.85), value: dragOffset)
    }

    /// Rubber-banded vertical travel: free upward to `maxLift`, a token 8pt of
    /// give downward so the ticket feels held, not railed.
    private var liftOffset: CGFloat {
        if dragOffset >= 0 { return min(8, dragOffset * 0.3) }
        let up = -dragOffset
        if up <= maxLift { return -up }
        return -(maxLift + (up - maxLift) * 0.15)
    }

    private var trashZone: some View {
        ZStack {
            Circle()
                .fill(Color.appLoss.opacity(pastThreshold ? 0.92 : 0.22))
            Image(systemName: "trash.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(pastThreshold ? Color.white : Color.appLoss)
        }
        .frame(width: 44, height: 44)
        .scaleEffect(pastThreshold ? 1.12 : 1)
        .opacity(armed ? 1 : 0)
        .offset(y: 8)
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: pastThreshold)
    }

    private var deleteGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onChanged { value in
                switch value {
                case .first(true):
                    if !armed {
                        armed = true
                        haptic(.medium)
                    }
                case .second(true, let drag):
                    armed = true
                    let dy = drag?.translation.height ?? 0
                    dragOffset = dy
                    let over = dy <= -commitThreshold
                    if over != pastThreshold {
                        pastThreshold = over
                        if over { haptic(.rigid) }
                    }
                default:
                    break
                }
            }
            .onEnded { value in
                let commit: Bool
                if case .second(true, let drag) = value {
                    commit = (drag?.translation.height ?? 0) <= -commitThreshold
                } else {
                    commit = false
                }
                armed = false
                dragOffset = 0
                pastThreshold = false
                if commit { onRequestDelete() }
            }
    }

    private func haptic(_ style: HapticStyle) {
        #if canImport(UIKit)
        switch style {
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .rigid: UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        }
        #endif
    }

    private enum HapticStyle { case medium, rigid }
}

extension View {
    /// Long-press then swipe up to reveal/commit a trash action under a ticket.
    /// `enabled: false` is a no-op passthrough (gesture never attached).
    func deletableTicket(enabled: Bool, onRequestDelete: @escaping () -> Void) -> some View {
        modifier(TicketDeleteGestureModifier(enabled: enabled, onRequestDelete: onRequestDelete))
    }
}

extension AgentBetItem {
    var rowReasons: [HomePick.Reason] {
        switch self {
        case .pick(let p):
            HomeFeedFormat.ticketReasons(factors: p.keyFactors, summary: p.reasoningText, trace: p.aiDecisionTrace)
        case .parlay(let p):
            HomeFeedFormat.ticketReasons(factors: p.keyFactors, summary: p.reasoningText, trace: p.aiDecisionTrace)
        }
    }
}

/// The profile and history both use ScrollView, where List's swipeActions
/// are unavailable. Only claim a horizontal pan, leaving vertical scroll intact.
private struct TicketPan: UIGestureRecognizerRepresentable {
    var isOpen: Bool
    var move: (CGFloat, CGFloat, UIGestureRecognizer.State) -> Void

    final class Delegate: NSObject, UIGestureRecognizerDelegate {
        var canClose = false
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.35 && (canClose || velocity.x < 0)
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Delegate { Delegate() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }
    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.canClose = isOpen
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        move(pan.translation(in: pan.view).x, pan.velocity(in: pan.view).x, pan.state)
    }
}

struct AgentTicketSwipe<Content: View>: View {
    let item: AgentBetItem
    let ownerStore: AgentDetailStore?
    let inHistory: Bool
    @Binding var openRow: String?
    let onSelect: () -> Void
    @ViewBuilder let content: Content
    @State private var drag: CGFloat = 0
    @State private var confirm = false
    @State private var watchlist = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canDelete: Bool { ownerStore != nil && item.result == .pending }
    private var width: CGFloat { canDelete ? 160 : 88 }
    private var opened: Bool { openRow == item.id }
    private var reveal: CGFloat { min(width, max(0, (opened ? width : 0) - drag)) }

    var body: some View {
        ZStack(alignment: .trailing) {
            Button {
                if openRow != nil { setOpen(false) } else { onSelect() }
            } label: {
                // Keep the selection identifiable while actions cover the odds.
                // Reserve the normal row height throughout the horizontal drag.
                let progress = reveal / width
                content
                    .offset(x: -55 * progress)
                    .opacity(1 - min(1, progress * 2))
                    .overlay(alignment: .leading) {
                        if reveal > 0 {
                            VStack(alignment: .leading, spacing: 4) {
                                switch item {
                                case .pick(let pick):
                                    Text(pick.pickSelection)
                                    Text(pick.matchup).font(.caption).foregroundStyle(.secondary)
                                case .parlay(let ticket):
                                    Text("\(ticket.displayLegsCount)-leg parlay")
                                    Text(ticket.legs.map(\.pickSelection).joined(separator: ", "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .font(.callout.weight(.semibold))
                            .multilineTextAlignment(.leading).lineLimit(2)
                            .padding(.trailing, width + 8)
                            .opacity(progress).accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier((inHistory ? "history.ticket." : "agent.ticket.") + item.id)
            .accessibilityAction(named: "Add to Watchlist, coming soon") { showWatchlist() }
            .accessibilityActions {
                if canDelete { Button("Delete", role: .destructive) { askToDelete() } }
            }
            if reveal > 0 {
                HStack(spacing: 4) {
                    action("Watchlist", "bookmark", .blue, width: 84) { showWatchlist() }
                        .accessibilityLabel("Add to Watchlist, coming soon")
                    if canDelete {
                        action("Delete", "trash", .appLoss, width: 68) { askToDelete() }
                    }
                }
                .offset(x: width - reveal)
                .allowsHitTesting(opened)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .gesture(TicketPan(isOpen: opened) { x, velocity, state in
            switch state {
            case .began, .changed: drag = x
            case .ended: setOpen(reveal - velocity * 0.12 > width * 0.4)
            default: setOpen(opened)
            }
        })
        .alert("Watchlist is coming soon", isPresented: $watchlist) {
            Button("OK", role: .cancel) {}
        } message: { Text("This ticket hasn’t been saved.") }
        .alert("Delete this ticket?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                guard canDelete, let ownerStore else { return }
                Task { await ownerStore.deleteBetItem(item) }
            }
        } message: {
            switch item {
            case .pick(let pick): Text("Remove \(pick.pickSelection) from this agent’s picks?")
            case .parlay(let parlay): Text("Remove this \(parlay.displayLegsCount)-leg parlay from this agent’s picks?")
            }
        }
    }

    private func action(_ name: String, _ icon: String, _ color: Color, width: CGFloat, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.body.weight(.medium))
                Text(name).font(.caption2.weight(.semibold)).minimumScaleFactor(0.75)
            }
            .frame(width: width, height: 62)
            .foregroundStyle(color)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func askToDelete() { setOpen(false); confirm = true }
    private func showWatchlist() { setOpen(false); watchlist = true }
    private func setOpen(_ value: Bool) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.23)) {
            openRow = value ? item.id : nil
            drag = 0
        }
    }
}


/// An optimistic delete can unmount its row. Keep failures on the presenting
/// surface so rollback and the error message are both visible.
struct TicketDeleteFailure: ViewModifier {
    let store: AgentDetailStore?
    func body(content: Content) -> some View {
        content.alert("Couldn’t delete ticket", isPresented: Binding(
            get: { store?.lastDeleteError != nil },
            set: { if !$0 { store?.lastDeleteError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: { Text(store?.lastDeleteError ?? "") }
    }
}
