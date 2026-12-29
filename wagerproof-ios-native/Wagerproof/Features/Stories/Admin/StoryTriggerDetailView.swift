import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// One trigger: why it fired, why it scored what it did, and which games or
/// players go in the story. The owner can leave subjects out or dismiss the
/// whole thing. See `.claude/docs/36_edge_stories.md`.
struct StoryTriggerDetailView: View {
    let candidate: StoryCandidate
    /// Refreshes the inbox after a change made here.
    let onChanged: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var subjects: [StoryCandidateSubject] = []
    @State private var isLoading = true
    @State private var errorText: String?

    private var lead: StoryCandidateSubject? { subjects.first { !$0.removed } ?? subjects.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let errorText {
                    Text(errorText).font(.system(size: 13)).foregroundStyle(Color.appAccentRed)
                }
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
                } else {
                    if let lead { scoreCard(lead) }
                    subjectsCard
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .background(Color.appSurface.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { actionBar }
        .task { await load() }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(StorySituation.label(candidate.situation))
                    .font(.system(size: 22, weight: .heavy))
                    .foregroundStyle(Color.appTextPrimary)
                Text("\(candidate.sports.map { $0.uppercased() }.joined(separator: ", ")) · \(candidate.subjectCount) in this story")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appTextSecondary)
            }
            Spacer()
            StoryScoreBadge(score: candidate.priority, color: StoryStyle.tierColor(candidate.tier))
        }
    }

    private func scoreCard(_ subject: StoryCandidateSubject) -> some View {
        card("WHY IT SCORED \(Int(subject.priority.rounded()))") {
            if subject.confluence.isEmpty {
                Text("Scored on the trigger alone. Nothing else on the slate agrees or disagrees.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.appTextSecondary)
            } else {
                ForEach(subject.confluence, id: \.self) { item in
                    HStack(alignment: .top, spacing: 10) {
                        StoryReasonLine(item: item)
                        Spacer(minLength: 0)
                        Text(item.points >= 0 ? "+\(Int(item.points))" : "\(Int(item.points))")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundStyle(item.points >= 0 ? Color.appPrimary : Color.appAccentRed)
                    }
                }
            }
            Text("These reasons go to the writer along with your notes.")
                .font(.system(size: 12))
                .foregroundStyle(Color.appTextSecondary)
        }
    }

    private var subjectsCard: some View {
        card("IN THIS STORY") {
            ForEach(subjects) { subject in
                Button {
                    Task { await toggle(subject) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: subject.removed ? "square" : "checkmark.square.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(subject.removed ? Color.appBorderStrong : Color.appPrimary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(subject.subjectLabel ?? "Untitled")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(subject.removed ? Color.appTextSecondary : Color.appTextPrimary)
                                .multilineTextAlignment(.leading)
                            Text(subjectDetail(subject))
                                .font(.system(size: 12))
                                .foregroundStyle(Color.appTextSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(subject.subjectLabel ?? "Subject"), \(subject.removed ? "left out" : "included")")
            }
        }
    }

    private func subjectDetail(_ subject: StoryCandidateSubject) -> String {
        var parts: [String] = []
        if let game = subject.gameLabel { parts.append(game) }
        if subject.removed { parts.append("left out") }
        // A subject the detectors stopped finding is usually a moved line or a scratch.
        if !subject.stillFiring { parts.append("no longer firing") }
        return parts.joined(separator: " · ")
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                Task { await dismissCandidate() }
            } label: {
                Text("Dismiss")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.appBorderStrong))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Color.appSurfaceElevated)
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(Color.appTextSecondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.appBorder))
    }

    private func load() async {
        do {
            subjects = try await StoryAdminService.fetchSubjectsWithFacts(candidateId: candidate.id)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    private func toggle(_ subject: StoryCandidateSubject) async {
        guard let index = subjects.firstIndex(where: { $0.id == subject.id }) else { return }
        let next = !subject.removed
        subjects[index].removed = next // flip first so the tap feels instant
        do {
            try await StoryAdminService.setRemoved(next, subjectId: subject.id)
            await onChanged()
        } catch {
            subjects[index].removed = !next
            errorText = error.localizedDescription
        }
    }

    private func dismissCandidate() async {
        do {
            try await StoryAdminService.setStatus("dismissed", candidateId: candidate.id)
            await onChanged()
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
