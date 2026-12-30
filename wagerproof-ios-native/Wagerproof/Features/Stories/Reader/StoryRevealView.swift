import SwiftUI
import UIKit
import WagerproofDesign

/// The dramatic opening for a big play. The user holds a charging core for
/// three seconds while the screen winds up around their thumb; it detonates
/// into the pick and its tag line, and a button takes them into the full story.
/// Only stories the owner marks for it get one (`stories.dramatic_intro`);
/// every other notification goes straight to the story.
/// See `.claude/docs/36_edge_stories.md`.
struct StoryRevealView: View {
    /// The owner's words for this story: "Big Play", "Huge Edge", "Major Insight".
    /// Slams in first, then rides above the pick as the label.
    let title: String
    let context: String         // "NBA · Tonight"
    /// The tag line under the pick.
    let headline: String
    /// nil for an information-only story: the headline becomes the hero.
    let pickTitle: String?
    /// The picture over the pick: who or what the bet is on.
    var art: Art = .none
    /// "+2 more picks inside", when the story carries several.
    var moreNote: String? = nil
    /// Plays the hold by itself. Screenshot and recording runs only.
    var autoplay = false
    /// The user tapped through to the article.
    let onFinished: () -> Void

    /// One picture per kind of bet, so a glance says what the play is.
    enum Art: Equatable {
        /// Spread or moneyline: the team being bet.
        case team(logo: URL?, label: String? = nil)
        /// Player prop: the player's face, with which way the bet goes.
        case player(headshot: URL?, over: Bool?, initials: String? = nil)
        /// A total: both teams, so it is clear which game, with a green arrow
        /// up for the over or a red arrow down for the under.
        case total(over: Bool, awayLogo: URL?, homeLogo: URL?, awayLabel: String? = nil, homeLabel: String? = nil)
        case none
    }

    enum Stage { case arriving, sealed, bursting, revealed }
    static let holdSeconds = 3.0

    @State private var stage: Stage = .arriving
    @State private var hold = 0.0            // 0...1 while the user presses
    @State private var holding = false
    @State private var holdStartedAt: Date?
    @State private var appearedAt = Date()
    @State private var burstAt: Date?
    @State private var shake = CGSize.zero
    @State private var breathe = false
    @State private var stamp = false          // "BIG PLAY" slam on arrival
    @State private var showSealed = false
    @State private var showHero = false
    @State private var showTagline = false
    @State private var showButton = false
    @State private var flash = 0.0
    @State private var ticker: Timer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let green = Color.appPrimary
    private var secondsLeft: Int { max(1, Int(ceil(Self.holdSeconds * (1 - hold)))) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if !reduceMotion {
                RevealField(appearedAt: appearedAt, stage: stage, hold: hold, burstAt: burstAt, color: green)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            Group {
                switch stage {
                case .arriving: arriving
                case .sealed, .bursting: sealed
                case .revealed: revealed
                }
            }
            .offset(shake)

            Color.white.opacity(flash).ignoresSafeArea().allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .gesture(holdGesture)
        .onAppear(perform: arrive)
        .onDisappear { ticker?.invalidate() }
        .statusBarHidden()
    }

    // MARK: Arrival — the words slam in before anything can be touched

    private var arriving: some View {
        // One word per line, so two short words fill the screen and a long
        // one ("INSIGHT") shrinks to fit instead of clipping.
        VStack(spacing: 2) {
            ForEach(Array(title.uppercased().split(separator: " ").enumerated()), id: \.offset) { _, word in
                Text(String(word)).lineLimit(1).minimumScaleFactor(0.4)
            }
        }
        .padding(.horizontal, 20)
        .font(.system(size: 92, weight: .black))
        .italic()
        .foregroundStyle(.white)
        .shadow(color: green, radius: 30)
        .scaleEffect(stamp ? 1 : 3.2)
        .opacity(stamp ? 1 : 0)
        .blur(radius: stamp ? 0 : 18)
    }

    // MARK: Sealed — the instruction is the biggest thing on screen

    private var sealed: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            Text(title.uppercased())
                .font(.system(size: 15, weight: .heavy))
                .tracking(6)
                .foregroundStyle(green)

            Text(holding ? "KEEP HOLDING" : "HOLD TO UNLOCK")
                .font(.system(size: 38, weight: .black))
                .italic()
                .foregroundStyle(.white)
                .shadow(color: green.opacity(0.9), radius: 14 + 20 * hold)
                .padding(.top, 10)
                .scaleEffect(holding ? 1 + 0.08 * hold : (breathe ? 1.04 : 0.98))
                .contentTransition(.identity)

            Text(holding ? "Don't let go" : "Press the bolt for 3 seconds")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.top, 8)

