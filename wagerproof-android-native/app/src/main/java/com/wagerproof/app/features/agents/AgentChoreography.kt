package com.wagerproof.app.features.agents

import kotlin.math.floor
import kotlin.math.exp
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.max
import kotlin.math.sin

internal enum class AgentAction {
    Idle, Listening, Thinking, Streaming, Searching, Reading,
    Working, Coding, Running, Computing, Controlling, Waiting,
    Blocked, Done, Failed, Sleeping, Waking, Happy,
    Excited, Laughing, Proud, Curious, Playful, Shy,
    Surprised, Suspicious, Angry, Confused, Sad, Drowsy,
    Bored, Scared, Celebrate, Approving, Orbit, Radar,
    Progress, Spawning, Loading, Dictating, Sending, Receiving,
    Uploading, Writing, Alerting, Bouncing, PoweringDown, Humming,
    Notifying, Dragging, Logo, Showcase, Turntable, Blink,
    Spin, Bounce, Nod, LookLeft, Wink, Intro,
    Refresh, MorphPreview, ShockedLookDown, Building, TuneUp, TuneDown, TypingLeft, TypingRight, WatchControls,
}

// Orthographic camera. Degrees, seconds and local units in a 100 by 100 viewport.
internal data class AgentFrame(
    var yaw: Float = 35f,
    var pitch: Float = -15f,
    var roll: Float = -19f,
    var x: Float = 0f,
    var y: Float = 0f,
    var scaleX: Float = 1f,
    var scaleY: Float = 1f,
    var eyeWidth: Float = 10.4f,
    var eyeHeight: Float = 22f,
    var eyeGap: Float = 25f,
    var blinkL: Float = 0f,
    var blinkR: Float = 0f,
    var smile: Float = 0f,
    var slant: Float = 0f,
    var dots: Float = 0f,
    var mark: Float = 0f,
    var wave: Float = 0f,
    var trails: Float = 0f,
    var orbit: Float = 0f,
    var bank: Float = 0f,
    var morph: Float = 0f,
    var spark: Float = 0f,
    var collapse: Float = 0f,
    var inspect: Float = 0f,
    var bend: Float = 0f,
    var signal: Float = 0f,
    var bands: Int = 1,
) {
    // Interruption can happen several turns into a spin. Return by the short arc.
    fun blend(to: AgentFrame, fraction: Float, anchor: AgentFrame? = null): AgentFrame {
        if (fraction <= 0f) return this
        if (fraction >= 1f) return to
        fun mix(a: Float, b: Float) = a + (b - a) * fraction
        // Keep the chosen revolution stable while the destination is moving.
        fun angle(a: Float, b: Float, start: Float?) =
            a + (b - a - 360f * kotlin.math.round(((start ?: b) - a) / 360f)) * fraction
        return AgentFrame(
            yaw = angle(yaw, to.yaw, anchor?.yaw),
            pitch = angle(pitch, to.pitch, anchor?.pitch),
            roll = angle(roll, to.roll, anchor?.roll),
            x = mix(x, to.x),
            y = mix(y, to.y),
            scaleX = mix(scaleX, to.scaleX),
            scaleY = mix(scaleY, to.scaleY),
            eyeWidth = mix(eyeWidth, to.eyeWidth),
            eyeHeight = mix(eyeHeight, to.eyeHeight),
            eyeGap = mix(eyeGap, to.eyeGap),
            blinkL = mix(blinkL, to.blinkL),
            blinkR = mix(blinkR, to.blinkR),
            smile = mix(smile, to.smile),
            slant = mix(slant, to.slant),
            dots = mix(dots, to.dots),
            mark = mix(mark, to.mark),
            wave = mix(wave, to.wave),
            trails = mix(trails, to.trails),
            orbit = mix(orbit, to.orbit),
            bank = angle(bank, to.bank, anchor?.bank),
            morph = mix(morph, to.morph),
            spark = mix(spark, to.spark),
            collapse = mix(collapse, to.collapse),
            inspect = mix(inspect, to.inspect),
            bend = mix(bend, to.bend),
            signal = mix(signal, to.signal),
            bands = if (to.trails > 0f) to.bands else bands,
        )
    }
}

internal object AgentChoreography {
    private fun ease(t: Float, low: Float, high: Float): Float {
        val a = min(1.0f, max(0.0f, (t - low) / (high - low)))
        return a * a * (3.0f - 2.0f * a)
    }

    private fun hold(t: Float, start: Float, end: Float, edge: Float): Float {
        return ease(t, start, start + edge) - ease(t, end, end + edge)
    }

    private fun blink(t: Float, start: Float): Float {
        return ease(t, start, start + 0.093f) - ease(t, start + 0.153f, start + 0.276f)
    }

