import SwiftUI
import WagerproofDesign

/// A single introduction. Continue is always available. The team can also
/// be tapped to play a staggered cheer without changing the user's draft.
struct OnboardingAgentHQPage: View {
    @Environment(\.onboardingPageIsActive) private var isActive
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var entrance = Date.now
    @State private var cheer: Date?

    var body: some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: 16) {
                    Button { cheer = .now } label: {
                        TimelineView(.animation(minimumInterval: 1.0 / 45,
                                                paused: reduced || !isActive || phase != .active)) { tick in
                            Canvas { context, size in
                                let scene = SportsTeamScene(
                                    time: reduced ? 0 : max(0, tick.date.timeIntervalSince(entrance)),
                                    reaction: cheer.map { tick.date.timeIntervalSince($0) },
                                    still: reduced
                                )
                                scene.draw(in: &context, size: size)
                            }
                        }
                        .aspectRatio(350.0 / 320, contentMode: .fit)
                        .frame(maxWidth: min(450, max(285, area.size.height * 0.66)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Five sports agents in team gear")
                    .accessibilityHint("Play a team cheer")
                    .sensoryFeedback(.impact(weight: .light), trigger: cheer)

                    VStack(spacing: 2) {
                        Text("We solve this with")
                            .font(.system(size: 30, weight: .bold)).tracking(-0.8)
                        Text("Sports Agents")
                            .font(.system(size: 40, weight: .bold)).tracking(-1.2)
                            .foregroundStyle(Color(hex: 0x2BDB91))
                    }
                    .multilineTextAlignment(.center)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .pageEntrance(index: 1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .onChange(of: isActive, initial: true) { _, active in
            if active { entrance = .now }
        }
    }
}

/// The faces use the same 3D silhouettes and eyes as the roster. Pose the
/// accessories in local head space before applying the bank, squash and hop.
private struct SportsTeamScene {
    let time: Double
    let reaction: Double?
    let still: Bool

    private struct Player {
        let shape: Int
        let color: Int
        let x, y, size, lean, look: Double
    }

    private static let players = [
        Player(shape: 3, color: 0xFF7810, x: 75, y: 86, size: 91, lean: -13, look: 22),
        Player(shape: 2, color: 0x945CFF, x: 251, y: 74, size: 90, lean: 12, look: -13),
        Player(shape: 1, color: 0x437BFA, x: 64, y: 237, size: 81, lean: -10, look: 18),
        Player(shape: 4, color: 0xF261A1, x: 284, y: 233, size: 85, lean: 13, look: -24),
        Player(shape: 0, color: 0x15BC79, x: 173, y: 173, size: 123, lean: -8, look: 10)
    ]
    private var navy: Color { Color(hex: 0x122241) }
    private var gold: Color { Color(hex: 0xFFC838) }

    func draw(in context: inout GraphicsContext, size: CGSize) {
        let unit = min(size.width / 350, size.height / 320)
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.scaleBy(x: unit, y: unit)
        context.translateBy(x: -175, y: -160)
        for (i, player) in Self.players.enumerated() {
            drawPlayer(player, index: i, in: context)
        }
    }

    private func drawPlayer(_ player: Player, index: Int, in context: GraphicsContext) {
        var c = context
        let i = Double(index)
        let phase = time * (1.72 + 0.08 * i) + 1.92 * i
        let wave = still ? 0 : sin(phase)
        let start = still ? 1 : min(1, max(0, (time - 0.065 * i) / 0.45))
        let pop = 1 - pow(1 - start, 3) * cos(5 * start)
        let elapsed = (reaction ?? -2) - 0.085 * i
        let beat = still ? 0 : max(0, min(1, elapsed / 0.71))
        let jump = 4 * beat * (1 - beat)
        let tilt = player.lean + 4 * wave + (index.isMultiple(of: 2) ? 13 : -13) * jump
        let scale = player.size / 100 * (0.65 + 0.35 * pop)
        c.opacity = min(1, start * 4)
        c.translateBy(x: player.x + wave * 2, y: player.y + 19 * (1 - pop) + 4 * wave - 19 * jump)
        c.rotate(by: .degrees(tilt))
        c.scaleBy(x: scale * (1 - jump * 0.04), y: scale * (1 + jump * 0.07))

        let gaze = still ? 0 : sin(time * 1.08 + i) * 8
        var face = AgentFrame(yaw: player.look + gaze, pitch: 6 + 4 * wave, roll: 0)
        let blink = (time + 0.85 * i).truncatingRemainder(dividingBy: 4.6)
        let close = still ? 0 : max(0, 1 - abs(blink - 0.74) / 0.105)
        face.blinkL = close
        face.blinkR = close
        face.smile = max(0, jump * 1.6 - 0.6)
        if index == 2 { face.smile = max(face.smile, still ? 0 : max(0, 1 - abs(blink - 2.1) * 3)) }
        if index == 4 { face.pitch = 3 + 4 * wave }
        let projection = AgentProjection(face)
        let shape = projection.body(player.shape)
        c.fill(shape, with: .color(Color(hex: player.color)))
        c.fill(projection.eyes(player.shape), with: .color(.white))
        c.translateBy(x: gaze * 0.15, y: wave * 0.3)
        switch index {
        case 0: baseballCap(in: c)
        case 1:
            headband(in: c)
            basketball(in: c, lift: still ? 0 : abs(sin(time * 2.75)))
        case 2: foamFinger(in: c, wave: wave, jump: jump)
        case 3: visorAndWhistle(in: c, wave: wave)
        default: helmet(in: c)
        }
    }

    private func line(_ path: Path, _ color: Color, _ width: Double, in c: GraphicsContext) {
        c.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func ball(_ x: Double, _ y: Double, _ r: Double, _ color: Color, in c: GraphicsContext) {
        c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2*r, height: 2*r)), with: .color(color))
    }

    private func baseballCap(in c: GraphicsContext) {
        let blue = Color(hex: 0x356FFF)
        let shadow = Color(hex: 0x2145B8)
        ball(-4, -61, 5, shadow, in: c)
        let crown = Path { p in
            p.move(to: .init(x: -44, y: -22))
            p.addCurve(to: .init(x: 40, y: -26), control1: .init(x: -47, y: -73), control2: .init(x: 33, y: -80))
            p.addQuadCurve(to: .init(x: -44, y: -22), control: .init(x: -6, y: -31))
        }
        c.fill(crown, with: .color(blue))
        c.fill(Path { p in
            p.move(to: .init(x: -44, y: -22))
            p.addQuadCurve(to: .init(x: -4, y: -62), control: .init(x: -44, y: -57))
            p.addQuadCurve(to: .init(x: -18, y: -26), control: .init(x: -20, y: -46))
        }, with: .color(shadow))
        let brim = Path { p in
            p.move(to: .init(x: -20, y: -24))
            p.addQuadCurve(to: .init(x: 58, y: -17), control: .init(x: 44, y: -38))
        }
        line(brim.offsetBy(dx: 0, dy: 4), shadow, 9, in: c)
        line(brim, blue, 9, in: c)
        let mark = Path { p in
            p.move(to: .init(x: 5, y: -48))
            p.addLine(to: .init(x: 9, y: -37))
            p.addLine(to: .init(x: 15, y: -46))
            p.addLine(to: .init(x: 19, y: -37))
            p.addLine(to: .init(x: 25, y: -48))
        }
        line(mark, .white, 3.4, in: c)
    }

    private func headband(in c: GraphicsContext) {
        let band = Path { p in
            p.move(to: .init(x: -38, y: -20))
            p.addQuadCurve(to: .init(x: 38, y: -20), control: .init(x: -2, y: -31))
        }
        line(band, .white, 14, in: c)
        line(band.offsetBy(dx: 0, dy: -2.1), Color(hex: 0xFF7834), 2.5, in: c)
        line(band.offsetBy(dx: 0, dy: 2.1), Color(hex: 0x2B56DD), 2.4, in: c)
    }

    private func basketball(in context: GraphicsContext, lift: Double) {
        var c = context
        c.translateBy(x: 59, y: 28 - 20 * lift)
        c.rotate(by: .degrees(18 + 42 * lift))
        ball(0, 0, 18, Color(hex: 0xFF8B35), in: c)
        let seams = Path { p in
            p.move(to: .init(x: -18, y: 0)); p.addLine(to: .init(x: 18, y: 0))
            p.move(to: .init(x: 0, y: -18)); p.addLine(to: .init(x: 0, y: 18))
            for x in [-10.0, 10] {
                p.move(to: .init(x: x, y: -15))
                p.addQuadCurve(to: .init(x: x, y: 15), control: .init(x: x * 0.45, y: 0))
            }
        }
        line(seams, Color(hex: 0x592A1E), 1.8, in: c)
    }

    private func foamFinger(in context: GraphicsContext, wave: Double, jump: Double) {
        var c = context
        c.translateBy(x: -42, y: 26 - jump * 9)
        c.rotate(by: .degrees(-5 + 9 * wave - jump * 11))
        let finger = Path { p in
            p.move(to: .init(x: -15, y: 1))
            p.addLine(to: .init(x: -19, y: -36))
            p.addQuadCurve(to: .init(x: -10, y: -40), control: .init(x: -19, y: -45))
            p.addLine(to: .init(x: -10, y: -66))
            p.addCurve(to: .init(x: 4, y: -66), control1: .init(x: -10, y: -77), control2: .init(x: 4, y: -77))
            p.addLine(to: .init(x: 4, y: -43))
            p.addQuadCurve(to: .init(x: 16, y: -36), control: .init(x: 14, y: -46))
            p.addLine(to: .init(x: 16, y: -31))
            p.addQuadCurve(to: .init(x: 21, y: -20), control: .init(x: 29, y: -29))
            p.addLine(to: .init(x: 13, y: 1))
            p.closeSubpath()
        }
        c.fill(finger, with: .color(gold))
        line(finger, Color(hex: 0xD88613), 2.5, in: c)
        c.draw(Text("#1").font(.system(size: 19, weight: .black, design: .rounded)).foregroundColor(navy), at: .init(x: 0, y: -20))
    }

    private func visorAndWhistle(in c: GraphicsContext, wave: Double) {
        let visor = Path { p in
            p.move(to: .init(x: -39, y: -21))
            p.addQuadCurve(to: .init(x: 39, y: -19), control: .init(x: 0, y: -36))
        }
        line(visor, gold, 12, in: c)
        let brim = Path { p in
            p.move(to: .init(x: -60, y: -15))
            p.addQuadCurve(to: .init(x: 12, y: -20), control: .init(x: -25, y: -26))
        }
        line(brim.offsetBy(dx: 0, dy: 4), Color(hex: 0xE67818), 7, in: c)
        line(brim, gold, 7, in: c)
        var w = c
        w.translateBy(x: -8, y: 48)
        w.rotate(by: .degrees(-16 + 12 * wave))
        let strap = Path { p in
            p.move(to: .init(x: -23, y: -25))
            p.addQuadCurve(to: .init(x: 0, y: 5), control: .init(x: -10, y: -1))
            p.addLine(to: .init(x: 30, y: -21))
        }
        line(strap, navy, 3, in: w)
        ball(0, 7, 9, .white, in: w)
        w.fill(Path(roundedRect: CGRect(x: -21, y: -1, width: 21, height: 9), cornerRadius: 2), with: .color(.white))
        ball(0, 7, 4, Color(hex: 0x7989A3), in: w)
    }

    private func helmet(in c: GraphicsContext) {
        let shell = Path { p in
            p.move(to: .init(x: -41, y: 31))
            p.addCurve(to: .init(x: 54, y: -14), control1: .init(x: -100, y: -60), control2: .init(x: 37, y: -98))
            p.addLine(to: .init(x: 43, y: -14))
            p.addQuadCurve(to: .init(x: -31, y: -13), control: .init(x: 13, y: -28))
            p.addLine(to: .init(x: -29, y: 17))
            p.addQuadCurve(to: .init(x: -41, y: 31), control: .init(x: -32, y: 31))
        }
        c.fill(shell, with: .color(.white))
        var paint = c
        paint.clip(to: shell)
        let stripe = Path { p in
            p.move(to: .init(x: -1, y: -59))
            p.addQuadCurve(to: .init(x: 12, y: -17), control: .init(x: 12, y: -43))
        }
        line(stripe, navy, 13, in: paint)
        line(stripe, Color(hex: 0x2BDB91), 5, in: paint)
        let guardRail = Path { p in
            p.move(to: .init(x: -39, y: 12))
            p.addLine(to: .init(x: -25, y: 27))
            p.addQuadCurve(to: .init(x: 48, y: 26), control: .init(x: 17, y: 32))
            p.addQuadCurve(to: .init(x: 52, y: -14), control: .init(x: 58, y: 12))
            p.move(to: .init(x: -23, y: 28))
            p.addLine(to: .init(x: -18, y: 43))
            p.addQuadCurve(to: .init(x: 41, y: 42), control: .init(x: 8, y: 49))
            p.addLine(to: .init(x: 48, y: 26))
            p.move(to: .init(x: 21, y: 29)); p.addLine(to: .init(x: 20, y: 44))
        }
        line(guardRail, navy, 6.5, in: c)
        line(guardRail, Color(hex: 0xD8E5EE), 3.1, in: c)
        ball(-40, 11, 11, .white, in: c)
        ball(-40, 11, 6.5, navy, in: c)
        ball(-40, 11, 3.5, Color(hex: 0x73849B), in: c)
    }
}
