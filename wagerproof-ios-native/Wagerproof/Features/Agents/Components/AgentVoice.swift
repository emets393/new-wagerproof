import SwiftUI
import WagerproofModels
import WagerproofStores
#if canImport(FoundationModels)
import FoundationModels
#endif

enum AgentVoice {
    /// Only the system's on-device model. Unsupported devices, disabled Apple
    /// Intelligence and model failures all keep the immediately usable UI.
    static func complete(_ prompt: String, tokenLimit: Int) async -> String {
        #if canImport(FoundationModels)
        #if DEBUG
        if ScreenshotHarness.isActive { return "" }
        #endif
        if #available(iOS 26.0, *), !Task.isCancelled {
            let model = SystemLanguageModel.default
            guard model.isAvailable, model.supportsLocale() else { return "" }
            let session = LanguageModelSession(model: model)
            let reply = try? await session.respond(to: prompt, options: GenerationOptions(maximumResponseTokens: tokenLimit))
            return reply?.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        #endif
        return ""
    }

    struct Cue: Hashable {
        let title: String
        let id: String
        let agentID: String
        let point: HomePick.TalkingPoint?
        var peer: HomePick.Peer? {
            if case let .peer(peer, _) = point { return peer }
            return nil
        }

        init(_ pick: HomePick, _ agent: HomePick.AgentRef) {
            title = pick.title
            id = pick.id
            agentID = agent.id
            point = pick.talkingPoints[agent.id]
        }
    }

    // The popover and the staggered feed share both completed and in-flight work.
    @MainActor private static var lines: [Cue: String] = [:]
    @MainActor private static var recent: [String] = []
    @MainActor private static var pending: [Cue: Task<String, Never>] = [:]

    @MainActor static func cached(_ cue: Cue) -> String? { lines[cue] }

    @MainActor static func pickLine(_ cue: Cue) async -> String {
        if let line = lines[cue] { return line }
        if let task = pending[cue] { return await task.value }
        let task = Task {
            let preferred = await writeLine(cue)
            var choices = [preferred]
            switch cue.point {
            case .insight(let insight): choices += insight.lines
            case .peer(_, let opposed): choices += peerLines(opposed)
            default: break
            }
            // Keep the model’s choice unless a recent bubble used the same
            // wording. If all versions appeared, reuse the least recent one.
            let result = choices.min {
                (recent.lastIndex(of: AgentInsight.cadence($0)) ?? -1)
                    < (recent.lastIndex(of: AgentInsight.cadence($1)) ?? -1)
            } ?? preferred
            if !result.isEmpty {
                recent = Array((recent + [AgentInsight.cadence(result)]).suffix(3))
            }
            if lines.count >= 128, let first = lines.keys.first { lines[first] = nil }
            lines[cue] = result
            return result
        }
        pending[cue] = task
        let line = await task.value
        pending[cue] = nil
        return line
    }

    static func celebration(_ wins: Int) -> String {
        "I’ve won \(wins) straight."
    }

    private static func peerLines(_ opposed: Bool) -> [String] {
        opposed ? ["took the other side."] : ["also picked this side."]
    }

    private static func writeLine(_ cue: Cue) async -> String {
        #if DEBUG
        if ScreenshotHarness.isActive, ProcessInfo.processInfo.arguments.contains("-showAgentReport") {
            try? await Task.sleep(for: .seconds(3))
        }
        #endif
        switch cue.point {
        case nil: return ""
        case .peer(_, let opposed):
            let variants = peerLines(opposed)
            return variants[Int(cue.id.hashValue.magnitude % UInt(variants.count))]
        case .streak(let wins): return celebration(wins)
        case .insight(let insight):
            let choice = await complete(insight.prompt, tokenLimit: 8)
            return insight.resolve(choice)
        }
    }

    /// Always lead with the actual update. On a tap, the model can choose
    /// between guidance for this state and a fact about this agent’s setup.
    /// No generated text can ever become a pick or a performance claim.
    struct Message: Hashable {
        let update: String
        let tip: String
        let profile: String
        let setup: String

