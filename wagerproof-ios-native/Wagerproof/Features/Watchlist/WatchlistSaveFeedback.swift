import SwiftUI
import UIKit
import WagerproofDesign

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
        let rowY: CGFloat?
        let id = UUID()
    }
    var save: Save?
    var boltFrame: CGRect?
}

struct WatchlistSaveFeedback: View {
    let user: String
    var inHistory = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var pending: WatchlistFeedback.Save?
    @State private var active: WatchlistFeedback.Save?

    var body: some View {
        let feedback = WatchlistFeedback.shared
        GeometryReader { proxy in
            if let active, active.user == user {
                let origin = proxy.frame(in: .global).origin
                // Agent profiles and history have their own toolbars without a bolt.
                let bolt = active.source == .picks
                    ? feedback.boltFrame?.offsetBy(dx: -origin.x, dy: -origin.y) : nil
                ZStack {
                    if !reduced, let bolt, !bolt.isEmpty {
                        WatchlistLightning(bolt: bolt, rowY: active.rowY.map { $0 - origin.y },
                                           count: WatchlistStore.shared.upcomingCount(for: user))
                    }
                    SaveToast(reduced: reduced, waitForStrike: bolt != nil && !reduced)
                        .padding(.horizontal, 16)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .id(active.id)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: feedback.save) { _, save in
            pending = (save?.source == .history) == inHistory ? save : nil
        }
        .onChange(of: user) { pending = nil }
        .onChange(of: WatchlistStore.shared.isPresented) { pending = nil }
        .task(id: pending) {
            active = nil
            guard let pending else { return }
            do {
                // Let the native swipe retract and the new count settle before
                // starting the flight, especially when the toolbar changes width.
                if pending.source == .picks && !reduced { try await Task.sleep(for: .milliseconds(190)) }
                active = pending
                try await Task.sleep(for: WatchlistToast.duration + .milliseconds(550))
                active = nil
            } catch { return }
        }
    }
}

struct WatchlistToast: View {
    static let savedMessage = "Saved to Watchlist"
    static let duration = Duration.milliseconds(950)
    var message = Self.savedMessage

    var body: some View {
        HStack(spacing: 8) {
            if message == Self.savedMessage {
                Image(systemName: "checkmark").fontWeight(.bold)
            }
            Text(message).multilineTextAlignment(.center)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .liquidGlassBackground(in: Capsule())
    }
}

private let strikeTime: TimeInterval = 0.30

private struct SaveToast: View {
    let reduced: Bool
    let waitForStrike: Bool
    @State private var visible = false

    var body: some View {
        WatchlistToast()
            .opacity(visible ? 1 : 0)
            .scaleEffect(visible || reduced ? 1 : 0.96)
            .task {
                do {
                    if waitForStrike { try await Task.sleep(for: .seconds(strikeTime)) }
                    withAnimation(.easeOut(duration: 0.14)) { visible = true }
                    try await Task.sleep(for: WatchlistToast.duration)
                    withAnimation(.easeIn(duration: 0.15)) { visible = false }
                } catch { return }
            }
    }
}

/// A short discharge runs from the saved row to the bolt. Confine the canvas
/// to the trailing edge and stop drawing as soon as the last sparks die.
struct WatchlistLightning: View {
    let bolt: CGRect
    let rowY: CGFloat?
    let count: Int
    var haptics = true
    var speed: Double = 1
    @State private var start = Date()
    @State private var finished = false

    var body: some View {
        if !finished {
            GeometryReader { proxy in
                let margin = min(proxy.size.width, max(0, bolt.midX - 76))
                let bottom = min(proxy.size.height, max(bolt.midY + 96, rowY ?? bolt.midY + 140))
                let target = CGPoint(x: bolt.midX - margin, y: 64)
                let height = max(180, bottom - bolt.midY + 84)
                TimelineView(.animation) { tick in
                    let elapsed = max(0, tick.date.timeIntervalSince(start)) * speed
                    let hit = elapsed - strikeTime
                    let kick = hit < 0.205 ? sin(max(0, hit + 0.035) / 0.24 * .pi) : 0
                    ZStack(alignment: .topLeading) {
                        Canvas { context, size in
                            Discharge(context: context, target: target).draw(size: size, time: elapsed)
                        }
                        if kick > 0 {
                            WatchlistBolt(count: count, animated: false)
                                .brightness(kick * 0.68)
                                .shadow(color: .cyan, radius: 5)
                                .scaleEffect(1 + 0.34 * kick)
                                .opacity(min(1, kick * 4))
                                .position(target)
                        }
                    }
                }
                .frame(width: proxy.size.width - margin, height: height)
                .offset(x: margin, y: bolt.midY - 64)
            }
            .task {
                do {
                    if haptics { try await playZap() }
                    try await waitForFrame(at: 1.05)
                    finished = true
                } catch { return } // A new save or dismissal cancels the remaining pulses.
            }
        }
    }

    private func waitForFrame(at time: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(max(0, time / speed + start.timeIntervalSinceNow)))
    }

    // A light charge, a crisp strike at the toolbar, then a softer spark.
    private func playZap() async throws {
        let spark = UIImpactFeedbackGenerator(style: .light)
        let strike = UIImpactFeedbackGenerator(style: .rigid)
        spark.prepare()
        try await waitForFrame(at: strikeTime - 0.14)
        spark.impactOccurred(intensity: 0.45)
        strike.prepare()
        try await waitForFrame(at: strikeTime)
        strike.impactOccurred(intensity: 0.95)
        spark.prepare()
        try await waitForFrame(at: strikeTime + 0.08)
        spark.impactOccurred(intensity: 0.25)
    }
}

private struct Discharge {
    let context: GraphicsContext
    let target: CGPoint
    private let blue = Color(red: 0.08, green: 0.39, blue: 1)
    private let ice = Color(red: 0.35, green: 0.91, blue: 1)

    func draw(size: CGSize, time t: Double) {
        // The leading tip accelerates as it hooks inward under the toolbar.
        if t < 0.44 {
            let head = min(1, pow(t / strikeTime, 1.25))
            let tail = max(0, (t - 0.12) / 0.32)
            let length = size.height - target.y - 20
            let span = min(0.84, 112 / length)
            func point(_ u: Double) -> CGPoint {
                let bend = max(0, 1 - (1 - u) / span)
                let x = size.width - 17 - (size.width - 17 - target.x) * bend * bend
                    - 8 * sin(u * 2 * .pi) * (1 - bend)
                return CGPoint(x: x, y: target.y + length * (1 - u) + 7 * u)
            }
            if head > tail {
                let steps = max(3, Int((head - tail) * length / 4))
                let line = (0...steps).map { point(tail + (head - tail) * Double($0) / Double(steps)) }
                arc(line, time: t, seed: 5, power: min(1, (1 - tail) * 4))
                glow(at: point(head), radius: 13, power: 0.95)
            }
        }

        let hit = t - strikeTime
        guard hit > 0 else { return }
        let pulse = exp(-hit * 5)
        glow(at: target, radius: 54, power: pulse)
        // Sweep the rounded glass in two directions at different speeds.
        for direction in [-1.0, 1.0] {
            let phase = hit / (direction < 0 ? 0.36 : 0.49)
            guard phase < 1 else { continue }
            let end = min(1, phase * 1.65)
            let start = max(0, (phase - 0.32) / 0.68)
            let points = (0...22).map { index -> CGPoint in
                let u = start + (end - start) * Double(index) / 22
                let angle = .pi + direction * min(1, u / 0.56) * .pi / 2
                return CGPoint(x: target.x + 22 * cos(angle) + max(0, u - 0.56) * 75,
                               y: target.y + 22 * sin(angle))
            }
            arc(points, time: hit, seed: direction * 13, power: 1 - phase * phase)
        }
        sparks(time: hit)
    }

    // Sample a continuous noise field so the forks stay attached as the
    // stroke moves. Thin white cores sit over a softer cobalt corona.
    private func arc(_ line: [CGPoint], time: Double, seed: Double, power: Double) {
        var main = Path(), forks = Path()
        for (i, point) in line.enumerated() {
            let u = Double(i) / Double(line.count - 1)
            let d = point.x * 0.8 + point.y + seed
            let amp = min(1, u * 5, (1 - u) * 5)
            let dx = 3.5 * sin(d * 0.24 + time * 28) + 2.1 * cos(d * 0.93 - time * 20)
            let dy = 2.6 * cos(d * 0.52 + time * 24) + 1.3 * sin(d * 1.65)
            let p = CGPoint(x: point.x + amp * dx, y: point.y + amp * dy)
            if i == 0 { main.move(to: p) } else { main.addLine(to: p) }
            if i % 11 == 5 {
                let side = sin(Double(i) + seed) < 0 ? -1.0 : 1.0
                forks.move(to: p)
                forks.addLine(to: CGPoint(x: p.x + side * 7, y: p.y + 3))
                forks.addLine(to: CGPoint(x: p.x + side * 6, y: p.y + 6))
                forks.addLine(to: CGPoint(x: p.x + side * 14 + dx, y: p.y + 12 + dy))
            }
        }
        var layer = context
        layer.opacity = power
        layer.stroke(main, with: .color(blue.opacity(0.10)), style: .init(lineWidth: 13, lineJoin: .round))
        layer.stroke(main, with: .color(blue.opacity(0.17)), style: .init(lineWidth: 8, lineJoin: .round))
        layer.stroke(forks, with: .color(ice.opacity(0.76)), lineWidth: 0.8)
        layer.stroke(main, with: .color(blue.opacity(0.5)), style: .init(lineWidth: 5, lineJoin: .round))
        layer.stroke(main, with: .color(ice), style: .init(lineWidth: 2.1, lineJoin: .round))
        layer.stroke(main, with: .color(.white), style: .init(lineWidth: 1, lineJoin: .round))
    }

    private func glow(at point: CGPoint, radius: Double, power: Double) {
        let area = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        let colors = [Color.white.opacity(power), ice.opacity(power * 0.72), blue.opacity(power * 0.45), blue.opacity(0)]
        context.fill(Path(ellipseIn: area), with: .radialGradient(Gradient(colors: colors),
                     center: point, startRadius: 0, endRadius: radius))
    }

    private func sparks(time: Double) {
        for i in 0..<16 {
            let angle = Double(i) * 2.4
            let life = time / (0.32 + Double(i % 5) * 0.09)
            guard life < 1 else { continue }
            let speed = 32 + 23 * abs(sin(angle * 3))
            let distance = 10 + speed * (1 - pow(1 - life, 3))
            func point(_ r: Double) -> CGPoint {
                CGPoint(x: target.x + r * cos(angle), y: target.y + r * sin(angle) + 40 * time * time)
            }
            var spark = Path()
            spark.move(to: point(distance - (1 - life) * 6))
            spark.addLine(to: point(distance))
            context.stroke(spark, with: .color((i.isMultiple(of: 3) ? .white : ice).opacity(1 - life)),
                           style: .init(lineWidth: 1.4 * (1 - life), lineCap: .round))
        }
    }
}