    private fun cycle(seconds: Float, period: Float): Float {
        return seconds - period * floor(seconds / period)
    }

    // Seed the order, timing and blink intervals independently. Long quiet holds
    // outnumber expressive gestures, especially when multiple rows share a screen.
    private fun idle(time: Float, seed: Int, compact: Boolean): AgentFrame {
        val speed = 0.91f + (seed % 13).toFloat() * 0.011f
        val clock = time * speed + (seed % 101).toFloat() * 0.37f
        val beat = (clock / 6.8f).toInt()
        val t = cycle(clock, 6.8f)
        val choice = (beat * 17 + seed * 7 + beat / 9 * 5) % 13
        val size = if (compact) 0.55f else 1.0f
        val breath = sin(clock * 1.42f)
        val sway = sin(clock * 0.84f)
        val b = 1.1f + (choice % 6).toFloat() * 0.53f
        val second = if (choice % 4 == 2) blink(t, b + 0.38f) else blink(t, 5.83f)
        var p = AgentFrame()
        p.blinkL = max(blink(t, b), second)
        p.blinkR = p.blinkL
        p.yaw += 3.2f * sway
        p.pitch += 2.4f * sin(clock * 1.13f)
        p.roll += 2.7f * cos(clock * 0.96f)
        p.x = size * 1.42f * sway
        p.y = size * 1.67f * breath
        p.scaleX += 0.008f * breath
        p.scaleY -= 0.011f * breath
        if (compact) {
            val slow = cycle(clock, 28.4f)
            val glance = hold(slow, 13.92f, 24.96f, 0.96f)
            p.yaw -= 54.0f * glance
            p.pitch += 16.0f * glance
            p.roll += 29.0f * glance
            p.slant = 25.0f * glance
            p.eyeHeight += 5.0f * glance
            return p
        }
        if (choice < 7) {
            val peek = hold(t, 1.37f, 3.8f, 0.82f)
            p.yaw -= 4.0f * peek
            p.pitch += 3.0f * peek
            p.roll += 2.0f * hold(t, 1.51f, 3.87f, 0.51f)
        } else if (choice < 8) {
            val left = hold(t, 0.73f, 2.92f, 0.41f)
            val low = hold(t, 2.38f, 4.57f, 0.43f)
            p.yaw -= 62.0f * left + 14.0f * low
            p.pitch += 28.0f * low
            p.roll += 27.0f * hold(t, 0.83f, 4.52f, 0.56f)
            p.eyeHeight += 6.0f * low
        } else if (choice < 11) {
            val lean = hold(t, 1.15f, 4.12f, 0.44f)
            p.yaw -= 38.0f * lean
            p.pitch += 25.0f * lean
            p.roll += 32.0f * hold(t, 1.21f, 4.22f, 0.48f)
            val expression = hold(t, 1.62f, 3.37f, 0.22f)
            if (choice == 8) {
                p.smile = expression
            } else if (choice == 9) {
                p.eyeWidth += 8.0f * expression
                p.eyeGap += 3.0f * expression
                p.eyeHeight -= 3.0f * expression
            } else {
                p.blinkR = max(p.blinkR, hold(t, 2.16f, 2.72f, 0.11f))
                p.slant = 13.0f * expression
            }
        } else {
            val turn = hold(t, 0.41f, 3.7f, 0.53f)
            p.yaw -= 50.0f * turn
            p.pitch += 31.0f * hold(t, 1.5f, 3.33f, 0.5f)
            p.roll += 14.0f * turn
            val tilt = if (choice == 11) 24.0f else -22.0f
            p.slant = tilt * hold(t, 1.22f, 2.9f, 0.19f)
        }
        return p
    }

