import SwiftUI
import WagerproofModels
import WagerproofServices
import WagerproofStores
import WagerproofDesign

/// The one story on screen, if any. Whatever opens a story (a tapped
/// notification, the stories list) sets `current`; the tab shell presents it.
@Observable
@MainActor
final class StoryPresenter {
    static let shared = StoryPresenter()

    struct Presentation: Identifiable {
        let story: StoryPage
        let page: StoryWebScreen.Source
        let shareURL: URL
        /// Plays the intro and the first save by itself. Recording runs only.
        var autoplay = false
        var id: UUID { story.id }
    }

    var current: Presentation?

    /// Opens a published story by id: what a tapped notification will call.
    /// Does nothing when the story is gone or not published.
    func open(id: UUID) async {
        #if DEBUG
        if let preview = StoryWebSample.generated, id == preview.story.id {
            current = .init(story: preview.story,
                            page: .html(preview.html, baseURL: URL(string: "https://wagerproof.bet")),
                            shareURL: StoryLinks.page(id))
            print("StoryTest opened writer preview")
            return
        }
        if id.uuidString == StoryWebSample.testID, let sample = StoryWebSample.story("team") {
            current = .init(story: sample, page: .html(StoryWebSample.html, baseURL: URL(string: "https://wagerproof.bet")), shareURL: StoryLinks.page(id))
            print("StoryTest opened")
            return
        }
        #endif
        guard let story = try? await StoryReaderService.fetch(id: id) else { return }
        var request = URLRequest(url: StoryLinks.page(id))
        // The page is public; the token is what lets the site show a subscriber
        // a pick that everyone else sees locked.
        if let token = await StoryReaderService.accessToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        current = .init(story: story, page: .request(request), shareURL: StoryLinks.page(id))
    }
}

/// Where a story lives on the website (`netlify/functions/story-page.mts`).
enum StoryLinks {
    static func page(_ id: UUID) -> URL { URL(string: "https://\(host)/stories/\(id.uuidString.lowercased())")! }

    /// Debug builds can read story pages from another copy of the site, such as a
    /// Netlify deploy preview, when production has not published the story route yet:
    /// `defaults write com.wagerproof.mobile storyHost <host>` or launch with `-storyHost <host>`.
    private static var host: String {
        #if DEBUG
        if let override = UserDefaults.standard.string(forKey: "storyHost"), !override.isEmpty { return override }
        #endif
        return "wagerproof.bet"
    }
}

/// A story from start to finish: the big-play intro when the owner switched
/// it on, then the story page with its Save pick and Open game buttons.
/// See `.claude/docs/36_edge_stories.md`.
struct StoryFlowView: View {
    let presentation: StoryPresenter.Presentation
    /// The Watchlist is kept per account.
    let user: String
    let headshot: (StoryPick) -> URL?
    let onOpen: (StoryPick) -> Void
    let onUnlock: () -> Void
    let onClose: () -> Void

    @State private var introDone = false
    @State private var choosingGame = false
    private let watchlist = WatchlistStore.shared

    private var story: StoryPage { presentation.story }
    /// Bets only. A locked story arrives with none: the server withholds them.
    private var picks: [StoryPick] { story.picks.filter { $0.market != nil && $0.title?.isEmpty == false } }
    private var saveable: [WatchlistPick] { picks.compactMap(StoryPickActions.watchlistPick) }
    private var isSaved: Bool { watchlist.containsAll(saveable.map(\.id), for: user) }

    /// One entry per game the story is about, bet or not.
    private var games: [StoryPick] {
        var seen = Set<String>()
        return story.picks.filter { pick in
            guard let key = pick.gameKey, pick.gameId != nil else { return false }
            // Two props in one game are two different player pages.
            return seen.insert(pick.market == "prop" ? "\(key)|\(pick.player ?? "")" : key).inserted
        }
    }

    var body: some View {
        ZStack {
            reader
            if story.dramaticIntro && !introDone {
                intro.transition(.opacity).zIndex(1)
            }
        }
        .background(Color.black.ignoresSafeArea())
    }

