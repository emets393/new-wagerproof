#if DEBUG
import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// DEBUG-only entry point used by parity-screenshot capture. When the app is
/// launched with `-uiScreenshotMode <slug>` the WagerproofApp scene swaps the
/// real `RootView` for this harness, which mounts the requested feature view
/// directly against an in-memory store stack — no Supabase round-trip required.
///
/// Why this exists: the harness can't sign in a real user to capture every
/// authed-only screen, and faking auth state from inside production code
/// would violate the "no `@State` fakes" rule. Containing the mock wiring
/// in a DEBUG-only file keeps prod code honest while still letting QA / batch
/// reviewers verify the screen visually.
///
/// Pair with `-tab <slug>` (one of `games | outliers | scoreboard |
/// settings`) to land on a specific tab inside `mainTabs`. The harness
/// applies this on first appear via the shared `RootRouter` deep-link buffer
/// so `MainTabView` can consume it through its existing onChange handler —
/// no parallel "harness-only" code path. `-tab props` additionally honors
/// `-propsSport <mlb|nfl|nba|ncaab>` to land on a specific sport segment
/// (see MainTabView.init).
struct ScreenshotHarnessView: View {
    @State private var achievementsStore = AchievementsStore()
    @State private var authStore = AuthStore()
    @State private var router = RootRouter()
    @State private var onboardingStore = OnboardingStore()
    @State private var themeStore = ThemeStore()
    // MainTabView (the `.mainTabs` target) reads these via @Environment; inject
    // them so the harness doesn't trip the missing-environment precondition.
    @State private var debugDataModeStore = DebugDataModeStore()
    @State private var learnStore = LearnWagerProofStore()
    // B08 subscription/settings stores — tab screens (Games/Props/etc.) read
    // these for the pushed Settings destination + pro gating, so `mainTabs`
    // crashes without them. Built once in init so ProAccessStore wraps the
    // SAME instances injected below (mirrors WagerproofApp.init).
    @State private var revenueCatStore: RevenueCatStore
    @State private var adminModeStore: AdminModeStore
    @State private var showTestDetail = true
    @State private var showRelease = ProcessInfo.processInfo.arguments.contains("-whatsNewPreview")
    @State private var settingsStore = SettingsStore()
    @State private var proAccessStore: ProAccessStore
    @State private var agentPickAuditStore = AgentPickAuditStore()
    @State private var followedAgentsStore = FollowedAgentsStore()

    init() {
        let rc = RevenueCatStore()
        let admin = AdminModeStore()
        rc.debugSet(status: .granted)
        if UserDefaults.standard.string(forKey: "propQA") == "locked" { rc.debugSetTier(.standard) }
        admin.debugSet(isAdmin: false)
        _revenueCatStore = State(initialValue: rc)
        _adminModeStore = State(initialValue: admin)
        _proAccessStore = State(initialValue: ProAccessStore(revenueCat: rc, adminMode: admin))
    }

    var body: some View {
        // Split into helper @ViewBuilder properties because SwiftUI's
        // ViewBuilder caps a single switch at ~10 cases before type
        // inference collapses (`TupleView<...>` generic-depth limit). Each
        // helper owns a contiguous slice of targets so the outer switch
        // stays under the cap. New harness clusters should add their own
        // helper rather than extending the outer body.
        // The outer switch is split across `primaryClusters` /
        // `secondaryClusters`: SwiftUI's ViewBuilder caps a single switch at
        // ~10 cases before generic-depth inference collapses, and the target
        // set has outgrown that. The first helper falls through (`default`) to
        // the second so each switch stays under the cap.
        Group {
            primaryClusters
        }
        .sheet(isPresented: $showRelease) {
            WhatsNewView { showRelease = false }
        }
        .overlay {
            // `-storyRevealPreview` plays the big-play intro by itself.
            if ProcessInfo.processInfo.arguments.contains("-storyRevealPreview") {
                // `-storyRevealArt team|player|over|under` picks the sample bet.
                let kind = UserDefaults.standard.string(forKey: "storyRevealArt") ?? "team"
                // `-storyRevealTitle "Huge Edge"` sets the owner's wording.
                let introTitle = UserDefaults.standard.string(forKey: "storyRevealTitle") ?? "Big Play"
                switch kind {
                case "player":
                    StoryRevealView(title: introTitle, context: "Bucks at Thunder · Tonight",
                                    headline: "He has cleared this number in 8 of his last 10",
                                    pickTitle: "Giannis Antetokounmpo Over 29.5 Points (-112)",
                                    art: .player(headshot: URL(string: "https://a.espncdn.com/i/headshots/nba/players/full/3032977.png"), over: true),
                                    autoplay: true, onFinished: {})
                case "over", "under":
                    StoryRevealView(title: introTitle, context: "Bucks at Thunder · Tonight",
                                    headline: kind == "over" ? "The model and three signals all point up" : "This referee crew keeps games low",
                                    pickTitle: kind == "over" ? "Over 229.5 (-113)" : "Under 226.5 (-109)",
                                    art: .total(over: kind == "over",
                                                awayLogo: URL(string: "https://a.espncdn.com/i/teamlogos/nba/500/mil.png"),
                                                homeLogo: URL(string: "https://a.espncdn.com/i/teamlogos/nba/500/okc.png")),
                                    autoplay: true, onFinished: {})
                default:
                    StoryRevealView(title: introTitle, context: "Bucks at Thunder · Tonight",
                                    headline: "All 28 agents agreed on the Bucks–Thunder spread",
                                    pickTitle: "Bucks Spread (+12.5)",
                                    art: .team(logo: URL(string: "https://a.espncdn.com/i/teamlogos/nba/500/mil.png")),
                                    autoplay: true, onFinished: {})
                }
            }
        }
        .overlay {
            // `-storyComposePreview` shows the owner's write-a-story screen, filled in.
            if ProcessInfo.processInfo.arguments.contains("-storyComposePreview") {
                NavigationStack { StoryComposeView(previewFilled: true) }
            }
        }
        .overlay {
            // `-storyListPreview` shows the Stories list with sample rows.
            if ProcessInfo.processInfo.arguments.contains("-storyListPreview") {
                StoryListView(preview: StoryListView.sample) { _ in }
            }
        }
        .overlay {
            // `-storySendPreview` shows the owner's review-and-send screen, filled in.
            if ProcessInfo.processInfo.arguments.contains("-storySendPreview"), let screen = StorySendView.sample {
                NavigationStack { screen }
            }
        }
        .overlay {
            if ProcessInfo.processInfo.arguments.contains("-writerArticlePreview"),
               let preview = StoryWebSample.generated {
                StoryWebScreen(
                    source: .html(preview.html, baseURL: URL(string: "https://wagerproof.bet")),
                    shareURL: StoryLinks.page(preview.story.id),
                    pickTitle: preview.story.picks.first?.title, isSaved: false,
                    onSavePick: {}, openLabel: "Open player", onOpenGame: {}, onClose: {}
                )
            }
            // `-storyWebPreview` shows a story as its web page inside the app.
            if ProcessInfo.processInfo.arguments.contains("-storyWebPreview") {
                StoryWebScreen(
                    source: .html(StoryWebSample.html, baseURL: URL(string: "https://wagerproof.bet")),
                    shareURL: URL(string: "https://wagerproof.bet/edge/bucks-agents")!,
                    pickTitle: "Bucks Spread (+12.5)", isSaved: false,
                    onSavePick: {}, onOpenGame: {}, onClose: {}
                )
            }
        }
        .overlay {
            // `-updatePromptPreview` puts the new-version card over any target.
            if ProcessInfo.processInfo.arguments.contains("-updatePromptPreview") {
                AppUpdatePromptView(update: AppUpdate(
                    version: "3.7.0", currentVersion: "3.6.1",
                    releaseNotes: "Edge alerts you can open like a present\nFaster game cards\nBug fixes",
                    storeURL: URL(string: "https://apps.apple.com")!
                )) {}
            }
        }
        .environment(authStore)
        .environment(achievementsStore)
        .environment(router)
        .environment(onboardingStore)
        .environment(themeStore)
        .environment(debugDataModeStore)
        .environment(learnStore)
        .environment(revenueCatStore)
        .environment(adminModeStore)
        .environment(settingsStore)
        .environment(proAccessStore)
        .environment(agentPickAuditStore)
        .environment(followedAgentsStore)
        .preferredColorScheme(themeStore.mode.colorScheme)
        .onAppear {
            // B08 — Settings / paywall / delete-account harness targets all
            // expect an authenticated session so `.authenticated`-gated rows
            // render. Stage AuthStore once on appear (no real Supabase call).
            // MLB Trends QA target: restore the REAL persisted session (not a
            // fixture) — filter chat sends the user's JWT to the NL edge fn,
            // so a staged phase would unlock the UI but fail server-side.
            switch ScreenshotHarness.target {
            case .mainTabs where ScreenshotHarness.liveAgentRoster:
                // The real account is required for owned and followed agents.
                // Never restore it in scripted offline or seeded captures.
                authStore.start()
            case .historicalAnalysisMLB, .historicalAnalysisNFL, .historicalAnalysisCFB:
                authStore.start()
            default:
                break
            }
            if ScreenshotHarness.isSettingsClusterTarget {
                authStore.debugSet(
                    phase: .authenticated(userId: SettingsFixtures.sampleUserId),
                    profile: Profile(
                        id: SettingsFixtures.sampleUserId,
                        email: SettingsFixtures.sampleEmail,
                        displayName: nil,
                        username: nil,
                        avatarUrl: nil,
                        isAdmin: false,
                        createdAt: nil
                    )
                )
                // The harness short-circuits `WagerproofApp.productionRoot`
                // (which normally calls `revenueCatStore.bootstrap()` inside
                // `.task`), so the RC SDK is unconfigured here. Paywall +
                // CustomerCenter views call `Purchases.shared.*` directly,
                // which fatalErrors when unconfigured. Bootstrap up-front so
                // those targets can render their loading/error states.
                RevenueCatService.shared.bootstrap()
            }
        }
    }

    // MARK: - Per-cluster ViewBuilders
    //
    // Each computed property handles one logical group of harness targets.
    // The outer switch dispatches by group; these inner switches re-read
    // `ScreenshotHarness.target` and ignore non-matching cases via the
    // `default: EmptyView()` fallthrough.

    // MARK: - Outer cluster dispatch (split to stay under the ViewBuilder cap)

    /// First half of the target clusters; anything not matched here falls
    /// through to `secondaryClusters`.
    @ViewBuilder
    private var primaryClusters: some View {
        switch ScreenshotHarness.target {
        case .mainTabs, .homeFeed, .propsLoaded, .nflPropsLoaded, .returningTracking, .login, .emailLogin, .signup, .forgotPassword:
            authAndShellTargets
        case .scoreboardEmpty, .scoreboardLoaded, .scoreboardError:
            scoreboardTargets
        case .featureRequestsEmpty, .featureRequestsLoaded, .featureRequestsError:
            featureRequestsTargets
        case .roastEmpty, .roastLoaded, .roastError:
            roastTargets
        case .outliersEmpty, .outliersLoaded, .outliersError:
            outliersTargets
        default:
            secondaryClusters
        }
    }

    /// Second half of the target clusters (onboarding → settings).
    @ViewBuilder
    private var secondaryClusters: some View {
        switch ScreenshotHarness.target {
        case .onboardingIntro, .onboardingSports, .onboardingAgentBorn, .onboardingPage:
            onboardingTargets
        case .learnEmpty, .learnLoaded, .learnError:
            learnTargets
        case .gamesEmpty, .gamesLoadedNFL, .gamesLoadedCFB, .gamesError,
             .nflGameSheet, .cfbGameSheet, .h2hModal, .lineMovementModal,
             .propDetail, .propDetailHighLine, .nflPropDetail:
            gamesTargets
        case .agentsLoaded, .topAgentPicks, .agentHeaderShowcase, .agentStats:
            agentsTargets
        case .mlbInsightWidgets, .mlbTrendsDetail, .searchInsights:
            toolTargets
        case .historicalAnalysisMLB:
            NavigationStack { HistoricalAnalysisView(sport: .mlb) }
                .environment(authStore)
                .environment(themeStore)
        case .historicalAnalysisNFL:
            NavigationStack { HistoricalAnalysisView(sport: .nfl) }
                .environment(authStore)
                .environment(themeStore)
        case .historicalAnalysisCFB:
            NavigationStack { HistoricalAnalysisView(sport: .cfb) }
                .environment(authStore)
                .environment(themeStore)
        case .settings, .settingsLoaded, .settingsError,
             .deleteAccount, .deleteAccountError,
             .discord, .iosWidget:
            settingsTargetsA
        case .secretSettings, .paywall, .customPaywall, .tieredPaywall, .paywallError, .customerCenter:
            settingsTargetsB
        default:
            EmptyView()
        }
    }

    /// Analytics tool + matchup-insight targets. `mlbInsightWidgets` mounts
    /// the MLB game sheet against fixture-fed trends/F5/props stores so all
    /// three insight widgets render deterministically; `searchInsights` mounts
    /// SearchView with the same fixture slates + a pre-seeded "Yankees" query
    /// so the matchup card's insight chips + a Players row render.
    @ViewBuilder
    private var toolTargets: some View {
        switch ScreenshotHarness.target {
        case .mlbInsightWidgets:
            makeInsightWidgets()
        case .mlbTrendsDetail:
            let trends = InsightWidgetFixtures.trends
            NavigationStack {
                BettingTrendsDetailSheet(
                    awayName: trends.awayTeam.teamName,
                    homeName: trends.homeTeam.teamName,
                    timeDisplay: MLBTrendsMatrixAdapter.timeDisplay(for: trends),
                    stripeColors: MLBTrendsMatrixAdapter.stripeColors(for: trends),
                    accent: MLBTrendsMatrixAdapter.accent,
                    sections: MLBTrendsMatrixAdapter.sections(for: trends),
                    guide: .mlb,
                    avatar: MLBTrendsMatrixAdapter.avatarProvider(for: trends)
                )
            }
        case .searchInsights:
            makeSearchInsights()
        default:
            EmptyView()
        }
    }

    /// MLB game sheet with every insight widget fed from fixtures.
    @MainActor
    private func makeInsightWidgets() -> some View {
        let rc = RevenueCatStore()
        rc.debugSet(status: .granted, subscriptionType: "monthly", isLoading: false)
        let admin = AdminModeStore()
        admin.debugSet(isAdmin: false)
        return NavigationStack {
            MLBGameBottomSheet(
                game: InsightWidgetFixtures.game,
                trendsStore: InsightWidgetFixtures.trendsStore(),
                f5Store: InsightWidgetFixtures.f5Store()
            )
        }
        .environment(InsightWidgetFixtures.propsStore())
        .environment(rc)
        .environment(admin)
        .environment(ProAccessStore(revenueCat: rc, adminMode: admin))
        .environment(AgentPickAuditStore())
        // Non-optional `@Environment` on the sheet — without it the target
        // traps at launch ("No Observable object of type ParlayGodStore").
        .environment(ParlayGodStore())
    }

