import SwiftUI
import WagerproofStores

struct OnboardingBettingPitfallsPage: View {
    @Environment(OnboardingStore.self) private var store
    private let columns = [GridItem(.adaptive(minimum: 134), spacing: 10)]
    // The labels also identify the answers persisted with the survey.
    private let pitfalls = [
        "Chasing Losses", "Tilt Betting", "Too Many Parlays",
        "No Bankroll Plan", "FOMO Bets", "Team Bias",
        "Ignoring Odds", "Overbetting", "Skipping Research",
        "Emotional Bets", "Chalk Only", "Missed Injuries"
    ]

    var body: some View {
        OnboardingPageScaffold(
            title: "What trips you up?",
            subtitle: "Choose any that sound familiar, or skip this question."
        ) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(pitfalls.enumerated()), id: \.element) { index, label in
                    OnboardingChip(label: label, isSelected: store.survey.bettingPitfalls.contains(label)) {
                        store.toggleBettingPitfall(label)
                    }
                    .pageEntrance(index: 2 + index / 2)
                }
            }
            .padding(.horizontal, 20)
            .sensoryFeedback(.selection, trigger: store.survey.bettingPitfalls)
        }
    }
}