    private fun onTask(age: Float, seed: Int, action: AgentAction): AgentFrame {
        val refresh = action == AgentAction.Refresh
        val interval = 6.42f + (seed % 5).toFloat() * 0.14f
        val pass = (age / interval).toInt()
        val t = cycle(age, interval)
        val direction = if (pass % 2 == 0) 1.0f else -1.0f
        val delay = if (refresh) 0.12f else 1.43f
        val u = t - delay
        var p = AgentFrame()
        val variant = (seed + pass) % 6
        val inspect = if (variant == 2) hold(u, 2.29f, 3.59f, 0.32f) else 0.0f
        val scan = hold(u, 1.69f, 3.73f, 0.31f)
        val lean = hold(u, 0.07f, 0.9f, 0.45f)
        val front = 19.0f * direction
        p.yaw = front + direction * (360.0f * ease(u, 0.0f, 0.77f) - 25.0f * scan)
        p.pitch = -4.0f + 4.0f * lean + 11.0f * scan
        p.roll = direction * (-8.0f + 21.0f * scan)
        p.inspect = inspect
        if (variant == 1 || variant == 4) {
            p.pitch += 14.0f * hold(u, 2.25f, 3.83f, 0.52f)
        } else if (variant == 3) {
            p.yaw -= 30.0f * hold(u, 2.47f, 3.72f, 0.38f)
        } else if (variant == 5) {
            p.slant = 19.0f * hold(u, 2.54f, 3.56f, 0.24f)
        }
        p.blinkL = max(blink(t, 0.065f), blink(u, 1.76f))
        p.blinkR = p.blinkL
        p.y = sin(age * 1.49f)
        p.trails = hold(u, 0.14f, 0.99f, 0.41f)
        val v = ((u - .15f) / 1.24f).coerceIn(0f, 1f)
        val remaining = 1f - v
        p.orbit = -kotlin.math.PI.toFloat() + 5.25f * (1f - remaining * remaining * remaining)
        p.bank = 180f + 23f * direction
        if (pass > 0) {
            val arrival = ease(t, 0.0f, 0.41f)
            p.yaw -= 2.0f * front * (1.0f - arrival)
            p.roll += 16.0f * direction * (1.0f - arrival)
        }
        if (action == AgentAction.Reading || action == AgentAction.Streaming || action == AgentAction.Searching) {
            val reading = action == AgentAction.Reading
            val cycleTime = if (reading) 1.56f else 2.75f
            val q = cycle(age, cycleTime) / cycleTime
            val track = ease(q, 0.0f, 0.72f) - ease(q, 0.76f, 1.0f)
            p.yaw = -26.0f + 52.0f * track
            p.roll = -8.0f + 15.0f * track
            p.pitch = if (reading) 13.0f + 7.0f * track else -8.0f + 14.0f * sin(age * 2.29f)
            p.trails = 0.0f
            if (action == AgentAction.Streaming) {
                p.eyeHeight += 7.0f * sin(age * 7.0f)
                p.eyeWidth += 3.3f
                p.y += 2.0f * sin(age * 4.2f)
            }
        }
        return p
    }

    // A quick anticipation, sustained tumble, then a much longer deceleration.
    // The cheerful eyes hold after the last band clears. This is a one-shot.
    private fun finish(t: Float, compact: Boolean): AgentFrame {
        var p = AgentFrame()
        val lean = hold(t, 0.15f, 0.4f, 0.23f)
        val rise = hold(t, 0.14f, 2.69f, 0.47f)
        val settle = ease(t, 2.86f, 3.62f)
        val startup = min(0.20f, max(0.0f, t - 0.50f))
        val cruise = min(2.08f, max(0.0f, t - 0.70f))
        val braking = min(0.50f, max(0.0f, t - 2.78f))
        val turns = (startup * startup / 0.40f + cruise + braking - braking * braking) / 2.43f
        val beats = if (compact) 5.0f else 9.0f
        p.yaw = 24.0f * lean - 360.0f * turns * beats + 18.0f * settle
        p.pitch = 14.0f * lean + 26.0f * rise * sin(t * 5.8f) - 3.0f * settle
        p.roll = 14.0f * lean + 1080.0f * ease(t, 0.47f, 3.43f) + 7.0f * settle
        p.y = 3.6f * lean - 2.0f * rise
        p.x = 1.6f * sin(t * 5.4f) * rise
        p.eyeHeight += 8.0f * rise - 8.0f * settle
        p.eyeWidth += 1.9f * rise - 4.0f * settle
        p.eyeGap += 6.0f * ease(t, 0.0f, 0.31f)
        p.slant = -27f * ease(t, 3.29f, 3.62f)
        p.blinkL = max(blink(t, 0.061f), blink(t, 3.689f))
        p.blinkR = p.blinkL
        p.bands = 3
        p.trails = ease(t, 0.55f, 1.23f) - ease(t, 3.21f, 4.04f)
        p.bank = -24.0f + 39.0f * sin(t * 2.7f) + 34.0f * t
        p.orbit = 6.6f * t + 1.52f * sin(t * 3.1f)
        p.yaw -= 31.0f * ease(t, 4.14f, 4.57f)
        return p
    }

