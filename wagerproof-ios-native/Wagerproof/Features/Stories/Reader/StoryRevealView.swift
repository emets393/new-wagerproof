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

    /// How long the charge takes to drain when the thumb lifts early.
    private static let drainSeconds = 0.5

    @State private var stage: Stage = .arriving
    @State private var charge = RevealCharge()
    @State private var holding = false
    @State private var secondsLeft = 3
    @State private var appearedAt = Date()
    @State private var burstAt: Date?
    @State private var stamp = false
    @State private var showSealed = false
    @State private var showTitle = false
    @State private var showArt = false
    @State private var showPick = false
    @State private var showTagline = false
    @State private var showButton = false
    @State private var ticker: Timer?
    @State private var finished = false
    // GestureState resets on a system-cancelled touch too (a call, Control
    // Center), which `onEnded` never reports.
    @GestureState private var pressing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let green = Color.appPrimary
    private let mint = RevealPalette.mint

    var body: some View {
        ZStack {
            RevealPalette.obsidian.ignoresSafeArea()
            LinearGradient(colors: [RevealPalette.lift, .clear, .black.opacity(0.6)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()

            RevealField(appearedAt: appearedAt, stage: stage, charge: charge, burstAt: burstAt, still: reduceMotion)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            switch stage {
            case .arriving:
                arriving.transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.88)))
            case .sealed, .bursting:
                sealed
            case .revealed:
                revealed
            }
        }
        .contentShape(Rectangle())
        .gesture(holdGesture, including: stage == .revealed ? .subviews : .all)
        .onChange(of: pressing) { _, down in if !down { cancelHold() } }
        // A thumb already resting on the glass when the lock arrives counts.
        .onChange(of: stage) { _, now in if now == .sealed, pressing { beginHold() } }
        // Restarts per stage and cancels itself if the screen goes away.
        .task(id: stage) { await choreograph(stage) }
        .onDisappear { cancelHold() }
        .statusBarHidden()
    }

    /// One entrance for everything, so the stagger reads as a single motion.
    private func entrance(_ content: some View, _ shown: Bool, y: CGFloat = 18, scale: CGFloat = 1, blur: CGFloat = 8) -> some View {
        let settled = shown || reduceMotion
        return content
            .scaleEffect(settled ? 1 : scale)
            .offset(y: settled ? 0 : y)
            .blur(radius: settled ? 0 : blur)
            .opacity(shown ? 1 : 0)
    }

    // MARK: Arrival — the owner's words land before anything can be touched

    private var arriving: some View {
        // One word per line, so two short words fill the screen and a long
        // one ("INSIGHT") shrinks to fit instead of clipping.
        VStack(spacing: -6) {
            ForEach(Array(title.uppercased().split(separator: " ").enumerated()), id: \.offset) { _, word in
                Text(String(word)).lineLimit(1).minimumScaleFactor(0.35)
            }
        }
        .font(.system(size: 78, weight: .black))
        .fontWidth(.expanded)
        .foregroundStyle(LinearGradient(colors: [.white, RevealPalette.hot, mint], startPoint: .top, endPoint: .bottom))
        .shadow(color: mint.opacity(0.45), radius: 28)
        .padding(.horizontal, 24)
        .scaleEffect(stamp || reduceMotion ? 1 : 1.45)
        .blur(radius: stamp || reduceMotion ? 0 : 20)
        .opacity(stamp ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    // MARK: Sealed — words above, lock dead centre, context below

    private var sealed: some View {
        // Two equal flexible halves pin the core to the exact screen centre,
        // which is where RevealField draws the rings.
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Text(title.uppercased())
                    .font(.system(size: 13, weight: .bold))
                    .fontWidth(.expanded)
                    .tracking(4)
                    .foregroundStyle(mint)
                Text(holding ? "Keep holding" : "Hold to unlock")
                    .font(.system(size: 36, weight: .heavy))
                    .tracking(-0.8)
                    .foregroundStyle(.white)
                    .contentTransition(.opacity)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.bottom, 26)
            .frame(maxHeight: .infinity, alignment: .bottom)

            core

            VStack(spacing: 10) {
                Text(holding ? "\(secondsLeft)" : "Press for 3 seconds")
                    .font(.system(size: holding ? 34 : 17, weight: holding ? .heavy : .medium))
                    .monospacedDigit()
                    .foregroundStyle(holding ? mint : .white.opacity(0.82))
                    .contentTransition(.numericText(countsDown: true))
                    .frame(height: 42)
                Text(context)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 20)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .opacity(showSealed && stage == .sealed ? 1 : 0)
    }

    /// The bolt fills from the bottom with the charge. The rings around it live
    /// in RevealField, clear of the thumb, so progress is never covered.
    private var core: some View {
        TimelineView(.animation(paused: stage != .sealed)) { timeline in
            let level = charge.level(at: timeline.date)
            Image(systemName: "bolt.fill")
                .font(.system(size: 50, weight: .bold))
                .foregroundStyle(LinearGradient(stops: [
                    .init(color: RevealPalette.hot, location: 0),
                    .init(color: mint, location: level),
                    .init(color: .white.opacity(0.42), location: min(1, level + 0.03)),
                    .init(color: .white.opacity(0.42), location: 1)
                ], startPoint: .bottom, endPoint: .top))
                .shadow(color: mint.opacity(0.25 + 0.6 * level), radius: 10 + 12 * level)
                .scaleEffect(reduceMotion ? 1 : 1 - 0.08 * level)
        }
        .frame(width: 300, height: 300)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Unlock \(title)")
        .accessibilityHint("Charges for 3 seconds, then shows the play")
        .accessibilityValue(holding ? "\(secondsLeft) seconds left" : "")
        .accessibilityAddTraits(.isButton)
        // VoiceOver and Switch Control cannot hold, so one activation runs the charge.
        .accessibilityAction { beginHold() }
    }

    // MARK: Revealed — the pick is the hero, the tag line sits under it

    @ViewBuilder
    private var artView: some View {
        switch art {
        case .team(let logo, let label):
            portrait(logo, fit: .fit, inset: 26, plate: Color.white, ring: mint, fallback: label)
                .background(halo)
        case .player(let headshot, let over, let initials):
            portrait(headshot, fit: .fill, inset: 0, plate: Color(hex: 0x111A16), ring: mint, fallback: initials)
                .background(halo)
                .overlay(alignment: .bottomTrailing) {
                    if let over { arrowBadge(over: over, size: 54).offset(x: 6, y: 6) }
                }
        case .total(let over, let awayLogo, let homeLogo, let awayLabel, let homeLabel):
            HStack(spacing: -22) {
                portrait(awayLogo, fit: .fit, inset: 22, plate: Color.white, ring: over ? mint : Color.appAccentRed, size: 138, fallback: awayLabel)
                portrait(homeLogo, fit: .fit, inset: 22, plate: Color.white, ring: over ? mint : Color.appAccentRed, size: 138, fallback: homeLabel)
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
        .overlay(Circle().strokeBorder(LinearGradient(colors: [RevealPalette.hot, ring, ring.opacity(0.55)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 3))
        .shadow(color: ring.opacity(0.4), radius: 28)
        .shadow(color: .black.opacity(0.6), radius: 14, y: 10)
    }

    /// The lock's segmented ring, redrawn around whoever the pick is on.
    private var halo: some View {
        Circle()
            .trim(from: 0, to: showArt || reduceMotion ? 1 : 0)
            .stroke(mint.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 7]))
            .rotationEffect(.degrees(-90))
            .padding(-15)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.9), value: showArt)
    }

    /// Green up for an over, red down for an under.
    private func arrowBadge(over: Bool, size: CGFloat) -> some View {
        let tint = over ? green : Color.appAccentRed
        return ZStack {
            Circle().fill(tint)
            Circle().stroke(RevealPalette.obsidian, lineWidth: 4)
            Image(systemName: over ? "arrow.up" : "arrow.down")
                .font(.system(size: size * 0.5, weight: .black))
                .foregroundStyle(over ? Color.black : Color.white)
        }
        .frame(width: size, height: size)
        .shadow(color: tint.opacity(0.5), radius: size > 60 ? 14 : 6)
        .accessibilityLabel(over ? "Over" : "Under")
    }

    private var revealed: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            entrance(
                Text(title.uppercased())
                    .font(.system(size: 13, weight: .bold))
                    .fontWidth(.expanded)
                    .tracking(4)
                    .foregroundStyle(mint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6),
                showTitle, y: 10, blur: 6)

            if art != .none {
                entrance(artView, showArt, y: 0, scale: 0.72, blur: 14)
                    .padding(.top, 36)
                    .padding(.bottom, 14)
            }

            entrance(hero, showPick, y: 22, scale: 1.14, blur: 14)
                .padding(.top, 22)

            VStack(spacing: 14) {
                if pickTitle != nil {
                    Text(headline)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }
                Text(context)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                if let moreNote {
                    Text(moreNote)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(mint)
                }
            }
            .padding(.top, 18)
            .modifier(FadeUp(shown: showTagline, still: reduceMotion))

            Spacer(minLength: 16)

            Button(action: finish) {
                HStack(spacing: 10) {
                    Text("Read the full story").font(.system(size: 18, weight: .bold))
                    Image(systemName: "arrow.right").font(.system(size: 16, weight: .bold))
                }
                .foregroundStyle(RevealPalette.obsidian)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(LinearGradient(colors: [mint, green], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.28), lineWidth: 1))
                .shadow(color: mint.opacity(0.28), radius: 20, y: 6)
            }
            .buttonStyle(.plain)
            .modifier(FadeUp(shown: showButton, still: reduceMotion))
            .allowsHitTesting(showButton)
            .padding(.bottom, 34)
        }
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private var hero: some View {
        let ink = LinearGradient(colors: [.white, RevealPalette.hot], startPoint: .top, endPoint: .bottom)
        if let pickTitle {
            VStack(spacing: 10) {
                Text("THE PLAY")
                    .font(.system(size: 12, weight: .bold))
                    .fontWidth(.expanded)
                    .tracking(3)
                    .foregroundStyle(.white.opacity(0.6))
                Text(pickTitle)
                    .font(.system(size: 44, weight: .heavy))
                    .tracking(-1)
                    .foregroundStyle(ink)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .lineLimit(3)
                    .shadow(color: mint.opacity(0.35), radius: 24)
            }
        } else {
            Text(headline)
                .font(.system(size: 38, weight: .heavy))
                .tracking(-0.8)
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .shadow(color: mint.opacity(0.35), radius: 24)
        }
    }

    // MARK: Choreography

    private var holdGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($pressing) { _, down, _ in down = true }
            .onChanged { _ in if stage == .sealed, !holding { beginHold() } }
    }

    /// False once the stage has moved on or the screen has gone.
    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }

    @MainActor
    private func choreograph(_ stage: Stage) async {
        switch stage {
        case .arriving:
            appearedAt = Date()
            impact(.heavy)
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { stamp = true }
            guard await pause(1.05) else { return }
            withAnimation(.easeInOut(duration: 0.3)) { self.stage = .sealed }

        case .sealed:
            impact(.rigid, 0.7)
            withAnimation(.easeOut(duration: 0.5).delay(0.1)) { showSealed = true }
            guard autoplay, await pause(1.5) else { return }
            beginHold()

        case .bursting:
            // The hit lands with the flash, after the rings have collapsed.
            guard await pause(RevealField.implosion) else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            impact(.heavy)
            guard await pause(0.30 - RevealField.implosion) else { return }
            self.stage = .revealed

        case .revealed:
            // Beats measured from here; add 0.30 for time since detonation.
            withAnimation(.easeOut(duration: 0.4)) { showTitle = true }
            guard await pause(0.25) else { return }
            impact(.soft, 0.8)
            withAnimation(.spring(response: 0.6, dampingFraction: 0.74)) { showArt = true }
            guard await pause(0.25) else { return }
            impact(.heavy)
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { showPick = true }
            guard await pause(0.30) else { return }
            withAnimation(.easeOut(duration: 0.5)) { showTagline = true }
            guard await pause(0.35) else { return }
            impact(.light)
            withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { showButton = true }
            UIAccessibility.post(notification: .screenChanged, argument: nil)
            // Recordings cannot tap the button, so they move on by themselves.
            guard autoplay, await pause(3.35) else { return }
            finish()
        }
    }

    private func beginHold() {
        guard stage == .sealed, !holding else { return }
        let now = Date()
        charge = RevealCharge(anchor: now, base: charge.level(at: now), rate: 1 / Self.holdSeconds)
        secondsLeft = seconds(at: charge.base)
        withAnimation(.easeOut(duration: 0.2)) { holding = true }

        let tap = UIImpactFeedbackGenerator(style: .rigid)
        let thud = UIImpactFeedbackGenerator(style: .heavy)
        tap.prepare(); thud.prepare()
        impact(.medium)
        var nextTap = now.addingTimeInterval(0.2)
        ticker?.invalidate()
        // Drives haptics and the count only. The drawing reads the clock itself,
        // so a busy main thread can't stretch the hold or stutter the rings.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { timer in
            let now = Date()
            let level = charge.level(at: now)
            if level >= 1 {
                timer.invalidate()
                burst()
                return
            }
            if now >= nextTap {
                tap.impactOccurred(intensity: 0.25 + 0.6 * level)
                nextTap = now.addingTimeInterval(0.22 - 0.17 * level)
            }
            let left = seconds(at: level)
            if left != secondsLeft {
                thud.impactOccurred(intensity: 0.6 + 0.4 * level)
                withAnimation(.snappy(duration: 0.25)) { secondsLeft = left }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func seconds(at level: Double) -> Int {
        max(1, Int(ceil(Self.holdSeconds * (1 - level))))
    }

    private func cancelHold() {
        guard holding, stage == .sealed else { return }
        ticker?.invalidate()
        let now = Date()
        // Drains instead of snapping, and a quick re-press picks up what is left.
        charge = RevealCharge(anchor: now, base: charge.level(at: now), rate: -1 / Self.drainSeconds)
        impact(.soft, 0.5)
        withAnimation(.easeOut(duration: 0.25)) { holding = false }
    }

    private func burst() {
        guard stage == .sealed else { return }
        charge = RevealCharge(anchor: Date(), base: 1, rate: 0)
        burstAt = Date()
        withAnimation(.easeIn(duration: 0.12)) { stage = .bursting }
    }

    private func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle, _ intensity: CGFloat = 1) {
        UIImpactFeedbackGenerator(style: style).impactOccurred(intensity: intensity)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        impact(.medium)
        onFinished()
    }
}

