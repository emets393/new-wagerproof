// OnboardingResearchTimePage.swift
//
// Page 6: the self-reported daily sports-app-checking question that seeds the
// whole time-value arc (cost reveal → reclaim reveal → personalized pitch →
// paywall reprise). Seven daily buckets — checking scores/odds/lines is a
// daily habit (like screen time), so users think in hours-per-day, and
// "Honestly, no idea" avoids forcing fake precision (it resolves to a median
// basis).
//
// After a tap the page acknowledges the answer conversationally: the echoed
// answer sits dimmed with the branched reply beneath it, so the reveal two
// pages later reads as a response to THEIR number, not a canned stat.

import SwiftUI
import WagerproofDesign
import WagerproofStores

struct OnboardingResearchTimePage: View {
    @Environment(OnboardingStore.self) private var store

    private var selected: ResearchTimeBucket? {
        guard let raw = store.survey.researchTimeBucket else { return nil }
        return ResearchTimeBucket(rawValue: raw)
    }

    var body: some View {
        OnboardingPageScaffold(
            title: "How much time do you spend checking sports apps each day?",
            subtitle: "Scores, odds, lines, and feeds. Your best guess is fine."
        ) {
            ResearchChoices(options: ResearchTimeBucket.allCases, selected: selected,
                            label: \.optionLabel) { bucket in
                store.setResearchTimeBucket(bucket.rawValue)
            }
            .sensoryFeedback(.selection, trigger: store.survey.researchTimeBucket)

            if let selected {
                ResearchReply(echo: selected.echoLine, reply: selected.replyLine)
                    .id(selected)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.appStandard, value: store.survey.researchTimeBucket)
    }
}

// MARK: - Page 7: weekly bet amount (money-in-play)

/// Fires right after the time question. Same conversational pattern — buckets
/// + a branched reply — but for weekly bet amount. The answer seeds the
/// "money in play" figures woven into the cost/reclaim/summary/paywall. It
/// SIZES RISK (turnover), never projects returns; "Prefer not to say" resolves
/// to a median basis so downstream math always has a number.
struct OnboardingStakesPage: View {
    @Environment(OnboardingStore.self) private var store

    private var selected: StakesBucket? {
        guard let raw = store.survey.weeklyStakesBucket else { return nil }
        return StakesBucket(rawValue: raw)
    }

    var body: some View {
        OnboardingPageScaffold(
            title: "How much do you bet in a typical week?",
            subtitle: "Your best guess is fine. Just sizing it up."
        ) {
            ResearchChoices(options: StakesBucket.allCases, selected: selected,
                            label: \.optionLabel) { bucket in
                store.setWeeklyStakesBucket(bucket.rawValue)
            }
            .sensoryFeedback(.selection, trigger: store.survey.weeklyStakesBucket)

            if let selected {
                ResearchReply(echo: selected.echoLine, reply: selected.replyLine)
                    .id(selected)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.appStandard, value: store.survey.weeklyStakesBucket)
    }
}

// The optional seventh answer spans the last row so it stays legible on narrow phones.
private struct ResearchChoices<Choice: Identifiable>: View {
    let options: [Choice]
    let selected: Choice?
    let label: KeyPath<Choice, String>
    let select: (Choice) -> Void

    var body: some View {
        VStack(spacing: 10) {
            ForEach(0..<((options.count + 1) / 2), id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(options.dropFirst(row * 2).prefix(2)) { choice in
                        OnboardingChip(label: choice[keyPath: label],
                                       isSelected: selected?.id == choice.id,
                                       accent: .white) {
                            select(choice)
                        }
                        .pageEntrance(index: 2 + row)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
    }
}

private struct ResearchReply: View {
    let echo: String
    let reply: String

    var body: some View {
        VStack(spacing: 6) {
            Text(echo)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.62))
            Text(reply)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
                .lineSpacing(3)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 28)
        .padding(.vertical, 8)
    }
}
