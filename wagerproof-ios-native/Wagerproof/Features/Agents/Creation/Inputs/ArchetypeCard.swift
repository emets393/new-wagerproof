import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// Tappable preset archetype tile shown in Screen 1's "Use a Preset" path.
/// Ports `components/agents/inputs/ArchetypeCard.tsx`.
struct ArchetypeCard: View {
    /// Compact presets omit sports on the shared onboarding and creation pages.
    enum Style { case standard, compact }

    let row: PresetArchetypeRow
    var style: Style = .standard
    var spriteIndex: Int = 0
    let selected: Bool
    let onSelect: () -> Void

    private var accentColor: Color {
        AgentColorPalette.primary(for: row.color)
    }

    private var isCompact: Bool { style == .compact }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 14) {
                    AgentMascot(index: spriteIndex, color: accentColor, size: 44, identity: row.id,
                                activity: selected ? .nod : .idle)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.name)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.appTextPrimary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(row.description)
                            .font(.subheadline)
                            .foregroundStyle(Color.appTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? accentColor : Color.appTextMuted)
                        .accessibilityHidden(true)
                }

                // Onboarding tiles drop the sport badges to stay slim; the
                // wizard keeps them so the preset's leagues read at a glance.
                if !isCompact, !row.recommendedSports.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(row.recommendedSports, id: \.self) { sport in
                            sportBadge(sport)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? accentColor.opacity(0.12) : Color.white.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(selected ? accentColor : .clear, lineWidth: 1.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .padding(.vertical, 4)
    }

    private func sportBadge(_ sport: AgentSport) -> some View {
        HStack(spacing: 4) {
            Image(systemName: sport.sfSymbol)
                .font(.system(size: 11))
            Text(sport.label)
                .font(.system(size: 11, weight: .bold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .foregroundStyle(Color.appTextSecondary)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.appBorder.opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.appBorder, lineWidth: 1)
        )
    }
}
