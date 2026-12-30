import SwiftUI

/// Shared by the app, SpriteKit office and widget extension.
struct AgentSilhouette: Shape {
    /// Keep the face distinct from both the dark page and the white eyes.
    static func contrasting(_ color: Color) -> Color {
        let rgb = color.resolve(in: EnvironmentValues())
        let luminance = 0.2126 * rgb.linearRed + 0.7152 * rgb.linearGreen + 0.0722 * rgb.linearBlue
        if luminance < 0.04 { return color.mix(with: .white, by: 0.35) }
        if luminance > 0.75 { return color.mix(with: .black, by: 0.25) }
        return color
    }

    let index: Int

    func path(in rect: CGRect) -> Path {
        // Both platforms use a 100 × 100 coordinate space.
        var p = Path()
        func dot(_ x: CGFloat, _ y: CGFloat, radius: CGFloat) {
            p.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        }
        switch index {
        case 0:
            dot(50, 50, radius: 48)
        case 1:
            p.move(to: CGPoint(x: 50, y: 0))
            p.addCurve(to: CGPoint(x: 94, y: 56), control1: CGPoint(x: 62, y: 0), control2: CGPoint(x: 94, y: 35))
            p.addCurve(to: CGPoint(x: 50, y: 98), control1: CGPoint(x: 94, y: 81), control2: CGPoint(x: 75, y: 98))
            p.addCurve(to: CGPoint(x: 6, y: 56), control1: CGPoint(x: 25, y: 98), control2: CGPoint(x: 6, y: 81))
            p.addCurve(to: CGPoint(x: 50, y: 0), control1: CGPoint(x: 6, y: 35), control2: CGPoint(x: 38, y: 0))
        case 2:
            dot(32, 57, radius: 31)
            dot(68, 57, radius: 31)
            dot(50, 32, radius: 31)
        case 3:
            p.addRoundedRect(in: CGRect(x: 10, y: 10, width: 80, height: 80), cornerSize: CGSize(width: 17, height: 17))
        case 4:
            for i in 0..<5 {
                let angle = CGFloat(i) * .pi * 0.4
                dot(50 + 24 * sin(angle), 50 - 24 * cos(angle), radius: 25)
            }
        case 5:
            p.addRoundedRect(in: CGRect(x: 1, y: 14, width: 98, height: 72), cornerSize: CGSize(width: 36, height: 36))
        case 6:
            let radius = CGSize(width: 21, height: 21)
            p.addRoundedRect(in: CGRect(x: 0, y: 29, width: 100, height: 42), cornerSize: radius)
            p.addRoundedRect(in: CGRect(x: 29, y: 0, width: 42, height: 100), cornerSize: radius)
        default:
            p = UnevenRoundedRectangle(
                topLeadingRadius: 42, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 42,
                style: .circular
            ).path(in: CGRect(x: 8, y: 6, width: 84, height: 86))
        }
        return p.applying(Self.transform(in: rect))
    }

    /// The resting expression, slightly widened for legibility in small stacks.
    func eyes(in rect: CGRect) -> Path {
        var p = Path()
        let gaze: CGFloat = index == 6 ? 7 : 10
        for side in [-1, 1] {
            let x = 50 + gaze + CGFloat(side) * 11.6
            let width: CGFloat = side < 0 ? 11 : 10
            p.addRoundedRect(in: CGRect(x: x - width / 2, y: 30, width: width, height: 24),
                             cornerSize: CGSize(width: width / 2, height: width / 2))
        }
        return p.applying(Self.transform(in: rect))
    }

    private static func transform(in rect: CGRect) -> CGAffineTransform {
        CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / 100, y: rect.height / 100)
    }
}

/// A single pose shared by WidgetKit and compact surfaces. No animation clock.
struct AgentPortrait: View {
    let index: Int
    let color: Color
    let size: CGFloat

    var body: some View {
        let shape = AgentSilhouette(index: index)
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        ZStack {
            shape.fill(AgentSilhouette.contrasting(color))
            shape.eyes(in: bounds).fill(.white)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(-18))
        .accessibilityHidden(true)
    }
}
