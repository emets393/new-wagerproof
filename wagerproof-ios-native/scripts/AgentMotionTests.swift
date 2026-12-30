// Run with scripts/test-agent-motion.sh. The inputs are seconds on a simulated
// clock, so neither display refresh rate nor machine load changes the results.
import SwiftUI

private struct Failure: Error, CustomStringConvertible {
    let description: String
}

private func expect(_ success: Bool, _ message: @autoclosure () -> String) throws {
    if !success { throw Failure(description: message()) }
}

private func frame(_ action: AgentAction, _ age: Double, seed: Int = 0,
                   compact: Bool = false, reduced: Bool = false, start: Double = 0) -> AgentFrame {
    AgentChoreography.frame(time: start + age, seed: seed, action: action, age: age,
                            compact: compact, reduced: reduced)
}

private func angleDistance(_ a: Double, _ b: Double) -> Double {
    abs((a - b).remainder(dividingBy: 360))
}

private func sampleTimeline(_ action: AgentAction) throws {
    for compact in [false, true] {
        for seed in [0, 2, 4, 47, 996] {
            let still = frame(action, 0, seed: seed, compact: compact, reduced: true)
            for age in [0.2, 1.0, 6.2, 18.0, 731.25] {
                try expect(still == frame(action, age, seed: seed, compact: compact, reduced: true),
                           "Reduce Motion changed at \(age)s")
            }
            var previous = frame(action, 0, seed: seed, compact: compact)
            // Two intro cycles, a full compact idle glance, and multiple
            // 6–7 s research passes. Measure angle deltas across 360° wraps.
            for tick in 0...2160 {
                let t = Double(tick) / 60
                let f = frame(action, t, seed: seed, compact: compact)
                func whereAt(_ issue: String) -> String {
                    "\(issue), \(t)s seed \(seed) compact \(compact)"
                }
                let values = [f.yaw, f.pitch, f.roll, f.x, f.y, f.scaleX, f.scaleY, f.eyeWidth, f.eyeHeight,
                              f.eyeGap, f.blinkL, f.blinkR, f.smile, f.slant, f.dots, f.mark, f.wave, f.trails,
                              f.orbit, f.bank, f.morph, f.spark, f.collapse, f.inspect, f.bend, f.signal]
                try expect(values.allSatisfy(\.isFinite), whereAt("nonfinite pose"))
                try expect(f.scaleX > 0 && f.scaleY > 0 && f.eyeWidth > 0 && f.eyeHeight > 0 && f.eyeGap > 0,
                           whereAt("degenerate body or eyes"))
                let weights = [f.blinkL, f.blinkR, abs(f.smile), f.dots, f.mark, f.wave, f.trails,
                               f.spark, f.collapse, f.inspect, f.bend, f.signal]
                try expect(weights.allSatisfy { (-0.00001...1.00001).contains($0) }, whereAt("invalid blend weight"))
                try expect(abs(f.x - previous.x) < 4 && abs(f.y - previous.y) < 4, whereAt("position jump"))
                try expect(abs(f.scaleX - previous.scaleX) < 0.14 && abs(f.scaleY - previous.scaleY) < 0.14,
                           whereAt("scale jump"))
                // A fully collapsed dot is rotationally symmetric. Its hidden
                // orientation can switch to the next pose before it reopens.
                if min(f.collapse, previous.collapse) < 0.999 {
                    let delta = max(angleDistance(f.yaw, previous.yaw),
                                    angleDistance(f.pitch, previous.pitch), angleDistance(f.roll, previous.roll))
                    try expect(delta < 34, whereAt("orientation jump of \(delta)°"))
                    try expect(abs(f.blinkL - previous.blinkL) < 0.4 && abs(f.blinkR - previous.blinkR) < 0.4,
                               whereAt("blink jump"))
                }
                previous = f
            }
        }
    }
}

