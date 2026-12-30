import SwiftUI

/// Orthographic camera. Rotate a solid in yaw and pitch, then bank the head
/// and its face together. The renderer only needs the resulting silhouette.
struct AgentProjection {
    fileprivate let cy, sy, cp, sp: Double
    fileprivate let transform: CGAffineTransform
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

    fileprivate func project(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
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
    /// Follow the visible silhouette, including a morph that was interrupted.
    func crownFit(_ index: Int, previous: Int? = nil, amount: Double = 1, intro: Bool = false, weights: [Double]? = nil) -> AgentCrown.Fit {
        let fits = AgentCrown.fits
        if intro { return fits[0] }
        var fit = fits[index]
        if let weights {
            var total = amount
            for (i, weight) in weights.enumerated() where weight > 0 && amount < 1 {
                total += weight * (1 - amount)
                fit = fit.blend(fits[i], weight * (1 - amount) / total)
            }
        } else if let previous, previous != index {
            fit = fits[previous].blend(fit, amount)
        }
        return fit.blend(fits[0], min(1, max(frame.collapse, frame.mark, frame.dots)))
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

/// A crown worn by the head, in the same 3D space as the solids. It is a ring
/// of revolution seated on the surface, so yaw, pitch, bank, squash and morphs
/// carry it with the face. Its far side passes behind the head.
struct AgentCrown {
    struct Metal {
        let light, base, shade, deep: Color
        let gem: Color?
        let inside: Color
        // The light stays put, so facets and gems catch it as the head turns.
        let sheen: Gradient

        init(light: Color, base: Color, shade: Color, deep: Color, gem: Color? = nil) {
            self.light = light
            self.base = base
            self.shade = shade
            self.deep = deep
            self.gem = gem
            inside = deep.mix(with: shade, by: 0.35)
            sheen = Gradient(stops: [
                .init(color: shade, location: 0), .init(color: base, location: 0.14),
                .init(color: light, location: 0.34), .init(color: base, location: 0.56),
                .init(color: shade, location: 0.86), .init(color: shade.mix(with: deep, by: 0.5), location: 1)
            ])
        }

        /// Gold, silver and bronze are jeweled. Other ranks get a low circlet
        /// in the character's own color.
        static func forRank(_ rank: Int, tint: Color) -> Metal {
            switch rank {
            case 1: gold
            case 2: silver
            case 3: bronze
            default: Metal(light: tint.mix(with: .white, by: 0.62), base: tint.mix(with: .white, by: 0.28),
                           shade: tint.mix(with: .black, by: 0.22), deep: tint.mix(with: .black, by: 0.48))
            }
        }

        // Keep projection independently testable without linking the app's design module.
        private static func rgb(_ value: Int) -> Color {
            Color(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255)
        }

        private static let gold = Metal(light: rgb(0xFFF0A6), base: rgb(0xF5B921), shade: rgb(0xB87408),
                                        deep: rgb(0x7A4705), gem: rgb(0xE5484D))
        private static let silver = Metal(light: rgb(0xFFFFFF), base: rgb(0xBECAD8), shade: rgb(0x7F8DA0),
                                          deep: rgb(0x4A5668), gem: rgb(0x4F8DF7))
        private static let bronze = Metal(light: rgb(0xFFD3AC), base: rgb(0xCF8248), shade: rgb(0x8E4C24),
                                          deep: rgb(0x5B2E14), gem: rgb(0x2FB588))
    }

    /// Ring radii are the head's cross-section at the seat. Lift is the upward
    /// slope of the surface there, which decides what the head can hide.
    struct Fit {
        let seat, rx, rz, height, lift: Double

        func blend(_ to: Fit, _ t: Double) -> Fit {
            func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
            return Fit(seat: mix(seat, to.seat), rx: mix(rx, to.rx), rz: mix(rz, to.rz),
                       height: mix(height, to.height), lift: mix(lift, to.lift))
        }
    }

    // Same order as the solids: ball, egg, cloud, box, flower, pill, plus, arch.
    static let fits = [
        Fit(seat: -36, rx: 31.7, rz: 31.7, height: 25, lift: 1.1),
        Fit(seat: -34, rx: 25.5, rz: 25.5, height: 23, lift: 0.87),
        Fit(seat: -36, rx: 25.2, rz: 25.2, height: 23, lift: 0.71),
        Fit(seat: -35.5, rx: 31, rz: 24.5, height: 23, lift: 1.2),
        Fit(seat: -36, rx: 22, rz: 22, height: 22, lift: 0.55),
        Fit(seat: -29, rx: 30, rz: 21.3, height: 23, lift: 1.2),
        Fit(seat: -38, rx: 19.2, rz: 19.2, height: 21.5, lift: 0.47),
        Fit(seat: -35, rx: 23, rz: 22.5, height: 23, lift: 1.1)
    ]

    /// Angles run around the ring from the point nearest the camera.
    private struct Arc {
        let from, to: Double
        let outer, front: Bool
    }

    private static let spacing = 2 * Double.pi / 5
    private static let slice = spacing / 8
    private static let flare = 0.1
    private let camera: AgentProjection
    private let fit: Fit
    private let metal: Metal
    private let detailed: Bool
    private let height, band, turn, origin, reach: Double
    private let arcs: [Arc]

    init(_ camera: AgentProjection, fit: Fit, metal: Metal, detailed: Bool) {
        self.camera = camera
        self.fit = fit
        self.metal = metal
        self.detailed = detailed
        let jeweled = metal.gem != nil
        height = fit.height * (jeweled ? 1 : 0.62)
        band = height * (jeweled ? 0.34 : 0.4)
        turn = atan2(camera.sy * fit.rz, camera.cy * fit.rx)
        // Center a point over the brow in the resting pose.
        let rest = AgentFrame().yaw * .pi / 180
        origin = turn - atan2(sin(rest) * fit.rz, cos(rest) * fit.rx)
        reach = hypot(camera.cy * fit.rx, camera.sy * fit.rz) * (1 + Self.flare)

        // Split where the ring turns away from the camera, and where its seat
        // crosses the head's horizon. Exact angles keep a spin free of popping.
        let cp = abs(camera.cp) < 0.001 ? 0.001 : camera.cp
        let rise = camera.sp * fit.lift
        let horizon = acos(min(1, max(-1, -rise / cp)))
        let near = min(horizon, .pi / 2), far = max(horizon, .pi / 2)
        arcs = [(-near, near), (near, far), (-far, -near), (far, 2 * .pi - far)].compactMap { from, to in
            guard to - from > 0.001 else { return nil }
            let facing = cp * cos((from + to) / 2)
            return Arc(from: from, to: to, outer: facing > 0, front: facing + rise > 0)
        }
    }

    /// Progress of an occasional glint across the metal.
    static func glint(_ time: Double, seed: Int) -> Double? {
        let t = (time + Double(seed % 97) * 0.37).truncatingRemainder(dividingBy: 6.4) / 1.1
        return t < 1 ? t : nil
    }

    private func point(_ angle: Double, _ rise: Double) -> CGPoint {
        let a = angle - turn
        let s = 1 + Self.flare * rise / height
        return camera.project(fit.rx * sin(a) * s, fit.seat - rise, fit.rz * cos(a) * s)
    }

    private func top(_ angle: Double) -> Double {
        let k = (angle - origin) / Self.spacing
        return band + (height - band) * pow(1 - 2 * abs(k - k.rounded()), 1.35) + 0.06 * height
    }

    private func samples(_ from: Double, _ to: Double) -> [Double] {
        var result = [from]
        var k = ((from - origin) / Self.slice).rounded(.down) + 1
        while origin + k * Self.slice < to - 0.001 {
            result.append(origin + k * Self.slice)
            k += 1
        }
        result.append(to)
        return result
    }

    private func tips(_ from: Double, _ to: Double) -> [Double] {
        let first = ((from - origin) / Self.spacing).rounded(.up)
        return Array(stride(from: origin + first * Self.spacing, to: to, by: Self.spacing))
    }

    /// Ground the band on the head. The caller clips this to the silhouette.
    func shadow(_ context: GraphicsContext) {
        var ctx = context
        ctx.concatenate(camera.transform)
        for arc in arcs where arc.outer && arc.front {
            var line = Path()
            line.addLines(samples(arc.from, arc.to).map { point($0, -1.8) })
            ctx.stroke(line, with: .color(.black.opacity(0.2)), lineWidth: 3.6)
        }
    }

    func draw(_ context: GraphicsContext, front: Bool, opacity: Double, glint: Double?) {
        var ctx = context
        ctx.opacity *= opacity
        ctx.concatenate(camera.transform)
        // Inner walls first. The near wall always covers them.
        for outer in [false, true] {
            for arc in arcs where arc.outer == outer && arc.front == front {
                draw(&ctx, arc, glint: glint)
            }
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ arc: Arc, glint: Double?) {
        // Tuck hidden ends under their neighbor so no seam shows between them.
        let tuck = arc.outer && arc.front ? 0 : 0.06
        let angles = samples(arc.from - tuck, arc.to + tuck)
        let base = angles.map { point($0, 0) }
        let rim = angles.map { point($0, top($0)) }
        let width = detailed ? 1.3 : 2.0
        let edge = GraphicsContext.Shading.color(metal.deep.opacity(0.86))
        let join = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        var shell = Path()
        shell.addLines(base + rim.reversed())
        shell.closeSubpath()

        if arc.outer {
            ctx.fill(shell, with: .linearGradient(metal.sheen, startPoint: CGPoint(x: -reach, y: 0),
                                                  endPoint: CGPoint(x: reach, y: 0)))
            // Each point folds at its ridge, leaving one side in shade.
            var facets = Path()
            for tip in tips(arc.from - Self.spacing, arc.to) {
                let from = max(arc.from, tip), to = min(arc.to, tip + Self.spacing / 2)
                guard to - from > 0.02 else { continue }
                let side = samples(from, to)
                facets.addLines(side.map { point($0, band) } + side.reversed().map { point($0, top($0)) })
                facets.closeSubpath()
            }
            ctx.fill(facets, with: .color(metal.deep.opacity(0.22)))
            if detailed {
                var groove = Path(), ridge = Path()
                groove.addLines(angles.map { point($0, band) })
                ridge.addLines(angles.map { point($0, band - 1.6) })
                ctx.stroke(groove, with: .color(metal.deep.opacity(0.58)), lineWidth: width)
                ctx.stroke(ridge, with: .color(metal.light.opacity(0.58)), lineWidth: width)
            }
            if let glint, metal.gem != nil {
                var flash = ctx
                flash.clip(to: shell)
                let x = reach * (2.5 * glint - 1.25)
                flash.fill(Path(CGRect(x: -80, y: -110, width: 160, height: 120)), with: .linearGradient(
                    Gradient(colors: [.white.opacity(0), .white.opacity(0.8), .white.opacity(0)]),
                    startPoint: CGPoint(x: x - 8, y: fit.seat - 3), endPoint: CGPoint(x: x + 8, y: fit.seat + 3)))
            }
        } else {
            ctx.fill(shell, with: .color(metal.inside))
        }

        var outline = Path()
        outline.addLines(rim)
        if arc.outer && arc.front { outline.addLines(base) }
        ctx.stroke(outline, with: edge, style: join)

        guard let gem = metal.gem else { return }
        for tip in tips(arc.from, arc.to) {
            func dot(_ c: CGPoint, _ r: Double) -> Path {
                Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            }
            let r = detailed ? 2.9 : 3.5
            let bead = point(tip, height * 1.06 + 1.5)
            ctx.fill(dot(bead, r + width * 0.6), with: .color(metal.deep))
            ctx.fill(dot(bead, r), with: .color(arc.outer ? metal.base : metal.shade))
            guard detailed, arc.outer else { continue }
            ctx.fill(dot(CGPoint(x: bead.x - r * 0.28, y: bead.y - r * 0.32), r * 0.38), with: .color(metal.light))

            // Set in the band below each point, narrowing as it turns away.
            let half = 2.9 * camera.cp * cos(tip)
            guard arc.front, half > 0.35 else { continue }
            let c = point(tip, band * 0.5)
            let up = CGPoint(x: c.x, y: c.y - 2.7), left = CGPoint(x: c.x - half, y: c.y)
            var stone = Path(), facet = Path()
            stone.addLines([up, CGPoint(x: c.x + half, y: c.y), CGPoint(x: c.x, y: c.y + 2.7), left])
            stone.closeSubpath()
            facet.addLines([up, c, left])
            facet.closeSubpath()
            ctx.fill(stone, with: .color(gem))
            ctx.fill(facet, with: .color(.white.opacity(0.5)))
        }
    }
}
