import SwiftUI

// The caller owns the face transition and clock. These marks use a 100-point
// coordinate space centered on the face, even while the body contracts.
func drawAgentSignal(
    _ ctx: inout GraphicsContext, action: AgentAction, age: Double, color: Color, strength: Double
) {
    guard strength > 0 else { return }
    let t = max(0, age)
    let tau = 2 * Double.pi
    let tint = color.opacity(min(1, strength))

    func unit(_ x: Double) -> Double { min(1, max(0, x)) }

    func ease(_ x: Double) -> Double {
        let u = unit(x)
        return u * u * (3 - 2 * u)
    }

    func dot(_ radius: Double, x: Double = 0, y: Double = 0, alpha: Double = 1) {
        guard alpha > 0 else { return }
        let rect = CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
        ctx.fill(Path(ellipseIn: rect), with: .color(tint.opacity(alpha)))
    }

    func ring(_ radius: Double, width: Double, alpha: Double) {
        guard alpha > 0 else { return }
        let rect = CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)
        ctx.stroke(Path(ellipseIn: rect), with: .color(tint.opacity(alpha)), lineWidth: width)
    }

    switch action {
    case .radar:
        for i in 0..<3 {
            let wave = (t / 1.3 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            ring(8 + 34 * wave, width: 1.4 - 0.6 * wave, alpha: 0.9 * (1 - wave))
        }
        dot(7.7)

    case .progress, .loading:
        let fill = unit(t / 2.2)
        let radius = 25.5 + 2.5 * (1 - ease(t / 0.4))
        ring(radius, width: 2, alpha: 0.16)
        var arc = Path()
        arc.addArc(center: .zero, radius: radius, startAngle: .degrees(-90),
                   endAngle: .degrees(-90 + 360 * fill), clockwise: false)
        ctx.stroke(arc, with: .color(tint), lineWidth: 2)
        dot(action == .loading ? 7.7 + 0.55 * sin(t * tau) : 7.7)

    case .spawning:
        // Five arrivals spiral into the central dot, then hold for the face to return.
        for i in 0..<5 {
            let u = unit((t - 0.18 * Double(i)) / 0.66)
            let distance = 40 * (1 - u) * (1 - 0.65 * u)
            let angle = Double(i) * 2.4 + u * 1.05
            let intensity = sin(.pi * u)
            dot(1.7 + 1.3 * intensity, x: distance * cos(angle), y: distance * sin(angle),
                alpha: 0.9 * intensity)
        }
        dot(7.7)

    case .dictating:
        // A delayed pulse reaches the outer pair with a short lull between phrases.
        for i in 1...2 {
            let time = t - 0.09 * Double(i - 1)
            let beat = 0.5 + 0.5 * cos((time - 0.23) * tau / 0.54)
            let phrase = 0.5 + 0.5 * cos((time - 0.36) * tau / 3.6)
            let pulse = beat * (0.22 + 0.78 * phrase * phrase)
            let offset = 18 * Double(i) * (0.78 + 0.22 * strength)
            dot(3.2 + 2.6 * pulse, x: -offset, y: -1.8 * pulse)
            dot(3.2 + 2.6 * pulse, x: offset, y: -1.8 * pulse)
        }
        dot(6.7)

    case .sending, .receiving:
        let sending = action == .sending
        let period = sending ? 1.5 : 1.7
        let beat = t.truncatingRemainder(dividingBy: period)
        let wave = unit((beat - (sending ? 0.31 : 0.95)) / (sending ? 0.38 : 0.5))
        let extent = sending ? 14.0 : 11.0
        ring(8 + extent * wave * (2 - wave), width: 1, alpha: 0.75 * (1 - wave) * ease(wave * 6))
        if sending {
            for i in 0...1 {
                let u = unit((beat - 0.66 - 0.13 * Double(i)) / 0.5)
                let distance = u * (0.55 + 0.45 * u)
                let size = i == 0 ? 1.0 : 0.5
                dot((3.7 - 1.7 * distance) * size, x: 35 * distance, y: -30 * distance,
                    alpha: (1 - distance * distance) * size * size)
            }
        } else {
            let u = unit(beat / 0.57)
            let heading = -2.65 + 2.7 * sin(0.68 * floor(t / period)) + 0.35 * u
            let distance = 42 * (1 - u) * (1 - 0.7 * u)
            dot(1.6 + 2.1 * u, x: distance * cos(heading), y: distance * sin(heading),
                alpha: ease(u / 0.65))
        }
        dot(8.1 + 0.9 * sin(.pi * wave))

    case .uploading:
        // Two incoming points settle into opposite phases of an inclined orbit.
        let angle = (t - 1.38) * tau / 5.8
        for i in 0...1 {
            let u = unit((t - 0.17 - Double(i) * 1.2) / 0.84)
            let approach = (1 - u) * (1 - u) * (1 - u)
            let side = i == 0 ? 1.0 : -1.0
            let x = side * 17 * cos(angle) * (1 - approach) - 50 * approach
            let y = -side * 8.5 * sin(angle) * (1 - approach) + 44 * approach
            dot(2.6 + 1.5 * ease(u * 2), x: x, y: y, alpha: ease(u * 2.5))
        }
        dot(8.1)

    case .writing:
        let beat = t.truncatingRemainder(dividingBy: 2.4)
        let travel = ease(beat / 1.72)
        let lift = ease((beat - 1.72) / 0.68)
        let end = -22 + 50 * travel
        let start = -22 + 50 * ease((beat - 1.7) / 0.48)
        if start < end {
            var ink = Path()
            ink.move(to: CGPoint(x: start, y: 19 + 1.3 * sin(start * 0.38)))
            for i in 1...40 {
                let x = start + (end - start) * Double(i) / 40
                ink.addLine(to: CGPoint(x: x, y: 19 + 1.3 * sin(x * 0.38)))
            }
            ctx.stroke(ink, with: .color(tint), style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
        }
        // The raised nib returns above the ink as the old line clears from the left.
        var pen = ctx
        pen.translateBy(x: end - 50 * lift, y: 18 + 1.3 * sin(end * 0.38) - 8 * sin(.pi * lift))
        pen.rotate(by: .degrees(17))
        var barrel = Path()
        barrel.move(to: CGPoint(x: 0, y: -47))
        barrel.addLine(to: CGPoint(x: 0, y: -23))
        pen.stroke(barrel, with: .color(tint), style: StrokeStyle(lineWidth: 12.2, lineCap: .round))
        var nib = Path()
        nib.move(to: .zero)
        nib.addCurve(to: CGPoint(x: 0, y: -14), control1: CGPoint(x: -2, y: -3),
                     control2: CGPoint(x: -11, y: -13))
        nib.addCurve(to: .zero, control1: CGPoint(x: 11, y: -13), control2: CGPoint(x: 2, y: -3))
        pen.fill(nib, with: .color(tint))

    case .poweringDown:
        let glow = 0.5 + 0.5 * sin(t * tau / 4)
        dot(10.4 + 3.1 * glow, alpha: 0.055 + 0.095 * glow)
        dot(5.4, alpha: 0.92 - 0.39 * glow)

    default:
        return
    }
}