            core.padding(.top, 34)

            Text(context)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
                .padding(.top, 34)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .opacity(showSealed && stage == .sealed ? 1 : 0)
        .scaleEffect(stage == .bursting ? 1.6 : showSealed ? 1 : 0.7)
    }

    private var core: some View {
        ZStack {
            // Touch ripples: "press here", until they do.
            if !holding {
                ForEach(0..<2, id: \.self) { i in
                    Circle()
                        .stroke(green.opacity(0.7), lineWidth: 2)
                        .frame(width: 210, height: 210)
                        .scaleEffect(breathe ? 1.35 : 0.9)
                        .opacity(breathe ? 0 : 0.9)
                        .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false).delay(Double(i) * 0.7), value: breathe)
                }
            }

            arcs(size: 268, dash: [44, 22], seconds: 11, reverse: false, width: 3).opacity(0.75)
            arcs(size: 232, dash: [3, 9], seconds: 7, reverse: true, width: 2)

            // The track, and the charge filling it.
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 12).frame(width: 196, height: 196)
            Circle()
                .trim(from: 0, to: hold)
                .stroke(AngularGradient(colors: [green, .white, green], center: .center),
                        style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 196, height: 196)
                .shadow(color: green, radius: 10 + 26 * hold)

            Circle()
                .fill(RadialGradient(colors: [.white.opacity(0.25 + 0.75 * hold), green.opacity(0.75), green.opacity(0.12)],
                                     center: .center, startRadius: 0, endRadius: 86))
                .frame(width: 164, height: 164)
                .scaleEffect((breathe ? 1.04 : 0.96) + 0.1 * hold)
                .shadow(color: green.opacity(0.9), radius: 30 + 50 * hold)

            if holding {
                Text("\(secondsLeft)")
                    .font(.system(size: 96, weight: .black))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 6)
                    .id(secondsLeft)
                    .transition(.asymmetric(insertion: .scale(scale: 1.9).combined(with: .opacity), removal: .opacity))
            } else {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 78, weight: .black))
                    .foregroundStyle(.white)
                    .shadow(color: green, radius: 18)
            }
        }
        .frame(width: 280, height: 280)
        .animation(.spring(response: 0.25, dampingFraction: 0.6), value: secondsLeft)
    }

    private func arcs(size: CGFloat, dash: [CGFloat], seconds: Double, reverse: Bool, width: CGFloat) -> some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            // Spins up as the charge builds, so the whole core feels like it is winding.
            let t = timeline.date.timeIntervalSince(appearedAt)
            let turns = t / seconds * (1 + 5 * hold)
            Circle()
                .stroke(green, style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
                .frame(width: size, height: size)
                .rotationEffect(.degrees((reverse ? -360 : 360) * turns))
        }
    }

    // MARK: Revealed — the pick is the hero, the tag line sits under it

    @ViewBuilder
    private var artView: some View {
        switch art {
        case .team(let logo, let label):
            portrait(logo, fit: .fit, inset: 26, plate: Color.white, ring: green, fallback: label)
        case .player(let headshot, let over, let initials):
            portrait(headshot, fit: .fill, inset: 0, plate: Color(hex: 0x1F1F1F), ring: green, fallback: initials)
                .overlay(alignment: .bottomTrailing) {
                    if let over { arrowBadge(over: over, size: 54).offset(x: 6, y: 6) }
                }
        case .total(let over, let awayLogo, let homeLogo, let awayLabel, let homeLabel):
            HStack(spacing: -22) {
                portrait(awayLogo, fit: .fit, inset: 22, plate: Color.white, ring: over ? green : Color.appAccentRed, size: 138, fallback: awayLabel)
                portrait(homeLogo, fit: .fit, inset: 22, plate: Color.white, ring: over ? green : Color.appAccentRed, size: 138, fallback: homeLabel)
            }
            .overlay(alignment: .bottom) { arrowBadge(over: over, size: 66).offset(y: 26) }
            .padding(.bottom, 22)
        case .none:
            EmptyView()
        }
    }

    private func portrait(_ url: URL?, fit: ContentMode, inset: CGFloat, plate: Color, ring: Color, size: CGFloat = 168, fallback: String? = nil) -> some View {
        ZStack {
            Circle().fill(plate)
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: fit)
                } else if let fallback, url == nil || phase.error != nil {
                    // No picture on file (most small schools): the short name stands in.
                    Text(fallback)
                        .font(.system(size: size * 0.26, weight: .black))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .foregroundStyle(plate == .white ? Color.black : Color.white)
                        .padding(.horizontal, 10)
                } else {
                    Color.clear
                }
            }
            .padding(inset)
            .clipShape(Circle())
        }
        .frame(width: size, height: size)
        .overlay(Circle().stroke(ring, lineWidth: 4))
        .shadow(color: ring.opacity(0.9), radius: breathe ? 34 : 20)
    }

    /// Green up for an over, red down for an under.
    private func arrowBadge(over: Bool, size: CGFloat) -> some View {
        let tint = over ? green : Color.appAccentRed
        return ZStack {
            Circle().fill(tint)
            Circle().stroke(Color.black, lineWidth: 4)
            Image(systemName: over ? "arrow.up" : "arrow.down")
                .font(.system(size: size * 0.5, weight: .black))
                .foregroundStyle(over ? Color.black : Color.white)
                .offset(y: size > 60 ? (breathe ? (over ? -3 : 3) : 0) : 0)
        }
        .frame(width: size, height: size)
        .shadow(color: tint.opacity(0.9), radius: size > 60 ? 16 : 6)
        .accessibilityLabel(over ? "Over" : "Under")
    }

    private var revealed: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            Text(title.uppercased())
                .font(.system(size: 14, weight: .heavy))
                .tracking(6)
                .foregroundStyle(green)
                .opacity(showHero ? 1 : 0)

            if art != .none {
                artView
                    .padding(.top, 22)
                    .scaleEffect(showHero ? 1 : 0.2)
                    .opacity(showHero ? 1 : 0)
                    .rotationEffect(.degrees(showHero ? 0 : -25))
            }

            Group {
                if let pickTitle {
                    VStack(spacing: 10) {
                        Text("THE PLAY")
                            .font(.system(size: 15, weight: .black))
                            .tracking(4)
                            .foregroundStyle(.black)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .background(green, in: Capsule())
                        Text(pickTitle)
                            .font(.system(size: 46, weight: .black))
                            .italic()
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.5)
                            .lineLimit(3)
                            .shadow(color: green, radius: 26)
                    }
                } else {
                    Text(headline)
                        .font(.system(size: 38, weight: .black))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.6)
                        .shadow(color: green, radius: 22)
                }
            }
            .padding(.top, 20)
            .scaleEffect(showHero ? 1 : 2.6)
            .opacity(showHero ? 1 : 0)
            .blur(radius: showHero ? 0 : 16)

            if pickTitle != nil {
                Text(headline)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.top, 22)
                    .offset(y: showTagline ? 0 : 24)
                    .opacity(showTagline ? 1 : 0)
            }

            Text(context)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
                .padding(.top, 14)
                .opacity(showTagline ? 1 : 0)

            if let moreNote {
                Text(moreNote)
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(green)
                    .padding(.top, 10)
                    .opacity(showTagline ? 1 : 0)
            }

            Spacer(minLength: 0)

            Button(action: finish) {
                HStack(spacing: 10) {
                    Text("Read the full story").font(.system(size: 18, weight: .heavy))
                    Image(systemName: "arrow.right").font(.system(size: 16, weight: .black))
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(LinearGradient(colors: [Color(hex: 0x4ADE80), green], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 18))
                .shadow(color: green.opacity(0.7), radius: breathe ? 26 : 12)
            }
            .buttonStyle(.plain)
            .offset(y: showButton ? 0 : 60)
            .opacity(showButton ? 1 : 0)
            .padding(.bottom, 34)
        }
        .padding(.horizontal, 24)
    }

    // MARK: Choreography

    private var holdGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in if stage == .sealed, !holding { beginHold() } }
            .onEnded { _ in if stage == .sealed { cancelHold() } }
    }

    private func arrive() {
        appearedAt = Date()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) { stamp = true }
        jolt(10)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            stage = .sealed
            withAnimation(.spring(response: 0.5, dampingFraction: 0.68)) { showSealed = true }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { breathe = true }
            if autoplay { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { beginHold() } }
        }
    }

    private func beginHold() {
        guard stage == .sealed else { return }
        withAnimation(.easeOut(duration: 0.15)) { holding = true }
        let tap = UIImpactFeedbackGenerator(style: .rigid)
        let thud = UIImpactFeedbackGenerator(style: .heavy)
        var tick = 0
        var lastSecond = secondsLeft
        ticker?.invalidate()
        // Measured against the clock, not counted in timer ticks: a busy main
        // thread fires the timer late, and counting ticks stretched a 3-second
        // hold to about 6.
        let started = Date()
        holdStartedAt = started
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { timer in
            hold = min(1, Date().timeIntervalSince(started) / Self.holdSeconds)
            tick += 1
            // Ticks tighten as the charge builds, with a thud on each count.
            let every = max(2, Int(13 - 11 * hold))
            if tick % every == 0 { tap.impactOccurred(intensity: 0.3 + 0.7 * hold) }
            if secondsLeft != lastSecond { lastSecond = secondsLeft; thud.impactOccurred(intensity: 1) }
            if !reduceMotion {
                let amp = 7 * hold * hold
                shake = CGSize(width: .random(in: -amp...amp), height: .random(in: -amp...amp))
            }
            if hold >= 1 { timer.invalidate(); burst() }
        }
    }

    private func cancelHold() {
        guard holding, hold < 1 else { return }
        ticker?.invalidate()
        shake = .zero
        withAnimation(.easeOut(duration: 0.4)) { holding = false; hold = 0 }
    }

    private func burst() {
        holding = false
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1)
        burstAt = Date()
        withAnimation(.easeIn(duration: 0.1)) { stage = .bursting; flash = reduceMotion ? 0 : 1 }
        withAnimation(.easeOut(duration: 0.75).delay(0.12)) { flash = 0 }
        jolt(22)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            stage = .revealed
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1)
            withAnimation(.spring(response: 0.42, dampingFraction: 0.55)) { showHero = true }
            jolt(12)
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8).delay(0.7)) { showTagline = true }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.72).delay(1.5)) { showButton = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
            // Recordings cannot tap the button, so they move on by themselves.
            if autoplay { DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { finish() } }
        }
    }

    /// A screen shake that rings down by itself.
    private func jolt(_ amount: CGFloat) {
        guard !reduceMotion else { return }
        shake = CGSize(width: amount, height: -amount * 0.6)
        withAnimation(.interpolatingSpring(stiffness: 600, damping: 9)) { shake = .zero }
    }

    @State private var finished = false
    private func finish() {
        guard !finished else { return }
        finished = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onFinished()
    }
}

