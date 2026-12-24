import Foundation

enum AgentAction: CaseIterable {
    case idle, listening, thinking, streaming, searching, reading
    case working, coding, running, computing, controlling, waiting
    case blocked, done, failed, sleeping, waking, happy
    case excited, laughing, proud, curious, playful, shy
    case surprised, suspicious, angry, confused, sad, drowsy
    case bored, scared, celebrate, approving, orbit, radar
    case progress, spawning, loading, dictating, sending, receiving
    case uploading, writing, alerting, bouncing, poweringDown, humming
    case notifying, dragging, logo, showcase, turntable, blink
    case spin, bounce, nod, lookLeft, wink, intro
    case refresh, morphPreview, shockedLookDown, building, tuneUp, tuneDown, typingLeft, typingRight, watchControls
}

// Orthographic camera. Degrees, seconds and local units in a 100 by 100 viewport.
struct AgentFrame: Equatable {
    var yaw: Double = 35
    var pitch: Double = -15
    var roll: Double = -19
    var x: Double = 0
    var y: Double = 0
    var scaleX: Double = 1
    var scaleY: Double = 1
    var eyeWidth: Double = 10.4
    var eyeHeight: Double = 22
    var eyeGap: Double = 25
    var blinkL: Double = 0
    var blinkR: Double = 0
    var smile: Double = 0
    var slant: Double = 0
    var dots: Double = 0
    var mark: Double = 0
    var wave: Double = 0
    var trails: Double = 0
    var orbit: Double = 0
    var bank: Double = 0
    var morph: Double = 0
    var spark: Double = 0
    var collapse: Double = 0
    var inspect: Double = 0
    var bend: Double = 0
    var signal: Double = 0
    var bands = 1

    var triangleAmount: Double { min(1, max(0, morph - 2)) }

    // Interruption can happen several turns into a spin. Return by the short arc.
    func blend(to target: AgentFrame, fraction: Double, anchor: AgentFrame? = nil) -> AgentFrame {
        if fraction <= 0 { return self }
        if fraction >= 1 { return target }
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * fraction }
        // Choose the branch once. Recomputing it against a moving target can
        // flip the direction of a half-finished turn in a single frame.
        func angle(_ a: Double, _ b: Double, _ start: Double?) -> Double {
            mix(a, b - 360 * (((start ?? b) - a) / 360).rounded())
        }
        return AgentFrame(
            yaw: angle(yaw, target.yaw, anchor?.yaw),
            pitch: angle(pitch, target.pitch, anchor?.pitch),
            roll: angle(roll, target.roll, anchor?.roll),
            x: mix(x, target.x),
            y: mix(y, target.y),
            scaleX: mix(scaleX, target.scaleX),
            scaleY: mix(scaleY, target.scaleY),
            eyeWidth: mix(eyeWidth, target.eyeWidth),
            eyeHeight: mix(eyeHeight, target.eyeHeight),
            eyeGap: mix(eyeGap, target.eyeGap),
            blinkL: mix(blinkL, target.blinkL),
            blinkR: mix(blinkR, target.blinkR),
            smile: mix(smile, target.smile),
            slant: mix(slant, target.slant),
            dots: mix(dots, target.dots),
            mark: mix(mark, target.mark),
            wave: mix(wave, target.wave),
            trails: mix(trails, target.trails),
            orbit: mix(orbit, target.orbit),
            bank: angle(bank, target.bank, anchor?.bank),
            morph: mix(morph, target.morph),
            spark: mix(spark, target.spark),
            collapse: mix(collapse, target.collapse),
            inspect: mix(inspect, target.inspect),
            bend: mix(bend, target.bend),
            signal: mix(signal, target.signal),
            bands: target.trails > 0 ? target.bands : bands
        )
    }
}

enum AgentChoreography {
    private static func ease(_ t: Double, _ low: Double, _ high: Double) -> Double {
        let a = min(1.0, max(0.0, (t - low) / (high - low)))
        return a * a * (3.0 - 2.0 * a)
    }

    private static func hold(_ t: Double, _ start: Double, _ end: Double, _ edge: Double) -> Double {
        return ease(t, start, start + edge) - ease(t, end, end + edge)
    }

    private static func blink(_ t: Double, _ start: Double) -> Double {
        return ease(t, start, start + 0.093) - ease(t, start + 0.153, start + 0.276)
    }

    private static func cycle(_ seconds: Double, _ period: Double) -> Double {
        return seconds - period * floor(seconds / period)
    }