    // One face becomes the middle dot. The two side dots grow out of it.
    private fun symbol(age: Float, thinking: Boolean): AgentFrame {
        var p = AgentFrame()
        val t = max(0.0f, age)
        val progress = 1.0f - (1.0f + 14.0f * t) * exp(-14.0f * t)
        p.yaw += 118.0f * ease(t, 0.005f, 0.16f)
        p.blinkL = ease(t, 0.008f, 0.084f)
        p.blinkR = p.blinkL
        val radius = if (thinking) 0.18f else 0.122f
        p.scaleX = 1.0f - progress * (1.0f - radius)
        p.scaleY = p.scaleX
        if (thinking) {
            p.dots = ease(t, 0.01f, 0.32f)
            p.wave = cycle(t / 1.4f + 0.088f, 1.0f)
        } else {
            p.mark = ease(t, 0.056f, 0.25f)
            p.y = 24.0f * progress
        }
        return p
    }

    private fun gesture(age: Float, action: AgentAction): AgentFrame {
        var p = AgentFrame()
        p.yaw = 0.0f
        p.pitch = 1.0f
        p.roll = 0.0f
        p.eyeGap = 28.0f
        val bob = sin(age * 1.3f)
        if (action == AgentAction.Waiting) {
            val look = hold(cycle(age, 13.6f), 5.7f, 10.4f, 0.91f)
            p.yaw = 27.0f - 51.0f * look + 2.8f * bob
            p.pitch = 2.0f + 1.7f * bob
            p.roll = 4.0f - 10.0f * look
            p.y = 1.65f + 1.1f * bob
            p.eyeWidth = 17.0f
            p.eyeHeight = 5.8f
            p.eyeGap = 34.0f
            val t = cycle(age, 6.18f)
            p.blinkL = hold(t, 2.36f, 2.54f, 0.157f)
            p.blinkR = p.blinkL
        } else if (action == AgentAction.Failed) {
            p.roll = 13.0f * sin(age * 21.0f) * exp(-2.8f * age)
            p.pitch = 18.0f
            p.smile = -1.0f
        } else if (action == AgentAction.Happy) {
            p.smile = 1.0f
            p.roll = -9.0f + bob * 4.0f
        } else if (action == AgentAction.Nod) {
            val dip = ease(age, 0f, .263f) - ease(age, .263f, .50f)
            p.pitch = 17f * dip
        } else if (action == AgentAction.Bounce || action == AgentAction.Waking) {
            val up = ease(age, .060f, .327f)
            val down = ease(age, .327f, .590f)
            val rise = up - down
            val squat = ease(age, 0f, .060f) - up + down - ease(age, .590f, .660f)
            p.scaleX = 1f + .07f * squat - .04f * rise
            p.scaleY = 1f - .09f * squat + .06f * rise
            p.y = -15f * rise
            p.blinkL = blink(age, 0.14f)
            p.blinkR = p.blinkL
        } else if (action == AgentAction.Wink) {
            p.blinkR = hold(age, 0.12f, 0.5f, 0.14f)
            p.roll = 8.0f
        } else if (action == AgentAction.Curious) {
            p.roll = 11.0f + 3.2f * bob
            p.yaw = -18.0f
            p.slant = 25.0f
            p.eyeHeight = 26.0f
        } else {
            p.eyeWidth = 17.4f
            p.eyeHeight = 21.0f
            p.yaw = -8.0f + 6.0f * bob
            p.roll = 9.0f * bob
            p.scaleY += 0.045f * bob
        }
        if (action == AgentAction.Listening || action == AgentAction.Curious || action == AgentAction.Failed) {
            p.blinkL = blink(cycle(age, 4.23f), 2.9f)
            p.blinkR = p.blinkL
        }
        return p
    }

    // Only the empty roster has a shape study. Saved agents always retain
    // their shape. Each transformation is synchronized with a blink.
    private fun intro(age: Float): AgentFrame {
        val t = cycle(age, 18.0f)
        var p = AgentFrame()
        if (t < 1.25f) {
            p = p.blend(gesture(t, AgentAction.Wink), hold(t, 0.11f, 0.81f, 0.34f))
        } else if (t < 3.83f) {
            p = p.blend(symbol(t - 1.82f, true), 1.0f - ease(t, 3.26f, 3.82f))
        } else if (t < 6.45f) {
            p = p.blend(symbol(t - 4.4f, false), 1.0f - ease(t, 5.61f, 6.21f))
        } else if (t < 9.45f) {
            p.blinkL = blink(cycle(t - 6.45f, 1.0f), 0.12f)
            p.blinkR = p.blinkL
        } else if (t < 11.44f) {
            p = p.blend(onTask(t - 9.45f, 0, AgentAction.Refresh), ease(t, 9.45f, 9.64f))
            p = p.blend(AgentFrame(), ease(t, 11.08f, 11.44f))
        } else if (t < 15.9f) {
            p = p.blend(finish(t - 11.44f, false), ease(t, 11.44f, 11.62f))
        }
        p.morph = ease(t, 6.48f, 6.98f) + ease(t, 7.48f, 7.98f) + ease(t, 8.48f, 8.98f) - 3.0f * ease(t, 13.09f, 13.85f)
        val triangle = (p.morph - 2f).coerceIn(0f, 1f)
        p.yaw -= 35f * triangle
        p.pitch += 24f * triangle
        p.collapse = hold(t, 15.47f, 16.93f, 0.39f)
        p.spark = hold(t, 15.53f, 16.29f, 0.42f)
        p.scaleX *= 1.0f - 0.845f * p.collapse
        p.scaleY *= 1.0f - 0.845f * p.collapse
        return p
    }

