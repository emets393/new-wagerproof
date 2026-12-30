import SwiftUI
import WagerproofDesign
import WagerproofStores

struct OnboardingBettorTypePage: View {
    @Environment(OnboardingStore.self) private var store

    private struct Option {
        let id: OnboardingStore.BettorType
        let title: String
        let detail: String
        let icon: String
    }

    private let options: [Option] = [
        .init(id: .casual, title: "Casual",
              detail: "I bet for fun and like a quick read.",
              icon: "face.smiling"),
        .init(id: .serious, title: "Serious",
              detail: "I research lines and trends before I play",
              icon: "chart.line.uptrend.xyaxis"),
        .init(id: .professional, title: "Professional",
              detail: "I track units, ROI, and closing-line value",
              icon: "target")
    ]

    var body: some View {
        OnboardingPageScaffold(
            title: "What kind of bettor are you?",
            subtitle: "Choose the one that sounds most like you."
        ) {
            VStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    OnboardingOptionCard(
                        title: option.title,
                        detail: option.detail,
                        icon: option.icon,
                        isSelected: store.survey.bettorType == option.id,
                        accent: OnboardingTheme.accent(for: option.id)
                    ) {
                        store.setBettorType(option.id)
                    }
                    .pageEntrance(index: 2 + index)
                }
            }
            .padding(.horizontal, 24)
            .sensoryFeedback(.selection, trigger: store.survey.bettorType)
        }
    }
}
