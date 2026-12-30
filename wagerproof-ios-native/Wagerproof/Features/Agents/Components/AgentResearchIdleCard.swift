import SwiftUI
import WagerproofDesign
#if canImport(UIKit)
import UIKit
#endif

struct SwipeToGeneratePill: View {
    /// `filled` is one solid accent track with a dark knob, for use inside a card.
    enum Style { case track, filled }

    /// Label copy, e.g. "Swipe to get picks".
    let title: String
    /// Agent brand tint — drives the ignition fill + thumb accent.
    var accent: Color
    /// false → static locked capsule, no gesture.
    var isEnabled: Bool = true
    var style: Style = .track
    /// Fired once the swipe crosses the commit threshold.
    let onCommit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var dragProgress: CGFloat = 0
    @State private var confirmed = false
    @State private var lastNotch = 0
    @State private var shimmerPhase: CGFloat = 0

    /// Soft impact generator for the per-notch building haptics, kept warm with
    /// prepare() so the ramp feels tight.
    #if canImport(UIKit)
    private let dragHaptic = UIImpactFeedbackGenerator(style: .soft)
    #endif

    private var height: CGFloat { style == .filled ? 52 : 56 }
    private var commitPoint: CGFloat { style == .filled ? 0.7 : 0.9 }
    private let thumbInset: CGFloat = 4
    private var thumbSize: CGFloat { height - thumbInset * 2 }

    var body: some View {
        Group {
            if isEnabled { slider } else { lockedLabel }
        }
        .frame(height: height)
        .onChange(of: isEnabled) { _, _ in reset() }
        .onChange(of: title) { _, _ in reset() }
    }

    // MARK: Locked

    private var lockedLabel: some View {
        HStack(spacing: 7) {
            Image(systemName: "lock.fill").font(.system(size: 13, weight: .bold))
            Text(title).font(.system(size: 14, weight: .heavy)).lineLimit(1)
        }
        .foregroundStyle(Color.appTextSecondary)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(Color.white.opacity(0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 1))
    }

    // MARK: Slider

    private var slider: some View {
        GeometryReader { proxy in
            let trackW = proxy.size.width
            let maxDrag = max(1, trackW - thumbSize - thumbInset * 2)
            let fillW = dragProgress * maxDrag + thumbSize + thumbInset * 2

            ZStack(alignment: .leading) {
                // 1. Track base.
                if style == .filled {
                    Capsule().fill(LinearGradient(colors: [accent, Color(hex: 0x39D887)], startPoint: .leading, endPoint: .trailing))
                } else {
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))

                    Capsule()
                        .fill(.white.opacity(0.9))
                        .frame(width: fillW)
                        .animation(reduceMotion ? nil : .linear(duration: 0.08), value: dragProgress)
                }

                // 3. Centered label — the SAME glyphs render white on the not-yet
                //    swiped side and black under the bright fill, so the text
                //    appears to recolor as the swipe crosses it. One shimmer
                //    sweep rides over both.
                swipeLabel(fillWidth: fillW)
                    .padding(.leading, style == .filled ? thumbSize : 0)
                    .opacity(confirmed ? 0 : style == .filled ? 1 - dragProgress : 1)
                    .allowsHitTesting(false)

                // 4. Draggable thumb.
                thumb
                    .offset(x: dragProgress * maxDrag + thumbInset)
                    .gesture(dragGesture(maxDrag: maxDrag))
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
        .onAppear {
            #if canImport(UIKit)
            dragHaptic.prepare()
            #endif
            startShimmer()
        }
        // Accessibility: VoiceOver can't swipe a custom slider — expose a plain
        // button action that commits directly.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(style == .filled ? "Starts a review and uses one daily run" : "Swipe to generate today's picks")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if !confirmed { commit() } }
    }

    private var thumb: some View {
        ZStack {
            Circle()
                .fill(style == .filled ? Color(hex: 0x10291E) : .white)
                .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
            Image(systemName: confirmed ? (style == .filled ? "checkmark" : "sparkles") : (style == .filled ? "arrow.right" : "chevron.right"))
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(confirmed || style == .filled ? accent : Color(hex: 0x0B0E0D))
        }
        .frame(width: thumbSize, height: thumbSize)
    }

    // MARK: Shimmer label

    @ViewBuilder private func swipeLabel(fillWidth: CGFloat) -> some View {
        if style == .filled {
            labelText(Color(hex: 0x092B1E))
        } else {
            ZStack {
                labelText(.white.opacity(0.82))
                labelText(.black)
                    .mask(alignment: .leading) { Rectangle().frame(width: fillWidth) }
            }
            .overlay { shimmerSweep.mask { labelText(.white) } }
        }
    }

    private func labelText(_ color: Color) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)   // center within the full track width
    }

    /// Moving highlight band across the glyphs. `.plusLighter` brightens whatever
    /// is beneath, so it reads as a shimmer on both the white and black portions.
    private var shimmerSweep: some View {
        GeometryReader { g in
            let w = g.size.width
            let band = max(70, w * 0.26)
            Rectangle()
                .fill(LinearGradient(colors: [.clear, .white, .clear],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: band)
                .offset(x: shimmerPhase * (w + band) - band)
        }
        .blendMode(.plusLighter)
    }

    private func startShimmer() {
        guard !reduceMotion else { return }
        shimmerPhase = 0
        withAnimation(.linear(duration: 1.7).repeatForever(autoreverses: false)) {
            shimmerPhase = 1
        }
    }

    // MARK: Drag

    private func dragGesture(maxDrag: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !confirmed else { return }
                let p = min(max(value.translation.width / maxDrag, 0), 1)
                dragProgress = p
                // Building haptics: each new notch fires a soft impact whose
                // intensity ramps with the drag (0.35 → 1.0).
                let notch = Int(p * 14)
                if notch != lastNotch {
                    lastNotch = notch
                    #if canImport(UIKit)
                    dragHaptic.impactOccurred(intensity: 0.35 + p * 0.65)
                    dragHaptic.prepare()
                    #endif
                }
            }
            .onEnded { _ in
                guard !confirmed else { return }
                if dragProgress > commitPoint {
                    commit()
                } else {
                    lastNotch = 0
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) {
                        dragProgress = 0
                    }
                    #if canImport(UIKit)
                    UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.5)
                    #endif
                }
            }
    }

    private func commit() {
        confirmed = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { dragProgress = 1 }
        #if canImport(UIKit)
        // Ignition finale: success cue + a heavy impact rumble.
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        #endif
        onCommit()
        // If a request is rejected before the parent swaps to the loading state, unlock a retry.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            if confirmed { reset() }
        }
    }

    private func reset() {
        confirmed = false
        lastNotch = 0
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { dragProgress = 0 }
    }
}