    // Individual expressions share the camera and eyelids with the task tracks.
    // Compact poses use the same shapes, with less displacement in a small cell.
    private fun accent(t: Float, action: AgentAction, compact: Boolean): AgentFrame {
        var p = AgentFrame()
        val phase = cycle(t, 4.8f)
        val sway = sin(t * 2.25f)
        val beat = sin(t * 8.8f)
        val amplitude = if (compact) 0.55f else 1.0f
        p.yaw = 3.0f * sway
        p.roll = 4.0f * sway
        p.pitch = 1.7f * sway
        p.blinkL = blink(phase, 2.64f)
        p.blinkR = p.blinkL
        if (action == AgentAction.Excited || action == AgentAction.Laughing) {
            val laugh = action == AgentAction.Laughing
            val hop = if (laugh) 0.5f + 0.5f * sin(14.0f * t) else 0.5f + 0.5f * beat
            p.y = -amplitude * hop * 7.0f
            p.scaleX = 1.06f - hop * 0.09f
            p.scaleY = 0.92f + hop * 0.12f
            p.roll += 10.0f * sway
            p.smile = if (laugh) 1.0f else hold(phase, 0.53f, 3.62f, 0.14f)
            p.eyeHeight += 10.0f * hop
            p.eyeWidth += 5.0f * hop
        } else if (action == AgentAction.Proud) {
            p.roll = -9.0f
            p.pitch = -26.0f + 11.0f * hold(phase, 1.7f, 2.14f, 0.24f)
            p.yaw = 20.0f + 8.0f * sway
            p.slant = 18.0f
            p.eyeHeight = 14.0f
        } else if (action == AgentAction.Playful) {
            p.yaw = 31.0f * sway
            p.roll = -18.0f * sway
            p.y = 3.0f * beat
            p.blinkL = max(p.blinkL, hold(phase, 0.39f, 1.05f, 0.14f))
            p.smile = hold(phase, 2.82f, 3.9f, 0.31f)
        } else if (action == AgentAction.Shy) {
            p.yaw = -21.0f + 18.0f * hold(phase, 2.5f, 3.8f, 0.35f)
            p.pitch = 28.0f + 4.0f * sway
            p.roll = 13.0f
            p.eyeHeight = 14.0f
            p.scaleX = 0.91f
            p.scaleY = 0.91f
        } else if (action == AgentAction.Suspicious) {
            p.inspect = 1.0f
            p.yaw = 18.0f * sway
            p.roll = -16.0f
        } else if (action == AgentAction.Angry || action == AgentAction.Confused) {
            val shake = sin(t * 19.0f) * exp(-1.9f * t)
            p.yaw = 27.0f * shake
            p.roll = 12.0f * sway
            if (action == AgentAction.Angry) {
                p.slant = -34.0f
                p.pitch = 13.0f
            } else {
                p.bend = 1.0f
                p.roll += 13.0f
            }
        } else if (action == AgentAction.Sad) {
            p.pitch = 23.0f
            p.slant = 29.0f
            p.eyeHeight = 17.0f
            p.roll = 6.0f
            p.y = 4.0f
        } else if (action == AgentAction.Drowsy || action == AgentAction.Sleeping || action == AgentAction.Bored) {
            val tired = hold(phase, 0.73f, 2.65f, 0.91f)
            p.pitch = 5.0f + 23.0f * tired
            p.eyeHeight = 5.0f
            p.eyeWidth = 16.0f
            p.eyeGap = 30.0f
            p.roll = 14.0f - 13.0f * tired
            p.scaleY += 0.035f * sway
            if (action == AgentAction.Sleeping) {
                p.blinkL = 1f; p.blinkR = 1f
                p.smile = -0.45f
                p.pitch = 14.0f + 3.0f * sway
                p.roll = -16.0f
                p.y = 3.0f * sway
            } else if (action == AgentAction.Bored) {
                p.yaw = 26.0f * sway
                p.pitch = -17.0f
            } else {
                p.blinkL = max(p.blinkL, tired)
                p.blinkR = p.blinkL
            }
        } else if (action == AgentAction.Scared) {
            p.eyeWidth = 19.0f
            p.eyeHeight = 31.0f
            p.scaleX = 0.86f
            p.scaleY = 0.92f
            p.x = 2.0f * sin(31.0f * t)
            p.yaw = 21.0f * sway
        } else if (action == AgentAction.Orbit || action == AgentAction.Celebrate || action == AgentAction.Approving) {
            val active = if (action == AgentAction.Orbit) 1.0f else hold(t, 0.06f, 3.15f, 0.62f)
            p.bands = if (action == AgentAction.Approving) 1 else 3
            p.trails = active
            p.bank = 18.0f + 43.0f * t
            p.orbit = 6.3f * t
            if (action == AgentAction.Celebrate) {
                p.roll += 720.0f * ease(t, 0.16f, 3.28f)
                p.smile = ease(t, 2.46f, 3.11f)
                p.yaw += 1080.0f * ease(t, 0.11f, 3.26f)
            } else if (action == AgentAction.Approving) {
                p.pitch += 24.0f * beat * active
                p.slant = 26.0f
                p.eyeHeight = 14.0f
            }
        } else if (action == AgentAction.Bouncing) {
            return gesture(cycle(t, 1.34f), AgentAction.Bounce)
        } else if (action == AgentAction.Humming) {
            p.y = 2.8f * beat
            p.roll = 17.0f * sway
            p.smile = -0.34f
            p.eyeHeight = 4.0f
            p.eyeWidth = 15.0f
        } else if (action == AgentAction.Notifying) {
            val call = hold(phase, 0.16f, 1.37f, 0.27f)
            p.yaw = 27.0f * call
            p.pitch = -24.0f * call
            p.eyeWidth += 7.0f * call
            p.eyeHeight += 7.0f * call
            p.scaleX += 0.08f * call
            p.scaleY += 0.08f * call
        } else if (action == AgentAction.Dragging) {
            p.x = 11.0f * sway * amplitude
            p.roll = -16.0f * cos(t * 2.25f)
            p.yaw = -21.0f * cos(t * 2.25f)
            p.scaleY = 1.08f
            p.scaleX = 0.93f
        } else if (action == AgentAction.Turntable) {
            p.yaw = t * 36.0f
            p.pitch = -9.0f
        } else if (action == AgentAction.Logo) {
            p = AgentFrame()
            p.yaw -= 46.0f * hold(phase, 1.43f, 2.91f, 0.44f)
            p.blinkR = hold(phase, 1.83f, 2.33f, 0.14f)
            p.roll += 23.0f * hold(phase, 1.49f, 3.09f, 0.42f)
        } else if (action == AgentAction.Showcase) {
            p.roll = -19.0f + 25.0f * sway
            p.yaw += 360.0f * ease(phase, 1.1f, 1.92f)
            p.smile = hold(phase, 2.13f, 3.81f, 0.28f)
            p.eyeHeight += 8.0f * hold(phase, 0.23f, 1.24f, 0.18f)
        } else if (action == AgentAction.Spin) {
            p.yaw = 720.0f * ease(t, 0f, 1.33f)
            p.pitch = 13.0f * sway
        } else if (action == AgentAction.LookLeft) {
            val look = ease(t, 0f, .5f)
            p.x = -5f * look
            p.yaw = -21f * look
            p.roll = 0f
        } else if (action == AgentAction.Blink) {
            p = AgentFrame()
            p.blinkL = blink(cycle(t, 2.1f), 0.23f)
            p.blinkR = p.blinkL
        }
        return p
    }

