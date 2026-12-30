import SwiftUI

/// The three paywall illustrations represent charge here, independent of plan.
struct WatchlistBolt: View {
    let count: Int
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let stage = min(count, 3)
        let art = TierArtwork.bolt(for: stage == 3 ? .pro : stage == 2 ? .premium : .standard)
        Image(art)
            .renderingMode(.original)
            .resizable().scaledToFit()
            .frame(width: 21, height: 32)
            .saturation(stage == 0 ? 0 : 1)
            .opacity(stage == 0 ? 0.78 : 1)
            .brightness(stage == 2 ? 0.10 : 0)
            .id(stage)
            .transition(.opacity)
            .background {
                if stage > 0 && animated && !reduced {
                    // Only the halo breathes. The bolt and count stay still and legible.
                    Circle().fill(.green)
                        .frame(width: 25, height: 25)
                        .blur(radius: 6)
                        .phaseAnimator([false, true]) { halo, bright in
                            halo.opacity(Double(stage) * (bright ? 0.085 : 0.035))
                        } animation: { _ in .easeInOut(duration: 2.8 - Double(stage) * 0.35) }
                }
            }
            .accessibilityHidden(true)
    }
}

/// Triggered by a committed swipe, never by refreshing prices, loading an
/// account, or crossing a game's start time. Matchup sheets confirm locally.
@Observable @MainActor
final class WatchlistFeedback {
    static let shared = WatchlistFeedback()
    enum Source { case picks, profile, history }
    struct Save: Equatable {
        let user: String
        let source: Source
        let id = UUID()
    }
    var save: Save?
    var boltFrame: CGRect?
}

struct WatchlistSaveFeedback: View {
    let user: String
    var inHistory = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var active: WatchlistFeedback.Save?

    var body: some View {
        let feedback = WatchlistFeedback.shared
        GeometryReader { proxy in
            if let active, active.user == user {
                let origin = proxy.frame(in: .global).origin
                // Agent profiles and history have their own toolbars without a bolt.
                let bolt = active.source == .picks
                    ? feedback.boltFrame?.offsetBy(dx: -origin.x, dy: -origin.y) : nil
                ZStack(alignment: .topTrailing) {
                    if let bolt, !bolt.isEmpty {
                        WatchlistLightning(reduced: reduced)
                            .frame(width: 110, height: 80)
                            .position(x: bolt.midX + 12, y: bolt.midY)
                    }
                    SaveToast(reduced: reduced, waitForStrike: bolt != nil)
                        .padding(.horizontal, 16)
                        .offset(y: (bolt?.midY ?? 24) + 32)
                }
                .frame(maxWidth: .infinity, alignment: .topTrailing)
                .id(active.id)
                .task {
                    do { try await Task.sleep(for: .seconds(2.3)) } catch { return }
                    self.active = nil
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: feedback.save) { _, save in
            active = (save?.source == .history) == inHistory ? save : nil
        }
        .onChange(of: user) { active = nil }
        .onChange(of: WatchlistStore.shared.isPresented) { active = nil }
    }
}

private struct SaveToast: View {
    let reduced: Bool
    let waitForStrike: Bool
    @State private var visible = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mint)
            Text("Saved to Watchlist").font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 15).padding(.vertical, 10)
        .background(Color(red: 0.045, green: 0.085, blue: 0.14).opacity(0.97), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.cyan.opacity(0.38)))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        .opacity(visible ? 1 : 0)
        .offset(y: visible || reduced ? 0 : -10)
        .task {
            do {
                if waitForStrike && !reduced { try await Task.sleep(for: .milliseconds(470)) }
                withAnimation(reduced ? .easeOut(duration: 0.18) : .spring(duration: 0.32, bounce: 0.17)) {
                    visible = true
                }
                try await Task.sleep(for: .milliseconds(1550))
                withAnimation(.easeIn(duration: 0.22)) { visible = false }
            } catch { return }
        }
    }
}