    /// SearchView pre-seeded with "Yankees" (override via `-searchQuery <q>`,
    /// e.g. "judge" to capture the Players results) over the fixture slates.
    @MainActor
    private func makeSearchInsights() -> some View {
        let games = GamesStore()
        games.debugSet(mlb: [InsightWidgetFixtures.game], sport: .mlb, state: .loaded)
        let args = ProcessInfo.processInfo.arguments
        let query: String = {
            guard let idx = args.firstIndex(of: "-searchQuery"), idx + 1 < args.count else { return "Yankees" }
            return args[idx + 1]
        }()
        return SearchView(initialQuery: query)
            .environment(MainTabStore())
            .environment(games)
            .environment(InsightWidgetFixtures.propsStore())
            .environment(InsightWidgetFixtures.trendsStore())
            .environment(InsightWidgetFixtures.f5Store())
            .environment(MLBGameSheetStore())
            // OutliersTrendsStore drives the "Outliers" results section; it hydrates its
            // cross-sport index live on first query (no fixture seed available).
            .environment(OutliersTrendsStore())
    }

    @ViewBuilder
    private var authAndShellTargets: some View {
        switch ScreenshotHarness.target {
        case .returningTracking:
            RootView()
                .onAppear {
                    authStore.debugSet(
                        phase: .authenticated(userId: SettingsFixtures.sampleUserId),
                        profile: nil
                    )
                    router.resolve(authPhase: authStore.phase, onboardingComplete: true)
                }
        case .mainTabs, .homeFeed, .propsLoaded, .nflPropsLoaded:
            MainTabView(
                initialTab: ScreenshotHarness.initialTab,
                openSideMenu: ScreenshotHarness.openSideMenu
            )
        case .login:
            AuthRouter()
        case .emailLogin:
            NavigationStack { EmailLoginView() }
                .preferredColorScheme(.dark)
        case .signup:
            NavigationStack { SignupView() }
                .preferredColorScheme(.dark)
        case .forgotPassword:
            NavigationStack { ForgotPasswordView() }
                .preferredColorScheme(.dark)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var scoreboardTargets: some View {
        switch ScreenshotHarness.target {
        case .scoreboardEmpty:
            makeScoreboard(state: .loaded, games: [])
        case .scoreboardLoaded:
            makeScoreboard(state: .loaded, games: ScoreboardFixtures.sampleGames)
        case .scoreboardError:
            makeScoreboard(state: .failed("Network error: could not reach live_scores"), games: [])
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var featureRequestsTargets: some View {
        switch ScreenshotHarness.target {
        case .featureRequestsEmpty:
            makeFeatureRequests(state: .loaded, requests: [], votes: [])
        case .featureRequestsLoaded:
            makeFeatureRequests(
                state: .loaded,
                requests: FeatureRequestsFixtures.sampleRequests,
                votes: FeatureRequestsFixtures.sampleUserVotes
            )
        case .featureRequestsError:
            makeFeatureRequests(
                state: .failed("Couldn't reach feature_requests table"),
                requests: [],
                votes: []
            )
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var roastTargets: some View {
        switch ScreenshotHarness.target {
        case .roastEmpty:
            makeRoast(state: .idle, intensity: .medium, messages: [])
        case .roastLoaded:
            makeRoast(
                state: .idle,
                intensity: .savage,
                messages: RoastFixtures.sampleConversation
            )
        case .roastError:
            makeRoast(
                state: .idle,
                intensity: .medium,
                messages: [],
                error: "Network error: could not reach The Bookie"
            )
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var outliersTargets: some View {
        switch ScreenshotHarness.target {
        case .outliersEmpty:
            makeOutliers(state: .loaded, values: [], fades: [])
        case .outliersLoaded:
            makeOutliers(
                state: .loaded,
                values: OutliersFixtures.valueAlerts,
                fades: OutliersFixtures.fadeAlerts
            )
        case .outliersError:
            makeOutliers(
                state: .failed("Network error: outliers fetch failed"),
                values: [],
                fades: []
            )
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var onboardingTargets: some View {
        switch ScreenshotHarness.target {
        case .onboardingIntro:
            // v2 flow starts at Terms — the welcome interstitial is gone.
            makeOnboarding(step: .terms)
        case .onboardingSports:
            // .sportsSelection was removed (redundant with the agent
            // builder's own sports page) — this slug now captures the
            // remaining "sports" screen in the flow.
            makeOnboarding(step: .builderSports)
        case .onboardingAgentBorn:
            // v2 reveal — renders from the seeded draft (no genesis model).
            makeOnboarding(step: .reveal, agentDraft: OnboardingFixtures.born)
        case .onboardingPage:
            makeOnboarding(
                step: ScreenshotHarness.onboardingStepArg,
                agentDraft: OnboardingFixtures.born,
                survey: OnboardingFixtures.survey(bettor: ScreenshotHarness.onboardingBettorArg)
            )
        default:
            EmptyView()
        }
    }

    /// B21 — Learn WagerProof parity screenshots. The hub view is fed the
    /// shared `LearnWagerProofStore` so we can preview both the closed-sheet
    /// (empty) state and the open-sheet (loaded/error) state without spinning
    /// up a full tab shell.
    @ViewBuilder
    private var learnTargets: some View {
        switch ScreenshotHarness.target {
        case .learnEmpty:
            makeLearn(openedAt: nil)
        case .learnLoaded:
            makeLearn(openedAt: 0)
        case .learnError:
            // "Error" is a stylistic third state — last slide ("More Features"
            // has no value-prop card) so we capture that layout variant too.
            makeLearn(openedAt: LearnWagerProofStore.totalSlides - 1)
        default:
            EmptyView()
        }
    }

    /// Construct a `LearnWagerProofView` (the hub) plus an optional pre-opened
    /// bottom sheet, all wired to a single in-memory `LearnWagerProofStore`.
    @MainActor
    private func makeLearn(openedAt index: Int?) -> some View {
        let store = LearnWagerProofStore()
        if let index {
            store.currentSlide = index
            store.activeTopic = LearnWagerProofStore.Topic.allCases.first { $0.slideIndex == index }
        }
        return NavigationStack {
            LearnWagerProofView()
        }
        .environment(store)
        .sheet(item: Bindable(store).activeTopic) { _ in
            LearnWagerProofBottomSheet(store: store)
        }
    }

    /// Construct a `ScoreboardView` against an in-memory `LiveScoresStore`
    /// pre-loaded with the requested state. Polling stays disabled so the
    /// screenshot captures the exact state requested.
    @MainActor
    private func makeScoreboard(state: LiveScoresStore.LoadState, games: [LiveGame]) -> some View {
        let store = LiveScoresStore()
        store.debugSet(games: games, state: state)
        return ScoreboardView(store: store)
    }

    /// Construct a `FeatureRequestsView` against an in-memory
    /// `FeatureRequestsStore` pre-loaded with the requested state. No live
    /// Supabase round-trip — the harness needs deterministic visuals.
    @MainActor
    private func makeFeatureRequests(
        state: FeatureRequestsStore.LoadState,
        requests: [FeatureRequest],
        votes: [FeatureRequestVote]
    ) -> some View {
        let store = FeatureRequestsStore()
        store.debugSet(requests: requests, userVotes: votes, state: state)
        return FeatureRequestsView(store: store)
    }

    /// Construct a `RoastView` against an in-memory `RoastSessionStore`
    /// pre-loaded with the requested state. No live Gemini Live driver —
    /// the harness needs deterministic visuals. Production callers attach
    /// a real driver via `store.attach(driver:)`.
    @MainActor
    private func makeRoast(
        state: RoastSessionStore.SessionState,
        intensity: RoastSessionStore.Intensity,
        messages: [RoastSessionStore.Message],
        liveTranscript: String = "",
        aiTranscript: String = "",
        error: String? = nil,
        isConnected: Bool = true,
        isConnecting: Bool = false
    ) -> some View {
        let store = RoastSessionStore()
        store.debugSet(
            state: state,
            intensity: intensity,
            messages: messages,
            liveTranscript: liveTranscript,
            aiTranscript: aiTranscript,
            error: error,
            isConnected: isConnected,
            isConnecting: isConnecting
        )
        return RoastView(store: store)
    }

    /// Construct an `OutliersView` against an in-memory `OutliersStore`
    /// pre-loaded with the requested state. Refresh is gated on `.idle`
    /// inside the view, so seeding `.loaded` keeps the fixture stable.
    @MainActor
    private func makeOutliers(
        state: OutliersStore.LoadState,
        values: [OutlierValueAlert],
        fades: [OutlierFadeAlert]
    ) -> some View {
        let store = OutliersStore()
        store.debugSet(weekGames: [], valueAlerts: values, fadeAlerts: fades, state: state)
        // OutliersView reads ProAccessStore / MainTabStore / GamesStore + the
        // five per-sport sheet stores via @Environment. Inject them all (same
        // store set as makeGames) so the target renders instead of tripping the
        // missing-environment precondition.
        let rc = RevenueCatStore()
        rc.debugSet(status: .granted, subscriptionType: "monthly", isLoading: false)
        let admin = AdminModeStore()
        admin.debugSet(isAdmin: false)
        let trends = OutliersTrendsStore()
        let parlays = ParlayGodStore()
        if ScreenshotHarness.target == .outliersLoaded {
            func leg(_ team: String, _ code: String, _ matchup: String) -> ParlayLeg {
                ParlayLeg(kind: .team, sport: .nfl, category: .recentForm, gameKey: matchup,
                          matchupLabel: matchup, gameTimeEt: nil, subject: team, teamAbbr: code,
                          playerId: nil, betText: "\(code) ML", odds: -110, evidence: "Won 5 straight games",
                          streakN: 5, marketKey: "ml", backedTeamAbbr: code, totalsFamily: nil, totalsSide: nil)
            }
            parlays.debugSet(tickets: [ParlayTicket(id: "preview", sports: [.nfl], category: .recentForm,
                legs: [leg("Detroit Lions", "DET", "DET @ MIN"), leg("Buffalo Bills", "BUF", "KC @ BUF")],
                combinedOddsText: "+264")])
            let game = OutliersTrendsGame(id: "qa", season: 2026, week: 16, awayAb: "DET", homeAb: "MIN",
                awayTeam: "Detroit Lions", homeTeam: "Minnesota Vikings", fgSpreadClose: 3.5, fgTotalClose: 47.5,
                kickoff: "2026-12-28T21:25:00Z", slot: nil, assignedReferee: nil)
            let rows: [OutliersTrendsCardRow] = [
                .init(id: "1", text: "Won 5 of last 5 vs this opponent", coverageNote: nil, dominantPct: 1, sampleN: 5),
                .init(id: "2", text: "Won 8 of last 10 on the road", coverageNote: nil, dominantPct: 0.8, sampleN: 10),
                .init(id: "3", text: "Won 6 of last 8 as favorite", coverageNote: nil, dominantPct: 0.75, sampleN: 8),
                .init(id: "4", text: "Won 7 of last 10 in division", coverageNote: nil, dominantPct: 0.7, sampleN: 10)
            ]
            func card(_ title: String, _ key: String, _ label: String, _ line: String, player: Bool = false) -> OutliersTrendsCard {
                OutliersTrendsCard(id: key, gameId: game.id, matchupLabel: "DET @ MIN",
                    subjectKind: player ? .player : .team, subjectName: title, subjectDetail: player ? "DET · WR" : nil,
                    teamAbbr: "DET", playerId: nil, marketKey: key, betTypeLabel: label, trendValue: 1, trendSampleN: 5,
                    lineContext: nil, bettingLines: [.init(id: key, label: label, lineText: line, oddsText: "-110", teamAbbr: "DET")],
                    rows: rows)
            }
            let total = OutliersTrendsCard(id: "total", gameId: game.id, matchupLabel: "DET @ MIN",
                subjectKind: .team, subjectName: "Minnesota Vikings", subjectDetail: nil,
                teamAbbr: "MIN", playerId: nil, marketKey: "total", betTypeLabel: "Total", trendValue: 1, trendSampleN: 5,
                lineContext: nil, bettingLines: [
                    .init(id: "over", label: "Over", lineText: "Over 47.5", oddsText: "-110"),
                    .init(id: "under", label: "Under", lineText: "Under 47.5", oddsText: "-105")
                ], rows: rows)
            trends.debugSet(games: [game], cards: [
                card("Detroit Lions", "h1_spread", "1st Half Spread", "DET −3.5"),
                card("Detroit Lions", "moneyline", "Moneyline", "DET ML"),
                card("Amon-Ra St. Brown", "player_reception_yds", "Receiving Yards", "Over 72.5", player: true), total
            ])
        }
        return OutliersView()
            .environment(trends)
            .environment(parlays)
            .environment(ProAccessStore(revenueCat: rc, adminMode: admin))
            .environment(MainTabStore())
            // The hub's primitive rails read these from the env (hoisted to
            // MainTabView in the live app); seed them with the same NYY@BOS
            // fixture the insight-widget targets use so the rails populate.
            .environment(InsightWidgetFixtures.trendsStore())
            .environment(InsightWidgetFixtures.f5Store())
            .environment(InsightWidgetFixtures.propsStore())
            // OutliersView reads these for its pushed Settings destination.
            .environment(SettingsStore())
            .environment(rc)
            .environment(admin)
    }

    /// Construct an `OnboardingView` against an in-memory `OnboardingStore`
    /// pre-positioned at a specific step. AgentBorn / cinematic targets seed
    /// an `AgentDraft` so the reveal card has data to render.
    /// One store per PROCESS, not per body evaluation. Building + mutating a
    /// fresh store inside `body` re-invalidates the harness view, which then
    /// hands OnboardingView a brand-new environment store — resetting live
    /// flows (the generation→reveal handoff would advance a store that was
    /// immediately replaced by a fresh one still pinned at .generation).
    @MainActor private static var onboardingHarnessStore: OnboardingStore?

    @MainActor
    private func makeOnboarding(
        step: OnboardingStore.Step,
        agentDraft: OnboardingStore.AgentDraft? = nil,
        survey: OnboardingStore.SurveyAnswers? = nil
    ) -> some View {
        let store: OnboardingStore
        if let cached = Self.onboardingHarnessStore {
            store = cached
        } else {
            store = OnboardingStore()
            store.debugSet(step: step)
            if let agentDraft {
                store.debugSet(agentDraft: agentDraft)
            }
            if let survey {
                store.debugSet(survey: survey)
            }
            if step == .agentValueIntro {
                store.setAgentPitchSlide(UserDefaults.standard.integer(forKey: "onboardingSlide"))
            }
            Self.onboardingHarnessStore = store
        }
        return OnboardingView()
            .environment(store)
    }

    /// B04 — Games tab + per-sport game sheet parity targets.
    @ViewBuilder
    private var gamesTargets: some View {
        switch ScreenshotHarness.target {
        case .gamesEmpty:
            makeGames(nfl: [], cfb: [], sport: .nfl)
        case .gamesLoadedNFL:
            makeGames(nfl: GamesFixtures.sampleNFL, cfb: [], sport: .nfl)
        case .gamesLoadedCFB:
            makeGames(nfl: [], cfb: GamesFixtures.sampleCFB, sport: .cfb)
        case .gamesError:
            makeGames(nfl: [], cfb: [], sport: .nfl, state: .failed("Network error: could not reach v_input_values_with_epa"))
        case .nflGameSheet:
            if UserDefaults.standard.string(forKey: "matchupQA") == "parlay" {
                // Keep the matchup in sync with HomeFeedFixtures.matchupProps.
                let start = Date().addingTimeInterval(5 * 3600)
                NflGameSheetHarnessHost(game: NFLPrediction(
                    id: "nfl-fixture-1", awayTeam: "Dallas Cowboys", homeTeam: "Philadelphia Eagles",
                    homeMl: -180, awayMl: 150, homeSpread: -3.5, awaySpread: 3.5, overLine: 48.5,
                    gameDate: HomeFeedFormat.dateKey(start), gameTime: start.ISO8601Format(),
                    trainingKey: "nfl-fixture-1", uniqueId: "nfl-fixture-1", homeAwayMlProb: 0.65,
                    predTotal: 45, runId: "fixture", week: 16))
            } else if UserDefaults.standard.string(forKey: "matchupQA") == "sf" {
                // Exercise successful saves without depending on the reference game's date.
                let saveTest = UserDefaults.standard.bool(forKey: "matchupSaveQA")
                let kickoff = Date().addingTimeInterval(86400)
                NflGameSheetHarnessHost(game: NFLPrediction(
                    id: "sf-review", awayTeam: "San Francisco 49ers", homeTeam: "Kansas City Chiefs",
                    homeMl: 132, awayMl: -155, homeSpread: 2.5, awaySpread: -2.5, overLine: 47,
                    gameDate: saveTest ? HomeFeedFormat.dateKey(kickoff) : "2026-12-27",
                    gameTime: saveTest ? kickoff.ISO8601Format() : "2026-12-27T21:25:00Z", trainingKey: "sf-review",
                    uniqueId: "sf-review", homeAwayMlProb: 0.5925, predTotal: 41, runId: "fixture",
                    homeSpreadHandle: "43%", awaySpreadHandle: "57%", homeSpreadBets: "36%", awaySpreadBets: "64%",
                    week: 16, fgSpreadOpen: -3, fgSpreadClose: 2.5, fgTotalOpen: 48.5, fgTotalClose: 47,
                    ttHomeClose: 22.5, ttAwayClose: 24.5, h1SpreadClose: 1.5, h1TotalClose: 23.5,
                    h1MlHomeClose: 115, h1MlAwayClose: -135, fgPredMargin: 3.2, fgPredHomePts: 22.12,
                    fgPredAwayPts: 18.88, h1PredTotal: 20.22, h1PredMargin: 1.82, h1HomeWinProb: 0.5688,
                    wxTempF: 37, wxWindMph: 5, wxSummary: "Clear"))
            } else if UserDefaults.standard.bool(forKey: "nflProjectionQA") {
                // No pick rows. Exercises long names, a tied total, a small away
                // spread edge and first-half fallbacks on the Duo cover display.
                NflGameSheetHarnessHost(game: NFLPrediction(
                    id: "projection-qa", awayTeam: "Washington Commanders", homeTeam: "Tampa Bay Buccaneers",
                    homeMl: -110, awayMl: 100, homeSpread: -10.5, awaySpread: 10.5, overLine: 47,
                    gameDate: "2026-09-14", gameTime: "2026-09-14T20:20:00Z",
                    trainingKey: "projection-qa", uniqueId: "projection-qa", homeAwayMlProb: 0.53,
                    predTotal: 47, runId: "fixture", week: 2,
                    ttHomeClose: 28.5, ttAwayClose: 18.5, h1SpreadClose: -3.5, h1TotalClose: 23.5,
                    h1MlHomeClose: -125, h1MlAwayClose: 110, fgPredMargin: 10.3,
                    h1PredTotal: 23.4, h1PredMargin: 3.6, h1HomeWinProb: 0.55))
            } else if let game = GamesFixtures.sampleNFL.first {
                // NFLGameBottomSheet reads `ProAccessStore` (via
                // `ProContentSection`) and `AgentPickAuditStore` (via the
                // inline rationale widget). Inject both so the harness target
                // doesn't crash on `@Environment` lookups.
                NflGameSheetHarnessHost(game: game)
            } else {
                EmptyView()
            }
        case .cfbGameSheet:
            if let game = GamesFixtures.sampleCFB.first {
                CFBGameBottomSheet(game: game)
            } else {
                EmptyView()
            }
        case .propDetail:
            // Detail page from a fixture selection — wrapped in a
            // NavigationStack since it's normally a pushed destination.
            NavigationStack {
                switch UserDefaults.standard.string(forKey: "propQA") {
                case "locked", "postponed":
                    Text("Picks")
                        .navigationDestination(isPresented: $showTestDetail) {
                            if UserDefaults.standard.string(forKey: "propQA") == "locked" {
                                PlayerPropDetailView(selection: PropsFixtures.sampleSelection)
                            } else {
                                let game = MLBGame(id: "postponed", gamePk: 0, officialDate: "2026-12-27",
                                                   awayAbbr: "NYY", homeAbbr: "BOS", isPostponed: true)
                                MLBGameCarousel(games: [game], initialGame: game)
                                    .environment(PropsStore())
                                    .environment(ParlayGodStore())
                            }
                        }
                case "nba":
                    Self.nbaCards
                case "board":
                    Self.livePropSample
                default:
                    PlayerPropDetailView(selection: PropsFixtures.sampleSelection)
                }
            }
        case .propDetailHighLine:
            // Same fixture pinned to the 2.5 line — proves the chart
            // threshold, hit-rate, odds, and tiles all track the line.
            NavigationStack {
                PlayerPropDetailView(selection: PropsFixtures.sampleSelection, initialLine: 2.5)
            }
        case .nflPropDetail:
            NavigationStack {
                if let selection = Self.sampleNFLSelection() {
                    NFLPropDetailView(selection: selection)
                }
            }
        case .h2hModal:
            H2HModal(awayTeam: "Dallas Cowboys", homeTeam: "Philadelphia Eagles")
        case .lineMovementModal:
            LineMovementModal(title: "Line Movement") {
                if let game = GamesFixtures.sampleCFB.first {
                    CFBLineMovementSection(game: game)
                }
            }
        default:
            EmptyView()
        }
    }

    private static var livePropSample: NflPropLiveCardView {
        var view = NflPropLiveCardView(selection: NflBoardSelection(playerId: "qa", market: "player_pass_yds"), board: NflPropBoardStore())
        view.boardSample = NFLPropPlayerPage(playerId: "qa", season: 2026, week: 17, playerName: "Josh Allen",
            position: "QB", team: "BUF", opponent: "KC", kickoff: "2026-12-30T21:25:00Z",
            markets: [
                NFLPropPageMarket(key: "player_pass_yds", label: "Passing Yards", line: 245.5, overPrice: -110, underPrice: -105, status: "posted"),
                NFLPropPageMarket(key: "player_pass_tds", label: "Passing TDs", line: 1.5, overPrice: -122, underPrice: 102, status: "posted")
            ])
        return view
    }

    private static var nbaCards: NbaPropDetailPage {
        let points = nbaSample("player_points", "Points", 26.5, [22,31,19,28,33,30,28,31,22,29])
        var view = NbaPropDetailPage(row: points, store: NbaPropBoardStore())
        view.samples = [
            points,
            nbaSample("player_rebounds", "Rebounds", 6.5, [9,4,8,9,8,6,5,7,8,10]),
            nbaSample("player_assists", "Assists", 4.5, [3,6,3,2,7,4,5,7,2,3]),
            nbaSample("player_threes", "3-Pointers Made", 2.5, [3,4,2,0,3,4,2,1,4,3]),
            nbaSample("player_points_rebounds_assists", "Pts + Reb + Ast", 38.5, [34,41,30,39,48,40,38,45,32,42]),
            nbaSample("player_rebounds_assists", "Reb + Ast", 10.5, [12,10,11,11,15,10,10,14,10,13])
        ]
        return view
    }

    private static func nbaSample(_ market: String, _ label: String, _ line: Double, _ games: [Int]) -> NbaSlateProp {
        NbaSlateProp(
            gameDate: "2026-12-30", athleteId: "qa", playerName: "Jaylen Brown", position: "G", team: "BOS", opponent: "MIA", headshotURL: nil,
            market: market, marketLabel: label, line: line, lastGame: nil, l3Avg: nil, l5Avg: Double(games.suffix(5).reduce(0, +)) / 5, l10Avg: Double(games.reduce(0, +)) / 10,
            sznAvg: 25.8, priorSznAvg: nil, priorSznGp: nil, gpPrior: 20, minL5: nil, overRateL5: nil, overRateL10: nil, overRateSzn: 0.5,
            recentGames: games.enumerated().map {
                NbaRecentGame(date: "2026-12-\(10 + $0.offset)", opp: nil, value: Double($0.element), line: nil)
            }, baseline: nil, baselineGap: nil, rankPos: nil, flags: [], flagDetail: [:], reportStatus: nil,
            homeAbbr: "MIA", awayAbbr: "BOS", overPrice: -105, underPrice: -115)
    }

    /// First feed item from the same fixture board — drives `.nflPropDetail`.
    private static func sampleNFLSelection() -> NFLPlayerPropSelection? {
        NFLPropFeed.items(from: PropsFixtures.nflBoard).first?.selection
    }

    /// Preview the live roster or exercise the six avatar states offline.
    @ViewBuilder
    private var agentsTargets: some View {
        switch ScreenshotHarness.target {
        case .agentsLoaded:
            if UserDefaults.standard.bool(forKey: "agentMotionShowcase") {
                agentMotionShowcase
            } else {
                makeAgents()
            }
        case .topAgentPicks:
            makeTopAgentPicks()
        case .agentHeaderShowcase:
            AgentHeaderShowcase(agent: AgentsFixtures.sample[0].agent)
        case .agentStats:
            makeAgentStats()
        default:
            EmptyView()
        }
    }

    /// Launch with -uiScreenshotMode agentsLoaded -agentMotionShowcase YES.
    /// Page zero shows real transitions in and out of the six common states.
    private var agentMotionShowcase: some View { MotionPreview() }

    private struct MotionPreview: View {
        @State private var active = false
        private let page = UserDefaults.standard.integer(forKey: "agentMotionPage")
        private var columns: Int { page > 0 ? 3 : 2 }

        private struct Sample {
            let action: AgentAction
            let sprite: Int
            let color: Color
            var name: String { String(describing: action) }
            var title: String { name.prefix(1).uppercased() + name.dropFirst() }
            init(_ action: AgentAction, _ sprite: Int, _ hex: Int) {
                self.action = action
                self.sprite = sprite
                color = Color(hex: hex)
            }
        }

        private var samples: [Sample] {
            guard page > 0 else {
                return [Sample(.idle, 3, 0xFF7810), Sample(.working, 1, 0x437BFA),
                        Sample(.waiting, 5, 0x945CFF), Sample(.blocked, 0, 0xF34D60),
                        Sample(.thinking, 2, 0x18B9D2), Sample(.done, 4, 0x15BC79)]
            }
            let colors: [Int] = [0x15BC79, 0x437BFA, 0x18B9D2, 0xFF7810,
                                    0xF261A1, 0x945CFF, 0xF34D60, 0xEBAB18]
            let offset = (min(page, 6) - 1) * 12
            return AgentAction.allCases.dropFirst(offset).prefix(12).enumerated().map { i, action in
                Sample(action, i % 8, colors[i % 8])
            }
        }

        var body: some View {
            let items = samples
            return VStack(spacing: page == 0 ? 52 : 48) {
                ForEach(0..<((items.count + columns - 1) / columns), id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<columns, id: \.self) { column in
                            let i = row * columns + column
                            if i < items.count { cell(items[i]) }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.appSurface.ignoresSafeArea())
            .task {
                try? await Task.sleep(for: .milliseconds(page > 0 ? 600 : 1000))
                guard !Task.isCancelled else { return }
                active = true
                if page == 0 {
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { active = false }
                }
            }
        }

        private func cell(_ sample: Sample) -> some View {
            VStack(spacing: page == 0 ? 24 : 17) {
                AgentMascot(index: sample.sprite, color: sample.color, size: page == 0 ? 90 : 65,
                            mode: .featured, identity: page == 0 ? sample.title : sample.name,
                            activity: active ? sample.action : .idle)
                Text(sample.title).font(.system(size: page == 0 ? 17 : 14, weight: .medium))
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Agents "Platform Statistics" parity target. Seeds a `PlatformStatsStore`
    /// with a synthetic ~90-agent population (means/spreads mirroring the real
    /// MLB/NBA/NCAAB curves) so the histogram, fitted bell curve, per-sport small
    /// multiples, the NFL "Est." card, and the overlay all render offline.
    @MainActor
    private func makeAgentStats() -> some View {
        let store = PlatformStatsStore()
        store.debugSet(data: AgentStatsFixtures.sample, state: .loaded)
        return NavigationStack {
            AgentStatsView(store: store)
        }
    }

    /// Top Agent Picks feed parity target. Seeds a `TopAgentPicksFeedStore`
    /// with MLB fixture rows (full team names so `OutlierMatchupCardView`'s
    /// internal logo resolver fills the discs) and mounts the real feed — the
    /// square matchup cards are the subject of the concentric-corner +
    /// liquid-glass-merge refresh.
    @MainActor
    private func makeTopAgentPicks() -> some View {
        let store = TopAgentPicksFeedStore()
        store.debugSet(items: TopAgentPicksFixtures.sample, state: .loaded)
        return NavigationStack {
            TopAgentPicksFeed(
                store: store,
                showsFilters: true,
                onAgentTap: { _ in },
                onPickTap: { _ in }
            )
        }
        .environment(FavoriteAgentsStore())
    }

    /// Launch with -uiScreenshotMode agentsLoaded and optionally -agentsCount 0...8
    /// to inspect the empty state, smaller rosters and all three inner tabs.
    @MainActor
    private func makeAgents() -> some View {
        // Pre-bind to the same userId the view derives from AuthStore so
        // AgentsView's `.task` bind is a no-op (bind resets agents when the
        // userId changes), letting the debug roster survive + skip the fetch.
        let userId = SettingsFixtures.sampleUserId
        let store = AgentsStore()
        store.bind(userId: userId.uuidString.lowercased())
        let count = UserDefaults.standard.string(forKey: "agentsCount").flatMap(Int.init) ?? AgentsFixtures.sample.count
        store.debugSet(agents: Array(AgentsFixtures.sample.prefix(max(0, count))))
        let tabs = MainTabStore()
        tabs.selected = .agents
        let leaderboard = LeaderboardStore()
        leaderboard.debugSet(entries: AgentsFixtures.leaderboard)
        let topPicks = TopAgentPicksFeedStore()
        topPicks.bind(viewerUserId: userId.uuidString.lowercased())
        topPicks.debugSet(items: TopAgentPicksFixtures.rosterSample)
        let auth = AuthStore()
        auth.debugSet(phase: .authenticated(userId: userId))
        let rc = RevenueCatStore()
        rc.debugSet(status: .granted, subscriptionType: "monthly", isLoading: false)
        let admin = AdminModeStore()
        admin.debugSet(isAdmin: false)
        let rosterFeed = HomeFeedStore()
        if AgentProfilePreview.scene == "rosterPicks" {
            let detail = AgentDetailStore(agentId: "a1")
            AgentProfilePreview.populate(detail, publicProfile: false)
            rosterFeed.debugSet(agentPicks: detail.todaysPicks)
        }
        let scene = AgentProfilePreview.scene
        let follows = FollowedAgentsStore()
        if scene == "mixedPins" {
            follows.debugSet(follows: [
                .init(avatarId: "follow-1", name: "West Coast", avatarEmoji: "🏀",
                      avatarColor: "#6366f1", isFavorite: false, userId: "other",
                      preferredSports: [.nba], spriteIndex: 4),
                .init(avatarId: "follow-2", name: "Wild Card", avatarEmoji: "🏈",
                      avatarColor: "#f97316", isFavorite: false, userId: "other",
                      preferredSports: [.nfl], spriteIndex: 2)
            ])
        }
        let search = SearchStore()
        if scene == "search" {
            tabs.select(.search)
            search.browse(.agents)
            search.debugSetPublicAgents(AgentsFixtures.leaderboard)
        }
        return Group {
            switch scene {
            case "search": SearchView(store: search).environment(store)
            case "builder":
                AgentBuilderView(initialDraft: .copying(fromPublicAgent: AgentsFixtures.sample[0].agent),
                                 startAtStartingPoint: true)
            case "settings":
                NavigationStack { AgentSettingsView(agentId: "a1", initialAgent: AgentsFixtures.sample[0].agent) }
            case "public", "locked":
                NavigationStack { PublicAgentDetailView(agentId: "a1") }
            case "medalRecap":
                AgentResultsRecapSheet(recap: AgentProfilePreview.medalRecap,
                                       agents: ["a1": AgentsFixtures.sample[0].agent, "a2": AgentsFixtures.sample[1].agent],
                                       onOpenAgent: { _ in })
            case "owner", "medals", "empty", "working", "reveal", "paused", "new", "parlay", "limit", "reasons",
                 "swarm", "swarmPicks", "swarmPass", "swarmError", "swarmAutopilot", "swarmLimit", "swarmMulti", "swarmDown":
                NavigationStack { AgentDetailView(agentId: "a1") }
            default: AgentsView(store: store, leaderboard: leaderboard, topPicks: topPicks).environment(rosterFeed)
            }
        }
            .environment(follows)
            .environment(SettingsStore())
            .environment(auth)
            .environment(ProAccessStore(revenueCat: rc, adminMode: admin))
            .environment(tabs)
            .task {
                if ProcessInfo.processInfo.arguments.contains("-agentsThinking") {
                    AgentActivityStore.shared.setFollowing(true, agentId: "a1")
                    AgentActivityStore.shared.setFollowing(true, agentId: "a2")
                }
            }
    }

    /// B08 — first slice of settings/paywall cluster targets. Split across
    /// two helpers to stay under SwiftUI's ~10-case ViewBuilder cap.
    @ViewBuilder
    private var settingsTargetsA: some View {
        switch ScreenshotHarness.target {
        case .settings:
            makeSettings(status: .denied, notification: .undetermined)
        case .settingsLoaded:
            makeSettings(status: .granted, subscriptionType: "monthly", notification: .granted)
        case .settingsError:
            // "Error" approximation: entitlement resolution stuck in
            // `.unknown` so the hero card shows the "VERIFYING ACCESS" copy.
            makeSettings(status: .unknown, isLoading: true, notification: .undetermined)
        case .deleteAccount:
            makeSettingsModal { DeleteAccountView() }
        case .deleteAccountError:
            // Approximation: render the same view but with the destructive
            // alert pre-armed via wrapper state. The static screenshot
            // captures the resting state — true error parity requires the
            // failed RPC path which isn't wired yet (see ticket #054).
            makeSettingsModal { DeleteAccountView() }
        case .discord:
            makeSettingsModal { DiscordView() }
        case .iosWidget:
            makeSettingsModal { IosWidgetView() }
        default:
            EmptyView()
        }
    }

    /// B08 — second slice of settings/paywall cluster targets.
    @ViewBuilder
    private var settingsTargetsB: some View {
        switch ScreenshotHarness.target {
        case .secretSettings:
            makeSettingsModal { SecretSettingsView() }
        case .paywall:
            makeSettingsModal {
                RevenueCatPaywallView(placementId: RevenueCatService.Placement.genericFeature)
            }
        case .tieredPaywall:
            let minimum = PaywallTier.allCases.first { $0.slug == UserDefaults.standard.string(forKey: "tieredRequiredTier") } ?? .standard
            let selected = PaywallTier.allCases.first { $0.slug == UserDefaults.standard.string(forKey: "tieredPreviewTier") } ?? .pro
            TieredPaywallView(initialTier: selected.rawValue < minimum.rawValue ? minimum : selected, minimumTier: minimum, preview: true)
        case .customPaywall:
            if AgentProfilePreview.scene == "features" {
                // The production carousel can be reviewed without making a store purchase request.
                PaywallValueCarousel(accent: .appPrimary, agentName: OnboardingFixtures.born.name,
                                     spriteIndex: OnboardingFixtures.born.spriteIndex ?? 0,
                                     avatarColor: OnboardingFixtures.born.avatarColor, researchBucketRaw: nil,
                                     stakesBucketRaw: nil, compactHeight: false)
                    .frame(height: 610)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.appSurface.ignoresSafeArea())
                    .preferredColorScheme(.dark)
            } else { PostOnboardingPaywall(onUserDismissed: {}) }
        case .paywallError:
            // Pass -paywallTestResult error|none for deterministic failure UI;
            // without it this target exercises the actual placement lookup.
            makeSettingsModal {
                RevenueCatPaywallView(placementId: RevenueCatService.Placement.genericFeature)
            }
        case .customerCenter:
            makeSettingsModal { CustomerCenterView() }
        default:
            EmptyView()
        }
    }

    /// Build a `SettingsView` wired to the four B08 stores. The same
    /// `RevenueCatStore + AdminModeStore` instances are wrapped by the
    /// `ProAccessStore` facade so reads stay consistent — mirrors the
    /// production wiring in `WagerproofApp.init()`.
    @MainActor
    private func makeSettings(
        status: RevenueCatStore.EntitlementStatus,
        subscriptionType: String? = nil,
        isLoading: Bool = false,
        notification: SettingsStore.NotificationPermission = .undetermined,
        isAdmin: Bool = false
    ) -> some View {
        let rc = RevenueCatStore()
        rc.debugSet(status: status, subscriptionType: subscriptionType, isLoading: isLoading)
        let admin = AdminModeStore()
        admin.debugSet(isAdmin: isAdmin)
        let settings = SettingsStore()
        settings.debugSet(notificationPermission: notification)
        let proAccess = ProAccessStore(revenueCat: rc, adminMode: admin)
        // SettingsView no longer owns a NavigationStack (in the app it's pushed
        // onto the active tab's stack), so wrap it here to keep the nav title
        // bar in screenshot grids.
        return NavigationStack {
            SettingsView()
        }
        .environment(rc)
        .environment(admin)
        .environment(settings)
        .environment(proAccess)
    }

    /// Wrap a settings-cluster modal in the same four-store environment so
    /// it renders identically to the production presentation.
    @MainActor
    private func makeSettingsModal<Content: View>(
        proStatus: RevenueCatStore.EntitlementStatus = .granted,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let rc = RevenueCatStore()
        rc.debugSet(status: proStatus, subscriptionType: "monthly", isLoading: false)
        let admin = AdminModeStore()
        admin.debugSet(isAdmin: false)
        let settings = SettingsStore()
        settings.debugSet(notificationPermission: .granted)
        let proAccess = ProAccessStore(revenueCat: rc, adminMode: admin)
        return content()
            .environment(rc)
            .environment(admin)
            .environment(settings)
            .environment(proAccess)
    }

    /// Construct a `GamesView` against an in-memory `GamesStore` pre-loaded
    /// with sample fixtures. Mirrors the other `make*` helpers.
    @MainActor
    private func makeGames(
        nfl: [NFLPrediction],
        cfb: [CFBPrediction],
        sport: GamesStore.Sport = .nfl,
        state: GamesStore.LoadState = .loaded
    ) -> some View {
        let store = GamesStore()
        store.debugSet(nfl: nfl, cfb: cfb, sport: sport, state: state)
        let consensusStore = AgentConsensusStore()
        let consensusRows = sport == .nfl
            ? GamesFixtures.nflConsensus
            : GamesFixtures.cfbConsensus
        consensusStore.debugSet(sport: sport, rows: consensusRows)
        return GamesView()
            .environment(MainTabStore())
            .environment(store)
            .environment(consensusStore)
            .environment(NFLGameSheetStore())
            .environment(CFBGameSheetStore())
            .environment(NBAGameSheetStore())
            .environment(NCAABGameSheetStore())
            .environment(MLBGameSheetStore())
    }
}

/// Tiny helper that hosts the NFL game bottom sheet for the harness — gives
/// the `RevenueCatStore.debugSet` imperative call a real init context so we
/// don't trip Swift 6's stricter `@ViewBuilder` rejection of `Void` exprs.
private struct NflGameSheetHarnessHost: View {
    let game: NFLPrediction
    @State private var rc: RevenueCatStore
    @State private var admin = AdminModeStore()

    init(game: NFLPrediction) {
        self.game = game
        let store = RevenueCatStore()
        store.debugSet(status: .granted, subscriptionType: "monthly", isLoading: false)
        store.debugSetTier(.pro)
        let resolved = AdminModeStore()
        resolved.debugSet(isAdmin: false)
        _admin = State(initialValue: resolved)
        _rc = State(initialValue: store)
    }

    @ViewBuilder
    private var reviewMatchup: some View {
        let time = "2026-12-27T21:25:00Z"
        let date = "2026-12-27"
        switch UserDefaults.standard.string(forKey: "matchupQA") {
        case "nba":
            let nba = NBAGame(id: "1", gameId: 1, awayTeam: "Boston Celtics", homeTeam: "Miami Heat",
                awayAbbr: "BOS", homeAbbr: "MIA", homeMl: 155, awayMl: -185, homeSpread: 4.5, awaySpread: -4.5,
                overLine: 221.5, gameDate: date, gameTime: time, trainingKey: "1", uniqueId: "1",
                homeAdjOffense: nil, awayAdjOffense: nil, homeAdjDefense: nil, awayAdjDefense: nil, homeAdjPace: nil, awayAdjPace: nil,
                homeAtsPct: nil, awayAtsPct: 0.64, homeOverPct: nil, awayOverPct: nil,
                homeAwayMlProb: 0.34, homeAwaySpreadCoverProb: nil, ouResultProb: nil, runId: nil,
                homeScorePred: 106, awayScorePred: 113, modelFairHomeSpread: 7, modelFairTotal: 219)
            NBAGameCarousel(games: [nba], initialGame: nba).environment(GamesStore())
        case "ncaab":
            let college = NCAABGame(id: "2", gameId: 2, awayTeam: "Duke", homeTeam: "North Carolina",
                homeMl: 120, awayMl: -148, homeSpread: 2.5, awaySpread: -2.5, overLine: 149.5,
                gameDate: date, gameTime: time, trainingKey: "2", uniqueId: "2",
                homeAwayMlProb: 0.32, predHomeMargin: -6, predTotalPoints: 148, homeScorePred: 71,
                awayScorePred: 77, modelFairHomeSpread: 6, homeTeamAbbrev: "UNC", awayTeamAbbrev: "DUKE")
            NCAABGameCarousel(games: [college], initialGame: college)
        case "cfb":
            CFBGameCarousel(games: GamesFixtures.sampleCFB, initialGame: GamesFixtures.sampleCFB[0])
        default:
            NFLGameCarousel(games: [game] + GamesFixtures.sampleNFL.dropFirst(), initialGame: game)
        }
    }

    var body: some View {
        let key = GameConsensusKey.nfl(game)
        let colors = ["#35bd78", "#6366f1", "#f97316", "#ec4899", "#9a67de"]
        let agents = colors.enumerated().map { index, color in
            ConsensusAvatar(avatarId: String(index), name: "Test agent", spriteIndexOverride: index * 3, color: color)
        }
        let sample = game.trainingKey == "sf-review" ? GameAgentConsensus(gameId: key, gameDate: game.gameDate, agents: 48, side: "Kansas City Chiefs ML", sideAgents: 27, marketAgents: 27, marketLabel: "moneyline", agreement: 1, threshold: 12, flagged: true, avatars: agents) : GameAgentConsensus(gameId: key, gameDate: game.gameDate, agents: 26, side: game.trainingKey == "projection-qa" ? "Commanders +10.5" : "Eagles -3.5",
            sideAgents: 18, marketAgents: 24, marketLabel: "spread", agreement: 0.75, threshold: 12, flagged: true,
            runnerUpSide: game.trainingKey == "projection-qa" ? "Buccaneers -10.5" : "Cowboys +3.5", runnerUpAgents: 6, slateRank: 2, slateGames: 12, avatars: agents)
        NavigationStack {
            Color.clear.navigationDestination(isPresented: .constant(true)) { reviewMatchup }
        }
            .environment(HomeFeedFixtures.matchupProps())
            .environment(AgentConsensusStore().debugSet(sport: .nfl, rows: [key: sample]))
            .environment(rc)
            .environment(admin)
            .environment(ProAccessStore(revenueCat: rc, adminMode: admin))
            .environment(AgentPickAuditStore())
    }
}

/// DEBUG-only seed data for onboarding parity screenshots.
enum OnboardingFixtures {
    /// Agent draft used for the AgentBorn cinematic screenshot — populated
    /// so the reveal card renders with a name + emoji + sport badges instead
    /// of the empty-state defaults.
    static let born: OnboardingStore.AgentDraft = {
        var d = OnboardingStore.AgentDraft()
        d.name = "Line Hawk"
        d.spriteIndex = 7
        d.avatarEmoji = "🦅"
        d.avatarColor = "#3B82F6"
        d.preferredSports = [.nfl, .nba]
        d.archetype = "balanced"
        return d
    }()

    /// Survey answers for the `onboardingPage` QA target — populated enough
    /// that every page renders its answered state (sports chips selected,
    /// bettor type driving the theme, research-time arc fed, builder
    /// pre-seeding fed).
    static func survey(bettor: OnboardingStore.BettorType) -> OnboardingStore.SurveyAnswers {
        var s = OnboardingStore.SurveyAnswers()
        s.favoriteSports = ["NFL", "NBA"]
        s.bettorType = bettor
        s.mainGoal = "Find profitable edges faster"
        s.researchTimeBucket = "h2to3"
        s.weeklyStakesBucket = "h150to400"
        return s
    }
}

/// DEBUG-only seed agents for the Agents-hub parity screenshot. A spread of
/// sports / colors / records + one inactive (OFF) and one with picks already
/// generated today (PICKS READY → walks to a rest spot) so the office shows a
/// mix of walking/working/resting states.
@MainActor
enum AgentProfilePreview {
    static var enabled: Bool { UserDefaults.standard.string(forKey: "uiScreenshotMode") == "agentsLoaded" }
    static var scene: String { UserDefaults.standard.string(forKey: "agentDetailPreview") ?? "" }
    /// `-agentDetailPreview medalRecap`: medals with no settled ticket behind them.
    static var medalRecap: AgentResultsRecap {
        let day = AgentDay.slate.key(daysAgo: 1)
        func medal(_ agent: String, _ id: String, _ grade: Int = 1) -> AgentMedalUnlock {
            AgentMedalUnlock(agentID: agent, achievementID: id, grade: grade, earnedOn: day)
        }
        return AgentResultsRecap(medals: [
            medal("a1", "agent.standing.word-of-mouth"), medal("a1", "agent.standing.contender"),
            medal("a2", "agent.composure.patience"), medal("a2", "agent.specialist.gridiron", 2)
        ], since: Date())
    }
    static func populate(_ store: AgentDetailStore, publicProfile: Bool, generated: Bool = false) {
        let source = (AgentsFixtures.sample.first { $0.id == store.agentId } ?? AgentsFixtures.sample[0]).agent
        let owner = publicProfile ? "public-owner" : SettingsFixtures.sampleUserId.uuidString.lowercased()
        let now = Date()
        let formatter = ISO8601DateFormatter()
        func stamp(_ seconds: Double) -> String { formatter.string(from: now.addingTimeInterval(seconds)) }
        let isSwarm = scene.hasPrefix("swarm")
        let empty = isSwarm ? scene == "swarmPass" || !generated && scene != "swarmPicks"
            : !generated && ["empty", "working", "new"].contains(scene)
        let firstRun = scene == "new" && !generated
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(identifier: "America/New_York")
        day.dateFormat = "yyyy-MM-dd"
        let agent = Agent(id: store.agentId, userId: owner, name: source.name, avatarEmoji: source.avatarEmoji,
                          avatarColor: source.avatarColor, preferredSports: isSwarm && scene != "swarmMulti" ? [.nfl] : [.nfl, .nba, .mlb],
                          archetype: source.archetype, personalityParams: source.personalityParams,
                          isPublic: publicProfile, isActive: scene != "paused", createdAt: firstRun ? stamp(-30) : stamp(-50 * 86400),
                          updatedAt: stamp(-400), autoGenerate: scene != "new", lastGeneratedAt: empty ? nil : stamp(-600),
                          dailyGenerationCount: ["limit", "swarmLimit"].contains(scene) ? 3 : (empty ? 0 : 1),
                          lastGenerationDate: firstRun ? nil : day.string(from: now))
        func pick(_ i: Int, result: AgentPick.PickResultStatus = .pending) -> AgentPick {
            let games: [(AgentSport, String, String, String)] = isSwarm && result == .pending ? [
                (.nfl, "Houston Texans @ Kansas City Chiefs", "Chiefs -3.5", "-110"),
                (.nfl, "Buffalo Bills @ Miami Dolphins", "Under 47.5", "-105"),
                (.nfl, "Dallas Cowboys @ Philadelphia Eagles", "Eagles ML", "-135")
            ] : [
                (.nba, "Boston Celtics @ Miami Heat", "Celtics -3.5", "-110"),
                (.nfl, "Buffalo Bills @ Kansas City Chiefs", "Over 47.5", "-105"),
                (.mlb, "Los Angeles Dodgers @ San Diego Padres", "Dodgers ML", "+115")
            ]
            let game = games[i % games.count]
            let sample = isSwarm && result == .pending ? [
                ("The model favors Kansas City by 5.3. The market asks the Chiefs to cover 3.5 at home.",
                 ["Model spread edge: 1.8 points", "Fair spread: Chiefs −5.3"]),
                ("The model projects 44.1 points against a total of 47.5.",
                 ["Model total: 44.1 vs 47.5 market"]),
                ("The model gives Philadelphia a 62% chance of winning.", ["Model win probability: 62%"])
            ][i % games.count] : [
                ("Boston is favored by 5.3 in the model. The market asks the Celtics to cover just 3.5 in Miami.",
                 ["Model spread edge: 1.8 points", "Boston covered 7 of its last 10 games", "Fair spread: Boston −5.3"]),
                ("The model projects 50.2 points. Both teams have been playing faster over the last four weeks.",
                 ["Model total: 50.2 vs 47.5 market", "The over hit in 7 of 10 meetings", "Both teams rank top 10 in pace"]),
                ("The model gives the Dodgers a 54% chance of winning. Their starting pitcher has allowed three runs in his last two starts.",
                 ["Model win probability: 54%", "Starter allowed 3 runs in 2 starts", "Dodgers won 6 of 9 on the road"])
            ][i % games.count]
            let live = result == .pending
            let date = stamp(live ? -600 - Double(i) : Double(i - 42) * 86400)
            return AgentPick(id: "\(live ? "p" : "h")\(i)", avatarId: agent.id, gameId: "game\(i)", sport: game.0,
                             matchup: game.1, gameDate: day.string(from: live ? now : now.addingTimeInterval(Double(i - 42) * 86400)), betType: ["spread", "total", "moneyline"][i % 3],
                             pickSelection: game.2, odds: live ? game.3 : (i == 41 ? "+126" : "+118"), units: live && i == 0 ? 1.5 : 1,
                             confidence: 4, reasoningText: sample.0,
                             keyFactors: sample.1, result: result, actualResult: nil,
                             gradedAt: live ? nil : date, createdAt: date)
        }
        let history: [AgentPick] = scene == "new" ? [] : (scene == "reasons"
            ? PickReasonFixtures.picks(avatarId: agent.id, createdAt: stamp(-86400), graded: true) : []) + (0..<42).map { i in
            pick(i, result: [6, 29].contains(i) ? .push :
                [2, 3, 7, 10, 12, 13, 14, 18, 20, 23, 26, 27, 30, 32, 33, 36].contains(i) ? .lost : .won)
        }
        let today: [AgentPick] = empty ? [] : scene == "reasons"
            ? PickReasonFixtures.picks(avatarId: agent.id, createdAt: stamp(-600))
            // "swarmPicks" starts with one live pick, and its next review adds two.
            : (scene == "swarmPicks" && !generated ? [2] : isSwarm && scene != "swarmPicks" ? [0, 1] : [0, 1, 2]).map { pick($0) }
        let performance = history.isEmpty ? nil : AgentPerformance(avatarId: agent.id, totalPicks: 42, wins: 24,
            losses: 16, pushes: 2, winRate: 0.6, netUnits: 12.4, currentStreak: 5,
            bestStreak: 5, worstStreak: -3, lastCalculatedAt: stamp(-85000))
        var weekly: [AgentParlay] = []
        if ["parlay", "reasons"].contains(scene) || publicProfile {
            let legs = today.prefix(2).map { pick in
                AgentParlayLeg(id: pick.id, parlayId: "weekly", gameId: pick.gameId, sport: pick.sport,
                               matchup: pick.matchup, gameDate: pick.gameDate, betType: pick.betType,
                               pickSelection: pick.pickSelection, odds: pick.odds, legResult: .pending, createdAt: stamp(-500))
            }
            weekly = [AgentParlay(id: "weekly", avatarId: agent.id, sport: .multi, legsCount: legs.count,
                                  combinedOdds: "+273", units: 1, confidence: 3, reasoningText: "Two independent games.",
                                  keyFactors: ["The two games share no teams", "Model win probability for the Celtics: 61%"],
                                  result: .pending, targetDate: day.string(from: now), scope: .weekly, createdAt: stamp(-500), legs: legs)]
        }
        let snapshot = AgentDetailSnapshot(agent: agent, performance: performance, todaysPicks: today, weeklyParlays: weekly,
                                           todaysGenerationRun: generated && scene == "swarmPass"
                                               ? AgentGenerationRunSummary(id: "preview-pass", avatarId: agent.id, status: "succeeded", picksGenerated: 0) : nil,
                                           canViewAgentPicks: scene != "locked", isFollowing: false)
        // Multiple checks on the same day exercise grouping separately from grades.
        var runs: [AgentActivityRun] = []
        if !publicProfile && !firstRun {
            for i in 0..<9 {
                let start = i == 0 ? -640.0 : i == 1 || i == 3
                    ? -7200.0 - Double(i - 1) * 86400
                    : -40.0 - Double(i - 1) * 86400
                let running = i == 0 && scene == "working" && !generated
                let failed = i == 3
                runs.append(AgentActivityRun(
                    id: "preview-\(i)", startedAt: stamp(start), finishedAt: running ? nil : stamp(start + 40),
                    status: running ? "processing" : failed ? "failed_terminal" : "succeeded",
                    generationType: i == 0 ? "manual" : "auto", isWeekly: false,
                    picksGenerated: running || failed ? nil : i == 0 ? today.count : i == 1 ? 0 : 1,
                    note: i == 1 ? "The slate was too weak to pick from." : nil
                ))
            }
        }
        // The other scenes have no server, so they show what the history proves.
        if scene == "medals" {
            var awards = AgentMedalAward.earned(items: history.map(AgentBetItem.pick))
            for unlock in medalRecap.medals {
                awards.merge(AgentMedalAward.best([unlock])) { _, new in new }
            }
            AgentMedalStore.shared.debugSetPreview(agentID: agent.id, awards: awards)
        }
        store.debugSetPreview(snapshot: snapshot, history: history, working: scene == "working" && !generated,
                              activityRuns: runs)
    }

    // MARK: Agent Swarm
    //
    // -uiScreenshotMode agentsLoaded -offlineBackend -agentDetailPreview swarm
    //   swarm           ready, and the swipe ends with two picks
    //   swarmPicks      one live pick, "Check again" adds two more
    //   swarmPass       the swipe ends without a pick
    //   swarmError      the swipe ends in a failed run
    //   swarmAutopilot  opens inside a review the app open started
    //   swarmLimit      no runs left today
    //   swarmMulti      three leagues, one with a board that did not load
    //   swarmDown       no research could be loaded
    // -swarmPace 2 shortens each step to two seconds. The default is seven.

    static var startsReviewing: Bool { scene == "swarmAutopilot" }

    /// Plays the worker's phases in order, with the pauses a person would see.
    static func playReview(_ store: AgentDetailStore, automatic: Bool) async {
        let saved = UserDefaults.standard.double(forKey: "swarmPace")
        let pace = saved > 0 ? saved : 7
        let checks = [0, 1, 3, 6, 9]
        var steps: [(phase: String, checks: Int, seconds: Double)] = [("queued", 0, min(1.5, pace)), ("loading_slate", 0, pace)]
        steps += checks.map { ("analyzing", $0, $0 == 0 ? 0.4 : pace / Double(checks.count - 1)) }
        if scene != "swarmError" { steps += [("finalizing", 9, pace * 0.6), ("submitting", 9, pace * 0.4)] }
        AgentActivityStore.shared.setFollowing(true, agentId: store.agentId)
        defer { AgentActivityStore.shared.setFollowing(false, agentId: store.agentId) }
        for step in steps {
            store.debugSetRun(#"{"id":"fixture-run","status":"EXECUTING","metadata":{"phase":"\#(step.phase)","toolCalls":\#(step.checks)}}"#,
                              automatic: automatic)
            do { try await Task.sleep(for: .seconds(step.seconds)) } catch { break }
        }
        store.debugSetRun(nil, error: scene == "swarmError" ? "The connection to the review was lost." : nil)
        if scene != "swarmError" { populate(store, publicProfile: false, generated: true) }
    }

    /// NFL Week 16 as published on December 23, 2026. The rows go through the
    /// real aggregation, so the fixture also exercises its counting.
    static func populate(_ swarm: AgentSwarmStore) {
        let now = AgentSwarmFormat.instant("2026-12-23T22:30:00+00:00") ?? Date()
        let kickoffs = ["2026-12-25T01:15:00Z"] + Array(repeating: "2026-12-25T21:30:00Z", count: 3)
            + Array(repeating: "2026-12-27T18:00:00Z", count: 11) + ["2026-12-29T01:15:00Z"]
        func row(_ game: Int, _ market: String?, _ updated: String? = nil, _ edit: (inout AgentSwarmRow) -> Void = { _ in }) -> AgentSwarmRow {
            var row = AgentSwarmRow(game: "g\(game)", market: market, tier: nil, updated: updated)
            edit(&row)
            return row
        }
        let games = kickoffs.enumerated().map { index, kickoff in
            row(index, nil) { $0.start = kickoff; $0.season = 2026; $0.week = 16 }
        }
        let picks = (0..<16).flatMap { game in
            ["spread", "total"].map { market in
                row(game, market, "2026-12-23T22:12:08Z") {
                    $0.hasPlay = market == "spread" && game < 8
                    $0.displayOnly = false
                    $0.recommendation = $0.hasPlay == true ? "Solid Play" : "No Bet"
                }
            }
        }
        let markets = [("player_anytime_td", 438, 0), ("player_receptions", 156, 0), ("player_reception_yds", 153, 0), ("player_rush_yds", 79, 6),
                       ("player_rush_attempts", 42, 0), ("player_pass_yds", 32, 0), ("player_pass_attempts", 32, 0),
                       ("player_pass_completions", 32, 0), ("player_pass_tds", 32, 1)]
        let props = markets.flatMap { market, count, qualified in
            (0..<count).map { index in
                row(index % 16, market, "2026-12-23T22:13:12Z") {
                    $0.player = "p\(index)"
                    if index < qualified { $0.tier = "A-validated"; $0.rank = index + 1 }
                }
            }
        }
        let nfl = AgentSwarmSportReport.build(sport: .nfl, slate: .football(games, now: now), picks: .rows(picks), props: .rows(props), now: now)
        switch scene {
        case "swarmDown": swarm.debugSet(AgentSwarmReport(sports: [.unavailable(.nfl)]))
        case let scene where scene == "swarmMulti" || !scene.hasPrefix("swarm"):
            let tips = (0..<9).map { game in row(game, nil) { $0.start = "2026-12-24T00:10:00Z" } }
            let flags = (0..<3).map { game in
                row(game, game == 2 ? "total" : "spread", "2026-12-23T21:35:17Z") { $0.tier = game < 2 ? "active" : "tracking" }
            }
            let nba = AgentSwarmSportReport.build(sport: .nba, slate: .today(tips, now: now), picks: .rows(flags), props: scene == "swarmMulti" ? .failed : .rows([]), now: now)
            let mlb = AgentSwarmSportReport.build(sport: .mlb, slate: .today([], now: now), picks: .rows([]), props: .rows([]), now: now)
            swarm.debugSet(AgentSwarmReport(sports: [nfl, nba, mlb]))
        default: swarm.debugSet(AgentSwarmReport(sports: [nfl]))
        }
    }
}

/// Tickets with saved traces for `-agentDetailPreview reasons`: a real response
/// whose model opposes the pick, metrics the app has no name for, and a pick
/// saved with prose only.
@MainActor
enum PickReasonFixtures {
    static func picks(avatarId: String, createdAt: String, graded: Bool = false) -> [AgentPick] {
        func make(_ id: String, _ sport: AgentSport, _ matchup: String, _ type: String, _ selection: String, _ odds: String,
                  units: Double, confidence: Int, reasoning: String, factors: [String]?, response: String? = nil) -> AgentPick {
            let payload = response.flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
            let audit: JSONValue? = payload.map { .object(["model_response_payload": $0]) }
            return AgentPick(id: (graded ? "graded-" : "") + id, avatarId: avatarId, gameId: id, sport: sport, matchup: matchup, gameDate: "2026-12-26",
                             betType: type, pickSelection: selection, odds: odds, units: units, confidence: confidence,
                             reasoningText: reasoning, keyFactors: factors, result: graded ? .won : .pending, actualResult: nil,
                             gradedAt: graded ? createdAt : nil, createdAt: createdAt, aiDecisionTrace: payload?["decision_trace"],
                             aiAuditPayload: audit, period: "full")
        }
        return [
            make("washington", .nfl, "Washington Commanders @ Minnesota Vikings", "team_total", "Washington Commanders Under 17.5", "-128",
                 units: 1.5, confidence: 3,
                 reasoning: "The bettable December Wall team-total-under signal is 5-2 this season with a 69.6% back-test hit rate.",
                 factors: ["Bettable December Wall signal: Washington TT Under 17.5, season 5-2",
                           "Validated back-test: 69.6% hit rate, +32.8% ROI, n=46",
                           "Model away/team projection: Washington 18.08 points", "Market price: Under 17.5 at -128"],
                 response: washington),
            make("unnamed", .nba, "Boston Celtics @ Miami Heat", "spread", "Boston Celtics -3.5", "-110", units: 1, confidence: 4,
                 reasoning: "Boston has rested starters and Miami is on the second night of a back-to-back.",
                 factors: nil, response: unnamed),
            make("prose", .mlb, "Los Angeles Dodgers @ San Diego Padres", "moneyline", "Los Angeles Dodgers ML", "+115", units: 1, confidence: 2,
                 reasoning: "The Dodgers get a soft matchup tonight. San Diego has scored two runs or fewer in four of its last six games. "
                    + "The Los Angeles bullpen is fully rested after an off day. The price is still plus money on the road, "
                    + "and the starter has allowed three runs across his last two outings.", factors: nil)
        ]
    }

    private static let unnamed = """
    {"decision_trace": {"rationale_summary": "Boston has rested starters and Miami is on the second night of a back-to-back.",
      "leaned_metrics": [
        {"metric_key": "starter_rest_days", "metric_value": "3", "why_it_mattered": "Boston's starters have not played since Tuesday.", "source_tool_call_id": "slate"},
        {"metric_key": "opponent_schedule_note", "metric_value": "Second night of a back-to-back after an overtime loss", "why_it_mattered": "The bench_minutes total was the highest of the month."}
      ]}}
    """

    private static let washington = """
    {
      "bet_type": "team_total",
      "confidence": 3,
      "decision_trace": {
        "leaned_metrics": [
          {
            "metric_key": "signal_season_record",
            "metric_value": "5-2",
            "personality_trait": "I prefer repeatable, lower-variance favorites and proven spots over speculative narratives.",
            "source_tool_call_id": "get_signals",
            "why_it_mattered": "The live signal is winning and directly names this exact team-total side."
          },
          {
            "metric_key": "signal_backtest",
            "metric_value": "69.6% / +32.8% ROI (n=46, 3/3 seasons 69-71%)",
            "personality_trait": "I prioritize evidence-backed reliability because variance is the enemy.",
            "source_tool_call_id": "get_signals",
            "why_it_mattered": "The sizable validated sample supports trusting the under despite the model projection being close to the line."
          },
          {
            "metric_key": "model_away_pred",
            "metric_value": "18.08",
            "personality_trait": "I stay calibrated and reduce exposure when the independent model does not strongly confirm the signal.",
            "source_tool_call_id": "get_model_predictions",
            "why_it_mattered": "The projection is just above 17.5, limiting stake size and keeping this from being a high-confidence play."
          },
          {
            "metric_key": "market_team_total_under_price",
            "metric_value": "17.5 at -128",
            "personality_trait": "I seek disciplined value and only submit fully grounded prices.",
            "source_tool_call_id": "get_market_odds",
            "why_it_mattered": "The fetched line and price provide a playable market rather than requiring an invented spread price."
          }
        ]
      },
      "game_id": "2026_16_WAS_MIN",
      "key_factors": [
        "Bettable December Wall signal: Washington TT Under 17.5, season 5-2",
        "Validated back-test: 69.6% hit rate, +32.8% ROI, n=46",
        "Model away/team projection: Washington 18.08 points",
        "Market price: Under 17.5 at -128"
      ],
      "odds": "-128",
      "period": "full",
      "reasoning": "The bettable December Wall team-total-under signal is 5-2 this season with a 69.6% back-test hit rate and +32.8% ROI across 46 historical cases. Washington's model projection is only 18.08 points against a 17.5 line, so this is a modest rather than aggressive model edge, but the signal quality and -128 price keep the under above my threshold.",
      "selection": "Washington Commanders Under 17.5",
      "units": 1.5
    }
    """
}

enum AgentsFixtures {
    private static let createdAt = "2026-01-01T00:00:00Z"
    /// ISO timestamp for "now" so one agent derives the `done` office state.
    private static let todayISO = ISO8601DateFormatter().string(from: Date())

    private static func agent(
        id: String, name: String, emoji: String, color: String,
        sports: [AgentSport], archetype: AgentArchetype? = nil,
        params: AgentPersonalityParams = .default,
        isActive: Bool = true, lastGeneratedAt: String? = nil
    ) -> Agent {
        Agent(
            id: id, userId: "debug-user", name: name, avatarEmoji: emoji,
            avatarColor: color, preferredSports: sports, archetype: archetype,
            personalityParams: params,
            isActive: isActive, createdAt: createdAt, updatedAt: createdAt,
            lastGeneratedAt: lastGeneratedAt
        )
    }

    /// Build personality params with just the knobs that drive strategy tags.
    private static func params(
        risk: Int = 3, bet: String = "any", dog: Int = 3,
        chaseValue: Bool = false, fadePublic: Bool? = nil
    ) -> AgentPersonalityParams {
        AgentPersonalityParams(
            riskTolerance: risk, underdogLean: dog, chaseValue: chaseValue,
            preferredBetType: bet, fadePublic: fadePublic
        )
    }

    private static func perf(
        id: String, total: Int, wins: Int, losses: Int, pushes: Int,
        net: Double, streak: Int, best: Int, worst: Int
    ) -> AgentPerformance {
        AgentPerformance(
            avatarId: id, totalPicks: total, wins: wins, losses: losses,
            pushes: pushes, netUnits: net, currentStreak: streak,
            bestStreak: best, worstStreak: worst
        )
    }

    static let sample: [AgentWithPerformance] = [
        AgentWithPerformance(
            agent: agent(id: "a1", name: "Line Hawk", emoji: "🦅", color: "gradient:#3B82F6,#06B6D4",
                         sports: [.nfl, .nba, .mlb, .cfb], archetype: .theAnalyst,
                         params: params(risk: 4, bet: "spread", dog: 2, chaseValue: true)),
            performance: perf(id: "a1", total: 42, wins: 24, losses: 16, pushes: 2, net: 12.4, streak: 5, best: 7, worst: -3)
        ),
        AgentWithPerformance(
            agent: agent(id: "a2", name: "Sharp Edge", emoji: "🎯", color: "#EF4444",
                         sports: [.mlb], archetype: .plusMoneyHunter,
                         params: params(risk: 5, bet: "moneyline", dog: 5), lastGeneratedAt: todayISO),
            performance: perf(id: "a2", total: 25, wins: 11, losses: 14, pushes: 0, net: -3.2, streak: -2, best: 4, worst: -4)
        ),
        AgentWithPerformance(
            agent: agent(id: "a3", name: "Model Maven", emoji: "📊", color: "gradient:#8B5CF6,#EC4899",
                         sports: [.nba, .ncaab], archetype: .modelTruther,
                         params: params(risk: 2, bet: "total")),
            performance: perf(id: "a3", total: 31, wins: 18, losses: 12, pushes: 1, net: 5.1, streak: 3, best: 5, worst: -2)
        ),
        AgentWithPerformance(
            agent: agent(id: "a4", name: "Value Hunter", emoji: "💎", color: "#10B981",
                         sports: [.nfl, .cfb, .nba, .ncaab, .mlb],
                         params: params(risk: 3, bet: "any", chaseValue: true, fadePublic: true), isActive: false),
            performance: perf(id: "a4", total: 8, wins: 4, losses: 4, pushes: 0, net: 0.4, streak: 1, best: 2, worst: -1)
        ),
        AgentWithPerformance(
            agent: agent(id: "a5", name: "Trend Spotter", emoji: "📈", color: "gradient:#F97316,#FACC15",
                         sports: [.nfl, .cfb, .mlb], archetype: .momentumRider,
                         params: params(risk: 4, bet: "spread", dog: 4)),
            performance: perf(id: "a5", total: 56, wins: 33, losses: 21, pushes: 2, net: 8.7, streak: 4, best: 8, worst: -3)
        ),
        AgentWithPerformance(
            agent: agent(id: "a6", name: "Pocket Passer", emoji: "🏈", color: "#17BECC",
                         sports: [.nfl], lastGeneratedAt: "2026-10-16T12:00:00.000Z")
        ),
        AgentWithPerformance(agent: agent(id: "a7", name: "Extra Innings", emoji: "⚾️", color: "#F2A51A", sports: [.mlb])),
        AgentWithPerformance(agent: agent(id: "a8", name: "Fourth Quarter", emoji: "🏀", color: "#ED63AD", sports: [.nba])),
    ]

    /// Seven independent daily samples for previewing the live W/L chart.
    static let trends: [String: AgentRosterTrend] = [
        "a1": [1, 2, -1, 0, 2, -1, 3],
        "a2": [1, -2, 1, -2, 1, -1, -2],
        "a3": [1, 1, -2, 3, -1, -1, -1],
        "a4": [1, -1, 1, 0, 1, -1, 1],
        "a5": [1, -1, 2, 2, -1, 1, 2],
    ].mapValues { sample in
        AgentRosterTrend(days: sample.map { .init(wins: max($0, 0), losses: max(-$0, 0)) })
    }

    static let leaderboard = sample.compactMap { entry -> AgentLeaderboardEntry? in
        guard let p = entry.performance else { return nil }
        return AgentLeaderboardEntry(
            avatarId: entry.id, name: entry.agent.name, avatarEmoji: entry.agent.avatarEmoji,
            avatarColor: entry.agent.avatarColor, userId: entry.agent.userId,
            preferredSports: entry.agent.preferredSports, totalPicks: p.totalPicks,
            wins: p.wins, losses: p.losses, pushes: p.pushes,
            winRate: Double(p.wins) / Double(p.wins + p.losses),
            netUnits: p.netUnits, currentStreak: p.currentStreak, bestStreak: p.bestStreak
        )
    }.sorted { ($0.winRate ?? 0) > ($1.winRate ?? 0) }
}

/// DEBUG-only synthetic agent population for the Platform Stats parity target.
/// Deterministic (no RNG) so the screenshot is stable across runs. Per-sport
/// means/spreads echo the real distribution (MLB ~49.7%, NBA ~53.1%, NCAAB
/// ~55.5%) plus a few tiny-sample 0%/100% agents so the min-picks threshold has
/// something to collapse as it rises.
enum AgentStatsFixtures {
    static let sample: [AgentStatDatum] = build()

    private static func build() -> [AgentStatDatum] {
        var rows: [AgentStatDatum] = []
        let specs: [(key: String, mean: Double, spread: Double, count: Int)] = [
            ("mlb", 0.497, 0.060, 40),
            ("nba", 0.531, 0.075, 30),
            ("ncaab", 0.555, 0.085, 20),
        ]
        for spec in specs {
            for i in 0..<spec.count {
                let t = Double(i) / Double(max(spec.count - 1, 1))   // 0…1 across cohort
                let jitter = (sin(Double(i) * 2.399) * 0.6 + (t - 0.5) * 1.4) * spec.spread
                let wr = min(0.95, max(0.15, spec.mean + jitter))
                let decided = 22 + (i * 7) % 210                     // 22…~230 settled
                let wins = Int((wr * Double(decided)).rounded())
                let losses = decided - wins
                let pushes = i % 6
                let net = (wr - 0.5) * Double(decided) * 1.4 + sin(Double(i) * 1.3) * 3
                rows.append(AgentStatDatum(
                    avatarId: "fixture-\(spec.key)-\(i)",
                    isPublic: i % 5 != 0,        // ~80% public
                    wins: wins, losses: losses, pushes: pushes,
                    winRate: Double(wins) / Double(max(wins + losses, 1)),
                    netUnits: net,
                    statsBySport: [spec.key: .init(wins: wins, losses: losses, pushes: pushes, total: decided + pushes)],
                    lastCalculatedAt: "2026-06-30T12:00:00Z"
                ))
            }
        }
        // Tiny-sample spikes at 0% / 100% — visible only at a low threshold.
        for i in 0..<6 {
            let win = i % 2 == 0
            rows.append(AgentStatDatum(
                avatarId: "fixture-spike-\(i)",
                isPublic: true,
                wins: win ? 2 : 0, losses: win ? 0 : 2,
                winRate: win ? 1.0 : 0.0,
                netUnits: win ? 1.8 : -2.0,
                statsBySport: ["mlb": .init(wins: win ? 2 : 0, losses: win ? 0 : 2, pushes: 0, total: 2)],
                lastCalculatedAt: "2026-06-30T12:00:00Z"
            ))
        }
        return rows
    }
}

/// DEBUG-only seed rows for the Top Agent Picks feed parity screenshot. Two
/// agents, each with a strip of MLB picks. Matchups use full team names so
/// `OutlierMatchupCardView`'s internal resolver fills the logo discs from the
/// shared `MLBTeams` table (no explicit logo URLs passed). `TopAgentPickFeedRow`
/// is decode-only (custom `init(from:)`), so we hydrate from JSON.
enum TopAgentPicksFixtures {
    static let matchupSample: [TopAgentPickFeedRow] = {
        let json = """
        [
          {"id":"qa-1","avatar_id":"qa-a","game_id":"sf-review","sport":"nfl","matchup":"San Francisco 49ers @ Kansas City Chiefs","game_date":"2026-12-27","bet_type":"moneyline","pick_selection":"Kansas City Chiefs ML","odds":"+132","confidence":4,"agent_name":"Sharp Sam","agent_rank":2,"agent_wins":30,"agent_losses":15,"agent_net_units":9.5,"agent_current_streak":3,"created_at":"2026-12-26T10:00:00Z"},
          {"id":"qa-2","avatar_id":"qa-a","game_id":"sf-review","sport":"nfl","matchup":"San Francisco 49ers @ Kansas City Chiefs","game_date":"2026-12-27","bet_type":"spread","pick_selection":"Kansas City Chiefs +2.5","odds":"-110","confidence":4,"agent_name":"Sharp Sam","agent_rank":2,"created_at":"2026-12-26T10:00:00Z"},
          {"id":"qa-3","avatar_id":"qa-b","game_id":"sf-review","sport":"nfl","matchup":"San Francisco 49ers @ Kansas City Chiefs","game_date":"2026-12-27","bet_type":"total","pick_selection":"Under 47","odds":"-115","confidence":3,"agent_name":"Model Max","agent_rank":6,"agent_wins":38,"agent_losses":28,"agent_net_units":4.3,"agent_avatar_color":"#ec4899","created_at":"2026-12-26T10:00:00Z"}
        ]
        """
        return (try? JSONDecoder().decode([TopAgentPickFeedRow].self, from: Data(json.utf8))) ?? []
    }()

    static let rosterSample: [TopAgentPickFeedRow] = {
        guard let data = try? JSONEncoder().encode(sample),
              var rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        for (index, row) in rows.enumerated() {
            let id = (row["agent_rank"] as? Int) == 1 ? "a5" : "a1"
            guard let entry = AgentsFixtures.leaderboard.first(where: { $0.avatarId == id }) else { continue }
            rows[index]["avatar_id"] = id
            rows[index]["agent_name"] = entry.name
            rows[index]["agent_avatar_color"] = entry.avatarColor
            rows[index]["agent_avatar_emoji"] = entry.avatarEmoji
            rows[index]["agent_wins"] = entry.wins
            rows[index]["agent_losses"] = entry.losses
            rows[index]["agent_pushes"] = entry.pushes
            rows[index]["agent_net_units"] = entry.netUnits
            rows[index]["agent_current_streak"] = entry.currentStreak
        }
        guard let roster = try? JSONSerialization.data(withJSONObject: rows) else { return [] }
        return (try? JSONDecoder().decode([TopAgentPickFeedRow].self, from: roster)) ?? []
    }()

    static let sample: [TopAgentPickFeedRow] = {
        let json = """
        [
          {"id":"p1","avatar_id":"a1","game_id":"g1","sport":"mlb","matchup":"New York Yankees @ Boston Red Sox","game_date":"2026-06-09","bet_type":"moneyline","pick_selection":"Yankees ML","odds":"-130","units":1.0,"confidence":4,"reasoning_text":"","result":"pending","created_at":"2026-06-09T15:00:00Z","agent_name":"Sharp Edge","agent_avatar_emoji":"🎯","agent_avatar_color":"#EF4444","agent_wins":24,"agent_losses":16,"agent_pushes":2,"agent_net_units":12.4,"agent_rank":1,"agent_current_streak":5,"archived_personality":{"risk_tolerance":4,"preferred_bet_type":"moneyline","chase_value":true}},
          {"id":"p2","avatar_id":"a1","game_id":"g2","sport":"mlb","matchup":"Los Angeles Dodgers @ San Francisco Giants","game_date":"2026-06-09","bet_type":"total","pick_selection":"Over 8.5","odds":"-110","units":1.0,"confidence":3,"reasoning_text":"","result":"pending","created_at":"2026-06-09T15:01:00Z","agent_name":"Sharp Edge","agent_avatar_emoji":"🎯","agent_avatar_color":"#EF4444","agent_wins":24,"agent_losses":16,"agent_pushes":2,"agent_net_units":12.4,"agent_rank":1,"agent_current_streak":5,"archived_personality":{"risk_tolerance":4,"preferred_bet_type":"moneyline","chase_value":true}},
          {"id":"p3","avatar_id":"a1","game_id":"g3","sport":"mlb","matchup":"Houston Astros @ Seattle Mariners","game_date":"2026-06-09","bet_type":"spread","pick_selection":"Astros -1.5","odds":"+120","units":1.0,"confidence":3,"reasoning_text":"","result":"pending","created_at":"2026-06-09T15:02:00Z","agent_name":"Sharp Edge","agent_avatar_emoji":"🎯","agent_avatar_color":"#EF4444","agent_wins":24,"agent_losses":16,"agent_pushes":2,"agent_net_units":12.4,"agent_rank":1,"agent_current_streak":5,"archived_personality":{"risk_tolerance":4,"preferred_bet_type":"moneyline","chase_value":true}},
          {"id":"p4","avatar_id":"a2","game_id":"g4","sport":"mlb","matchup":"Chicago Cubs @ Atlanta Braves","game_date":"2026-06-09","bet_type":"moneyline","pick_selection":"Braves ML","odds":"-145","units":1.0,"confidence":4,"reasoning_text":"","result":"pending","created_at":"2026-06-09T15:03:00Z","agent_name":"Diamond Bot","agent_avatar_emoji":"💎","agent_avatar_color":"#10B981","agent_wins":33,"agent_losses":21,"agent_pushes":2,"agent_net_units":8.7,"agent_rank":2,"agent_current_streak":-2,"archived_personality":{"risk_tolerance":2,"preferred_bet_type":"total"}},
          {"id":"p5","avatar_id":"a2","game_id":"g1","sport":"mlb","matchup":"New York Yankees @ Boston Red Sox","game_date":"2026-06-09","bet_type":"total","pick_selection":"Under 9","odds":"-105","units":1.0,"confidence":2,"reasoning_text":"","result":"pending","created_at":"2026-06-09T15:04:00Z","agent_name":"Diamond Bot","agent_avatar_emoji":"💎","agent_avatar_color":"#10B981","agent_wins":33,"agent_losses":21,"agent_pushes":2,"agent_net_units":8.7,"agent_rank":2,"agent_current_streak":-2,"archived_personality":{"risk_tolerance":2,"preferred_bet_type":"total"}}
        ]
        """
        return (try? JSONDecoder().decode([TopAgentPickFeedRow].self, from: Data(json.utf8))) ?? []
    }()
}

/// DEBUG-only fixtures for the matchup-insight harness targets: one NYY @ BOS
/// game with a known 26-pt After-a-Loss trends gap, a one-sided F5 split (BOS
/// side thin-sample), and a props matchup whose slot algorithm yields starters
/// + a 9/10 hot bat + a 1/10 cold bat (the spec's acceptance shapes).
enum InsightWidgetFixtures {
    static let gamePk = 999_001

    static let game = MLBGame(
        id: "999001",
        gamePk: gamePk,
        officialDate: "2026-06-11",
        gameTimeEt: "2026-06-11T19:05:00-04:00",
        awayTeamName: "New York Yankees",
        homeTeamName: "Boston Red Sox",
        awayAbbr: "NYY",
        homeAbbr: "BOS",
        awayLogoUrl: "https://a.espncdn.com/i/teamlogos/mlb/500/nyy.png",
        homeLogoUrl: "https://a.espncdn.com/i/teamlogos/mlb/500/bos.png",
        awayMl: -130,
        homeMl: 110,
        awaySpread: -1.5,
        homeSpread: 1.5,
        totalLine: 8.5,
        mlHomeWinProb: 0.44,
        mlAwayWinProb: 0.56,
        homeImpliedProb: 0.48,
        awayImpliedProb: 0.57,
        homeMlEdgePct: -4.0,
        awayMlEdgePct: 3.2,
        ouEdge: 4.1,
        ouDirection: "OVER",
        ouFairTotal: 9.2,
        f5HomeMl: 120,
        f5AwayMl: -140,
        f5FairTotal: 5.1,
        f5TotalLine: 4.5,
        f5OuEdge: 5.0,
        f5HomeWinProb: 0.42,
        f5AwayWinProb: 0.58,
        homeSpName: "Garrett Crochet",
        awaySpName: "Gerrit Cole",
        homeSpConfirmed: true,
        awaySpConfirmed: true,
        isFinalPrediction: true,
        venueName: "Fenway Park"
    )

    // MARK: Trends

    @MainActor
    static func trendsStore() -> MLBBettingTrendsStore {
        let store = MLBBettingTrendsStore()
        store.debugSet(games: [trends])
        return store
    }

    static let trends = MLBGameTrends(
        gamePk: gamePk,
        gameDateEt: "2026-06-11",
        gameTimeEt: "2026-06-11T19:05:00-04:00",
        awayTeam: MLBSituationalTrendRow(
            gamePk: gamePk, gameDateEt: "2026-06-11", teamId: 147,
            teamName: "New York Yankees", teamSide: "away",
            lastGameSituation: "is_after_loss", homeAwaySituation: "is_away",
            favDogSituation: "is_fav", restBucket: "one_day_off",
            restComp: "equal_rest", leagueSituation: "league", divisionSituation: "non_division",
            winPctLastGame: 71, winPctHomeAway: 58, winPctFavDog: 60,
            winPctRestBucket: 55, winPctRestComp: 50, winPctLeague: 52, winPctDivision: 49,
            overPctLastGame: 67, overPctHomeAway: 52, overPctFavDog: 56,
            overPctRestBucket: 57, overPctRestComp: 48, overPctLeague: 50, overPctDivision: 53
        ),
        homeTeam: MLBSituationalTrendRow(
            gamePk: gamePk, gameDateEt: "2026-06-11", teamId: 111,
            teamName: "Boston Red Sox", teamSide: "home",
            lastGameSituation: "is_after_win", homeAwaySituation: "is_home",
            favDogSituation: "is_dog", restBucket: "one_day_off",
            restComp: "equal_rest", leagueSituation: "league", divisionSituation: "non_division",
            winPctLastGame: 45, winPctHomeAway: 47, winPctFavDog: 42,
            winPctRestBucket: 50, winPctRestComp: 52, winPctLeague: 48, winPctDivision: 51,
            overPctLastGame: 62, overPctHomeAway: 58, overPctFavDog: 57,
            overPctRestBucket: 56, overPctRestComp: 44, overPctLeague: 52, overPctDivision: 49
        )
    )

    // MARK: F5

    @MainActor
    static func f5Store() -> MLBF5SplitsStore {
        let store = MLBF5SplitsStore()
        store.debugSet(games: [f5Game], splits: f5Splits)
        return store
    }

    static let f5Game = MLBF5Game(
        gamePk: gamePk,
        officialDate: "2026-06-11",
        gameTimeEt: "2026-06-11T19:05:00-04:00",
        awayTeamName: "New York Yankees",
        homeTeamName: "Boston Red Sox",
        venueName: "Fenway Park",
        awayAbbr: "NYY",
        homeAbbr: "BOS",
        awaySpName: "Gerrit Cole",
        homeSpName: "Garrett Crochet",
        awaySpHand: .right,
        homeSpHand: .left,
        totalLine: 8.5,
        f5AwayMl: -140,
        f5HomeMl: 120,
        f5TotalLine: 4.5
    )

    /// `MLBF5SplitRow` is decode-only (mirrors PostgREST rows) — hydrate the
    /// two splits from JSON. NYY away vs LHP is the strong side; BOS home vs
    /// RHP is the thin-sample side (8 games → small-sample caution).
    static let f5Splits: [MLBF5SplitRow] = {
        let json = """
        [
          {"team_abbr":"NYY","season":2026,"home_away":"away","opp_sp_hand":"L","games":14,
           "f5_wins":9,"f5_losses":4,"f5_ties":1,"f5_record":"9-4-1","f5_win_pct":64.3,
           "f5_overs":9,"f5_unders":4,"f5_pushes":1,"f5_ou_record":"9-4-1","f5_over_pct":64.3,
           "avg_f5_rs":3.1,"avg_f5_total":5.6,"avg_f5_line":4.5,"f5_line_edge":1.1,
           "avg_f5_ra_when_own_rhp":2.1,"games_with_own_rhp":10,
           "avg_f5_ra_when_own_lhp":2.6,"games_with_own_lhp":4,
           "season_avg_f5_rs":2.4,"season_avg_f5_ra":2.5,"season_avg_f5_total":4.9,
           "rs_diff_vs_season":0.7,"total_diff_vs_season":0.7,
           "ra_diff_vs_season_when_own_rhp":-0.4,"ra_diff_vs_season_when_own_lhp":0.1,
           "last_refreshed_at":"2026-06-11T08:00:00Z"},
          {"team_abbr":"BOS","season":2026,"home_away":"home","opp_sp_hand":"R","games":8,
           "f5_wins":3,"f5_losses":5,"f5_ties":0,"f5_record":"3-5-0","f5_win_pct":37.5,
           "f5_overs":5,"f5_unders":3,"f5_pushes":0,"f5_ou_record":"5-3-0","f5_over_pct":62.5,
           "avg_f5_rs":2.2,"avg_f5_total":5.2,"avg_f5_line":4.5,"f5_line_edge":0.7,
           "avg_f5_ra_when_own_rhp":2.4,"games_with_own_rhp":5,
           "avg_f5_ra_when_own_lhp":3.2,"games_with_own_lhp":3,
           "season_avg_f5_rs":2.5,"season_avg_f5_ra":2.6,"season_avg_f5_total":5.1,
           "rs_diff_vs_season":-0.3,"total_diff_vs_season":0.1,
           "ra_diff_vs_season_when_own_rhp":-0.2,"ra_diff_vs_season_when_own_lhp":0.6,
           "last_refreshed_at":"2026-06-11T08:00:00Z"}
        ]
        """
        return (try? JSONDecoder().decode([MLBF5SplitRow].self, from: Data(json.utf8))) ?? []
    }()

    // MARK: Props

    @MainActor
    static func propsStore() -> PropsStore {
        let store = PropsStore()
        store.debugSet(matchups: [propMatchup])
        return store
    }

    private static func games(_ values: [Double]) -> [MLBPlayerPropGameEntry] {
        values.enumerated().map { idx, v in
            MLBPlayerPropGameEntry(v: v, d: idx % 3 == 0 ? 1 : 0, a: nil, dt: "2026-06-\(String(format: "%02d", 10 - min(idx, 9)))")
        }
    }

    private static func propRow(playerId: Int, name: String, isPitcher: Bool,
                                market: String, line: Double, values: [Double]) -> MLBPlayerPropRow {
        MLBPlayerPropRow(
            playerId: playerId, playerName: name, isPitcher: isPitcher, market: market,
            gameIsDay: false, oppArchetypeToday: nil,
            lines: [MLBPlayerPropLineEntry(line: line, over: -115, under: -105)],
            games: games(values)
        )
    }

    static let propMatchup = MLBPropMatchup(
        gamePk: gamePk,
        officialDate: "2026-06-11",
        gameTimeEt: "2026-06-11T19:05:00-04:00",
        awayTeamName: "New York Yankees",
        homeTeamName: "Boston Red Sox",
        awayAbbr: "NYY",
        homeAbbr: "BOS",
        awayLogoUrl: "https://a.espncdn.com/i/teamlogos/mlb/500/nyy.png",
        homeLogoUrl: "https://a.espncdn.com/i/teamlogos/mlb/500/bos.png",
        awayStarter: MLBPropStarter(pitcherId: 543_037, name: "Gerrit Cole", teamLabel: "NYY", hand: "R", archetype: nil),
        homeStarter: MLBPropStarter(pitcherId: 676_979, name: "Garrett Crochet", teamLabel: "BOS", hand: "L", archetype: nil),
        awayLineup: [
            MLBLineupRow(gamePk: gamePk, teamId: 147, playerId: 592_450, playerName: "Aaron Judge",
                         battingOrder: 2, position: "RF", batSide: "R", isConfirmed: true),
            MLBLineupRow(gamePk: gamePk, teamId: 147, playerId: 624_413, playerName: "Cody Bellinger",
                         battingOrder: 3, position: "CF", batSide: "L", isConfirmed: true),
        ],
        homeLineup: [
            MLBLineupRow(gamePk: gamePk, teamId: 111, playerId: 690_144, playerName: "Roman Anthony",
                         battingOrder: 2, position: "LF", batSide: "L", isConfirmed: true),
            MLBLineupRow(gamePk: gamePk, teamId: 111, playerId: 608_324, playerName: "Alex Bregman",
                         battingOrder: 3, position: "3B", batSide: "R", isConfirmed: true),
        ],
        props: [
            // Starters' K ladders.
            propRow(playerId: 543_037, name: "Gerrit Cole", isPitcher: true,
                    market: "pitcher_strikeouts", line: 5.5,
                    values: [7, 5, 6, 8, 4, 6, 7, 5, 9, 6]),
            propRow(playerId: 676_979, name: "Garrett Crochet", isPitcher: true,
                    market: "pitcher_strikeouts", line: 6.5,
                    values: [7, 6, 8, 5, 6, 9, 4, 7, 5, 6]),
            // Hot bat — 9/10 over 1.5 TB (the spec's verdict shape).
            propRow(playerId: 592_450, name: "Aaron Judge", isPitcher: false,
                    market: "batter_total_bases", line: 1.5,
                    values: [2, 3, 2, 4, 2, 1, 2, 5, 2, 3]),
            // Second hot bat — 7/10 over 0.5 H.
            propRow(playerId: 624_413, name: "Cody Bellinger", isPitcher: false,
                    market: "batter_hits", line: 0.5,
                    values: [1, 0, 1, 1, 0, 1, 1, 0, 1, 1]),
            // Cold bat — 1/10 over 1.5 TB.
            propRow(playerId: 690_144, name: "Roman Anthony", isPitcher: false,
                    market: "batter_total_bases", line: 1.5,
                    values: [1, 0, 2, 1, 0, 1, 0, 1, 1, 0]),
            // Thin-sample fill — 2/4 over 0.5 RBI (lowConfidence path).
            propRow(playerId: 608_324, name: "Alex Bregman", isPitcher: false,
                    market: "batter_rbis", line: 0.5,
                    values: [1, 0, 0, 1]),
        ]
    )
}

/// Static helper read once at scene-creation time so the WagerproofApp body
/// can branch before the environment is even installed.
enum ScreenshotHarness {
    enum Target: String {
        case mainTabs
        // The tab shell on the Home fixture slate. Combine with `-homeEmpty`,
        // `-homeFailed`, `-homeLoading`, `-agentsThinking` and `-offlineBackend`.
        case homeFeed
        case returningTracking
        case login
        case emailLogin
        case signup
        case forgotPassword
        case scoreboardEmpty
        case scoreboardLoaded
        case scoreboardError
        case featureRequestsEmpty
        case featureRequestsLoaded
        case featureRequestsError
        case roastEmpty
        case roastLoaded
        case roastError
        case outliersEmpty
        case outliersLoaded
        case outliersError
        case onboardingIntro
        case onboardingSports
        case onboardingAgentBorn
        // v2 QA target: any onboarding step via `-onboardingStep <stable ID>`
        // (+ optional `-onboardingBettor casual|serious|professional` to
        // exercise the bettor-type theming). Seeds a survey + agent
        // draft so every page renders populated.
        case onboardingPage
        // B21 — LearnMore parity screenshots.
        // `empty` shows the hub at first load (no sheet open).
        // `loaded` shows the hub with the carousel sheet open at slide 0.
        // `error` shows the same hub but with the carousel parked on the last
        //         slide so the "Done" button + no-value-prop layout is captured.
        case learnEmpty
        case learnLoaded
        case learnError
        // B04 — Games tab + NFL/CFB game sheet parity screenshots.
        case gamesEmpty
        case gamesLoadedNFL
        case gamesLoadedCFB
        case gamesError
        case nflGameSheet
        case cfbGameSheet
        case h2hModal
        case lineMovementModal
        // Home with its Props filter on, over the Home fixture slate. Kept for the
        // plan-gate scripts; same as `homeFeed -homeProps wagerproof://props`.
        case propsLoaded
        // Player-prop detail page (trend chart + line slider + widgets),
        // rendered from a fixture selection so it's deterministic.
        case propDetail
        // Same fixture detail pinned to the 2.5 line (adaptation proof).
        case propDetailHighLine
        case nflPropsLoaded
        // NFL prop detail (cross-book price board) from the same fixture.
        case nflPropDetail
        // MLB game sheet with fixture-fed trends/F5/props insight widgets.
        case mlbInsightWidgets
        // SearchView with fixture slates + pre-seeded "Yankees" query (matchup
        // card insight chips + Players results).
        case searchInsights
        // Shared trends destination, with fixtures for entitlement regression QA.
        case mlbTrendsDetail
        // Agents hub with a debug-populated AgentsStore — used to verify the
        // full-width AgentRowCard list + the animated PixelOffice loop without
        // a real Supabase round-trip.
        case agentsLoaded
        // Top Agent Picks feed — square matchup cards (concentric corners +
        // liquid-glass merged team discs). Seeded with MLB fixtures.
        case topAgentPicks
        // DEBUG-only showcase for the redesigned agent-detail header
        // (autopilot/generate action zone + pixel-glyph generation loader).
        case agentHeaderShowcase
        // Agents "Platform Statistics" screen — win-rate distribution histogram
        // + fitted bell curve, per-sport small multiples, and overlay. Seeded
        // with a synthetic ~90-agent population so the charts render offline.
        case agentStats
        // B08 — Settings / Paywall / modals parity screenshots.
        // `settings` is the default state (empty notification permission +
        // free tier). `settingsLoaded` swaps in a Pro entitlement so the
        // hero membership card flips to "YOU ARE PRO". `settingsError`
        // shows the resolving-state hero with `entitlementStatus = .unknown`.
        case settings
        case settingsLoaded
        case settingsError
        case deleteAccount
        case deleteAccountError
        case discord
        case iosWidget
        case secretSettings
        case paywall
        case customPaywall
        case tieredPaywall
        case paywallError
        case customerCenter
        // Temporary QA target: mount the MLB Historical Analysis screen directly
        case historicalAnalysisMLB
        case historicalAnalysisNFL
        case historicalAnalysisCFB
    }

    /// True when the requested target belongs to the B08 settings/paywall
    /// cluster — used by `ScreenshotHarnessView` to stage the AuthStore into
    /// `.authenticated` on appear so gated rows render in screenshots.
    static var isSettingsClusterTarget: Bool {
        switch target {
        case .settings, .settingsLoaded, .settingsError,
             .deleteAccount, .deleteAccountError,
             .discord, .iosWidget,
             .secretSettings, .paywall, .customPaywall, .tieredPaywall, .paywallError, .customerCenter:
            return true
        default:
            return false
        }
    }

    static var liveAgentRoster: Bool {
        let args = ProcessInfo.processInfo.arguments
        return isActive && target == .mainTabs && args.contains("-liveAgentRoster") && !args.contains("-offlineBackend")
    }

    static var isActive: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiScreenshotMode")
    }

    /// Parses the value after `-uiScreenshotMode` (e.g. `… -uiScreenshotMode emailLogin`).
    /// Defaults to `.mainTabs` for backwards compatibility with the B03 harness.
    static var target: Target {
        let args = ProcessInfo.processInfo.arguments
        guard let flagIndex = args.firstIndex(of: "-uiScreenshotMode"),
              flagIndex + 1 < args.count,
              let parsed = Target(rawValue: args[flagIndex + 1])
        else {
            return .mainTabs
        }
        return parsed
    }

    /// Reads `-onboardingStep <stable ID>` for the `onboardingPage` target.
    /// Falls back to `.terms` on missing/invalid values.
    static var onboardingStepArg: OnboardingStore.Step {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-onboardingStep"),
              idx + 1 < args.count,
              let raw = Int(args[idx + 1])
        else { return .terms }
        // Older preview links point at the next surviving page.
        if raw == 12 { return .agentLeaderboard }
        if raw == 26 { return .builderSports }
        return OnboardingStore.Step(rawValue: raw) ?? .terms
    }

    /// Reads `-onboardingBettor <casual|serious|professional>` so
    /// bettor-type theming can be exercised per page. Default: casual.
    static var onboardingBettorArg: OnboardingStore.BettorType {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-onboardingBettor"),
              idx + 1 < args.count,
              let parsed = OnboardingStore.BettorType(rawValue: args[idx + 1].lowercased())
        else { return .casual }
        return parsed
    }

    /// True when `-showSideMenu 1` (or any non-zero value) is present. The
    /// `mainTabs` harness path pre-opens the hamburger sheet for the parity
    /// screenshot.
    static var openSideMenu: Bool {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-showSideMenu"),
              idx + 1 < args.count
        else { return false }
        return args[idx + 1] != "0"
    }

    /// Reads the `-tab <slug>` launch arg and maps it to a `MainTabStore.Tab`.
    /// Used by the `mainTabs` harness path to land on a specific tab. Falls
    /// back to `.games` for unknown / missing values.
    @MainActor
    static var initialTab: MainTabStore.Tab {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-tab"),
              idx + 1 < args.count
        else { return .games }
        switch args[idx + 1].lowercased() {
        case "games", "feed": return .games
        case "agents": return .agents
        case "outliers": return .outliers
        case "scoreboard", "scores": return .scoreboard
        case "settings": return .settings
        case "search": return .search
        default: return .games
        }
    }
}

/// DEBUG showcase for the redesigned agent-detail picks section. Renders the
/// idle `AgentGeneratePrompt` (shimmer CTA + tucked autopilot chip) in both
/// autopilot states, and the live polling `AgentGenerationCard` (avatar shrunk to
/// the corner, orange 3×3 glyph, action verbs, pixel loading bar, stacked tool
/// skeletons), driven by a SIMULATED Trigger.dev run that steps through
/// phases/turns on a loop. Mounted via `-uiScreenshotMode agentHeaderShowcase` so
/// it can be verified without a live agent or network.
struct AgentHeaderShowcase: View {
    let agent: Agent
    @State private var run: TriggerV3RunStatus?

    private var accent: Color { AgentColorPalette.primary(for: agent.avatarColor) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                section("Idle · autopilot on") {
                    idlePrompt(auto: true).padding(14)
                }
                section("Idle · autopilot off") {
                    idlePrompt(auto: false).padding(14)
                }
                section("Generating (live sim)") {
                    AgentGenerationCard(
                        spriteIndex: agent.spriteIndex,
                        accent: accent,
                        state: run,
                        isGenerating: true,
                        canGenerate: true,
                        lockedLabel: "Daily limit reached",
                        onGenerate: {}
                    )
                    .padding(6)
                }
            }
            .padding(16)
        }
        .preferredColorScheme(.dark)
        .background(Color.appSurface.ignoresSafeArea())
        .task { await driveSimulation() }
    }

    @ViewBuilder
    private func idlePrompt(auto: Bool) -> some View {
        AgentGeneratePrompt(
            accent: accent,
            title: "You can generate your picks right now",
            subtitle: auto
                ? "Or wait — autopilot runs daily at 9:00 AM ET. 5 of 5 manual regenerations remaining today."
                : "5 of 5 manual regenerations remaining today.",
            autoGenerate: auto,
            onToggleAuto: { _ in },
            canGenerate: true,
            buttonLabel: "Generate Today's Picks",
            onGenerate: {}
        )
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(Color.appTextSecondary)
            content()
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.03)))
        }
    }

    /// Loops a fake run through starting → collecting → reasoning → finalizing,
    /// stepping turn + toolCalls so the bar fills and the circles accumulate.
    private func driveSimulation() async {
        let tools = ["get_slate", "get_model_predictions", "get_market_odds", "get_polymarket",
                     "get_weather", "get_injuries", "get_recent_form", "get_line_movement",
                     "get_editor_picks", "submit_picks"]
        var loop = 0
        while !Task.isCancelled {
            loop += 1
            for i in 0...tools.count {
                if Task.isCancelled { return }
                let tool = i < tools.count ? tools[i] : nil
                let phase = i == 0 ? "starting" : (i < 4 ? "loading_slate" : (i < tools.count ? "analyzing" : "finalizing"))
                let picks = i >= tools.count ? 2 : (i >= 8 ? 1 : 0)
                run = Self.mockRun(id: "sim_\(loop)", phase: phase, tool: tool, turn: i + 1, toolCalls: i, picks: picks)
                try? await Task.sleep(nanoseconds: 850_000_000)
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }
    }

    static func mockRun(id: String, phase: String, tool: String?, turn: Int, toolCalls: Int, picks: Int) -> TriggerV3RunStatus? {
        let toolField = tool.map { "\"\($0)\"" } ?? "null"
        let json = """
        {"id":"\(id)","status":"EXECUTING","metadata":{"phase":"\(phase)","currentTool":\(toolField),"turn":\(turn),"maxTurns":12,"toolCalls":\(toolCalls),"picksAccepted":\(picks)}}
        """
        return try? JSONDecoder().decode(TriggerV3RunStatus.self, from: Data(json.utf8))
    }
}

#endif