private func checkSymbols() throws {
    let start = frame(.thinking, 0)
    let split = frame(.thinking, 0.165)
    let dots = frame(.thinking, 1)
    try expect(start.dots == 0 && start.scaleX == 1, "thinking must begin with a full face")
    try expect(abs(split.dots - 0.5) < 0.01 && split.scaleX < 0.5, "thinking split timing")
    try expect(dots.dots == 1 && dots.mark == 0 && abs(dots.scaleX - 0.18) < 0.001, "three-dot hold")
    try expect(abs(dots.wave - frame(.thinking, 2.4).wave) < 0.001 &&
               abs(dots.wave - frame(.thinking, 1.7).wave) > 0.4, "thinking wave must cycle at 1.4 s")

    let send = frame(.sending, 0.33)
    try expect(frame(.sending, 0).signal == 0 && send.signal == 1 && abs(send.scaleX - 0.18) < 0.001,
               "signal should replace the head as it contracts")
    let mark = frame(.blocked, 1)
    try expect(frame(.blocked, 0.05).mark == 0 && frame(.blocked, 0.25).mark == 1, "mark appearance timing")
    try expect(mark.dots == 0 && abs(mark.y - 24) < 0.01 && abs(mark.scaleY - 0.122) < 0.001,
               "face must settle into the lower dot")
    for step in 1...60 {
        let a = frame(.blocked, Double(step - 1) / 60)
        let b = frame(.blocked, Double(step) / 60)
        try expect(b.scaleX <= a.scaleX && b.y >= a.y, "blocked drop reversed at frame \(step)")
    }
    try expect(frame(.thinking, 0, reduced: true).dots == 1 &&
               frame(.blocked, 0, reduced: true).mark == 1, "Reduce Motion lost the status symbols")
}

private func checkTiming() throws {
    let sleeping = frame(.sleeping, 0, compact: true)
    try expect(sleeping.blinkL == 1 && sleeping.blinkR == 1, "paused eyes must stay closed")
    try expect(sleeping.y != frame(.sleeping, 1, compact: true).y, "missing resting breath")
    try expect(frame(.sleeping, 0, reduced: true).blinkL == 1, "static sleep pose lost")
    let waiting = frame(.waiting, 0)
    try expect(waiting.eyeWidth > 2 * waiting.eyeHeight && frame(.waiting, 2.53).blinkL > 0.99,
               "waiting must use horizontal eyes and a blink")
    try expect(waiting.yaw > 20 && frame(.waiting, 7).yaw < -20 && frame(.waiting, 12).yaw > 20,
               "waiting must look across and back")
    try expect(frame(.waiting, 0, reduced: true).eyeWidth > 15, "static waiting expression lost")
    let work = frame(.working, 2.1)
    try expect(work.bank > 180 && sin(work.orbit) > 0, "working ribbon should sweep over the eyes")
    try expect(frame(.working, 1).trails == 0 && work.trails > 0.9 && frame(.working, 3).trails == 0,
               "working sweep is mistimed")
    try expect(frame(.reading, 0.5).pitch > 10 && frame(.searching, 0.5).pitch < 10, "reading/search gaze")
    for compact in [false, true] {
        let spin = frame(.done, 2, compact: compact)
        let settled = frame(.done, 5.3, compact: compact)
        try expect(spin.bands == 3 && spin.trails == 1 && abs(spin.yaw) > 800, "completion needs a sustained spin")
        try expect(frame(.done, 3.8, compact: compact).trails > 0 && settled.trails == 0 && settled.slant < -20 && sin(settled.yaw * .pi / 180) < 0,
                   "completion must retain the tilted smile after the trailing bands clear")
        for (action, end) in [(AgentAction.done, 6.2), (.refresh, 1.94), (.waking, 1.23), (.nod, 1.23)] {
            for age in [end, end + 3, end + 60] {
                let actual = frame(action, age, seed: 47, compact: compact, start: 34)
                let idle = frame(.idle, age, seed: 47, compact: compact, start: 34)
                try expect(actual == idle, "\(action) did not rejoin the running idle clock at \(age)")
            }
        }
    }
    try expect(frame(.intro, 2.5).dots == 1 && frame(.intro, 5).mark == 1, "intro symbol order")
    for stage in 1...3 {
        try expect(frame(.intro, Double(stage + 6)).morph == Double(stage), "intro morph \(stage)")
    }
    for tick in 0...180 {
        let age = Double(tick) / 60
        try expect(frame(.morphPreview, age) == frame(.intro, 6.30 + min(2.95, age)), "preview out of sync")
    }
    try expect(frame(.morphPreview, 16.1).morph == 3 && frame(.morphPreview, 16.1).collapse == 0,
               "a settled preview should hold the final shape")
    let drop = frame(.intro, 16.1)
    try expect(drop.collapse == 1 && drop.spark == 1 && drop.scaleX < 0.2, "intro collapse")
    try expect(frame(.intro, 18) == frame(.intro, 0), "intro did not return to its first frame")
}

