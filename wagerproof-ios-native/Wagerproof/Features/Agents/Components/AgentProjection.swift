import SwiftUI

/// Orthographic camera. Rotate a solid in yaw and pitch, then bank the head
/// and its face together. The renderer only needs the resulting silhouette.
struct AgentProjection {
    private let cy, sy, cp, sp: Double
    private let transform: CGAffineTransform
    private let frame: AgentFrame

    init(_ frame: AgentFrame) {
        self.frame = frame
        let rad = Double.pi / 180
        cy = cos(frame.yaw * rad)
        sy = sin(frame.yaw * rad)
        cp = cos(frame.pitch * rad)
        sp = sin(frame.pitch * rad)
        transform = CGAffineTransform(rotationAngle: frame.roll * rad)
            .scaledBy(x: frame.scaleX, y: frame.scaleY)
    }

    private struct Ball {
        let x, y, r, z: Double
        init(_ x: Double, _ y: Double, _ r: Double, _ z: Double = 0) {
            self.x = x
            self.y = y
            self.r = r
            self.z = z
        }
    }

    // Front and back corners give slabs thickness. Round bodies use
    // revolved profiles or unions of overlapping lobes.
    private static let solids: [[Ball]] = [
        [Ball(0, 0, 48)],
        [Ball(0, 6, 43), Ball(0, -7, 37), Ball(0, -19, 29), Ball(0, -32, 17)],
        [Ball(-18, 7, 31), Ball(18, 7, 31), Ball(0, -18, 31)],
        (0..<8).map { Ball($0 & 1 == 0 ? 23 : -23, $0 & 2 == 0 ? 23 : -23, 17, $0 < 4 ? 14 : -14) },
        (0..<5).map {
            let a = Double($0) * .pi * 0.4
            return Ball(24 * sin(a), -24 * cos(a), 25)
        },
        [Ball(-13, 0, 36), Ball(13, 0, 36)],
        [Ball(0, 0, 21), Ball(-15, 0, 21), Ball(15, 0, 21), Ball(0, -15, 21),
         Ball(0, 15, 21), Ball(-29, 0, 21), Ball(29, 0, 21), Ball(0, -29, 21), Ball(0, 29, 21)],
        [Ball(0, -11, 33), Ball(-15, -6, 27), Ball(15, -6, 27),
         Ball(-24, 24, 18, 12), Ball(24, 24, 18, 12), Ball(-24, 24, 18, -12), Ball(24, 24, 18, -12)]
    ]
    private static let depths = [47.0, 41, 30, 31, 25, 34, 22, 32]
    private static let samples = 80
    private static let axes = (0..<samples).map { i -> SIMD2<Double> in
        let a = 2 * .pi * Double(i) / Double(samples)
        return SIMD2(cos(a), sin(a))
    }

    private func project(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
        CGPoint(x: cy * x + sy * z, y: cp * y + sp * (cy * z - sy * x))
    }

    /// Ray intersection with a rounded hull. Taking the farthest hit on
    /// individual lobes preserves the notches in a cloud, plus or flower.
    private func outline(_ index: Int) -> [Double] {
        let n = Self.samples
        let axes = Self.axes
        if index == 0 { return Array(repeating: 48, count: n) }
        let balls = Self.solids[index].map { b in
            let c = project(b.x, b.y, b.z)
            return Ball(c.x, c.y, b.r)
        }
        if index == 2 || index == 4 || index == 6 {
            return axes.map { v in
                var far = 0.0
                for b in balls {
                    let d = b.x * v.y - b.y * v.x
                    let chord = b.r * b.r - d * d
                    if chord >= 0 { far = max(far, b.x * v.x + b.y * v.y + sqrt(chord)) }
                }
                return far
            }
        }
        return Self.hull(balls)
    }

    private static func hull(_ balls: [Ball]) -> [Double] {
        let n = samples
        let support = axes.map { v in
            balls.reduce(0.0) { max($0, $1.x * v.x + $1.y * v.y + $1.r) }
        }
        return (0..<n).map { i in
            var r = support[i]
            for j in 1..<(n / 5) {
                let a = support[(i + j) % n]
                let b = support[(i - j + n) % n]
                r = min(r, min(a, b) / axes[j].x)
            }
            return r
        }
    }

    // The face rests at a tilt. Build upright shapes in its local coordinates
    // so they can still roll during the work and completion turns.
    private static let introShapes: [[Double]] = {
        let bank = -AgentFrame().roll * .pi / 180
        let c = cos(bank), s = sin(bank)
        func polygon(_ count: Int, radius: Double, down: Double = 0) -> [Double] {
            let corners = (0..<count).map { i -> Ball in
                let angle = Double(i) * 2 * .pi / Double(count)
                let x = radius * sin(angle)
                let y = down - radius * cos(angle)
                return Ball(x * c - y * s, x * s + y * c, 10)
            }
            return hull(corners)
        }
        let egg = axes.map { v -> Double in
            let y = v.y * c - v.x * s
            return 48 * (1 + (0.14 * y - 0.1) * (1 - y * y))
        }
        return [Array(repeating: 48, count: samples), egg,
                polygon(6, radius: 39), polygon(3, radius: 45, down: 11.25)]
    }()