    // Rotate the sequence so each silhouette is visited exactly once and
    // the chosen appearance is always the final one.
    private val forms = intArrayOf(0, 5, 6, 3, 7, 1, 2, 4)
    private val beats = floatArrayOf(1.12f, 2.56f, 3.94f, 5.22f, 6.36f, 7.43f, 8.70f)

    data class Formation(val from: Int, val to: Int, val fraction: Float, val tint: Float)

    fun formation(t: Float, target: Int, reduced: Boolean = false): Formation {
        val end = forms.indexOf(target).coerceAtLeast(0)
        if (reduced || t >= 9.74f) return Formation(forms[end], forms[end], 1f, 1f)
        val i = beats.indexOfLast { t >= it }.coerceAtLeast(0)
        val start = beats[i]
        val amount = ease(t, start, start + (if (i == 6) 1.04f else .72f))
        return Formation(forms[(end + i + 1) % 8], forms[(end + i + 2) % 8], amount, ease(t, .2f, 9.74f))
    }

    // Condense into a seed, spring open, and exchange shapes in time with
    // the face. A last airborne turn seals the chosen form before it lands.
    private fun build(t: Float): AgentFrame {
        val p = AgentFrame()
        val open = ease(t, 0.25f, 0.96f)
        val pop = hold(t, 0.58f, 0.92f, 0.27f)
        val turn = ease(t, 2.42f, 3.39f) - ease(t, 6.18f, 7.10f)
        val launch = hold(t, 9.85f, 11.58f, 0.52f)
        val landing = hold(t, 11.88f, 12.12f, 0.22f)
        val settle = ease(t, 12.24f, 13.12f)
        val sway = sin(2.6f * t)
        val press = hold(t, 9.48f, 9.83f, 0.22f) + landing
        val tumble = ease(t, 9.91f, 11.74f)
        var change = 0.0f
        for (beat in beats) {
            change += hold(t, beat, beat + 0.34f, 0.28f)
        }
        p.collapse = 1.0f - open
        p.spark = 1.0f - ease(t, 0.04f, 0.73f)
        p.scaleX = 0.16f + 0.84f * open + 0.11f * press - 0.09f * pop + 0.07f * change
        p.scaleY = 0.16f + 0.84f * open - 0.15f * press + 0.17f * pop - 0.08f * change
        p.x = 3.7f * sway * change
        p.y = 2.8f * sin(t * 3.6f) - 9.0f * pop - 10.0f * launch + 5.5f * press
        p.yaw = 360.0f * turn + 720.0f * tumble + 22.0f * sway + 7.0f * settle
        p.pitch = 11.0f * change + 14.0f * press - 12.0f * launch - 4.0f * settle
        p.roll = 11.0f * sin(t * 3.1f) + 15.0f * sway * change + 360.0f * tumble
        p.blinkL = maxOf(blink(t, 1.22f), blink(t, 5.43f), blink(t, 8.93f), blink(t, 12.01f))
        p.blinkR = max(p.blinkL, hold(t, 7.86f, 8.15f, 0.12f))
        p.eyeHeight += 7.0f * change + 6.0f * launch
        p.eyeWidth += 2.7f * change
        p.smile = hold(t, 3.51f, 3.96f, 0.14f) + hold(t, 11.72f, 12.63f, 0.21f)
        p.bands = 3
        p.trails = hold(t, 9.85f, 11.57f, 0.48f)
        p.bank = 18.0f + 58.0f * t
        p.orbit = 5.9f * t
        return p
    }