    // Read the title, score line and supporting fact at different heights.
    // A longer beat turns toward the reader for one small reaction, then
    // returns to the pick. Each agent/pick pair has an independent phase.
    static func pickGaze(_ time: Double, seed: Int, reduced: Bool) -> AgentFrame {
        let rest = AgentFrame(yaw: -30, pitch: -10, roll: 8)
        guard !reduced else { return rest }
        let clock = time * (0.93 + Double(seed % 17) * 0.009) + Double(seed % 149) * 0.117
        let beat = Int(clock / 5.6)
        let t = cycle(clock, 5.6)
        let scan = hold(t, 0.32, 1.72, 0.46)
        let lower = hold(t, 2.06, 3.66, 0.48)
        let glance = (beat + seed) % 3 == 0
        let reader = glance ? hold(t, 3.42, 4.88, 0.42) : 0
        let tilt = sin(clock * 1.7)
        var pose = rest
        pose.yaw += 2.4 * tilt + 31 * reader
        pose.pitch += -12 * scan + 23 * lower + 10 * reader
        pose.roll += 2 * tilt - 4 * lower - 8 * reader
        pose.y = 1.55 * sin(clock * 2) + 1.3 * lower
        let blinkAt = 0.69 + Double((seed + beat * 7) % 19) * 0.13
        pose.blinkL = blink(t, blinkAt)
        pose.blinkR = pose.blinkL
        if glance {
            let expression = hold(t, 3.95, 4.53, 0.21)
            switch (seed + beat / 3) % 4 {
            case 0: pose.smile = expression
            case 1: pose.blinkR = max(pose.blinkR, hold(t, 4.02, 4.26, 0.13))
            case 2:
                pose.eyeHeight += 5 * expression
                pose.roll -= 8 * expression
            default:
                pose.pitch += 12 * hold(t, 4.03, 4.24, 0.21)
                pose.y += 4 * hold(t, 4.03, 4.24, 0.21)
            }
        }
        // Let the arrival spring settle before the first glance.
        return rest.blend(to: pose, fraction: ease(time, 0.5, 1.08))
    }

    // Seed the order, timing and blink intervals independently. Long quiet holds
    // outnumber expressive gestures, especially when multiple rows share a screen.
    private static func idle(_ time: Double, _ seed: Int, _ compact: Bool) -> AgentFrame {
        let speed = 0.91 + Double(seed % 13) * 0.011
        let clock = time * speed + Double(seed % 101) * 0.37
        let beat = Int(clock / 6.8)
        let t = cycle(clock, 6.8)
        let choice = (beat * 17 + seed * 7 + beat / 9 * 5) % 13
        let size = compact ? 0.55 : 1.0
        let breath = sin(clock * 1.42)
        let sway = sin(clock * 0.84)
        let b = 1.1 + Double(choice % 6) * 0.53
        let second = choice % 4 == 2 ? blink(t, b + 0.38) : blink(t, 5.83)
        var p = AgentFrame()
        p.blinkL = max(blink(t, b), second)
        p.blinkR = p.blinkL
        p.yaw += 3.2 * sway
        p.pitch += 2.4 * sin(clock * 1.13)
        p.roll += 2.7 * cos(clock * 0.96)
        p.x = size * 1.42 * sway
        p.y = size * 1.67 * breath
        p.scaleX += 0.008 * breath
        p.scaleY -= 0.011 * breath
        if compact {
            let slow = cycle(clock, 28.4)
            let glance = hold(slow, 13.92, 24.96, 0.96)
            p.yaw -= 54.0 * glance
            p.pitch += 16.0 * glance
            p.roll += 29.0 * glance
            p.slant = 25.0 * glance
            p.eyeHeight += 5.0 * glance
            return p
        }
        if choice < 7 {
            let peek = hold(t, 1.37, 3.8, 0.82)
            p.yaw -= 4.0 * peek
            p.pitch += 3.0 * peek
            p.roll += 2.0 * hold(t, 1.51, 3.87, 0.51)
        } else if choice < 8 {
            let left = hold(t, 0.73, 2.92, 0.41)
            let low = hold(t, 2.38, 4.57, 0.43)
            p.yaw -= 62.0 * left + 14.0 * low
            p.pitch += 28.0 * low
            p.roll += 27.0 * hold(t, 0.83, 4.52, 0.56)
            p.eyeHeight += 6.0 * low
        } else if choice < 11 {
            let lean = hold(t, 1.15, 4.12, 0.44)
            p.yaw -= 38.0 * lean
            p.pitch += 25.0 * lean
            p.roll += 32.0 * hold(t, 1.21, 4.22, 0.48)
            let expression = hold(t, 1.62, 3.37, 0.22)
            if choice == 8 {
                p.smile = expression
            } else if choice == 9 {
                p.eyeWidth += 8.0 * expression
                p.eyeGap += 3.0 * expression
                p.eyeHeight -= 3.0 * expression
            } else {
                p.blinkR = max(p.blinkR, hold(t, 2.16, 2.72, 0.11))
                p.slant = 13.0 * expression
            }
        } else {
            let turn = hold(t, 0.41, 3.7, 0.53)
            p.yaw -= 50.0 * turn
            p.pitch += 31.0 * hold(t, 1.5, 3.33, 0.5)
            p.roll += 14.0 * turn
            let tilt = choice == 11 ? 24.0 : -22.0
            p.slant = tilt * hold(t, 1.22, 2.9, 0.19)
        }
        return p
    }