    private var intro: some View {
        let lead = picks.first
        return StoryRevealView(
            title: story.introTitle ?? "Big Play",
            context: StoryPickActions.context(lead ?? story.picks.first),
            headline: story.title ?? "",
            pickTitle: lead?.title,
            art: StoryPickActions.art(lead, headshot: lead.flatMap(headshot)),
            moreNote: picks.count > 1 ? "+\(picks.count - 1) more \(picks.count == 2 ? "pick" : "picks") inside" : nil,
            autoplay: presentation.autoplay,
            onFinished: {
                withAnimation(.easeInOut(duration: 0.45)) { introDone = true }
                if presentation.autoplay {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if !isSaved { save() } }
                }
            }
        )
    }

    private var reader: some View {
        StoryWebScreen(
            source: presentation.page,
            shareURL: presentation.shareURL,
            pickTitle: saveable.isEmpty ? nil : (picks.count == 1 ? picks[0].title : picks.compactMap(\.title).joined(separator: " · ")),
            saveLabel: saveable.count > 1 ? "Save all \(saveable.count) picks" : "Save pick",
            isSaved: isSaved,
            onSavePick: save,
            openLabel: games.count > 1 ? "Open games" : games.first?.market == "prop" ? "Open player" : "Open game",
            onOpenGame: games.isEmpty ? nil : { games.count == 1 ? onOpen(games[0]) : (choosingGame = true) },
            onUnlock: story.picksLocked ? onUnlock : nil,
            onClose: onClose
        )
        .onAppear {
            AnalyticsService.shared.track("Story Opened", properties: ["story_id": story.id.uuidString.lowercased()])
            AnalyticsService.shared.reached("story")
        }
        .confirmationDialog("Which one?", isPresented: $choosingGame, titleVisibility: .visible) {
            ForEach(Array(games.enumerated()), id: \.offset) { _, game in
                Button(game.market == "prop" ? (game.player ?? game.matchup ?? "Player") : (game.matchup ?? "Game")) { onOpen(game) }
            }
        }
    }

    private func save() {
        guard !saveable.isEmpty else { return }
        watchlist.toggle(saveable, for: user, source: "story")
    }
}

/// Mounted once, on the tab shell. Presents the story over everything, and
/// owns the paywall a locked story's Unlock button leads to.
struct StoryCover: ViewModifier {
    let user: String
    let headshot: (StoryPick) -> URL?
    /// Called after the story has closed.
    let onOpen: (StoryPick) -> Void

    @State private var showPaywall = false

    func body(content: Content) -> some View {
        @Bindable var presenter = StoryPresenter.shared
        content
            .fullScreenCover(item: $presenter.current) { presentation in
                StoryFlowView(
                    presentation: presentation, user: user, headshot: headshot,
                    onOpen: { pick in
                        presenter.current = nil
                        onOpen(pick)
                    },
                    onUnlock: {
                        presenter.current = nil
                        // One cover at a time: the paywall waits for the story to leave.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { showPaywall = true }
                    },
                    onClose: { presenter.current = nil }
                )
            }
            .sheet(isPresented: $showPaywall) {
                RevenueCatPaywallView(placementId: RevenueCatService.Placement.tierUpgradePro)
            }
            #if DEBUG
            .onAppear {
                // `-storyFlowPreview` opens a sample story the way a tapped
                // notification will; `-storyRevealArt` picks which kind of bet.
                guard ProcessInfo.processInfo.arguments.contains("-storyFlowPreview"), presenter.current == nil,
                      let story = StoryWebSample.story(UserDefaults.standard.string(forKey: "storyRevealArt") ?? "team") else { return }
                presenter.current = .init(story: story,
                                          page: .html(StoryWebSample.html, baseURL: URL(string: "https://wagerproof.bet")),
                                          shareURL: URL(string: "https://wagerproof.bet/edge/bucks-agents")!, autoplay: true)
            }
            #endif
    }
}