    // React from the pose on screen, including a previous edit that hasn't
    // settled yet. A held gaze follows the controls while the user scrolls.
    private fun respond(t: Float, action: AgentAction, reaction: Int = 0): AgentFrame {
        var p = AgentFrame()
        val bob = sin(t * 2.9f)
        if (action == AgentAction.ShockedLookDown) {
            val look = ease(t, 0.05f, 0.51f)
            val pop = hold(t, 0.02f, 0.24f, 0.18f)
            p.pitch = -7.0f + 36.0f * look + 1.2f * bob
            p.yaw = 15.0f * (1.0f - look) + 3.0f * bob
            p.roll = -9.0f * (1.0f - look) + 2.0f * bob
            p.y = -9.0f * pop + 1.8f * bob
            p.scaleX = 1.0f - 0.08f * pop
            p.scaleY = 1.0f + 0.16f * pop
            p.eyeWidth = 12.0f + 4.0f * look
            p.eyeHeight = 22.0f + 9.0f * look
            p.blinkL = blink(cycle(t, 5.4f), 3.8f)
            p.blinkR = p.blinkL
        } else if (action == AgentAction.WatchControls) {
            p.yaw = 19.0f * bob
            p.pitch = 22.0f + 5.0f * sin(4.7f * t)
            p.roll = -7.0f * bob
            p.eyeHeight = 25.0f
            p.blinkL = blink(cycle(t, 3.4f), 1.85f)
            p.blinkR = p.blinkL
        } else {
            val typing = action == AgentAction.TypingLeft || action == AgentAction.TypingRight
            val direction = if (action == AgentAction.TypingLeft || action == AgentAction.TuneDown) -1.0f else 1.0f
            val reach = 1.0f - ease(t, 0.14f, 0.46f)
            val recoil = hold(t, 0.13f, 0.31f, 0.17f)
            val lift = reach - 0.42f * recoil
            // Keep consecutive stops in the same drag visibly distinct.
            val magnitude = if (typing) .38f else if (reaction % 2 == 0) 1f else .63f
            p.yaw = direction * (25.0f * magnitude * lift + 4.0f)
            p.roll = -direction * 19.0f * magnitude * lift
            p.pitch = if (typing) 17.0f + 9.0f * lift else 12.0f * recoil - 9.0f * lift
            p.y = if (typing) 3.5f * lift else -8.0f * lift
            p.x = direction * 7.0f * magnitude * lift
            p.scaleY = 1.0f + 0.125f * magnitude * lift
            p.scaleX = 1.0f - 0.09f * magnitude * lift
            p.eyeHeight += 6.0f * lift
            p.eyeWidth += 2.5f * reach
            p.smile = if (typing) 0.0f else hold(t, 0.12f, 0.30f, 0.11f)
        }
        return p
    }