private func checkInterruption() throws {
    let a = AgentFrame(yaw: -3241, pitch: 175, roll: 1081, bank: -179)
    let b = AgentFrame(yaw: 1, pitch: -175, roll: -1, bank: 179)
    let half = a.blend(to: b, fraction: 0.5)
    try expect(a.blend(to: b, fraction: 0) == a && a.blend(to: b, fraction: 1) == b, "blend endpoints")
    try expect(angleDistance(half.yaw, 0) < 0.001 && angleDistance(half.roll, 0) < 0.001 &&
               angleDistance(half.pitch, 180) < 0.001 && angleDistance(half.bank, 180) < 0.001,
               "multi-turn blend took the long way around")
    // The target crosses the opposite heading during a
    // handoff. Keep the turn direction chosen on the first frame.
    let origin = AgentFrame(yaw: 720, pitch: -360, roll: 0, bank: 0)
    let anchor = AgentFrame(yaw: 165, pitch: -165, roll: 165, bank: -165)
    var last = origin
    for step in 1...24 {
        let fraction = Double(step) / 24
        let angle = 165 + fraction * 30
        let target = AgentFrame(yaw: angle, pitch: -angle, roll: angle, bank: -angle)
        let pose = origin.blend(to: target, fraction: fraction, anchor: anchor)
        let maxTurn = max(angleDistance(pose.yaw, last.yaw), angleDistance(pose.pitch, last.pitch),
                          angleDistance(pose.roll, last.roll), angleDistance(pose.bank, last.bank))
        try expect(maxTurn < 10, "moving target flipped its blend direction at step \(step)")
        last = pose
    }

    let interrupted = frame(.done, 2.4).blend(to: frame(.thinking, 0.1), fraction: 0.34)
    for action in AgentAction.allCases {
        let target = frame(action, 1.1)
        var previous = interrupted
        for i in 1...24 {
            let f = interrupted.blend(to: target, fraction: Double(i) / 24)
            let delta = max(angleDistance(f.yaw, previous.yaw), angleDistance(f.pitch, previous.pitch),
                            angleDistance(f.roll, previous.roll), angleDistance(f.bank, previous.bank))
            try expect(delta <= 7.5001, "interruption to \(action) crossed more than 180°")
            previous = f
        }
    }
}

// A completion can end while the independent idle clock is in a depth
// turn. A shortest-arc blend must not snap when its moving target passes 180°.
private func checkReturnToIdle() throws {
    let turn = 26.95
    for (action, end) in [(AgentAction.done, 6.2), (.refresh, 1.94), (.nod, 1.23)] {
        let start = turn - end + (action == .done ? 0.39 : 0.19)
        var previous = frame(action, end - 0.8, start: start)
        for tick in 1...60 {
            let age = end - 0.8 + Double(tick) / 60
            let current = frame(action, age, start: start)
            let delta = angleDistance(current.yaw, previous.yaw)
            try expect(delta < 34, "\(action) yaw jumped \(delta)° at \(age)s (clock \(start+age))")
            previous = current
        }
    }
}

private func contours(_ path: Path) -> Int {
    var count = 0
    path.forEach { if case .move = $0 { count += 1 } }
    return count
}

private func checkProjection(_ index: Int) throws {
    let front = AgentFrame(yaw: 0, pitch: 0, roll: 0)
    let body = AgentProjection.body(index: index, frame: front)
    let eyes = AgentProjection.eyes(index: index, frame: front)
    try expect(contours(eyes) == 2 && eyes.boundingRect.width > 20, "two distinct front eyes")
    for other in 0..<index {
        try expect(body != AgentProjection.body(index: other, frame: front), "identical to shape \(other)")
    }
    for sign in [-1.0, 1] {
        var pose = front
        pose.yaw = sign * 90
        let side = AgentProjection.eyes(index: index, frame: pose)
        // At the horizon the flower's lobes can clip one projected eye
        // into two slivers. Count eyes before clipping and size afterward.
        try expect(contours(AgentProjection(pose).eyes(index)) == 1 && !side.isEmpty &&
                   side.boundingRect.midX * sign > 10 && side.boundingRect.width < 5, "eye at \(pose.yaw)°")
    }
    for yaw in [-150.0, 150] {
        var back = front
        back.yaw = yaw
        try expect(AgentProjection(back).eyes(index).isEmpty, "eye visible behind the horizon")
    }
    var tilt = front
    tilt.yaw = 20
    tilt.pitch = -9
    var banked = tilt
    banked.roll = 90
    for project in [AgentProjection.body(index:frame:), AgentProjection.eyes(index:frame:)] {
        let initial = project(index, tilt).boundingRect
        let turned = project(index, banked).boundingRect
        try expect(abs(initial.width - turned.height) < 0.05 && abs(initial.height - turned.width) < 0.05 &&
                   abs(initial.midX - turned.midY) < 0.05 && abs(initial.midY + turned.midX) < 0.05,
                   "bank must rotate the body and face around the same center")
    }

    for yaw in stride(from: -180.0, through: 180, by: 5) {
        let f = AgentFrame(yaw: yaw, pitch: 16, roll: -19)
        let silhouette = AgentProjection.body(index: index, frame: f)
        let bounds = silhouette.boundingRect
        try expect(silhouette.contains(.zero) && (30...125).contains(bounds.width) &&
                   (30...125).contains(bounds.height), "invalid body bounds at yaw \(yaw)")
        let clipped = AgentProjection.eyes(index: index, frame: f)
        if AgentProjection(f).eyes(index).isEmpty {
            try expect(clipped.isEmpty, "clipping an empty eye produced a white shape at yaw \(yaw)")
            continue
        }
        if clipped.isEmpty { continue }
        let rect = clipped.boundingRect
        try expect(bounds.insetBy(dx: -0.05, dy: -0.05).contains(rect), "iris outside body at yaw \(yaw)")
        // A box alone cannot detect a white sliver across a lobe or notch.
        for x in 0..<9 {
            for y in 0..<9 {
                let p = CGPoint(x: rect.minX + rect.width * (CGFloat(x) + 0.5) / 9,
                                y: rect.minY + rect.height * (CGFloat(y) + 0.5) / 9)
                if clipped.contains(p) {
                    try expect(silhouette.contains(p), "iris crossed the shape at \(p), yaw \(yaw)")
                }
            }
        }
    }
}

