import SwiftUI
import WagerproofDesign
import WagerproofModels

/// One clock per visible face. State changes sample the in-flight pose, even
/// when a second change arrives before the first transition has finished.
struct AgentMascot: View {
    enum Mode { case row, featured, intro }
    typealias Activity = AgentAction
    let index: Int
    let color: Color
    let size: CGFloat
    var mode: Mode = .row
    var identity = ""
    var activity: Activity = .idle
    var reaction: Int = 0
    var continuous = false

    private struct Cue: Equatable {
        let action: AgentAction
        let reaction: Int
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @Environment(\.rosterMotionEnabled) private var enabled
    @State private var clock = FaceClock()
    @State private var visible = false

    private var compact: Bool { mode == .row && size < 80 }
    private var action: AgentAction { mode == .intro ? .intro : activity }
    private var running: Bool { visible && enabled && scene == .active && !reduceMotion }

    var body: some View {
        let shape = AgentProjection.safeIndex(index)
        let tint = AgentSilhouette.contrasting(color)
        let seed = identity.utf8.reduce(continuous ? 0 : shape * 53) { ($0 * 31 + Int($1)) % 997 }
        let fps: Double = compact && (action == .idle || action == .waiting) ? 24 : 60
        let appearance = Appearance(sprite: shape, tint: tint)
        let track = clock
        return TimelineView(.animation(minimumInterval: 1 / fps, paused: !running)) { tick in
            let time = track.time(tick.date)
            let age = max(0, time - track.eventStart)
            let pose = track.sample(time, seed, action, compact, reduceMotion)
            let amount = reduceMotion ? 1 : FaceClock.ease((time - track.swatchStart) / track.morphDuration)
            let ink = track.ink(tint, amount)
            Canvas { context, _ in
                context.translateBy(x: size * 0.8, y: size * 0.8)
                context.scaleBy(x: size / 100, y: size / 100)
                if action == .building {
                    let form = AgentChoreography.formation(age, target: shape, reduced: reduceMotion)
                    let pigment = ink.mix(with: .white, by: 0.46 * (1 - form.tint))
                    let opening = reduceMotion ? 1 : FaceClock.ease(age / 0.24)
                    if opening < 1 {
                        draw(&context, pose, form.from, shape, opening, ink.mix(with: pigment, by: opening), age)
                    } else {
                        draw(&context, pose, form.to, form.from, form.fraction, pigment, age)
                    }
                } else {
                    draw(&context, pose, shape, nil, amount, ink, age, weights: amount < 1 ? track.weights : nil)
                }
            }
            .frame(width: size * 1.6, height: size * 1.6)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { visible = true }
        .onDisappear { visible = false; clock.play(false) }
        .onChange(of: running, initial: true) { _, active in clock.play(active) }
        .onChange(of: Cue(action: action, reaction: reaction)) { old, new in
            clock.transition(from: old.action, to: new.action, seed: seed, compact: compact,
                             reduced: reduceMotion, reaction: new.reaction)
        }
        .onChange(of: appearance) { old, _ in
            clock.retarget(from: old, duration: continuous ? 0.46 : 0.32, reduced: reduceMotion)
        }
    }

    private struct Appearance: Equatable {
        let sprite: Int
        let tint: Color
    }

    private struct FaceClock {
        var epoch: Date?
        var accumulated = 0.0
        var eventStart = 0.0
        var swatchStart = -1.0
        var morphDuration = 0.32
        var startTint: Color?
        var weights: [Double]?

        func ink(_ tint: Color, _ amount: Double) -> Color {
            guard let startTint, amount < 1 else { return tint }
            return startTint.mix(with: tint, by: amount)
        }

        // Snapshot the displayed silhouette, even when another edit interrupts
        // a morph. Project the weights again each frame as the head turns.
        mutating func retarget(from old: Appearance, duration: Double, reduced: Bool) {
            let now = time(.now)
            let fraction = reduced ? 1 : Self.ease((now - swatchStart) / morphDuration)
            startTint = ink(old.tint, fraction)
            weights = AgentProjection.sourceWeights(weights, toward: old.sprite, fraction: fraction)
            swatchStart = now
            morphDuration = duration
        }
        var origin: AgentFrame?
        var anchor: AgentFrame?
        var duration = 0.24
        var sequence = 0

        static func ease(_ t: Double) -> Double {
            let p = min(1, max(0, t))
            return p * p * (3 - 2 * p)
        }
        func time(_ now: Date) -> Double {
            accumulated + max(0, epoch.map { now.timeIntervalSince($0) } ?? 0)
        }
        mutating func play(_ active: Bool) {
            if active {
                if epoch == nil { epoch = .now }
            } else if epoch != nil {
                accumulated = time(.now)
                epoch = nil
            }
        }
        func sample(_ t: Double, _ seed: Int, _ action: AgentAction, _ compact: Bool, _ reduced: Bool) -> AgentFrame {
            let age = max(0, t - eventStart)
            let target = AgentChoreography.frame(time: t, seed: seed, action: action, age: age,
                                                 compact: compact, reduced: reduced, reaction: sequence)
            guard !reduced, let origin, age < duration else { return target }
            return origin.blend(to: target, fraction: Self.ease(age / duration), anchor: anchor)
        }
        mutating func transition(from old: AgentAction, to new: AgentAction, seed: Int, compact: Bool,
                                 reduced: Bool, reaction: Int) {
            let t = time(.now)
            origin = sample(t, seed, old, compact, reduced)
            sequence = reaction
            eventStart = t
            let enteringSymbol = new == .blocked || new == .thinking || new == .alerting
            let leavingSymbol = old == .blocked || old == .thinking || old == .alerting
            anchor = AgentChoreography.frame(time: t, seed: seed, action: new, age: 0,
                                               compact: compact, reduced: reduced, reaction: sequence)
            if leavingSymbol, let last = origin, max(last.dots, last.mark) > 0.95 {
                origin?.yaw = -150
                // Enter from the left even if the new gaze is right of center.
                anchor?.yaw = 0
            }
            switch new {
            case .typingLeft, .typingRight, .tuneUp, .tuneDown: duration = 0.075
            case .bounce: duration = 0.06
            default: duration = enteringSymbol ? 0.075 : (leavingSymbol ? 0.38 : 0.24)
            }
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ pose: AgentFrame, _ shape: Int,
                      _ previous: Int?, _ amount: Double, _ tint: Color, _ age: Double, weights: [Double]? = nil) {
        var f = pose
        if f.signal > 0 {
            drawAgentSignal(&ctx, action: action, age: age, color: tint, strength: f.signal)
            if f.signal >= 1 { return }
        }
        if f.mark > 0 {
            var c = ctx
            c.translateBy(x: 0, y: 12)
            c.scaleBy(x: f.mark, y: f.mark)
            c.translateBy(x: 0, y: -12)
            c.fill(Self.stem, with: .color(tint.opacity(f.mark)))
        }
        if f.dots > 0 {
            for i in [0, 2] {
                let beat = Self.beat(f.wave, i)
                let r = (8.5 + 2.1 * beat) * f.dots
                let x = Double(i - 1) * 28 * f.dots
                let circle = CGRect(x: x - r, y: -3.8 * beat - r, width: 2 * r, height: 2 * r)
                ctx.fill(Path(ellipseIn: circle), with: .color(tint.opacity((0.52 + 0.48 * beat) * f.dots)))
            }
            let settle = FaceClock.ease((f.dots - 0.985) / 0.015)
            let middle = Self.beat(f.wave, 1)
            let pulse = (8.5 + 2.1 * middle) / 48
            f.scaleX += (pulse - f.scaleX) * settle
            f.scaleY += (pulse - f.scaleY) * settle
            f.y -= 3.8 * middle * settle
        }
        if f.spark > 0 {
            for i in 0..<16 {
                let angle = Double(i) * .pi / 8 + f.orbit
                let d = Double(27 + (i * 7) % 32) * f.spark
                let r = 1.5 + Double(i % 3)
                let circle = CGRect(x: d * cos(angle) - r, y: d * sin(angle) - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: circle), with: .color(tint.opacity(f.spark)))
            }
        }
        ctx.translateBy(x: f.x, y: f.y)
        if f.trails > 0.01 { trails(&ctx, f, front: false) }
        let camera = AgentProjection(f)
        // On the way out of the demo, finish interpolating the silhouette
        // back to the circle along with the eyes and pose.
        let intro = action == .intro || action == .morphPreview || f.morph > 0
        let path = camera.body(shape, previous: previous, amount: amount, intro: intro, weights: weights)
        let opacity = (1 - 0.48 * (1 - Self.beat(f.wave, 1)) * f.dots) * (1 - f.signal)
        ctx.fill(path, with: .color(tint.opacity(opacity)))
        let fade = max(f.mark, f.dots, f.collapse, f.signal)
        if fade < 1 {
            var face = ctx
            face.clip(to: path)
            face.fill(camera.eyes(shape, previous: previous, amount: amount, intro: intro, weights: weights),
                      with: .color(.white.opacity(1 - fade)))
        }
        if f.trails > 0.01 { trails(&ctx, f, front: true) }
    }

    private static func beat(_ wave: Double, _ index: Int) -> Double {
        let v = max(0, cos(2 * .pi * (wave - Double(index) / 3)))
        return v * v
    }

    private static let stem = Path { path in
        path.move(to: CGPoint(x: -6.5, y: -22))
        path.addCurve(to: CGPoint(x: 6.5, y: -22), control1: CGPoint(x: -7.3, y: -31),
                      control2: CGPoint(x: 7.3, y: -31))
        path.addLine(to: CGPoint(x: 3.8, y: 9))
        path.addCurve(to: CGPoint(x: -3.8, y: 9), control1: CGPoint(x: 3.5, y: 14),
                      control2: CGPoint(x: -3.5, y: 14))
        path.closeSubpath()
    }

    private static let rainbow: [Color] = {
        let swatches = [0xFF6991, 0xFFAE68, 0xD4ED5A, 0x49EC94, 0x48E5D8, 0x669FFF, 0xBF7EFF, 0xF78CDD]
        let palette = swatches.map { Color(hex: $0) }
        return (0..<256).map { i in
            palette[i / 32].mix(with: palette[(i / 32 + 1) % 8], by: Double(i % 32) / 32)
        }
    }()

    /// Split a band at the horizon so only its near half can cross the face.
    /// A work turn gets one banked sweep. A finish travels on three planes.
    private func trails(_ ctx: inout GraphicsContext, _ f: AgentFrame, front: Bool) {
        let steps = compact ? 26 : 46
        let strands = f.bands == 1 ? 3 : (compact ? 1 : 2)
        for plane in 0..<f.bands {
            var c = ctx
            c.rotate(by: .degrees(f.bank + 60 * Double(plane)))
            for strand in 0..<strands {
                let r = 61 + 4 * Double(strand)
                let head = f.orbit - Double(plane) * 2.09 - Double(strand) * 0.22
                let hue = Int(f.orbit * 24) + plane * 87 + strand * 42
                var point = CGPoint(x: r * cos(head), y: 0.30 * r * sin(head))
                for i in 1...steps {
                    let u = Double(i) / Double(steps)
                    let a = head - u * 3.7 * f.trails
                    let next = CGPoint(x: r * cos(a), y: 0.30 * r * sin(a))
                    if (point.y + next.y > 0) == front {
                        let width = (f.bands == 1 ? 8.7 : 7.4) * (1 - 0.94 * u * u) * f.trails
                        var path = Path()
                        path.move(to: point)
                        path.addLine(to: next)
                        let color = Self.rainbow[(hue - Int(u * 117)) & 255]
                        c.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
                    }
                    point = next
                }
            }
        }
    }
}