/// Everything that moves behind the words: streaks pulled into the core while
/// it charges, rays that lengthen with the hold, the detonation, and the
/// slow sunburst and embers that keep the reveal alive.
private struct RevealField: View {
    let appearedAt: Date
    let stage: StoryRevealView.Stage
    let hold: Double
    let burstAt: Date?
    let color: Color

    private struct Mote { let angle: Double; let phase: Double; let speed: Double; let size: Double; let tint: Int }
    private static let motes: [Mote] = (0..<260).map { _ in
        Mote(angle: .random(in: 0..<(2 * .pi)), phase: .random(in: 0..<1), speed: .random(in: 0.55...1.6),
             size: .random(in: 1.5...5.5), tint: Int.random(in: 0..<6))
    }

    private func tint(_ m: Mote) -> Color {
        m.tint == 0 ? .white : m.tint == 1 ? Color(hex: 0xFACC15) : color
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSince(appearedAt)
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let reach = max(size.width, size.height) * 0.75

                // Glow that swells with the charge.
                let glow = stage == .revealed ? 0.5 : stage == .arriving ? 0.15 : 0.2 + 0.6 * hold
                ctx.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .radialGradient(Gradient(colors: [color.opacity(glow), .clear]),
                                               center: c, startRadius: 0, endRadius: reach * (0.6 + 0.4 * hold)))