// The staged intro has different contours from saved roster shapes. Check
// unmasked eyes so the renderer's clipping cannot hide a misplaced gaze.
private func checkIntroMorph() throws {
    for tick in 387...567 {
        let age = Double(tick) / 60
        let camera = AgentProjection(frame(.intro, age))
        let outline = camera.body(0, intro: true)
        let eyes = camera.eyes(0, intro: true)
        var inside = true
        eyes.forEach {
            if case let .line(to: point) = $0, !outline.contains(point) { inside = false }
        }
        try expect(inside && contours(eyes) == 2, "clipped intro eyes at \(age)s")
    }
    let hex = AgentProjection(frame(.intro, 8.1)).body(0, intro: true)
    let triangle = AgentProjection(frame(.intro, 9.1)).body(0, intro: true)
    for offset in stride(from: -13.0, through: 13, by: 1.0) {
        for sign in [-1.0, 1.0] {
            try expect(hex.contains(CGPoint(x: sign * 43.5, y: offset)) &&
                       !hex.contains(CGPoint(x: sign * 45, y: offset)), "scalloped hexagon")
        }
        try expect(triangle.contains(CGPoint(x: offset, y: 43.5)) &&
                   !triangle.contains(CGPoint(x: offset, y: 45)), "rounded triangle lost its base")
    }
}

private func checkShapeChanges() throws {
    let projection = AgentProjection(frame(.listening, 0.7))
    try expect(AgentProjection.safeIndex(-1) == 0 && AgentProjection.safeIndex(8) == 0, "invalid shape fallback")
    for old in 0..<8 {
        for new in 0..<8 where new != old {
            let source = projection.body(old).cgPath.boundingBoxOfPath
            let destination = projection.body(new).cgPath.boundingBoxOfPath
            for step in 0...10 {
                let amount = Double(step) / 10
                let path = projection.body(new, previous: old, amount: amount)
                let eyes = projection.eyes(new, previous: old, amount: amount)
                try expect(path.contains(.zero) && contours(eyes) == 2, "lost face changing \(old) to \(new)")
                if step == 0 || step == 10 {
                    // The circle is an ellipse at rest and sampled while morphing.
                    let expected = step == 0 ? source : destination
                    let actual = path.cgPath.boundingBoxOfPath
                    try expect(abs(actual.width - expected.width) < 0.2 && abs(actual.height - expected.height) < 0.2,
                               "jump at endpoint \(step) for \(old) to \(new) from \(expected) to \(actual)")
                }
            }
        }
    }
}