    fun frame(time: Float, seed: Int, action: AgentAction, age: Float, compact: Boolean, reduced: Boolean = false, reaction: Int = 0): AgentFrame {
        val t = max(0.0f, age)
        if (action == AgentAction.Sleeping) return accent(if (reduced) 0f else t * .55f + seed % 101, action, compact)
        if (action == AgentAction.ShockedLookDown) return respond(if (reduced) 1f else t, action)
        if (!reduced && (action == AgentAction.WatchControls || action == AgentAction.TuneUp ||
                action == AgentAction.TuneDown || action == AgentAction.TypingLeft || action == AgentAction.TypingRight)) {
            return respond(t, action, reaction)
        }
        if (reduced) {
            if (action == AgentAction.Thinking || action == AgentAction.Blocked) { return symbol(1.0f, action == AgentAction.Thinking) }
            if (action == AgentAction.Waiting || action == AgentAction.Failed) { return gesture(1.0f, action) }
            return AgentFrame()
        }
        if (action == AgentAction.Intro) { return intro(t) }
        if (action == AgentAction.MorphPreview) { return intro(6.3f + min(2.95f, t)) }
        if (action == AgentAction.Alerting) { return symbol(t, false) }
        if (action == AgentAction.Radar || action == AgentAction.Progress || action == AgentAction.Spawning || action == AgentAction.Loading || action == AgentAction.Dictating || action == AgentAction.Sending || action == AgentAction.Receiving || action == AgentAction.Uploading || action == AgentAction.Writing || action == AgentAction.PoweringDown) {
            var p = AgentFrame()
            val hold = when (action) {
                AgentAction.Progress, AgentAction.Loading -> 1f - ease(t, 2.5f, 2.88f)
                AgentAction.Spawning -> 1f - ease(t, 2f, 2.38f)
                else -> 1f
            }
            p.signal = ease(t, 0.0f, 0.33f) * hold
            p.scaleX -= 0.82f * p.signal
            p.scaleY = p.scaleX
            p.blinkL = ease(t, 0.0f, 0.13f) * hold
            p.blinkR = p.blinkL
            return p
        }
        // These activities share the same family of depth turns.
        if (action == AgentAction.Coding || action == AgentAction.Running || action == AgentAction.Computing || action == AgentAction.Controlling) {
            return onTask(t, seed, AgentAction.Working)
        }
        if (action == AgentAction.Blocked || action == AgentAction.Thinking) { return symbol(t, action == AgentAction.Thinking) }
        if (action == AgentAction.Working || action == AgentAction.Reading || action == AgentAction.Searching || action == AgentAction.Streaming) {
            return onTask(t, seed, action)
        }
        val base = idle(max(0.0f, time), seed, compact)
        if (action == AgentAction.Idle) { return base }
        if (action == AgentAction.Building) {
            if (t >= 13.5f) return base
            return build(t).blend(base, ease(t, 12.65f, 13.5f))
        }
        if (action == AgentAction.Done) {
            if (t >= 6.2f) { return base }
            return finish(t, compact).blend(base, ease(t, 5.42f, 6.2f))
        }
        if (action == AgentAction.Refresh) {
            return onTask(t, seed, action).blend(base, ease(t, 1.56f, 1.94f))
        }
        when (action) {
            AgentAction.Nod -> return gesture(t, action).blend(base, ease(t, .50f, .85f))
            AgentAction.Bounce -> return gesture(t, action).blend(base, ease(t, .66f, .95f))
            AgentAction.Wink -> return gesture(t, action).blend(base, ease(t, .80f, 1.30f))
            AgentAction.Spin -> return accent(t, action, compact).blend(base, ease(t, 1.33f, 1.6f))
            AgentAction.Waking, AgentAction.Surprised -> return gesture(t, action).blend(base, ease(t, .76f, 1.23f))
            else -> Unit
        }
        if (action == AgentAction.Waiting) return gesture(t + (seed % 101) * .37f, action)
        if (action == AgentAction.Happy || action == AgentAction.Failed || action == AgentAction.Listening || action == AgentAction.Curious) {
            return gesture(t, action)
        }
        return accent(t, action, compact)
    }
}