private struct FadeUp: ViewModifier {
    let shown: Bool
    let still: Bool
    func body(content: Content) -> some View {
        content.offset(y: shown || still ? 0 : 20).opacity(shown ? 1 : 0)
    }
}

private enum RevealPalette {
    static let obsidian = Color(hex: 0x030605)
    static let lift = Color(hex: 0x0D1814)
    static let mint = Color(hex: 0x3DF5A0)
    static let hot = Color(hex: 0xE9FFF4)
}

/// The charge as a line through time rather than a value pushed every frame, so
/// the canvas can sample it at the display's own rate, 120 Hz included.
private struct RevealCharge {
    var anchor = Date()
    var base = 0.0
    var rate = 0.0
    func level(at date: Date) -> Double {
        min(1, max(0, base + rate * max(0, date.timeIntervalSince(anchor))))
    }
}

/// Everything that is light rather than words: the lock's three rings, sparks
/// spiralling into it, the detonation, and the quiet glow behind the pick.
/// Glow is layered translucent strokes, not blur filters, to hold full frame rate.
private struct RevealField: View {
    /// The rings collapse for this long before the flash.
    static let implosion = 0.12

    let appearedAt: Date
    let stage: StoryRevealView.Stage
    let charge: RevealCharge
    let burstAt: Date?
    /// Reduce Motion: rings and progress only, nothing travels or flashes.
    let still: Bool