                // Rays: short spikes when idle, lances at full charge, a slow sunburst after.
                if stage != .arriving {
                    let revealed = stage == .revealed
                    let length = revealed ? reach : 150 + (reach - 150) * hold * hold
                    let alpha = revealed ? 0.13 : 0.06 + 0.4 * hold
                    let turn = t * (revealed ? 0.08 : 0.15 + 1.1 * hold)
                    for i in 0..<18 {
                        let a = Double(i) / 18 * 2 * .pi + turn
                        let w = (i % 2 == 0 ? 0.05 : 0.022)
                        var p = Path()
                        p.move(to: c)
                        p.addLine(to: CGPoint(x: c.x + cos(a - w) * length, y: c.y + sin(a - w) * length))
                        p.addLine(to: CGPoint(x: c.x + cos(a + w) * length, y: c.y + sin(a + w) * length))
                        p.closeSubpath()
                        ctx.fill(p, with: .color(color.opacity(alpha)))
                    }
                }

                // Streaks falling into the core. They race in on arrival and while holding.
                if stage == .arriving || stage == .sealed {
                    let rate = stage == .arriving ? 2.6 : 0.22 + 2.4 * hold
                    let tail = stage == .arriving ? 90.0 : 10 + 110 * hold
                    for m in Self.motes.prefix(stage == .arriving ? 120 : 90 + Int(120 * hold)) {
                        let p = (t * rate * m.speed + m.phase).truncatingRemainder(dividingBy: 1)
                        let r = reach - (reach - 96) * p * p
                        var line = Path()
                        line.move(to: CGPoint(x: c.x + cos(m.angle) * r, y: c.y + sin(m.angle) * r))
                        line.addLine(to: CGPoint(x: c.x + cos(m.angle) * (r + tail * p), y: c.y + sin(m.angle) * (r + tail * p)))
                        ctx.stroke(line, with: .color(tint(m).opacity(0.15 + 0.85 * p)), lineWidth: m.size * 0.5)
                    }
                }