    private static func onTask(_ age: Double, _ seed: Int, _ action: AgentAction) -> AgentFrame {
        let refresh = action == .refresh
        let interval = 6.42 + Double(seed % 5) * 0.14
        let pass = Int(age / interval)
        let t = cycle(age, interval)
        let direction = pass % 2 == 0 ? 1.0 : -1.0
        let delay = refresh ? 0.12 : 1.43
        let u = t - delay
        var p = AgentFrame()
        let variant = (seed + pass) % 6
        let inspect = variant == 2 ? hold(u, 2.29, 3.59, 0.32) : 0.0
        let scan = hold(u, 1.69, 3.73, 0.31)
        let lean = hold(u, 0.07, 0.9, 0.45)
        let front = 19.0 * direction
        p.yaw = front + direction * (360.0 * ease(u, 0.0, 0.77) - 25.0 * scan)
        p.pitch = -4.0 + 4.0 * lean + 11.0 * scan
        p.roll = direction * (-8.0 + 21.0 * scan)
        p.inspect = inspect
        if variant == 1 || variant == 4 {
            p.pitch += 14.0 * hold(u, 2.25, 3.83, 0.52)
        } else if variant == 3 {
            p.yaw -= 30.0 * hold(u, 2.47, 3.72, 0.38)
        } else if variant == 5 {
            p.slant = 19.0 * hold(u, 2.54, 3.56, 0.24)
        }
        p.blinkL = max(blink(t, 0.065), blink(u, 1.76))
        p.blinkR = p.blinkL
        p.y = sin(age * 1.49)
        p.trails = hold(u, 0.14, 0.99, 0.41)
        // Start behind the right edge. Slow down as the ribbon crosses the eyes.
        let remaining = 1.0 - min(1.0, max(0.0, (u - 0.15) / 1.24))
        p.orbit = -.pi + 5.25 * (1.0 - remaining * remaining * remaining)
        p.bank = 180.0 + 23.0 * direction
        if pass > 0 {
            let arrival = ease(t, 0.0, 0.41)
            p.yaw -= 2.0 * front * (1.0 - arrival)
            p.roll += 16.0 * direction * (1.0 - arrival)
        }
        if action == .reading || action == .streaming || action == .searching {
            let reading = action == .reading
            let cycleTime = reading ? 1.56 : 2.75
            let q = cycle(age, cycleTime) / cycleTime
            let track = ease(q, 0.0, 0.72) - ease(q, 0.76, 1.0)
            p.yaw = -26.0 + 52.0 * track
            p.roll = -8.0 + 15.0 * track
            p.pitch = reading ? 13.0 + 7.0 * track : -8.0 + 14.0 * sin(age * 2.29)
            p.trails = 0.0
            if action == .streaming {
                p.eyeHeight += 7.0 * sin(age * 7.0)
                p.eyeWidth += 3.3
                p.y += 2.0 * sin(age * 4.2)
            }
        }
        return p
    }

