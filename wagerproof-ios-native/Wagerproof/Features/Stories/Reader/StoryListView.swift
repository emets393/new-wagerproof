import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// Every story sent so far, newest first. A notification is easy to swipe
/// away; this is the way back to the story behind it.
/// See `.claude/docs/36_edge_stories.md`.
struct StoryListView: View {
    let onOpen: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var stories: [StoryListItem]?
    @State private var failed = false
    private let isPreview: Bool

    init(onOpen: @escaping (UUID) -> Void) {
        self.onOpen = onOpen
        isPreview = false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    if let stories {
                        if stories.isEmpty { empty } else {
                            ForEach(stories) { story in
                                Button { onOpen(story.id) } label: { row(story) }
                                    .buttonStyle(.plain)
                            }
                        }
                    } else if failed {
                        message("Could not load stories", "Check your connection and pull down to try again.")
                    } else {
                        ProgressView().padding(.top, 80)
                    }
                }
                .padding(16)
            }
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle("Stories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.tint(Color.appPrimary)
                }
            }
            .refreshable { await load() }
            .task { if !isPreview { await load() } }
        }
    }

    private func row(_ story: StoryListItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: Self.icon(story.situation))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.appPrimary)
                Text(StorySituation.label(story.situation ?? "").uppercased())
                    .font(.system(size: 11, weight: .bold)).tracking(0.8)
                    .foregroundStyle(Color.appPrimary)
                Spacer(minLength: 8)
                if let date = story.publishedAt {
                    Text(date, format: .relative(presentation: .named))
                        .font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                }
            }
            Text(story.title ?? "Story")
                .font(.system(size: 18, weight: .heavy))
                .foregroundStyle(Color.appTextPrimary)
                .multilineTextAlignment(.leading)
            if let teaser = story.teaser, !teaser.isEmpty {
                Text(teaser)
                    .font(.system(size: 14)).lineSpacing(2)
                    .foregroundStyle(Color.appTextSecondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            HStack(spacing: 8) {
                if story.dramaticIntro { tag("Big play", "bolt.fill") }
                if story.hasPicks { tag("Pick inside", "checkmark.seal.fill") }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(Color.appTextMuted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.appBorder))
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }

    private func tag(_ text: String, _ icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold))
            Text(text).font(.system(size: 12, weight: .bold))
        }
        .foregroundStyle(Color.appTextPrimary)
        .padding(.horizontal, 10).frame(height: 26)
        .background(Color.appSurfaceMuted, in: Capsule())
    }

    private var empty: some View {
        message("No stories yet", "When we spot something worth your attention, it shows up here.")
    }

    private func message(_ title: String, _ body: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "bolt.fill").font(.system(size: 30)).foregroundStyle(Color.appPrimary)
            Text(title).font(.system(size: 18, weight: .heavy)).foregroundStyle(Color.appTextPrimary)
            Text(body).font(.system(size: 14)).foregroundStyle(Color.appTextSecondary).multilineTextAlignment(.center)
        }
        .padding(.top, 80).padding(.horizontal, 24)
    }

    private func load() async {
        do {
            stories = try await StoryReaderService.list()
            failed = false
        } catch {
            // Keep what is already on screen; a failed refresh should not blank the list.
            if stories == nil { failed = true }
        }
    }

    static func icon(_ situation: String?) -> String {
        switch situation ?? "" {
        case "weather": return "wind"
        case "birthday": return "gift.fill"
        case "sharp_split", "book_gap": return "dollarsign.circle.fill"
        case "prop_streak", "prop_signal", "prop_context", "star_out": return "person.fill"
        case "ref_lean": return "flag.fill"
        case "team_streak", "team_spot", "owns_opponent": return "flame.fill"
        case "hot_signal": return "chart.line.uptrend.xyaxis"
        default: return "brain.head.profile"
        }
    }

    #if DEBUG
    init(preview stories: [StoryListItem], onOpen: @escaping (UUID) -> Void) {
        self.onOpen = onOpen
        isPreview = true
        _stories = State(initialValue: stories)
    }

    static var sample: [StoryListItem] {
        let now = Date()
        func at(_ hours: Double) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(-hours * 3600)) }
        let json = """
        [{"id":"7B0B7C1E-5C0B-4F5E-9B43-0D6E6E7B8A11","situation":"agent_consensus","title":"Every agent betting this spread is on the Bucks","teaser":"28 of our AI agents bet the Bucks-Thunder spread tonight. All 28 landed on the same side, and the model agrees.","published_at":"\(at(0.4))","dramatic_intro":true,"has_picks":true},
         {"id":"7B0B7C1E-5C0B-4F5E-9B43-0D6E6E7B8A12","situation":"weather","title":"22 mph winds are coming for Bills-Jets","teaser":"The forecast in Orchard Park turned overnight. Here is what wind like this has done to scoring.","published_at":"\(at(5))","dramatic_intro":false,"has_picks":true},
         {"id":"7B0B7C1E-5C0B-4F5E-9B43-0D6E6E7B8A13","situation":"birthday","title":"It's Anthony Edwards' birthday, and he plays tonight","teaser":"A look at how he has played on his birthday, and what the books are asking of him tonight.","published_at":"\(at(26))","dramatic_intro":false,"has_picks":false},
         {"id":"7B0B7C1E-5C0B-4F5E-9B43-0D6E6E7B8A14","situation":"sharp_split","title":"The big money is on Duke, and the public isn't","teaser":"Most of the bets are on one side. Most of the dollars are on the other.","published_at":"\(at(50))","dramatic_intro":false,"has_picks":true}]
        """
        return (try? JSONDecoder().decode([StoryListItem].self, from: Data(json.utf8))) ?? []
    }
    #endif
}
