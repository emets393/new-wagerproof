import SwiftUI
import WagerproofDesign
import WagerproofModels

/// Creation confirmation in the step-by-step wizard. The agent's
/// reaction is decorative and never blocks opening the new profile.
struct AgentBornCelebrationView: View {
    let agent: Agent
    let onContinue: () -> Void

    @State private var celebrate = false
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            AgentSetupBackground(tint: AgentColorPalette.primary(for: agent.avatarColor))

            VStack(spacing: 24) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 20))
                        .foregroundStyle(Color(hex: 0x00E676))
                    Text("Agent Created")
                        .font(.system(size: 30, weight: .heavy))
                        .foregroundStyle(.white)
                }

                Text(agent.isActive
                     ? "Your strategy is live and ready for picks."
                     : "Your agent starts in manual mode until a live auto slot opens up.")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)

                agentCard
                    .padding(.horizontal, 24)

                Button(action: onContinue) {
                    Text("View Agent")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.white)
                        )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 24)
            }
            .frame(maxWidth: 420)
        }
        .onAppear {
            guard !appeared else { return }
            appeared = true
            celebrate = !reduceMotion
        }
    }

    private var agentCard: some View {
        let primary = AgentColorPalette.primary(for: agent.avatarColor)
        return HStack(spacing: 14) {
            AgentMascot(index: agent.spriteIndex, color: primary, size: 58, mode: .featured,
                        identity: agent.id, activity: celebrate ? .done : (agent.isActive ? .idle : .waiting))
                .modifier(AgentReaction(playing: $celebrate))

            VStack(alignment: .leading, spacing: 8) {
                Text(agent.name.isEmpty ? "Your Agent" : agent.name)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    ForEach(Array(agent.preferredSports.prefix(3)), id: \.self) { sport in
                        HStack(spacing: 4) {
                            Image(systemName: sport.sfSymbol)
                                .font(.system(size: 12))
                            Text(sport.rawValue.uppercased())
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(.white.opacity(0.08))
                        )
                    }
                }

                HStack(spacing: 6) {
                    Toggle("", isOn: .constant(agent.isActive))
                        .labelsHidden()
                        .tint(Color(hex: 0x10B981))
                        .disabled(true)
                        .scaleEffect(0.85)

                    Text(agent.isActive ? "AUTOPILOT ON" : "MANUAL MODE")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.4)
                        .foregroundStyle(agent.isActive ? Color(hex: 0x10B981) : Color(hex: 0xFBBF24))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(hex: 0x1A1A1A))
                VStack {
                    LinearGradient(
                        colors: [primary, primary.opacity(0.6)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 4)
                    Spacer()
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
    }
}
