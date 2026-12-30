import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

struct Step2IdentityView: View {
    @Bindable var store: AgentCreationStore

    var body: some View {
        Form {
            Section {
                AgentAppearancePreview(index: store.draft.spriteIndex ?? 0, color: store.draft.avatarColor)
                AgentAppearancePicker(index: Binding(get: { store.draft.spriteIndex ?? 0 },
                                                     set: { store.draft.spriteIndex = $0 }),
                                      color: $store.draft.avatarColor)
            }
            // Agent name field — char count + duplicate warning in footer.
            Section {
                TextField("e.g., Sharp Shooter, The Oracle", text: $store.draft.name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled(true)
                    .font(.system(size: 16, weight: .medium))
                AgentNameSuggestions(creation: store)
            } header: {
                Text("Agent Name")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Spacer()
                        Text("\(store.draft.name.count)/50")
                            .font(.system(size: 12))
                            .foregroundStyle(nameOverLimit ? Color(hex: 0xEF4444) : Color.secondary)
                    }
                    if nameIsDuplicate {
                        Text("You already have an agent with this name")
                            .font(.system(size: 13))
                            .foregroundStyle(Color(hex: 0xEF4444))
                    }
                    if store.draft.name.isEmpty {
                        Text("Give your agent a unique name (required)")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.secondary)
                    }
                }
            }

        }
        .modifier(AgentNamePreparation(creation: store, enabled: true))
        .onAppear {
            if store.draft.spriteIndex == nil { store.draft.spriteIndex = 0 }
        }
    }

    private var nameOverLimit: Bool {
        store.draft.name.count > 50
    }

    private var nameIsDuplicate: Bool {
        let trimmed = store.draft.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }
        return store.existingAgentNames.contains(where: { $0.lowercased() == trimmed })
    }
}
