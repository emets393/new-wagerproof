import SwiftUI
import WagerproofDesign
import WagerproofServices

struct AgentGenerationCard: View {
    let spriteIndex: Int
    var accent: Color
    /// Live run metadata while a generation is in flight (nil in the idle state).
    var state: TriggerV3RunStatus?
    var isGenerating: Bool
    var canGenerate: Bool
    var lockedLabel: String
    var conclusion: String? = nil
    var remaining: Int? = nil
    var includesWeekly = false
    var weekly = false
    var onGenerate: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var meta: TriggerV3RunMetadata? { state?.metadata }
    var body: some View {
        VStack(spacing: 13) {
            if isGenerating {
                progress
            } else {
                if let conclusion {
                    Text("No picks this run").font(.headline)
                    Text(conclusion)
                        .font(.subheadline)
                        .foregroundStyle(Color.appTextSecondary)
                        .multilineTextAlignment(.center)
                }
                SwipeToGeneratePill(title: canGenerate ? "Swipe to get picks" : lockedLabel,
                                    accent: accent, isEnabled: canGenerate, onCommit: onGenerate)
                if canGenerate, let remaining {
                    Text("\(remaining) \(remaining == 1 ? "run" : "runs") left today" +
                         (includesWeekly ? " · Includes a weekly parlay check" : ""))
                        .font(.subheadline)
                        .foregroundStyle(Color.appTextSecondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .padding(.top, 20)
        .padding(.bottom, 4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: isGenerating)
    }

    @ViewBuilder private var progress: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(stageTitle)
                .font(.headline)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.updatesFrequently)
            Spacer(minLength: 0)
            ElapsedTimerText(startedAt: state?.startedAt)
        }
        if let maximum = meta?.maxTurns, let turn = meta?.turn, maximum > 0 {
            ProgressView(value: Double(max(0, min(turn, maximum))), total: Double(maximum))
                .tint(accent)
                .accessibilityLabel("Research turns")
                .accessibilityValue("\(turn) of \(maximum)")
        } else {
            ProgressView().tint(accent).accessibilityLabel("Research in progress")
        }
        if let detail = activityDetail {
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(Color.appTextSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
        }
        if meta?.toolCalls != nil || meta?.picksAccepted != nil {
            HStack {
                if let calls = meta?.toolCalls {
                    Text("\(calls) \(calls == 1 ? "check" : "checks")")
                }
                Spacer(minLength: 8)
                if let count = meta?.picksAccepted {
                    Text("\(count) \(count == 1 ? "pick" : "picks") found")
                        .foregroundStyle(count > 0 ? Color.appWin : Color.appTextSecondary)
                }
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Color.appTextSecondary)
        }
    }

    /// The worker publishes phases and tool activity separately. Never imply a
    /// successful pick from a completed research step.
    private var stageTitle: String {
        if let state, state.isTerminal {
            return state.isSuccessful ? "Loading results" : "Research stopped"
        }
        if weekly { return "Checking weekly parlays" }
        switch meta?.phase {
        case "queued", "starting": return "Getting started"
        case "loading_slate": return "Finding today’s games"
        case "analyzing": return "Researching matchups"
        case "finalizing": return "Reviewing picks"
        case "submitting": return "Saving picks"
        case "done": return "Loading results"
        default: return "Researching today’s games"
        }
    }

    private var activityDetail: String? {
        guard state?.isTerminal != true else { return nil }
        let tool = [meta?.currentTool, meta?.currentToolDetail]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " · ")
        if !tool.isEmpty { return tool }
        guard let detail = meta?.phaseDetail, !detail.isEmpty, detail != stageTitle else { return nil }
        return detail
    }
}

// MARK: - 3×3 glyph matrix

/// A tiny 3×3 dot matrix that cycles through three "glyphing" animations —
/// a diagonal sweep, a horizontal sweep, and a spin around the ring. Each form
/// runs a full `cyclesPerForm` (4) sweeps before the next takes over, so the
/// animation TYPE never changes mid-cycle. Rendered in a `Canvas` so the dots
/// stay crisp. SLOW + accent while researching, FAST + orange while polling
/// (`cycleSeconds` + `accent`).
struct GlyphMatrix3x3: View {
    var accent: Color
    /// Duration of ONE sweep. The form only switches after `cyclesPerForm` of
    /// these, so each type always completes 4 full runs first.
    var cycleSeconds: Double = 1.0
    var dot: CGFloat = 4.5
    var gap: CGFloat = 5