    private func introRadii() -> [Double] {
        let m = min(3, max(0, frame.morph))
        let stage = Int(m)
        let from = Self.introShapes[stage]
        let fraction = m - Double(stage)
        guard fraction > 0 else { return from }
        let to = Self.introShapes[stage + 1]
        return from.indices.map { from[$0] + (to[$0] - from[$0]) * fraction }
    }

    static func sourceWeights(_ previous: [Double]?, toward index: Int, fraction: Double) -> [Double] {
        var weights = previous?.map { $0 * (1 - fraction) } ?? Array(repeating: 0.0, count: depths.count)
        weights[index] += previous == nil ? 1 : fraction
        return weights
    }

    private func blendedOutline(_ weights: [Double]) -> [Double] {
        var result = Array(repeating: 0.0, count: Self.samples)
        for (index, weight) in weights.enumerated() where weight > 0 {
            let radii = outline(index)
            if weight == 1 { return radii }
            for i in result.indices { result[i] += radii[i] * weight }
        }
        return result
    }

    func body(_ index: Int, previous: Int? = nil, amount: Double = 1, intro: Bool = false, weights: [Double]? = nil) -> Path {
        let roundness = min(1, max(frame.collapse, frame.mark, frame.dots))
        let old = weights.map(blendedOutline) ?? previous.flatMap { $0 != index && amount < 1 ? outline($0) : nil }
        if roundness >= 1 || (index == 0 && old == nil && !intro) {
            return Path(ellipseIn: CGRect(x: -48, y: -48, width: 96, height: 96)).applying(transform)
        }
        let radii = intro ? introRadii() : outline(index)
        var result = Path()
        for i in Self.axes.indices {
            let from = old?[i] ?? radii[i]
            let r = from + (radii[i] - from) * amount
            let radius = r + (48 - r) * roundness
            let axis = Self.axes[i]
            let pt = CGPoint(x: axis.x * radius, y: axis.y * radius).applying(transform)
            if i == 0 { result.move(to: pt) } else { result.addLine(to: pt) }
        }
        result.closeSubpath()
        return result
    }
    /// Extra samples along the long edges allow a bent smile or chevron.
    private static let rim = (0..<48).map { n -> SIMD2<Double> in
        let a = (Double(n) + 0.5) * .pi / 24
        return SIMD2(cos(a), sin(a))
    }

    func eyes(_ index: Int, previous: Int? = nil, amount: Double = 1, intro: Bool = false, weights: [Double]? = nil) -> Path {
        let f = frame
        var result = Path()
        let old = previous ?? index
        let sourceDepth = weights.map { w in w.indices.reduce(0.0) { $0 + w[$1] * Self.depths[$1] } } ?? Self.depths[old]
        let sourceGap = weights.map { 1 - 0.2 * $0[6] } ?? (old == 6 ? 0.8 : 1.0)
        let depth = intro ? (45 - 17 * f.triangleAmount)
                          : sourceDepth + (Self.depths[index] - sourceDepth) * amount
        let spacing = sourceGap * (1 - amount) + (index == 6 ? 0.8 : 1.0) * amount
        for side in [-1.0, 1.0] {
            let blink = min(1, max(0, side < 0 ? f.blinkL : f.blinkR))
            let flat = f.eyeWidth > 1.5 * f.eyeHeight && f.smile == 0
            let width = f.eyeWidth + (21 - f.eyeWidth) * abs(f.smile)
            let height = f.eyeHeight + (8 - f.eyeHeight) * abs(f.smile)
            let iw = width + ((side < 0 ? 8 : 19) - width) * f.inspect
            let ih = height + ((side < 0 ? 8 : 27) - height) * f.inspect
            let w = (flat ? iw + (3 - iw) * blink : iw) / 2
            let h = (flat ? ih : ih + (1.8 - ih) * blink) / 2
            let radius = min(w, h)
            let tilt = side * f.slant * Double.pi / 180
            let c = cos(tilt), s = sin(tilt)
            var count = 0
            var eye = Path()
            for v in Self.rim {
                var u = v.x * radius + min(1, max(-1, v.x * 3.4)) * (w - radius)
                var l = v.y * radius + min(1, max(-1, v.y * 3.4)) * (h - radius)
                let arch = min(1, abs(u) / (w * 0.78))
                l += (arch * arch - 0.5) * 7.0 * f.smile * (1 - blink)
                u += side * f.bend * (abs(l) / h - 0.55) * 9.0
                let x = side * f.eyeGap * 0.5 * spacing + c * u - s * l
                let y = s * u + c * l
                let z = sqrt(max(0, 2209 - x * x - y * y))
                // The far eye crosses the horizon before its partner.
                if cp * (cy * z * 47 / depth - sy * x) - sp * y < 0 { continue }
                let point = project(x, y, z * depth / 47).applying(transform)
                if count == 0 { eye.move(to: point) } else { eye.addLine(to: point) }
                count += 1
            }
            if count > 2 { eye.closeSubpath(); result.addPath(eye) }
        }
        return result
    }

    static func body(index: Int, frame: AgentFrame) -> Path {
        AgentProjection(frame).body(safeIndex(index))
    }

    static func eyes(index: Int, frame: AgentFrame) -> Path {
        let projection = AgentProjection(frame)
        let i = safeIndex(index)
        let eyes = projection.eyes(i)
        guard !eyes.isEmpty else { return Path() }
        return eyes.intersection(projection.body(i))
    }

    static func safeIndex(_ index: Int) -> Int {
        solids.indices.contains(index) ? index : 0
    }
}