private struct WatchlistLightning: View {
    let reduced: Bool
    @State private var start = Date()
    @State private var finished = false

    var body: some View {
        if !finished {
            TimelineView(.animation) { tick in
                let t = tick.date.timeIntervalSince(start)
                Canvas { context, _ in
                    draw(in: &context, time: t)
                }
            }
            .task {
                try? await Task.sleep(for: .seconds(1))
                finished = true
            }
        }
    }

    // The bolt sits at (43, 40) in a small canvas over its end of the glass.
    // Walk from the gear side along both edges and meet at the rounded end.
    private func rim(_ distance: Double, side: Double, jitter: Double = 0) -> CGPoint {
        let r = 22 + jitter
        if distance < 34 { return CGPoint(x: 77 - distance, y: 40 + side * r) }
        let angle = (distance - 34) / 22
        return CGPoint(x: 43 - r * sin(angle), y: 40 + side * r * cos(angle))
    }

    private func draw(in context: inout GraphicsContext, time t: Double) {
        let blue = Color(red: 0.08, green: 0.53, blue: 1)
        let center = CGPoint(x: 43, y: 40)
        let pulse = max(0, 1 - abs(t - 0.43) / 0.29)
        let power = reduced ? 0.35 * sin(.pi * min(1, t)) : pulse
        context.fill(Path(ellipseIn: CGRect(x: 9, y: 6, width: 68, height: 68)),
                     with: .radialGradient(Gradient(colors: [.cyan.opacity(power * 0.58), blue.opacity(0)]),
                                           center: center, startRadius: 0, endRadius: 34))
        guard !reduced else { return }
        for side in [-1.0, 1.0] {
            var rimLight = Path()
            for step in 0...34 {
                let point = rim(Double(step * 2), side: side)
                if step == 0 { rimLight.move(to: point) } else { rimLight.addLine(to: point) }
            }
            let glow = min(1, t * 4) * max(0, 1 - max(0, t - 0.43) * 2)
            context.stroke(rimLight, with: .color(blue.opacity(0.66 * glow)), lineWidth: 1.5)

            let head = t * 190
            let tail = max(0, head - 47)
            if tail < 68 {
                var arc = Path()
                for i in 0...20 {
                    let u = Double(i) / 20
                    let d = tail + (min(head, 68) - tail) * u
                    let jag = sin(d * 2.1 + side * 7) + sin(d * 0.67 - t * 19)
                    let p = rim(d, side: side, jitter: jag * 2.2 * sin(.pi * u))
                    if i == 0 { arc.move(to: p) } else { arc.addLine(to: p) }
                    if i == 9 || i == 15 {
                        arc.addLine(to: rim(d + 3, side: side, jitter: 4))
                        arc.addLine(to: rim(d + 8, side: side, jitter: 7))
                        arc.move(to: p)
                    }
                }
                strike(arc, in: context, blue: blue, intensity: min(1, (68 - tail) / 18))
            }
            if t > 0.35 && t < 0.67 {
                var jump = Path()
                jump.move(to: rim(67, side: side))
                jump.addLine(to: CGPoint(x: 31, y: 40 + side * 6))
                jump.addLine(to: CGPoint(x: 30, y: 40 - side * 2))
                jump.addLine(to: center)
                strike(jump, in: context, blue: blue, intensity: max(0, 1 - abs(t - 0.43) * 5))
            }
        }
    }

    private func strike(_ path: Path, in context: GraphicsContext, blue: Color, intensity: Double) {
        var layer = context
        layer.opacity = intensity
        layer.addFilter(.shadow(color: blue, radius: 4))
        layer.stroke(path, with: .color(blue.opacity(0.55)), lineWidth: 5)
        layer.stroke(path, with: .color(.cyan), lineWidth: 2)
        layer.stroke(path, with: .color(.white), lineWidth: 1)
    }
}