        init(_ update: String, _ tip: String, agent: Agent) {
            self.update = update
            self.tip = tip
            if agent.personalityParams.parlaysOnly {
                setup = "My strategy allows parlays only."
            } else if agent.preferredSports.count == 1, let sport = agent.preferredSports.first {
                setup = "I review \(sport.label) only."
            } else if agent.personalityParams.skipWeakSlates {
                setup = "I can pass on weak slates."
            } else {
                setup = "Edit my sports in Settings."
            }
            let style = agent.archetype?.displayName ?? "Custom"
            profile = "\(style), risk \(agent.personalityParams.riskTolerance)/5, model trust \(agent.personalityParams.trustModel)/5"
        }

        func preferredFollowUp() async -> String {
            let answer = await AgentVoice.complete("""
                This sports assistant's profile is \(profile). It just said: \(update)
                Choose the more useful follow-up. Prefer guidance for problems and a relevant fact otherwise.
                A: \(tip)
                B: \(setup)
                Reply with only A or B.
                """, tokenLimit: 4)
            return answer == "B" ? setup : tip
        }
    }
}

/// A single glass surface keeps the tail and its highlight continuous.
struct SpeechShape: Shape {
    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: max(0, rect.width - 7), height: rect.height)
        let y = body.midY + min(6, body.height / 8)
        var tail = Path()
        tail.move(to: CGPoint(x: body.maxX - 6, y: y - 9))
        tail.addQuadCurve(to: CGPoint(x: rect.maxX, y: y + 4), control: CGPoint(x: body.maxX, y: y))
        tail.addQuadCurve(to: CGPoint(x: body.maxX - 6, y: y + 5), control: CGPoint(x: body.maxX, y: y + 5))
        tail.closeSubpath()
        return RoundedRectangle(cornerRadius: 17, style: .continuous).path(in: body).union(tail)
    }
}

struct AgentLineLabel: View {
    let text: String
    let peer: HomePick.Peer?

    var body: some View {
        HStack(spacing: 5) {
            if let peer {
                AgentPortrait(index: peer.spriteIndex.flatMap { (0...7).contains($0) ? $0 : nil } ?? AgentSpriteIndex.forSeed(peer.id),
                              color: AgentColorPalette.primary(for: peer.color), size: 19)
            }
            Text(text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([peer?.name, text].compactMap { $0 }.joined(separator: " "))
    }
}

struct AgentSpeechBubble: View {
    let text: String
    let accent: Color
    var compact = false
    var peer: HomePick.Peer?
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        AgentLineLabel(text: text, peer: peer)
            .font(compact ? .system(size: 13, weight: .medium) : .footnote.weight(.medium))
            .multilineTextAlignment(.leading)
            .lineLimit(compact ? 2 : 5).minimumScaleFactor(0.8)
            .padding(.horizontal, compact ? 10 : 12).padding(.vertical, compact ? 6 : 9).padding(.trailing, 7)
            .background {
                let shape = SpeechShape()
                if opaque {
                    shape.fill(Color(white: 0.14).mix(with: accent, by: 0.2))
                } else if #available(iOS 26.0, *) {
                    Color.clear.glassEffect(.regular.tint(accent.opacity(0.16)), in: shape)
                } else {
                    shape.fill(.regularMaterial).overlay(shape.fill(accent.opacity(0.14)))
                }
            }
    }
}

/// Pop toward the leading edge without displacing the agent or its statistics.
struct AgentProfileBubble: View {
    let message: AgentVoice.Message
    let accent: Color
    let taps: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var followUp: String?
    @State private var displayed: String?

    var body: some View {
        AgentSpeechBubble(text: displayed ?? message.update, accent: accent)
            .accessibilityIdentifier("agent.profile.message")
            .scaleEffect(visible || reduceMotion ? 1 : 0.45, anchor: .trailing)
            .opacity(visible ? 1 : 0)
            .task {
                guard followUp == nil else { return }
                let choice = await message.preferredFollowUp()
                if !Task.isCancelled { followUp = choice }
            }
            .task {
                if !reduceMotion { try? await Task.sleep(for: .milliseconds(360)) }
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.2)) { visible = true }
            }
            .onChange(of: taps) { _, _ in
                // Freeze each line until the next tap, even if the model is slow.
                let first = followUp ?? message.tip
                let next: String? = switch displayed {
                case nil: first
                case first: first == message.tip ? message.setup : message.tip
                default: nil
                }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                    visible = true
                    displayed = next
                }
            }
    }
}
