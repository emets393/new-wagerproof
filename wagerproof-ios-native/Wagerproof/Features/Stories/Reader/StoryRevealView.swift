import SwiftUI
import UIKit
import WagerproofDesign

/// The dramatic opening for a big play: a sealed emblem the user holds to
/// break open, a burst, then the headline and pick before the story itself.
/// Only stories the owner marks for it get one (`stories.dramatic_intro`);
/// every other notification goes straight to the story.
/// See `.claude/docs/36_edge_stories.md`.
struct StoryRevealView: View {
    let kicker: String          // "MAJOR EDGE"
    let context: String         // "NBA · Tonight"
    let headline: String
    /// nil for an information-only story.
    let pickTitle: String?
    /// Plays the hold by itself. Screenshot and recording runs only.
    var autoplay = false
    let onFinished: () -> Void

    private enum Stage { case arriving, sealed, bursting, revealed }

    @State private var stage: Stage = .arriving
    @State private var hold = 0.0            // 0...1 while the user presses
    @State private var holding = false
    @State private var burstAt: Date?
    @State private var spin = false
    @State private var breathe = false
    @State private var lineWidth: CGFloat = 0
    @State private var showKicker = false
    @State private var showHeadline = false
    @State private var showPick = false
    @State private var flash = 0.0
    @State private var ticker: Timer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let green = Color.appPrimary

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            RadialGradient(colors: [green.opacity(stage == .arriving ? 0 : 0.22 + 0.25 * hold), .clear],
                           center: .center, startRadius: 0, endRadius: 420)
                .ignoresSafeArea()
                .animation(.easeOut(duration: 0.8), value: stage)

            if let burstAt, !reduceMotion {
                BurstField(start: burstAt, color: green).ignoresSafeArea().allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                Spacer()
                if stage == .revealed { revealed } else { sealed }
                Spacer()
                footer.padding(.bottom, 44)
            }
            .padding(.horizontal, 26)