    /// Cycles a single form runs before the next type takes over.
    private let cyclesPerForm = 4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var side: CGFloat { 3 * dot + 2 * gap }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let formDuration = cycleSeconds * Double(cyclesPerForm)
                let mode = Int((t / formDuration).truncatingRemainder(dividingBy: 3))
                // Repeats 0→1 every cycle, so a form sweeps `cyclesPerForm` times.
                let local = (t.truncatingRemainder(dividingBy: cycleSeconds)) / cycleSeconds
                let cell = size.width / 3
                for r in 0..<3 {
                    for c in 0..<3 {
                        let b = brightness(mode: mode, r: r, c: c, local: local)
                        let cx = (CGFloat(c) + 0.5) * cell
                        let cy = (CGFloat(r) + 0.5) * cell
                        let s = dot * (0.7 + 0.7 * b)
                        let rect = CGRect(x: cx - s / 2, y: cy - s / 2, width: s, height: s)
                        let path = Path(roundedRect: rect, cornerRadius: s * 0.3, style: .continuous)
                        ctx.fill(path, with: .color(accent.opacity(0.16 + 0.84 * b)))
                    }
                }
            }
            .frame(width: side, height: side)
        }
        .frame(width: side, height: side)
    }

    /// Per-dot brightness (0…1) for the current animation mode.
    private func brightness(mode: Int, r: Int, c: Int, local: Double) -> Double {
        switch mode {
        case 0:
            // Diagonal band travelling top-left → bottom-right (5 diagonals).
            let phase = Double(r + c) / 4.0
            return gauss(phase - local, 0.18)
        case 1:
            // Vertical band travelling left → right across the columns.
            let phase = Double(c) / 2.0
            return gauss(phase - local, 0.16)
        default:
            // Spin: a pointer rotates around the 8 outer dots; centre pulses.
            if r == 1 && c == 1 { return 0.35 + 0.35 * sin(local * 2 * .pi) }
            let angle = atan2(Double(r) - 1, Double(c) - 1)          // -π…π
            let pointer = local * 2 * .pi - .pi                       // -π…π
            var d = abs(angle - pointer)
            if d > .pi { d = 2 * .pi - d }                            // wrap
            return gauss(d / .pi, 0.16)
        }
    }

    private func gauss(_ x: Double, _ sigma: Double) -> Double {
        exp(-(x * x) / (2 * sigma * sigma))
    }
}

/// A resumed run keeps the worker's start time. Before the first update,
/// count from presentation of the live status.
private struct ElapsedTimerText: View {
    let startedAt: String?
    @State private var appeared = Date()

    private var origin: Date {
        guard let startedAt else { return appeared }
        return (try? Date(startedAt, strategy: .iso8601.time(includingFractionalSeconds: true)))
            ?? (try? Date(startedAt, strategy: .iso8601)) ?? appeared
    }

    var body: some View {
        let start = origin
        TimelineView(.periodic(from: appeared, by: 1)) { tick in
            let seconds = max(0, Int(tick.date.timeIntervalSince(start)))
            Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Color.appTextSecondary)
                .accessibilityLabel("Elapsed time")
                .accessibilityValue("\(seconds) seconds")
        }
    }
}

#if DEBUG
#Preview("Generation card") {
    struct Demo: View {
        @State private var generating = false
        var body: some View {
            ZStack {
                Color(hex: 0x0B1011).ignoresSafeArea()
                VStack(spacing: 16) {
                    AgentGenerationCard(
                        spriteIndex: 2,
                        accent: Color(hex: 0x6366F1),
                        state: nil,
                        isGenerating: generating,
                        canGenerate: true,
                        lockedLabel: "Daily limit reached",
                        onGenerate: { generating = true }
                    )
                    Button(generating ? "Reset" : "Start") { generating.toggle() }
                        .foregroundStyle(.white)
                }
                .padding(16)
            }
            .preferredColorScheme(.dark)
        }
    }
    return Demo()
}
#endif