    private struct Mote { let angle, phase, speed, size, rank: Double }
    private static let motes: [Mote] = (0..<96).map { i in
        Mote(angle: .random(in: 0..<(2 * .pi)), phase: .random(in: 0..<1), speed: .random(in: 0.7...1.3),
             size: .random(in: 1...2.6), rank: Double(i) / 96)
    }

    private let mint = RevealPalette.mint
    private let hot = RevealPalette.hot

    var body: some View {
        TimelineView(.animation(minimumInterval: still ? 1.0 / 30 : nil)) { timeline in
            Canvas { ctx, size in
                let now = timeline.date
                let t = max(0, now.timeIntervalSince(appearedAt))
                let level = charge.level(at: now)
                let b = burstAt.map { max(0, now.timeIntervalSince($0)) }
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                ctx.blendMode = .plusLighter

                if stage == .revealed { afterglow(&ctx, size: size, t: t, b: b ?? 9) }
                lock(&ctx, c: c, t: t, level: level, b: b)
                if let b, !still { detonation(&ctx, c: c, size: size, b: b - Self.implosion) }
            }
        }
    }

    // MARK: The lock

    private func lock(_ ctx: inout GraphicsContext, c: CGPoint, t: Double, level h: Double, b: Double?) {
        // Assembles as the opening words clear, collapses to a point on detonation.
        let build = still ? min(1, max(0, (t - 0.9) / 0.4)) : easeOut((t - 0.85) / 0.8)
        let collapse = min(1, (b ?? 0) / Self.implosion)
        let alpha = build * (still ? 1 - min(1, (b ?? 0) / 0.25) : max(0, 1 - max(0, (b ?? 0) - 0.08) / 0.06))
        guard alpha > 0.001 else { return }
        let k = still ? 1 : (1.3 - 0.3 * build) * (1 - 0.6 * collapse * collapse)
        // Spin is a function of time plus charge, never time × charge: the
        // phase stays continuous, and a released hold visibly unwinds.
        let clock = still ? 0 : t
        let wind = still ? 0 : h * h
        let tremor = still ? 0 : 1.8 * pow(h, 5)
        let c = CGPoint(x: c.x + sin(t * 71) * tremor, y: c.y + cos(t * 83) * tremor)

        glow(&ctx, at: c, radius: (170 + 110 * h) * k, color: mint, alpha: (0.14 + 0.34 * h) * alpha)

        if !still { sparks(&ctx, c: c, t: t, level: h, alpha: alpha, scale: 1 - 0.8 * collapse) }

        // Idle invitation: one slow ripple leaving the core.
        if !still, h < 1 {
            let p = (t / 2.4).truncatingRemainder(dividingBy: 1)
            ctx.stroke(circle(c, (66 + 78 * easeOut(p)) * k),
                       with: .color(mint.opacity(0.34 * (1 - p) * (1 - h) * alpha)), lineWidth: 1.2)
        }

        // Outer: sixty ticks lit clockwise by the charge.
        var unlit = Path(), lit = Path()
        for i in 0..<60 {
            let a = Double(i) / 60 * 2 * .pi - .pi / 2
            let on = h > 0 && Double(i) / 60 <= h
            let inner = 137 * k, outer = (i % 5 == 0 ? 149 : 144) * k + (on ? 2 : 0)
            let from = point(c, a, inner), to = point(c, a, outer)
            if on { lit.move(to: from); lit.addLine(to: to) } else { unlit.move(to: from); unlit.addLine(to: to) }
        }
        ctx.stroke(unlit, with: .color(.white.opacity(0.17 * alpha)), lineWidth: 1.5)
        ctx.stroke(lit, with: .color(mint.opacity(0.22 * alpha)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
        ctx.stroke(lit, with: .color(mint.opacity(alpha)), style: StrokeStyle(lineWidth: 2, lineCap: .round))

        // Middle: broken arcs turning against each other.
        var major = Path(), minor = Path()
        for i in 0..<3 {
            arc(&major, c, 118 * k, from: clock * 0.28 + wind * 8 + Double(i) * 2.094, sweep: 1.36)
            arc(&minor, c, 126 * k, from: -clock * 0.2 - wind * 11 + Double(i) * 2.094, sweep: 0.42)
        }
        ctx.stroke(major, with: .color(mint.opacity(0.14 * h * alpha)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
        ctx.stroke(major, with: .color(mint.opacity((0.38 + 0.5 * h) * alpha)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        ctx.stroke(minor, with: .color(hot.opacity((0.22 + 0.5 * h) * alpha)), style: StrokeStyle(lineWidth: 1, lineCap: .round))

        // Inner: the charge itself, with a white-hot head.
        ctx.stroke(circle(c, 96 * k), with: .color(.white.opacity(0.09 * alpha)), lineWidth: 5)
        if h > 0 {
            var fill = Path()
            arc(&fill, c, 96 * k, from: -.pi / 2, sweep: h * 2 * .pi)
            for (width, a) in [(20.0, 0.1), (12.0, 0.2), (5.0, 1.0)] {
                ctx.stroke(fill, with: .color(mint.opacity(a * alpha)), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            let head = point(c, h * 2 * .pi - .pi / 2, 96 * k)
            glow(&ctx, at: head, radius: 24, color: hot, alpha: 0.75 * alpha)
            ctx.fill(circle(head, 3.6), with: .color(.white.opacity(alpha)))
        }

        // The pad under the thumb: dark glass that heats from the middle.
        let pad = 66 * k
        ctx.fill(circle(c, pad), with: .radialGradient(
            Gradient(colors: [mint.opacity((0.16 + 0.44 * h) * alpha), mint.opacity(0.04 * alpha)]),
            center: c, startRadius: 0, endRadius: pad))
        ctx.stroke(circle(c, pad), with: .color(mint.opacity((0.35 + 0.55 * h) * alpha)), lineWidth: 1.2)
        let heat = max(0, h - 0.6) / 0.4
        glow(&ctx, at: c, radius: 80 * k, color: hot, alpha: (0.4 * heat + 0.6 * collapse) * alpha)
    }

    /// Sparks orbit wide, then fall in along a spiral; charge brings more, faster.
    private func sparks(_ ctx: inout GraphicsContext, c: CGPoint, t: Double, level h: Double, alpha: Double, scale: Double) {
        func place(_ m: Mote, _ p: Double) -> CGPoint {
            let r = (290 - 216 * pow(p, 1.7)) * scale
            return point(c, m.angle + t * 0.12 + 2.6 * p * p, r)
        }
        for m in Self.motes {
            // Each spark fades in at its own point in the charge.
            let present = min(1, max(0, (0.3 + 0.8 * h - m.rank) * 6))
            guard present > 0 else { continue }
            let p = (m.phase + m.speed * (t * 0.09 + 2.2 * h * h)).truncatingRemainder(dividingBy: 1)
            var trail = Path()
            trail.move(to: place(m, max(0, p - 0.012 - 0.05 * h)))
            trail.addLine(to: place(m, p))
            let bright = sin(.pi * min(1, p * 1.02)) * (0.4 + 0.6 * h) * present * alpha
            ctx.stroke(trail, with: .color((m.rank < 0.2 ? hot : mint).opacity(max(0, bright))),
                       style: StrokeStyle(lineWidth: m.size, lineCap: .round))
        }
    }

    // MARK: Detonation (b = 0 at the flash)

    private func detonation(_ ctx: inout GraphicsContext, c: CGPoint, size: CGSize, b: Double) {
        guard b >= 0, b < 1.2 else { return }
        let reach = hypot(size.width, size.height) / 2

        // A bloom from the core, never a full white screen.
        if b < 0.35 {
            let fade = pow(1 - b / 0.35, 2)
            glow(&ctx, at: c, radius: reach * (0.55 + 0.6 * b / 0.35), color: hot, alpha: 0.72 * fade)
        }

        for (delay, strength) in [(0.0, 1.0), (0.14, 0.35)] {
            let p = (b - delay) / 0.9
            guard p > 0, p < 1 else { continue }
            let r = 40 + reach * 1.1 * easeOut(p)
            let a = pow(1 - p, 1.5) * strength
            ctx.stroke(circle(c, r), with: .color(mint.opacity(0.12 * a)), lineWidth: 60 * (1 - p) + 8)
            ctx.stroke(circle(c, r), with: .color(mint.opacity(0.3 * a)), lineWidth: 14 * (1 - p) + 3)
            ctx.stroke(circle(c, r), with: .color(hot.opacity(a)), lineWidth: 3 * (1 - p) + 0.6)
        }

        for m in Self.motes {
            let p = b / (0.72 + 0.29 * m.speed)
            guard p < 1 else { continue }
            let travel = reach * (0.35 + 0.55 * m.phase)
            var streak = Path()
            streak.move(to: point(c, m.angle, 40 + travel * easeOut(max(0, p - 0.07))))
            streak.addLine(to: point(c, m.angle, 40 + travel * easeOut(p)))
            ctx.stroke(streak, with: .color((m.rank < 0.35 ? hot : mint).opacity(pow(1 - p, 1.4))),
                       style: StrokeStyle(lineWidth: m.size, lineCap: .round))
        }
    }

    // MARK: Behind the pick

    private func afterglow(_ ctx: inout GraphicsContext, size: CGSize, t: Double, b: Double) {
        let rise = min(1, max(0, (b - 0.3) / 0.8))
        let breath = still ? 0 : 0.03 * sin(t * 1.1)
        glow(&ctx, at: CGPoint(x: size.width / 2, y: size.height * 0.34),
             radius: max(size.width, 360) * 0.85, color: mint, alpha: (0.2 + breath) * rise)
        guard !still else { return }
        for m in Self.motes.prefix(16) {
            let p = (t * 0.045 * m.speed + m.phase).truncatingRemainder(dividingBy: 1)
            let x = m.angle / (2 * .pi) * size.width + sin(t * 0.5 * m.speed + m.phase * 9) * 12
            ctx.fill(circle(CGPoint(x: x, y: size.height * (1.03 - 1.06 * p)), m.size * 0.6),
                     with: .color(mint.opacity(0.4 * sin(.pi * p) * rise)))
        }
    }

    // MARK: Drawing helpers

    private func easeOut(_ x: Double) -> Double { 1 - pow(1 - min(1, max(0, x)), 3) }

    private func point(_ c: CGPoint, _ angle: Double, _ r: Double) -> CGPoint {
        CGPoint(x: c.x + cos(angle) * r, y: c.y + sin(angle) * r)
    }

    private func circle(_ c: CGPoint, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    private func arc(_ path: inout Path, _ c: CGPoint, _ r: Double, from: Double, sweep: Double) {
        path.move(to: point(c, from, r))
        path.addArc(center: c, radius: r, startAngle: .radians(from), endAngle: .radians(from + sweep), clockwise: false)
    }

    private func glow(_ ctx: inout GraphicsContext, at c: CGPoint, radius: Double, color: Color, alpha: Double) {
        guard alpha > 0.001, radius > 0 else { return }
        ctx.fill(circle(c, radius), with: .radialGradient(
            Gradient(stops: [.init(color: color.opacity(alpha), location: 0),
                             .init(color: color.opacity(alpha * 0.32), location: 0.42),
                             .init(color: color.opacity(0), location: 1)]),
            center: c, startRadius: 0, endRadius: radius))
    }
}
