import SwiftUI
import WagerproofDesign

/// Shared by the setup flow and the existing settings form.
struct ToggleInput: View {
    @Binding var value: Bool
    let label: String
    var description: String? = nil
    var disabled: Bool = false
    @Environment(\.agentSetupControls) private var setup

    var body: some View {
        // Native Toggle Form row — card chrome removed, renders cleanly inside
        // a Form Section. Label + description on the left, system switch on right.
        Toggle(isOn: $value) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .font(setup ? Font.body.weight(.medium) : .system(size: 16, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
                if let description {
                    Text(description)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(setup ? Color.primary.opacity(0.72) : Color(hex: 0x10B981))
        .disabled(disabled)
        .sensoryFeedback(.selection, trigger: value)
    }
}