    // A quick anticipation, sustained tumble, then a much longer deceleration.
    // The cheerful eyes hold after the last band clears. This is a one-shot.
    private static func finish(_ t: Double, _ compact: Bool) -> AgentFrame {
        var p = AgentFrame()
        let lean = hold(t, 0.15, 0.4, 0.23)
        let rise = hold(t, 0.14, 2.69, 0.47)
        let settle = ease(t, 2.86, 3.62)
        let startup = min(0.20, max(0.0, t - 0.50))
        let cruise = min(2.08, max(0.0, t - 0.70))
        let braking = min(0.50, max(0.0, t - 2.78))
        let turns = (startup * startup / 0.40 + cruise + braking - braking * braking) / 2.43
        let beats = compact ? 5.0 : 9.0
        p.yaw = 24.0 * lean - 360.0 * turns * beats + 18.0 * settle
        p.pitch = 14.0 * lean + 26.0 * rise * sin(t * 5.8) - 3.0 * settle
        p.roll = 14.0 * lean + 1080.0 * ease(t, 0.47, 3.43) + 7.0 * settle
        p.y = 3.6 * lean - 2.0 * rise
        p.x = 1.6 * sin(t * 5.4) * rise
        p.eyeHeight += 8.0 * rise - 8.0 * settle
        p.eyeWidth += 1.9 * rise - 4.0 * settle
        p.eyeGap += 6.0 * ease(t, 0.0, 0.31)
        p.slant = -27.0 * ease(t, 3.29, 3.62)
        p.blinkL = max(blink(t, 0.061), blink(t, 3.689))
        p.blinkR = p.blinkL
        p.bands = 3
        p.trails = ease(t, 0.55, 1.23) - ease(t, 3.21, 4.04)
        p.bank = -24.0 + 39.0 * sin(t * 2.7) + 34.0 * t
        p.orbit = 6.6 * t + 1.52 * sin(t * 3.1)
        p.yaw -= 31.0 * ease(t, 4.14, 4.57)
        return p
    }

    // One face becomes the middle dot. The two side dots grow out of it.
    private static func symbol(_ age: Double, _ thinking: Bool) -> AgentFrame {
        var p = AgentFrame()
        let t = max(0.0, age)
        let progress = 1.0 - (1.0 + 14.0 * t) * exp(-14.0 * t)
        p.yaw += 118.0 * ease(t, 0.005, 0.16)
        p.blinkL = ease(t, 0.008, 0.084)
        p.blinkR = p.blinkL
        let radius = thinking ? 0.18 : 0.122
        p.scaleX = 1.0 - progress * (1.0 - radius)
        p.scaleY = p.scaleX
        if thinking {
            p.dots = ease(t, 0.01, 0.32)
            p.wave = cycle(t / 1.4 + 0.088, 1.0)
        } else {
            p.mark = ease(t, 0.056, 0.25)
            p.y = 24.0 * progress
        }
        return p
    }

    private static func gesture(_ age: Double, _ action: AgentAction) -> AgentFrame {
        var p = AgentFrame()
        p.yaw = 0.0
        p.pitch = 1.0
        p.roll = 0.0
        p.eyeGap = 28.0
        let bob = sin(age * 1.3)
        if action == .waiting {
            let look = hold(cycle(age, 13.6), 5.7, 10.4, 0.91)
            p.yaw = 27.0 - 51.0 * look + 2.8 * bob
            p.pitch = 2.0 + 1.7 * bob
            p.roll = 4.0 - 10.0 * look
            p.y = 1.65 + 1.1 * bob
            p.eyeWidth = 17.0
            p.eyeHeight = 5.8
            p.eyeGap = 34.0
            let t = cycle(age, 6.18)
            p.blinkL = hold(t, 2.36, 2.54, 0.157)
            p.blinkR = p.blinkL
        } else if action == .failed {
            p.roll = 13.0 * sin(age * 21.0) * exp(-2.8 * age)
            p.pitch = 18.0
            p.smile = -1.0
        } else if action == .happy {
            p.smile = 1.0
            p.roll = -9.0 + bob * 4.0
        } else if action == .nod {
            p.pitch = 17.0 * (ease(age, 0.0, 0.263) - ease(age, 0.263, 0.5))
        } else if action == .bounce {
            // Compress on anticipation and contact. Follow a ballistic arc in between.
            let u = min(1.0, max(0.0, (age - 0.06) / 0.53))
            let lift = 4.0 * u * (1.0 - u)
            let press = ease(age, 0, 0.06) - ease(age, 0.59, 0.66) - lift
            p.y = 4.0 * press - 15.0 * lift
            p.scaleX += 0.07 * press - 0.04 * lift
            p.scaleY += 0.06 * lift - 0.09 * press
        } else if action == .waking {
            let dip = hold(age, 0.04, 0.25, 0.19)
            let jump = hold(age, 0.19, 0.44, 0.26)
            p.pitch = 21.0 * dip - 12.0 * jump
            p.y = 3.4 * dip - 9.0 * jump
            p.scaleY += 0.108 * jump - 0.117 * dip
            p.scaleX -= 0.07 * jump - 0.08 * dip
            p.blinkL = blink(age, 0.14)
            p.blinkR = p.blinkL
        } else if action == .wink {
            p.blinkR = hold(age, 0.12, 0.5, 0.14)
            p.roll = 8.0
        } else if action == .curious {
            p.roll = 11.0 + 3.2 * bob
            p.yaw = -18.0
            p.slant = 25.0
            p.eyeHeight = 26.0
        } else {
            p.eyeWidth = 17.4
            p.eyeHeight = 21.0
            p.yaw = -8.0 + 6.0 * bob
            p.roll = 9.0 * bob
            p.scaleY += 0.045 * bob
        }
        if action == .listening || action == .curious || action == .failed {
            p.blinkL = blink(cycle(age, 4.23), 2.9)
            p.blinkR = p.blinkL
        }
        return p
    }