            Color.white.opacity(flash).ignoresSafeArea().allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .gesture(holdGesture)
        .onAppear(perform: arrive)
        .onDisappear { ticker?.invalidate() }
        .statusBarHidden()
    }

    // MARK: Sealed

    private var sealed: some View {
        VStack(spacing: 30) {
            // A line of light opens across the screen before anything else shows.
            Rectangle()
                .fill(LinearGradient(colors: [.clear, green, .clear], startPoint: .leading, endPoint: .trailing))
                .frame(width: lineWidth, height: 2)
                .opacity(stage == .arriving ? 1 : 0)

            ZStack {
                ring(size: 250, dash: [2, 14], speed: 26, reverse: false).opacity(0.5)
                ring(size: 206, dash: [38, 16], speed: 14, reverse: true).opacity(0.75)
                ring(size: 164, dash: [4, 7], speed: 9, reverse: false)

                // Fills as they hold; the seal breaks when it closes.
                Circle()
                    .trim(from: 0, to: hold)
                    .stroke(green, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 128, height: 128)
                    .shadow(color: green, radius: 12 * hold)

                Circle()
                    .fill(RadialGradient(colors: [green.opacity(0.55), green.opacity(0.08)],
                                         center: .center, startRadius: 0, endRadius: 60))
                    .frame(width: 112, height: 112)
                    .scaleEffect((breathe ? 1.05 : 0.95) + 0.12 * hold)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 46, weight: .black))
                    .foregroundStyle(.white)
                    .shadow(color: green, radius: 16)
                    .scaleEffect(1 + 0.25 * hold)
            }
            .scaleEffect(stage == .bursting ? 0.2 : stage == .arriving ? 0.6 : 1)
            .opacity(stage == .sealed ? 1 : 0)
            .offset(x: holding ? CGFloat.random(in: -2...2) * hold : 0)

            VStack(spacing: 10) {
                Text(kicker)
                    .font(.system(size: 15, weight: .heavy))
                    .tracking(6)
                    .foregroundStyle(green)
                Text(context)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.appTextSecondary)
            }
            .opacity(showKicker && stage == .sealed ? 1 : 0)
            .offset(y: showKicker ? 0 : 10)
        }
    }

    private func ring(size: CGFloat, dash: [CGFloat], speed: Double, reverse: Bool) -> some View {
        Circle()
            .stroke(green, style: StrokeStyle(lineWidth: 1.5, dash: dash))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spin ? (reverse ? -360 : 360) : 0))
            .animation(reduceMotion ? nil : .linear(duration: speed / (1 + 3 * hold)).repeatForever(autoreverses: false), value: spin)
    }

    // MARK: Revealed

    private var revealed: some View {
        VStack(spacing: 22) {
            Text(kicker)
                .font(.system(size: 13, weight: .heavy))
                .tracking(5)
                .foregroundStyle(green)
                .opacity(showHeadline ? 1 : 0)

            Text(headline)
                .font(.system(size: 34, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .minimumScaleFactor(0.7)
                .scaleEffect(showHeadline ? 1 : 1.5)
                .opacity(showHeadline ? 1 : 0)
                .blur(radius: showHeadline ? 0 : 12)

            if let pickTitle {
                VStack(spacing: 6) {
                    Text("THE PLAY")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(2)
                        .foregroundStyle(green)
                    Text(pickTitle)
                        .font(.system(size: 22, weight: .heavy))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 16)
                .background(green.opacity(0.14), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(green, lineWidth: 1.5))
                .shadow(color: green.opacity(0.5), radius: 22)
                .offset(y: showPick ? 0 : 40)
                .opacity(showPick ? 1 : 0)
            }
        }
    }

    private var footer: some View {
        Group {
            if stage == .sealed {
                Text(holding ? "Keep holding…" : "Press and hold to open")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .opacity(showKicker ? (breathe ? 1 : 0.55) : 0)
            } else if stage == .revealed {
                Button("Skip") { finish() }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
                    .frame(minWidth: 88, minHeight: 44)
                    .opacity(showPick || pickTitle == nil ? 1 : 0)
            }
        }
        .frame(height: 44)
    }

    // MARK: Choreography

    private var holdGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in if stage == .sealed, !holding { beginHold() } }
            .onEnded { _ in if stage == .sealed { cancelHold() } }
    }

    private func arrive() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        withAnimation(.easeOut(duration: 0.55)) { lineWidth = 320 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) { stage = .sealed }
            spin = true
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { breathe = true }
            withAnimation(.easeOut(duration: 0.5).delay(0.25)) { showKicker = true }
            if autoplay { DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { beginHold() } }
        }
    }

    private func beginHold() {
        guard stage == .sealed else { return }
        holding = true
        let tap = UIImpactFeedbackGenerator(style: .rigid)
        var tick = 0
        ticker?.invalidate()
        // The haptic ticks tighten as the ring closes, like a spring winding up.
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { timer in
            hold = min(1, hold + 1.0 / (60 * 1.35))
            tick += 1
            let every = max(3, Int(14 - 11 * hold))
            if tick % every == 0 { tap.impactOccurred(intensity: 0.35 + 0.65 * hold) }
            if hold >= 1 { timer.invalidate(); burst() }
        }
    }

    private func cancelHold() {
        guard holding, hold < 1 else { return }
        ticker?.invalidate()
        holding = false
        withAnimation(.easeOut(duration: 0.35)) { hold = 0 }
    }

    private func burst() {
        holding = false
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1)
        burstAt = Date()
        withAnimation(.easeIn(duration: 0.12)) { stage = .bursting; flash = reduceMotion ? 0 : 0.85 }
        withAnimation(.easeOut(duration: 0.6).delay(0.12)) { flash = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            stage = .revealed
            withAnimation(.spring(response: 0.5, dampingFraction: 0.62)) { showHeadline = true }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.75).delay(0.55)) { showPick = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
            // Long enough to read the headline, short enough to stay a prelude.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { finish() }
        }
    }

    @State private var finished = false
    private func finish() {
        guard !finished else { return }
        finished = true
        onFinished()
    }
}

/// Sparks and a shockwave thrown outward when the seal breaks.
private struct BurstField: View {
    let start: Date
    let color: Color

    private struct Spark { let angle: Double; let speed: Double; let size: Double; let life: Double }
    private let sparks: [Spark] = (0..<90).map { _ in
        Spark(angle: .random(in: 0..<(2 * .pi)), speed: .random(in: 180...760),
              size: .random(in: 1.5...5), life: .random(in: 0.7...1.6))
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSince(start)
                guard t >= 0, t < 1.8 else { return }
                let center = CGPoint(x: size.width / 2, y: size.height / 2)

                // Two rings racing outward.
                for (delay, width) in [(0.0, 3.0), (0.12, 1.5)] {
                    let p = (t - delay) / 0.9
                    guard p > 0, p < 1 else { continue }
                    let r = 40 + 620 * (1 - pow(1 - p, 3))
                    let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                    ctx.stroke(Path(ellipseIn: rect), with: .color(color.opacity(1 - p)), lineWidth: width)
                }
                for s in sparks {
                    let p = t / s.life
                    guard p < 1 else { continue }
                    // Fast out of the gate, then drifting and sinking.
                    let d = s.speed * (1 - pow(1 - p, 2.4)) * s.life * 0.55
                    let x = center.x + cos(s.angle) * d
                    let y = center.y + sin(s.angle) * d + 120 * p * p
                    let rect = CGRect(x: x - s.size / 2, y: y - s.size / 2, width: s.size, height: s.size)
                    ctx.fill(Path(ellipseIn: rect), with: .color((p < 0.25 ? Color.white : color).opacity(1 - p)))
                }
            }
        }
    }
}