                // Detonation.
                if let burstAt {
                    let b = timeline.date.timeIntervalSince(burstAt)
                    if b >= 0, b < 2.6 {
                        for (delay, width) in [(0.0, 10.0), (0.08, 5.0), (0.2, 3.0), (0.36, 1.5)] {
                            let p = (b - delay) / 0.85
                            guard p > 0, p < 1 else { continue }
                            let r = 60 + reach * 1.3 * (1 - pow(1 - p, 3))
                            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                                       with: .color((delay == 0 ? Color.white : color).opacity(1 - p)), lineWidth: width * (1 - p) + 1)
                        }
                        for m in Self.motes {
                            let life = 0.9 + m.speed
                            let p = b / life
                            guard p < 1 else { continue }
                            let d = (260 + 520 * m.speed) * (1 - pow(1 - p, 2.6))
                            let head = CGPoint(x: c.x + cos(m.angle) * d, y: c.y + sin(m.angle) * d + 260 * p * p)
                            // Streaks first, then they slow into falling sparks.
                            let back = max(0, 70 * (1 - p * 2.2))
                            var line = Path()
                            line.move(to: head)
                            line.addLine(to: CGPoint(x: head.x - cos(m.angle) * back, y: head.y - sin(m.angle) * back))
                            ctx.stroke(line, with: .color(tint(m).opacity(1 - p)), style: StrokeStyle(lineWidth: m.size, lineCap: .round))
                        }
                    }
                }

                // Embers drifting up behind the reveal.
                if stage == .revealed {
                    for m in Self.motes.prefix(60) {
                        let p = (t * 0.07 * m.speed + m.phase).truncatingRemainder(dividingBy: 1)
                        let x = (m.angle / (2 * .pi)) * size.width + sin(t * m.speed + m.phase * 9) * 14
                        let y = size.height * (1.05 - 1.1 * p)
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: m.size, height: m.size)),
                                 with: .color(tint(m).opacity(0.55 * sin(.pi * p))))
                    }
                }
            }
        }
    }
}