    // The empty roster and onboarding share a shape study. Saved agents keep
    // their shape. Each transformation is synchronized with a blink.
    private static func intro(_ age: Double) -> AgentFrame {
        let t = cycle(age, 18.0)
        var p = AgentFrame()
        if t < 1.25 {
            p = p.blend(to: gesture(t, .wink), fraction: hold(t, 0.11, 0.81, 0.34))
        } else if t < 3.83 {
            p = p.blend(to: symbol(t - 1.82, true), fraction: 1.0 - ease(t, 3.26, 3.82))
        } else if t < 6.45 {
            p = p.blend(to: symbol(t - 4.4, false), fraction: 1.0 - ease(t, 5.61, 6.21))
        } else if t < 9.45 {
            p.blinkL = blink(cycle(t - 6.45, 1.0), 0.12)
            p.blinkR = p.blinkL
        } else if t < 11.44 {
            p = p.blend(to: onTask(t - 9.45, 0, .refresh), fraction: ease(t, 9.45, 9.64))
            p = p.blend(to: AgentFrame(), fraction: ease(t, 11.08, 11.44))
        } else if t < 15.9 {
            p = p.blend(to: finish(t - 11.44, false), fraction: ease(t, 11.44, 11.62))
        }
        p.morph = ease(t, 6.48, 6.98) + ease(t, 7.48, 7.98) + ease(t, 8.48, 8.98) - 3.0 * ease(t, 13.09, 13.85)
        // Follow the narrower upper contour into the center of the triangle.
        p.yaw -= 35 * p.triangleAmount
        p.pitch += 24 * p.triangleAmount
        p.collapse = hold(t, 15.47, 16.93, 0.39)
        p.spark = hold(t, 15.53, 16.29, 0.42)
        p.scaleX *= 1.0 - 0.845 * p.collapse
        p.scaleY *= 1.0 - 0.845 * p.collapse
        return p
    }

