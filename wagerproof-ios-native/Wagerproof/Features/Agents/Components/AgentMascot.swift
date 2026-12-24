import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

extension EnvironmentValues {
    @Entry var secondaryPickPortrait = false
}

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
    /// Leaderboard place. Gold, silver and bronze, then a quiet circlet.
    var crownRank: Int?
    var pickID: String?
    /// A massive signal. The head burns, and the fire replaces any crown.
    var hasFire = false

    private struct Cue: Equatable {
        let action: AgentAction
        let reaction: Int
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @Environment(\.rosterMotionEnabled) private var enabled
    @Environment(\.secondaryPickPortrait) private var secondaryPickPortrait
    @State private var clock = FaceClock()
    @State private var visible = false

    // The tab bubble aggregates work. This one follows only this face, including
    // manual checks and automatic jobs that finish at different times.
    private var checking: Bool {
        // Offscreen rows can stay mounted under a pushed detail. Suspend
        // their dot timelines along with the face animation.
        visible && enabled && scene == .active && !identity.isEmpty && size >= 32
            && AgentActivityStore.shared.isChecking(agentId: identity)
    }

    private var compact: Bool { mode == .row && size < 80 }
    // Fire takes the crown's place. Both at once crowd a 34-point head.
    private var wornRank: Int? { hasFire ? nil : crownRank }
    private var action: AgentAction { mode == .intro ? .intro : activity }
    private var running: Bool { visible && enabled && scene == .active && !reduceMotion }

    // Draw in the existing face clock so offscreen agents pause the entire trail.
    private func sleepTrail(_ context: GraphicsContext, age: Double, seed: Int) {
        for i in 0..<3 {
            let phase = reduceMotion ? 0.16 + Double(i) / 3 :
                (age / 3.6 + Double(seed % 71) / 71 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            var ink = context
            ink.opacity = min(1, phase * 7, (1 - phase) * 4) * 0.9
            ink.translateBy(x: (wornRank == nil ? -30 : -39) - 15 * phase + 3 * sin(phase * 6.28), y: -15 - 44 * phase)
            ink.rotate(by: .degrees(12 - 27 * phase))
            let r = 2.7 + 4.2 * phase
            let z = Path { p in
                p.move(to: CGPoint(x: -r, y: -r))
                p.addLine(to: CGPoint(x: r, y: -r))
                p.addLine(to: CGPoint(x: -r, y: r))
                p.addLine(to: CGPoint(x: r, y: r))
            }
            ink.stroke(z, with: .color(Color.appTextPrimary), style: StrokeStyle(lineWidth: r * 0.52, lineCap: .round, lineJoin: .round))
        }
    }

    var body: some View {
        let shape = AgentProjection.safeIndex(index)
        let tint = AgentSilhouette.contrasting(color)
        let seed = (identity + (pickID ?? "")).utf8.reduce(continuous ? 0 : shape * 53) { ($0 * 31 + Int($1)) % 997 }
        let quiet = compact && (action == .idle || action == .waiting || action == .sleeping)
        // Rising flames need a slightly finer beat than a resting gaze.
        // The partially hidden faces keep moving at half the leading face's
        // cadence. A full stack costs two faces' worth of animation ticks.
        let baseFPS: Double = pickID != nil || quiet ? (hasFire ? 30 : 24) : 60
        let fps = secondaryPickPortrait ? baseFPS / 2 : baseFPS
        let appearance = Appearance(sprite: shape, tint: tint)
        let track = clock
        // A crown stands above the head and needs headroom for a hop.
        let room: CGFloat = hasFire ? 2.3 : (wornRank == nil ? 1.6 : 2.1)
        let shines = running && (1...3).contains(wornRank ?? 0)
        return TimelineView(.animation(minimumInterval: 1 / fps, paused: !running)) { tick in
            let time = track.time(tick.date)
            let age = max(0, time - track.eventStart)
            let pose = pickID != nil
                ? AgentChoreography.pickGaze(time, seed: seed, reduced: reduceMotion)
                : track.sample(time, seed, action, compact, reduceMotion)
            let amount = reduceMotion ? 1 : FaceClock.ease((time - track.swatchStart) / track.morphDuration)
            let ink = track.ink(tint, amount)
            let glint = shines ? AgentCrown.glint(time, seed: seed) : nil
            Canvas { context, _ in
                context.translateBy(x: size * room / 2, y: size * room / 2)
                context.scaleBy(x: size / 100, y: size / 100)
                if action == .building {
                    let form = AgentChoreography.formation(age, target: shape, reduced: reduceMotion)
                    let pigment = ink.mix(with: .white, by: 0.46 * (1 - form.tint))
                    let opening = reduceMotion ? 1 : FaceClock.ease(age / 0.24)
                    if opening < 1 {
                        draw(&context, pose, form.from, shape, opening, ink.mix(with: pigment, by: opening), age, glint: glint)
                    } else {
                        draw(&context, pose, form.to, form.from, form.fraction, pigment, age, glint: glint)
                    }
                } else {
                    draw(&context, pose, shape, nil, amount, ink, age, weights: amount < 1 ? track.weights : nil, glint: glint,
                         fire: hasFire ? AgentFire(time: time, seed: seed, still: reduceMotion) : nil)
                }
                if action == .sleeping {
                    sleepTrail(context, age: age, seed: seed)
                }
            }
            .frame(width: size * room, height: size * room)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay(alignment: .topTrailing) {
            if checking {
                AgentThinkingDots(individual: true)
                    // Feed portraits sit flush with the matchup transition's
                    // clip edge. Keep all three dots within the tappable row.
                    .scaleEffect(action == .lookLeft ? 0.70 : (size < 50 ? 0.8 : 1))
                    .offset(x: action == .lookLeft ? 3 : (size < 50 ? 8 : 4), y: action == .lookLeft ? -7 : -5)
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: checking)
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
                      _ previous: Int?, _ amount: Double, _ tint: Color, _ age: Double, weights: [Double]? = nil,
                      glint: Double? = nil, fire: AgentFire? = nil) {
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
        let fade = max(f.mark, f.dots, f.collapse, f.signal)
        // Symbols and the intro's abstract shapes have no head to wear it.
        let worn = max(0, 1 - 2.2 * fade) * (intro ? 1 - min(1, max(0, f.morph)) : 1)
        var crown: AgentCrown?
        if let rank = wornRank, rank > 0, worn > 0 {
            crown = AgentCrown(camera, fit: camera.crownFit(shape, previous: previous, amount: amount, intro: intro, weights: weights),
                               metal: .forRank(rank, tint: tint), detailed: size >= 36)
        }
        let head = fire == nil ? .zero : path.boundingRect
        fire?.draw(ctx, head: head, outline: path, opacity: worn)
        crown?.draw(ctx, front: false, opacity: worn, glint: glint)
        let opacity = (1 - 0.48 * (1 - Self.beat(f.wave, 1)) * f.dots) * (1 - f.signal)
        ctx.fill(path, with: .color(tint.opacity(opacity)))
        if fade < 1 {
            var face = ctx
            face.clip(to: path)
            if worn == 1 {
                fire?.light(face, head: head, outline: path)
                crown?.shadow(face)
            }
            face.fill(camera.eyes(shape, previous: previous, amount: amount, intro: intro, weights: weights),
                      with: .color(.white.opacity(1 - fade)))
        }
        crown?.draw(ctx, front: true, opacity: worn, glint: glint)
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

/// A small fire behind the head, painted in the face's own canvas and clock.
///
/// Each tongue is a tapered ribbon around a bending spine. Bends and bulges
/// enter at the root and climb to the tip, so the flame flows upward instead
/// of wagging in place. A tongue surges, then falls back as its tip breaks
/// off and burns out above it. Nested fills share those spines, from a
/// translucent red skin to a pale core. No filters or offscreen layers.
private struct AgentFire {
    let time: Double
    let seed: Int
    /// Reduce Motion holds one composed frame, with every tongue near its peak.
    let still: Bool

    private struct Tongue {
        /// Root across the head, from -1 to 1.
        let x: Double
        let width: Double
        /// Share of the whole fire's height.
        let height: Double
        /// Outward tilt at the root, and how far the tip hooks, in radians.
        let lean, curl: Double
        /// Surges per second.
        let rate: Double
    }

    /// Dim tongues that fill the gaps between the bright ones.
    private static let back = [
        Tongue(x: -0.40, width: 13, height: 0.80, lean: -0.10, curl: -0.55, rate: 0.83),
        Tongue(x: 0.36, width: 14, height: 0.88, lean: 0.12, curl: 0.50, rate: 0.71)
    ]
    private static let front = [
        Tongue(x: -0.04, width: 20, height: 1.00, lean: -0.05, curl: 0.42, rate: 0.62),
        Tongue(x: -0.66, width: 13, height: 0.66, lean: -0.24, curl: 0.62, rate: 0.79),
        Tongue(x: 0.62, width: 14, height: 0.72, lean: 0.20, curl: -0.66, rate: 0.70),
        Tongue(x: -0.94, width: 8, height: 0.42, lean: -0.30, curl: 0.85, rate: 1.04),
        Tongue(x: 0.92, width: 8, height: 0.46, lean: 0.32, curl: -0.80, rate: 0.95)
    ]

    /// A tongue, or a tip it shed, caught at one instant.
    private struct Lick {
        var root: CGPoint
        var width, length: Double
        var lean, curl, sway: Double
        /// Phase of the wave that climbs the spine.
        var wave: Double
    }

    // MARK: Drawing

    func draw(_ context: GraphicsContext, head: CGRect, outline: Path, opacity: Double) {
        guard opacity > 0 else { return }
        var c = context
        c.opacity *= opacity
        // Seat the fire on the part of the head it burns from. The full bounds
        // are much wider than the top of an egg or a clover.
        let seat = seat(outline, head)
        c.translateBy(x: seat.center, y: 0)
        // Half the fires are mirrored, so neighbors rarely share a silhouette.
        if seed % 2 == 1 { c.scaleBy(x: -1, y: 1) }
        let base = head.minY + 17
        // Reach into the line above the portrait whatever the head's height,
        // so short, round sprites still lick the bottom of the odds.
        let height = 103 + base
        let span = min(36, max(20, seat.half * 0.94))

        let glow = pulse
        c.fill(Path(ellipseIn: CGRect(x: -58, y: base - 74, width: 116, height: 112)), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color(red: 1, green: 0.45, blue: 0.05).opacity(0.42 * glow), location: 0),
                .init(color: Color(red: 1, green: 0.20, blue: 0.02).opacity(0.17 * glow), location: 0.5),
                .init(color: Color(red: 1, green: 0.10, blue: 0).opacity(0), location: 1)
            ]), center: CGPoint(x: 0, y: base - 18), startRadius: 4, endRadius: 56))

        var behind = Path(), skin = Path(), flame = Path(), heart = Path(), core = Path()
        for (i, tongue) in Self.back.enumerated() {
            let (lick, shed) = pose(tongue, i + 5, base: base, span: span, height: height)
            behind.addPath(ribbon(lick))
            if let shed { behind.addPath(ribbon(shed)) }
        }
        for (i, tongue) in Self.front.enumerated() {
            let (lick, shed) = pose(tongue, i, base: base, span: span, height: height)
            skin.addPath(ribbon(lick))
            flame.addPath(ribbon(lick, girth: 0.74, reach: 0.80))
            if i < 3 { heart.addPath(ribbon(lick, girth: 0.48, reach: 0.58)) }
            if i == 0 { core.addPath(ribbon(lick, girth: 0.30, reach: 0.46)) }
            if let shed {
                skin.addPath(ribbon(shed))
                flame.addPath(ribbon(shed, girth: 0.55, reach: 0.66))
            }
        }
        // Tongues of one layer fill as a single shape, so their overlaps show
        // no seams. Only the tips turn translucent, which keeps the odds legible.
        func fill(_ path: Path, _ ink: Gradient, _ top: Double) {
            c.fill(path, with: .linearGradient(ink, startPoint: CGPoint(x: 0, y: base - height * top),
                                               endPoint: CGPoint(x: 0, y: base)))
        }
        fill(behind, Self.behindInk, 1)
        fill(skin, Self.skinInk, 1)
        fill(flame, Self.flameInk, 0.86)
        fill(heart, Self.heartInk, 0.66)
        fill(core, Self.coreInk, 0.50)
        sparks(c, base: base, span: span, height: height)
    }

    // Each runs from the tips down to the root.
    private static let behindInk = ink((0.80, 0.05, 0.03, 0.25, 0), (0.84, 0.10, 0.02, 0.80, 0.40), (0.92, 0.20, 0.02, 0.95, 1))
    private static let skinInk = ink((0.93, 0.10, 0.04, 0.34, 0), (0.98, 0.20, 0.03, 0.82, 0.30), (1, 0.36, 0.02, 1, 0.62), (1, 0.46, 0.03, 1, 1))
    private static let flameInk = ink((1, 0.34, 0.02, 0.40, 0), (1, 0.52, 0.03, 0.95, 0.42), (1, 0.70, 0.08, 1, 1))
    private static let heartInk = ink((1, 0.66, 0.08, 0.55, 0), (1, 0.82, 0.20, 1, 0.45), (1, 0.90, 0.36, 1, 1))
    private static let coreInk = ink((1, 0.90, 0.42, 0.55, 0), (1, 0.97, 0.74, 1, 0.5), (1, 1, 0.90, 1, 1))

    /// Stops as red, green, blue, opacity and location.
    private static func ink(_ stops: (Double, Double, Double, Double, Double)...) -> Gradient {
        Gradient(stops: stops.map { .init(color: Color(red: $0.0, green: $0.1, blue: $0.2).opacity($0.3), location: $0.4) })
    }

    /// Firelight on the top of the head. It dies out above the eyes, and the
    /// eyes are painted over it.
    func light(_ face: GraphicsContext, head: CGRect, outline: Path) {
        var c = face
        let glow = pulse
        c.blendMode = .screen
        c.fill(outline, with: .radialGradient(
            Gradient(stops: [
                .init(color: Color(red: 1, green: 0.42, blue: 0).opacity(0.50 * glow), location: 0),
                .init(color: Color(red: 1, green: 0.26, blue: 0).opacity(0.20 * glow), location: 0.5),
                .init(color: Color(red: 1, green: 0.20, blue: 0).opacity(0), location: 1)
            ]), center: CGPoint(x: head.midX, y: head.minY - 5), startRadius: 2, endRadius: 40))
        c.blendMode = .normal
        c.stroke(outline, with: .linearGradient(
            Gradient(colors: [Color(red: 1, green: 0.80, blue: 0.34).opacity(0.80 * glow), Color(red: 1, green: 0.4, blue: 0).opacity(0)]),
            startPoint: CGPoint(x: 0, y: head.minY), endPoint: CGPoint(x: 0, y: head.minY + 18)), lineWidth: 3.6)
    }

    /// A few embers drift off the shoulders of the fire, clear of the middle,
    /// so they never read as punctuation in the odds.
    private func sparks(_ c: GraphicsContext, base: Double, span: Double, height: Double) {
        for i in 0..<4 {
            let clock = still ? 0.30 + 0.13 * Double(i) : time * (0.46 + 0.07 * Double(i)) + chance(i, 31)
            let turn = Int(clock), q = clock - Double(turn)
            let side: Double = (i + turn) % 2 == 0 ? -1 : 1
            let rise = 1 - (1 - q) * (1 - q)
            let x = side * (span * (0.35 + 0.35 * chance(turn, i + 40)) + 17 * q) + 3.5 * sin(q * 9 + Double(i) * 2)
            let y = base - height * (0.30 + 0.66 * rise)
            let r = (2.3 - 1.5 * q) * (0.8 + 0.4 * chance(turn, i + 50))
            let alpha = min(1, q * 8) * (1 - q * q)
            let hot = Color(red: 1, green: 0.88 - 0.52 * q, blue: 0.42 * (1 - q))
            c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - 1.35 * r, width: 2 * r, height: 2.7 * r)),
                   with: .color(hot.opacity(alpha)))
        }
    }

    /// Center and half width of the outline a little below its highest point.
    private func seat(_ outline: Path, _ head: CGRect) -> (center: Double, half: Double) {
        let y = head.minY + 20, middle = head.midX
        guard outline.contains(CGPoint(x: middle, y: y)) else { return (middle, head.width * 0.4) }
        func edge(_ end: Double) -> Double {
            var inside = middle, outside = end
            for _ in 0..<7 {
                let x = (inside + outside) / 2
                if outline.contains(CGPoint(x: x, y: y)) { inside = x } else { outside = x }
            }
            return inside
        }
        let left = edge(head.minX - 1), right = edge(head.maxX + 1)
        return ((left + right) / 2, (right - left) / 2)
    }

    // MARK: Motion

    /// The tongue now, and the tip it last shed if that is still burning.
    private func pose(_ tongue: Tongue, _ slot: Int, base: Double, span: Double, height: Double) -> (Lick, Lick?) {
        let phase = 2 * .pi * chance(slot, 11)
        let clock = still ? 0.40 + 0.03 * Double(slot % 3)
            : time * tongue.rate * (0.92 + 0.16 * chance(slot, 3)) + chance(slot, 7)
        let turn = Int(clock), q = clock - Double(turn)
        // Each surge picks a new strength. Both ends of a cycle sit at the same
        // low height, so the change never shows.
        let low = 0.66
        let peak = low + (1 - low) * (0.72 + 0.28 * chance(turn, slot + 60))
        let surge = q < 0.5 ? ease(q / 0.5) : 1 - ease((q - 0.5) / 0.5)
        let share = low + (peak - low) * surge

        let lick = Lick(root: CGPoint(x: tongue.x * span, y: base + 3 * tongue.x * tongue.x),
                        width: tongue.width * (1.06 - 0.12 * surge), length: tongue.height * height * share,
                        lean: tongue.lean + 0.07 * drift(time * 1.7, phase),
                        curl: tongue.curl * (0.75 + 0.45 * drift(time * 1.3, phase + 2)),
                        sway: 0.42, wave: phase - (still ? 0 : 2 * .pi * 1.25 * time))
        // The two outer wisps are too short to shed.
        guard q > 0.40, slot != 3, slot != 4 else { return (lick, nil) }
        // The shed tip starts inside the tongue, climbs as the tongue drops,
        // then shrinks to nothing.
        let u = (q - 0.40) / 0.60
        let size = ease(min(1, u / 0.25)) * (1 - u * u)
        guard size > 0.04 else { return (lick, nil) }
        let from = tip(lick, 0.62 * peak / share)
        let shed = Lick(root: CGPoint(x: from.x + 3 * sin(phase + 5 * u), y: from.y - 0.34 * tongue.height * height * u),
                        width: tongue.width * 0.44 * size, length: 24 * tongue.height * (0.5 + 0.5 * size),
                        lean: lick.lean + 0.3 * sin(phase + 6 * u), curl: -lick.curl, sway: 0.3, wave: lick.wave)
        return (lick, shed)
    }

    private var pulse: Double { 0.88 + 0.12 * drift(time * 5.1, 0.7) }

    // MARK: Shape

    /// Heading at a share of the spine. The wave moves toward the tip and grows
    /// on the way, while the root stays planted on the head.
    private func heading(_ l: Lick, _ s: Double) -> Double {
        l.lean * (1 - 0.6 * s) + l.curl * s * s + l.sway * (0.15 + s) * sin(2 * .pi * 0.9 * s + l.wave)
    }

    private func tip(_ l: Lick, _ share: Double) -> CGPoint {
        var p = l.root
        for i in 0..<8 {
            let a = heading(l, share * (Double(i) + 0.5) / 8)
            p.x += sin(a) * l.length * share / 8
            p.y -= cos(a) * l.length * share / 8
        }
        return p
    }

    /// Inner layers pass a smaller girth and reach. They follow the same spine,
    /// so the hot core always stays inside its own tongue.
    private func ribbon(_ l: Lick, girth: Double = 1, reach: Double = 1) -> Path {
        let steps = 10
        let step = l.length * reach / Double(steps)
        var left: [CGPoint] = [], right: [CGPoint] = []
        var p = l.root
        for i in 0..<steps {
            let u = Double(i) / Double(steps)
            let a = heading(l, u * reach)
            // A tucked root, a full belly, then a long concave taper.
            let belly = pow(1 - u, 1.3) * (0.62 + 2.1 * u)
            let bulge = 1 + 0.24 * u * sin(2 * .pi * 1.3 * u * reach + l.wave + 1.1)
            let half = l.width * girth * belly * bulge
            left.append(CGPoint(x: p.x - cos(a) * half, y: p.y - sin(a) * half))
            right.append(CGPoint(x: p.x + cos(a) * half, y: p.y + sin(a) * half))
            let mid = heading(l, (u + 0.5 / Double(steps)) * reach)
            p.x += sin(mid) * step
            p.y -= cos(mid) * step
        }
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        var path = Path()
        path.move(to: left[0])
        for i in 1..<steps - 1 { path.addQuadCurve(to: middle(left[i], left[i + 1]), control: left[i]) }
        path.addQuadCurve(to: p, control: left[steps - 1])
        path.addQuadCurve(to: middle(right[steps - 1], right[steps - 2]), control: right[steps - 1])
        for i in stride(from: steps - 2, to: 0, by: -1) {
            path.addQuadCurve(to: middle(right[i], right[i - 1]), control: right[i])
        }
        path.addLine(to: right[0])
        path.addQuadCurve(to: left[0], control: CGPoint(x: l.root.x, y: l.root.y + l.width * girth * 0.9))
        path.closeSubpath()
        return path
    }

    // MARK: Variation

    private func ease(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    /// Two unrelated beats, from -1 to 1, so the motion has no obvious loop.
    private func drift(_ t: Double, _ phase: Double) -> Double {
        still ? 0.4 : 0.62 * sin(t + phase + Double(seed)) + 0.38 * sin(t * 2.37 + phase * 1.9)
    }

    /// A stable value from 0 to 1 for this fire, a turn and a purpose.
    private func chance(_ turn: Int, _ salt: Int) -> Double {
        let v = sin(Double(turn % 4096) * 12.9898 + Double(salt) * 78.233 + Double(seed) * 3.7719) * 43758.5453
        return v - v.rounded(.down)
    }
}