private func checkSetup() throws {
    for target in 0..<8 {
        var forms = Set<Int>()
        var previous = AgentChoreography.formation(0, target: target)
        for tick in 0...900 {
            let t = Double(tick) / 60
            let form = AgentChoreography.formation(t, target: target)
            try expect((0...1).contains(form.fraction) && form.tint >= previous.tint,
                       "invalid blend for \(target) at \(t)")
            if form.from != previous.from {
                try expect(form.from == previous.to && previous.fraction > 0.998,
                           "discontinuous morph for \(target) at \(t)")
            }
            if form.fraction == 1 { forms.insert(form.to) }
            if form.fraction == 0 { forms.insert(form.from) }
            let camera = AgentProjection(frame(.building, t))
            let path = camera.body(form.to, previous: form.from, amount: form.fraction)
            try expect(!path.isEmpty && path.boundingRect.width > 4, "missing form for \(target) at \(t)")
            previous = form
        }
        try expect(forms.count == 8 && previous.to == target && previous.tint == 1, "formation lost target \(target)")
        let still = AgentChoreography.formation(0, target: target, reduced: true)
        try expect(still.from == target && still.to == target && still.tint == 1, "static formation")
    }
    try expect(frame(.building, 0).collapse == 1 && frame(.building, 10.8).trails == 1, "formation timing")
    try expect(frame(.building, 13.5) == frame(.idle, 13.5), "formation didn't land")
    for pose in [frame(.shockedLookDown, 0.53), frame(.shockedLookDown, 20.0),
                 frame(.shockedLookDown, 0, reduced: true)] {
        try expect(pose.pitch > 25 && pose.eyeHeight >= 30, "downward gaze")
    }
    try expect(frame(.tuneDown, 0.08).x < 0 && frame(.tuneUp, 0.08).x > 0, "slider direction")
    let repeatTick = AgentChoreography.frame(time: 0.08, seed: 0, action: .tuneUp, age: 0.08,
                                             compact: false, reaction: 1)
    try expect(repeatTick.x > 0 && repeatTick.x < frame(.tuneUp, 0.08).x, "identical successive slider ticks")
    try expect(frame(.typingLeft, 0.08).yaw < 0 && frame(.typingRight, 0.08).yaw > 0, "typing direction")
    try expect(frame(.watchControls, 1.0).pitch > 15, "scrolling gaze")
}

@main
private struct AgentMotionTests {
    static func main() {
        var passed = 0
        var failed = 0
        func test(_ name: String, _ check: () throws -> Void) {
            do {
                try check()
                passed += 1
            } catch {
                print("FAIL \(name) — \(error)")
                failed += 1
            }
        }
        test("feed gaze reads the pick, acknowledges the reader and rests") {
            let poses = (0...1800).map { AgentChoreography.pickGaze(Double($0) / 24, seed: 42, reduced: false) }
            try expect(poses.first == AgentChoreography.pickGaze(40, seed: 42, reduced: true), "rest pose changed")
            try expect(poses.contains { $0.pitch < -19 } && poses.contains { $0.pitch > 10 }, "missing scan")
            try expect(poses.contains { $0.smile > 0.9 && abs($0.yaw) < 5 }, "no smile toward viewer")
            try expect(poses.contains { $0.blinkR - $0.blinkL > 0.9 }, "missing wink")
            try expect(poses.filter { $0.yaw < -20 }.count > 1500, "too much time away from pick")
            try expect(poses[80] != AgentChoreography.pickGaze(80.0 / 24, seed: 123, reduced: false), "synchronized")
        }
        test("setup reactions and formation", checkSetup)
        test("intro contours and eye clearance", checkIntroMorph)
        test("shape selection transitions", checkShapeChanges)
        test("interrupting a silhouette morph preserves body and eye placement") {
            let start = AgentProjection.sourceWeights(nil, toward: 3, fraction: 1)
            let mixed = AgentProjection.sourceWeights(start, toward: 6, fraction: 0.5)
            let next = AgentProjection.sourceWeights(mixed, toward: 2, fraction: 0.5)
            try expect(next[3] == 0.25 && next[6] == 0.25 && next[2] == 0.5, "lost partial shape")
            let camera = AgentProjection(AgentFrame(yaw: 12, pitch: 8))
            let before = camera.body(6, previous: 3, amount: 0.5)
            let after = camera.body(2, amount: 0, weights: mixed)
            try expect(before.boundingRect == after.boundingRect, "body jumped on interruption")
            let eyes = camera.eyes(6, previous: 3, amount: 0.5)
            try expect(eyes == camera.eyes(2, amount: 0, weights: mixed), "eyes jumped on interruption")
        }
        test("symbol timing and drop", checkSymbols)
        test("activity timelines", checkTiming)
        test("interrupted transitions", checkInterruption)
        test("return during an idle turn", checkReturnToIdle)
        for action in AgentAction.allCases {
            test("timeline \(action)") { try sampleTimeline(action) }
        }
        for index in 0..<8 {
            test("projection \(index)") { try checkProjection(index) }
        }
        print("Agent motion — \(passed) passed, \(failed) failed (\(AgentAction.allCases.count) actions, 8 shapes)")
        if failed > 0 { exit(1) }
    }
}
