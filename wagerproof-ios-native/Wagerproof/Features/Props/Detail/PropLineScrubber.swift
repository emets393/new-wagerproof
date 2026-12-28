import SwiftUI
import WagerproofModels
import WagerproofDesign
import WagerproofStores

/// Native slider handles horizontal tracking inside the vertical market feed.
/// Keep the fine controls available for long yardage ranges and VoiceOver.
struct PropLineScrubber: View {
    let label: String
    let scale: PropLineScale
    @Binding var selection: Double?

    var body: some View {
        if scale.lines.count > 1, let base = scale.base,
           let index = scale.lines.firstIndex(of: selection ?? base) {
            HStack(spacing: 2) {
                step("minus", "Decrease", index - 1)
                Slider(value: Binding(get: { Double(index) }, set: { select(Int($0.rounded())) }),
                       in: 0...Double(scale.lines.count - 1), step: 1)
                    .tint(Color.appWin)
                    .accessibilityLabel("\(label) line")
                    .accessibilityValue(HomeFeedFormat.number(scale.lines[index]))
                step("plus", "Increase", index + 1)
                Button { selection = nil } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(Color.appWin)
                .disabled(selection == nil)
                .opacity(selection == nil ? 0.35 : 1)
                .accessibilityLabel("Reset \(label) to \(HomeFeedFormat.number(base))")
            }
            .font(.body.weight(.semibold)).buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: selection)
        }
    }

    private func step(_ symbol: String, _ action: String, _ index: Int) -> some View {
        Button { select(index) } label: {
            Image(systemName: symbol)
                .frame(width: 44, height: 44)
                .background(Color.primary.opacity(0.08), in: Circle().inset(by: 6))
                .contentShape(Rectangle())
        }
        .disabled(!scale.lines.indices.contains(index))
        .accessibilityLabel("\(action) \(label) line")
    }

    private func select(_ index: Int) {
        guard scale.lines.indices.contains(index) else { return }
        let value = scale.lines[index]
        selection = value == scale.base ? nil : value
    }
}