    // Individual expressions share the camera and eyelids with the task tracks.
    // Compact poses use the same shapes, with less displacement in a small cell.
    private static func accent(_ t: Double, _ action: AgentAction, _ compact: Bool) -> AgentFrame {
        var p = AgentFrame()
        let phase = cycle(t, 4.8)
        let sway = sin(t * 2.25)
        let beat = sin(t * 8.8)
        let amplitude = compact ? 0.55 : 1.0
        p.yaw = 3.0 * sway
        p.roll = 4.0 * sway
        p.pitch = 1.7 * sway
        p.blinkL = blink(phase, 2.64)
        p.blinkR = p.blinkL
        if action == .excited || action == .laughing {
            let laugh = action == .laughing
            let hop = laugh ? 0.5 + 0.5 * sin(14.0 * t) : 0.5 + 0.5 * beat
            p.y = -amplitude * hop * 7.0
            p.scaleX = 1.06 - hop * 0.09
            p.scaleY = 0.92 + hop * 0.12
            p.roll += 10.0 * sway
            p.smile = laugh ? 1.0 : hold(phase, 0.53, 3.62, 0.14)
            p.eyeHeight += 10.0 * hop
            p.eyeWidth += 5.0 * hop
        } else if action == .proud {
            p.roll = -9.0
            p.pitch = -26.0 + 11.0 * hold(phase, 1.7, 2.14, 0.24)
            p.yaw = 20.0 + 8.0 * sway
            p.slant = 18.0
            p.eyeHeight = 14.0
        } else if action == .playful {
            p.yaw = 31.0 * sway
            p.roll = -18.0 * sway
            p.y = 3.0 * beat
            p.blinkL = max(p.blinkL, hold(phase, 0.39, 1.05, 0.14))
            p.smile = hold(phase, 2.82, 3.9, 0.31)
        } else if action == .shy {
            p.yaw = -21.0 + 18.0 * hold(phase, 2.5, 3.8, 0.35)
            p.pitch = 28.0 + 4.0 * sway
            p.roll = 13.0
            p.eyeHeight = 14.0
            p.scaleX = 0.91
            p.scaleY = 0.91
        } else if action == .suspicious {
            p.inspect = 1.0
            p.yaw = 18.0 * sway
            p.roll = -16.0
        } else if action == .angry || action == .confused {
            let shake = sin(t * 19.0) * exp(-1.9 * t)
            p.yaw = 27.0 * shake
            p.roll = 12.0 * sway
            if action == .angry {
                p.slant = -34.0
                p.pitch = 13.0
            } else {
                p.bend = 1.0
                p.roll += 13.0
            }
        } else if action == .sad {
            p.pitch = 23.0
            p.slant = 29.0
            p.eyeHeight = 17.0
            p.roll = 6.0
            p.y = 4.0
        } else if action == .drowsy || action == .sleeping || action == .bored {
            let tired = hold(phase, 0.73, 2.65, 0.91)
            p.pitch = 5.0 + 23.0 * tired
            p.eyeHeight = 5.0
            p.eyeWidth = 16.0
            p.eyeGap = 30.0
            p.roll = 14.0 - 13.0 * tired
            p.scaleY += 0.035 * sway
            if action == .sleeping {
                p.blinkL = 1; p.blinkR = 1
                p.smile = -0.45
                p.pitch = 14.0 + 3.0 * sway
                p.roll = -16.0
                p.y = 3.0 * sway
            } else if action == .bored {
                p.yaw = 26.0 * sway
                p.pitch = -17.0
            } else {
                p.blinkL = max(p.blinkL, tired)
                p.blinkR = p.blinkL
            }
        } else if action == .scared {
            p.eyeWidth = 19.0
            p.eyeHeight = 31.0
            p.scaleX = 0.86
            p.scaleY = 0.92
            p.x = 2.0 * sin(31.0 * t)
            p.yaw = 21.0 * sway
        } else if action == .orbit || action == .celebrate || action == .approving {
            let active = action == .orbit ? 1.0 : hold(t, 0.06, 3.15, 0.62)
            p.bands = action == .approving ? 1 : 3
            p.trails = active
            p.bank = 18.0 + 43.0 * t
            p.orbit = 6.3 * t
            if action == .celebrate {
                p.roll += 720.0 * ease(t, 0.16, 3.28)
                p.smile = ease(t, 2.46, 3.11)
                p.yaw += 1080.0 * ease(t, 0.11, 3.26)
            } else if action == .approving {
                p.pitch += 24.0 * beat * active
                p.slant = 26.0
                p.eyeHeight = 14.0
            }
        } else if action == .bouncing {
            return gesture(cycle(t, 1.34), .bounce)
        } else if action == .humming {
            p.y = 2.8 * beat
            p.roll = 17.0 * sway
            p.smile = -0.34
            p.eyeHeight = 4.0
            p.eyeWidth = 15.0
        } else if action == .notifying {
            let call = hold(phase, 0.16, 1.37, 0.27)
            p.yaw = 27.0 * call
            p.pitch = -24.0 * call
            p.eyeWidth += 7.0 * call
            p.eyeHeight += 7.0 * call
            p.scaleX += 0.08 * call
            p.scaleY += 0.08 * call
        } else if action == .dragging {
            p.x = 11.0 * sway * amplitude
            p.roll = -16.0 * cos(t * 2.25)
            p.yaw = -21.0 * cos(t * 2.25)
            p.scaleY = 1.08
            p.scaleX = 0.93
        } else if action == .turntable {
            p.yaw = t * 36.0
            p.pitch = -9.0
        } else if action == .logo {
            p = AgentFrame()
            p.yaw -= 46.0 * hold(phase, 1.43, 2.91, 0.44)
            p.blinkR = hold(phase, 1.83, 2.33, 0.14)
            p.roll += 23.0 * hold(phase, 1.49, 3.09, 0.42)
        } else if action == .showcase {
            p.roll = -19.0 + 25.0 * sway
            p.yaw += 360.0 * ease(phase, 1.1, 1.92)
            p.smile = hold(phase, 2.13, 3.81, 0.28)
            p.eyeHeight += 8.0 * hold(phase, 0.23, 1.24, 0.18)
        } else if action == .spin {
            p.yaw = 720.0 * ease(t, 0.04, 1.33)
            p.pitch = 13.0 * sway
        } else if action == .lookLeft {
            let look = ease(t, 0.0, 0.5)
            p.x = -5.0 * look
            p.yaw = -21.0 * look
            p.roll = 0.0
            p.pitch = 0.0
        } else if action == .blink {
            p = AgentFrame()
            p.blinkL = blink(cycle(t, 2.1), 0.23)
            p.blinkR = p.blinkL
        }
        return p
    }

