import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// Owner-only inbox of story triggers, best first. Reached from Developer
/// settings and only offered to accounts with the admin role — the tables are
/// RLS-gated too, so a non-admin who got here would just see nothing.
/// See `.claude/docs/36_edge_stories.md`.
struct StoryInboxView: View {
    private enum Filter: String, CaseIterable, Identifiable {
        case all = "All", major = "Major", agents = "Agents", players = "Players", recaps = "Recaps", sent = "Sent"
        var id: String { rawValue }
    }

    @State private var candidates: [StoryCandidate] = []
    @State private var subjects: [UUID: [StoryCandidateSubject]] = [:]
    @State private var filter: Filter = .all
    @State private var isLoading = true
    @State private var errorText: String?

    private var visible: [StoryCandidate] {
        candidates.filter { c in
            switch filter {
            case .all: return c.status != "dismissed" && c.status != "sent"
            case .major: return c.tier == .major && c.status != "dismissed" && c.status != "sent"
            case .agents: return StorySituation.family(c.situation) == .agents && c.status != "dismissed"
            case .players: return StorySituation.family(c.situation) == .player && c.status != "dismissed"
            // How yesterday's picks finished: the trigger behind a results story.
            case .recaps: return c.situation == "recap" && c.status != "dismissed"
            case .sent: return c.status == "sent"
            }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                filterBar
                if let errorText {
                    message("Could not load triggers", detail: errorText)
                } else if isLoading && candidates.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else if visible.isEmpty {
                    message("Nothing here yet", detail: "Triggers show up as the detectors find them through the day.")
                } else {
                    ForEach(visible) { candidate in
                        NavigationLink {
                            StoryTriggerDetailView(candidate: candidate) { await load() }
                        } label: {
                            StoryCandidateRow(candidate: candidate, subjects: subjects[candidate.id] ?? [])
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 32)
        }
        .background(Color.appSurface.ignoresSafeArea())
        .navigationTitle("Story triggers")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // A story with no trigger behind it: the owner's own idea.
                NavigationLink { StoryComposeView() } label: {
                    Label("Write a story", systemImage: "square.and.pencil")
                }
                .tint(Color.appPrimary)
            }
        }
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await load() }
        .task { await load() }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases) { f in
                    Button { filter = f } label: {
                        Text(f.rawValue)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.appTextPrimary)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(filter == f ? Color.appPrimary.opacity(0.14) : .clear, in: Capsule())
                            .overlay(Capsule().stroke(filter == f ? Color.appPrimary : Color.appBorderStrong))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func message(_ title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(Color.appTextPrimary)
            Text(detail).font(.system(size: 13)).foregroundStyle(Color.appTextSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    private func load() async {
        do {
            // Yesterday onward, so last night's sent stories stay visible in the morning.
            let from = StoryDay.eastern(offsetDays: -1)
            let rows = try await StoryAdminService.fetchCandidates(from: from)
            let subs = try await StoryAdminService.fetchSubjects(candidateIds: rows.map(\.id))
            candidates = rows
            subjects = Dictionary(grouping: subs, by: \.candidateId)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }
}

/// Slate days are Eastern calendar days, wherever the phone is.
enum StoryDay {
    static func eastern(offsetDays: Int = 0) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let day = cal.date(byAdding: .day, value: offsetDays, to: Date()) ?? Date()
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: day)
    }
}

enum StoryStyle {
    static func tierColor(_ tier: StoryCandidate.Tier) -> Color {
        switch tier {
        case .major: return .appPrimary
        case .strong: return .appAccentAmber
        case .standard: return .appTextSecondary
        }
    }

    static func familyColor(_ situation: String) -> Color {
        switch StorySituation.family(situation) {
        case .player: return .appPrimary
        case .game: return .appAccentBlue
        case .money: return .appAccentAmber
        case .agents: return situation == "agent_fade" ? .appAccentRed : .appAccentPurple
        }
    }
}

struct StoryTag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .heavy))
            .tracking(0.8)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(color))
    }
}

struct StoryScoreBadge: View {
    let score: Double
    let color: Color

    var body: some View {
        Text("\(Int(score.rounded()))")
            .font(.system(size: 18, weight: .heavy))
            .foregroundStyle(color)
            .frame(width: 44, height: 44)
            .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(color))
            .accessibilityLabel("Score \(Int(score.rounded()))")
    }
}

struct StoryReasonLine: View {
    let item: StoryConfluenceItem

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: item.agrees == false ? "xmark" : "checkmark")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(item.agrees == false ? Color.appAccentRed : Color.appPrimary)
                .padding(.top, 3)
            Text(item.text)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct StoryCandidateRow: View {
    let candidate: StoryCandidate
    let subjects: [StoryCandidateSubject]

    private var live: [StoryCandidateSubject] { subjects.filter { !$0.removed } }
    private var lead: StoryCandidateSubject? { live.first }

    private var title: String {
        guard let lead else { return StorySituation.label(candidate.situation) }
        let label = lead.subjectLabel ?? StorySituation.label(candidate.situation)
        return live.count > 1 ? "\(label) + \(live.count - 1) more" : label
    }

    private var subtitle: String {
        var parts: [String] = []
        if let game = lead?.gameLabel { parts.append(game) }
        parts.append(candidate.sports.map { $0.uppercased() }.joined(separator: ", "))
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        let tierColor = StoryStyle.tierColor(candidate.tier)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                StoryScoreBadge(score: candidate.priority, color: tierColor)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        StoryTag(text: candidate.tier.rawValue, color: tierColor)
                        StoryTag(text: StorySituation.label(candidate.situation), color: StoryStyle.familyColor(candidate.situation))
                        if candidate.status == "drafted" {
                            Text("Draft ready").font(.system(size: 11)).foregroundStyle(Color.appTextSecondary)
                        }
                    }
                    Text(title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.appTextPrimary)
                        .multilineTextAlignment(.leading)
                    Text(subtitle).font(.system(size: 12.5)).foregroundStyle(Color.appTextSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appTextMuted)
            }
            if let reasons = lead?.confluence, !reasons.isEmpty {
                Divider().overlay(Color.appBorder)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(reasons.prefix(3), id: \.self) { StoryReasonLine(item: $0) }
                }
            }
        }
        .padding(14)
        .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.appBorder))
    }
}