    // Seven measured changes of silhouette. Rotate this order to finish
    // with the chosen body and visit each of the other seven exactly once.
    private static let forms = [0, 5, 6, 3, 7, 1, 2, 4]
    private static let beats = [1.12, 2.56, 3.94, 5.22, 6.36, 7.43, 8.70]

    struct Formation {
        let from: Int
        let to: Int
        let fraction: Double
        let tint: Double
    }

    static func formation(_ t: Double, target: Int, reduced: Bool = false) -> Formation {
        let end = forms.firstIndex(of: target) ?? 0
        let i = beats.lastIndex(where: { t >= $0 }) ?? 0
        let start = beats[i]
        let amount = ease(t, start, start + (i == 6 ? 1.04 : 0.72))
        if reduced || t >= 9.74 {
            return Formation(from: forms[end], to: forms[end], fraction: 1, tint: 1)
        }
        return Formation(from: forms[(end + i + 1) % 8], to: forms[(end + i + 2) % 8],
                         fraction: amount, tint: ease(t, 0.20, 9.74))
    }

    // Condense into a seed, spring open, and exchange shapes in time with
    // the face. A last airborne turn seals the chosen form before it lands.
    private static func build(_ t: Double) -> AgentFrame {
        var p = AgentFrame()
        let open = ease(t, 0.25, 0.96)
        let pop = hold(t, 0.58, 0.92, 0.27)
        let turn = ease(t, 2.42, 3.39) - ease(t, 6.18, 7.10)
        let launch = hold(t, 9.85, 11.58, 0.52)
        let landing = hold(t, 11.88, 12.12, 0.22)
        let settle = ease(t, 12.24, 13.12)
        let sway = sin(2.6 * t)
        let press = hold(t, 9.48, 9.83, 0.22) + landing
        let tumble = ease(t, 9.91, 11.74)
        var change = 0.0
        for beat in beats {
            change += hold(t, beat, beat + 0.34, 0.28)
        }
        p.collapse = 1.0 - open
        p.spark = 1.0 - ease(t, 0.04, 0.73)
        p.scaleX = 0.16 + 0.84 * open + 0.11 * press - 0.09 * pop + 0.07 * change
        p.scaleY = 0.16 + 0.84 * open - 0.15 * press + 0.17 * pop - 0.08 * change
        p.x = 3.7 * sway * change
        p.y = 2.8 * sin(t * 3.6) - 9.0 * pop - 10.0 * launch + 5.5 * press
        p.yaw = 360.0 * turn + 720.0 * tumble + 22.0 * sway + 7.0 * settle
        p.pitch = 11.0 * change + 14.0 * press - 12.0 * launch - 4.0 * settle
        p.roll = 11.0 * sin(t * 3.1) + 15.0 * sway * change + 360.0 * tumble
        p.blinkL = max(blink(t, 1.22), blink(t, 5.43), blink(t, 8.93), blink(t, 12.01))
        p.blinkR = max(p.blinkL, hold(t, 7.86, 8.15, 0.12))
        p.eyeHeight += 7.0 * change + 6.0 * launch
        p.eyeWidth += 2.7 * change
        p.smile = hold(t, 3.51, 3.96, 0.14) + hold(t, 11.72, 12.63, 0.21)
        p.bands = 3
        p.trails = hold(t, 9.85, 11.57, 0.48)
        p.bank = 18.0 + 58.0 * t
        p.orbit = 5.9 * t
        return p
    }

    // React from the pose on screen, including a previous edit that hasn't
    // settled yet. A held gaze follows the controls while the user scrolls.
    private static func respond(_ t: Double, _ action: AgentAction, _ reaction: Int = 0) -> AgentFrame {
        var p = AgentFrame()
        let bob = sin(t * 2.9)
        if action == .shockedLookDown {
            let look = ease(t, 0.05, 0.51)
            let pop = hold(t, 0.02, 0.24, 0.18)
            p.pitch = -7.0 + 36.0 * look + 1.2 * bob
            p.yaw = 15.0 * (1.0 - look) + 3.0 * bob
            p.roll = -9.0 * (1.0 - look) + 2.0 * bob
            p.y = -9.0 * pop + 1.8 * bob
            p.scaleX = 1.0 - 0.08 * pop
            p.scaleY = 1.0 + 0.16 * pop
            p.eyeWidth = 12.0 + 4.0 * look
            p.eyeHeight = 22.0 + 9.0 * look
            p.blinkL = blink(cycle(t, 5.4), 3.8)
            p.blinkR = p.blinkL
        } else if action == .watchControls {
            p.yaw = 19.0 * bob
            p.pitch = 22.0 + 5.0 * sin(4.7 * t)
            p.roll = -7.0 * bob
            p.eyeHeight = 25.0
            p.blinkL = blink(cycle(t, 3.4), 1.85)
            p.blinkR = p.blinkL
        } else {
            let typing = action == .typingLeft || action == .typingRight
            let direction = action == .typingLeft || action == .tuneDown ? -1.0 : 1.0
            let reach = 1.0 - ease(t, 0.14, 0.46)
            let recoil = hold(t, 0.13, 0.31, 0.17)
            let lift = reach - 0.42 * recoil
            // Alternating reach makes consecutive stops in one quick drag
            // visible, even when each interrupts the same directional pose.
            let magnitude = typing ? 0.38 : (reaction.isMultiple(of: 2) ? 1.0 : 0.63)
            p.yaw = direction * (25.0 * magnitude * lift + 4.0)
            p.roll = -direction * 19.0 * magnitude * lift
            p.pitch = typing ? 17.0 + 9.0 * lift : 12.0 * recoil - 9.0 * lift
            p.y = typing ? 3.5 * lift : -8.0 * lift
            p.x = direction * 7.0 * magnitude * lift
            p.scaleY = 1.0 + 0.125 * magnitude * lift
            p.scaleX = 1.0 - 0.09 * magnitude * lift
            p.eyeHeight += 6.0 * lift
            p.eyeWidth += 2.5 * reach
            p.smile = typing ? 0.0 : hold(t, 0.12, 0.30, 0.11)
        }
        return p
    }

    static func frame(time: Double, seed: Int, action: AgentAction, age: Double, compact: Bool, reduced: Bool = false, reaction: Int = 0) -> AgentFrame {
        let t = max(0.0, age)
        if action == .sleeping { return accent(reduced ? 0 : t * 0.55 + Double(seed % 101), action, compact) }
        if action == .shockedLookDown { return respond(reduced ? 1.0 : t, action) }
        if !reduced && (action == .watchControls || action == .tuneUp || action == .tuneDown ||
                        action == .typingLeft || action == .typingRight) {
            return respond(t, action, reaction)
        }
        if reduced {
            if action == .thinking || action == .blocked { return symbol(1.0, action == .thinking) }
            if action == .waiting || action == .failed { return gesture(1.0, action) }
            return AgentFrame()
        }
        if action == .intro { return intro(t) }
        if action == .morphPreview { return intro(6.3 + min(2.95, t)) }
        if action == .alerting { return symbol(t, false) }
        if action == .radar || action == .progress || action == .spawning || action == .loading || action == .dictating || action == .sending || action == .receiving || action == .uploading || action == .writing || action == .poweringDown {
            var p = AgentFrame()
            let end = action == .spawning ? 2.0 : 2.5
            let oneShot = action == .progress || action == .loading || action == .spawning
            let keep = oneShot ? 1 - ease(t, end, end + 0.38) : 1
            p.signal = ease(t, 0.0, 0.33) * keep
            p.scaleX -= 0.82 * p.signal
            p.scaleY = p.scaleX
            p.blinkL = ease(t, 0.0, 0.13) * keep
            p.blinkR = p.blinkL
            return p
        }
        // These activities share the same family of depth turns.
        if action == .coding || action == .running || action == .computing || action == .controlling {
            return onTask(t, seed, .working)
        }
        if action == .blocked || action == .thinking { return symbol(t, action == .thinking) }
        if action == .working || action == .reading || action == .searching || action == .streaming {
            return onTask(t, seed, action)
        }
        let base = idle(max(0.0, time), seed, compact)
        if action == .idle { return base }
        if action == .building {
            if t >= 13.5 { return base }
            return build(t).blend(to: base, fraction: ease(t, 12.65, 13.5))
        }
        if action == .done {
            if t >= 6.2 { return base }
            return finish(t, compact).blend(to: base, fraction: ease(t, 5.42, 6.2))
        }
        if action == .refresh {
            return onTask(t, seed, action).blend(to: base, fraction: ease(t, 1.56, 1.94))
        }
        if action == .bounce || action == .nod || action == .wink || action == .waking || action == .surprised {
            return gesture(t, action).blend(to: base, fraction: ease(t, 0.76, 1.23))
        }
        // Paused teammates should not all blink or look over together.
        if action == .waiting { return gesture(t + Double(seed % 101) * 0.37, action) }
        if action == .happy || action == .failed || action == .listening || action == .curious {
            return gesture(t, action)
        }
        return accent(t, action, compact)
    }
}
