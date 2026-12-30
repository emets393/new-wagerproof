import SwiftUI
import StoreKit
import WagerproofDesign
import WagerproofServices
import WagerproofStores

/// Top-level phase switch. Mirrors RN `app/_layout.tsx`'s `RootNavigator`.
/// Auth branch → `AuthRouter`. Onboarding wizard → `OnboardingView`. Ready
/// → `MainTabView` plus a `PostOnboardingPaywall` `fullScreenCover` for
/// users who finished onboarding without an active Pro entitlement.
///
/// The user-dismissed-paywall state lives HERE (not inside the paywall
/// child) so the `fullScreenCover` host can observe it. If we kept the
/// `dismissed` flag local to `PostOnboardingPaywall`, tapping the
/// dashboard X or the skip fallback would flip the inner body to
/// EmptyView but leave the cover up — a blank black modal trap. Lifting
/// to RootView keeps the binding round-trip: paywall calls
/// `onUserDismissed()` → state flips → predicate → false → cover slides
/// away.
struct RootView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(RootRouter.self) private var router
    @Environment(OnboardingStore.self) private var onboarding
    @Environment(ProAccessStore.self) private var proAccess
    @Environment(RevenueCatStore.self) private var revenueCat
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @State private var tracking = TrackingAuthorizationService.shared
    @State private var reviewPromptCoordinator = ReviewPromptCoordinator.shared

    /// Set to `true` when the user purchases / restores / explicitly
    /// dismisses the post-onboarding paywall. Reset whenever the user
    /// signs out so the next sign-in cycle re-presents (handled via
    /// `onChange(of: auth.phase)`).
    @State private var paywallDismissed: Bool = false
    /// A newer App Store release, when there is one the user has not silenced.
    @State private var availableUpdate: AppUpdate?

    @State private var paywallOnScreen = false
    @AppStorage("release_notes.agents_v4") private var seenRelease = false

    private var showRelease: Bool {
        !seenRelease && !paywallOnScreen && router.phase == .ready && !proAccess.isPreviewing &&
        revenueCat.hasResolvedActiveUserEntitlement && !proAccess.isLoading && !shouldPresentPaywall
    }

    private var shouldPresentPaywall: Bool {
        guard router.phase == .ready, tracking.status != .notDetermined, !tracking.isRequesting else { return false }
        // Hold the predicate at false until BOTH paths that grant Pro
        // access have resolved: RevenueCat's `attachUser` (live customer
        // info) AND `AdminModeStore.roleResolved` (admin row lookup).
        // `proAccess.isLoading` already composes both — using it here
        // catches the case the earlier `revenueCat.isLoading == false`
        // gate missed: when the user is an admin, RC reports
        // `entitlementStatus == .denied` and resolves fast, while the
        // admin row lookup hasn't finished yet. `proAccess.hasSubscription` is
        // briefly false → predicate fired → paywall flashed → admin
        // role lands → flipped to true → paywall dismissed. Combined
        // with `hasResolvedActiveUserEntitlement` we cover both the
        // RC stale-cache window and the admin-resolution lag.
        guard !proAccess.isPreviewing else { return false }
        guard revenueCat.hasResolvedActiveUserEntitlement else { return false }
        guard !proAccess.isLoading else { return false }
        if paywallDismissed { return false }
        // Secret Settings' "Reset Onboarding" sets this so testers on a
        // Pro/admin account can still see the paywall; it self-clears on
        // dismiss/purchase, so it never leaks into normal Pro usage.
        if router.testPaywallOverride { return true }
        return !proAccess.hasSubscription
    }

    /// Two-way binding so SwiftUI's own swipe / cover-management can also
    /// drive the dismiss. Reads the predicate; writes flip `paywallDismissed`.
    private var paywallBinding: Binding<Bool> {
        Binding(
            get: { shouldPresentPaywall },
            set: { newValue in
                if !newValue {
                    paywallDismissed = true
                    router.clearTestPaywallOverride()
                }
            }
        )
    }

    /// `force` on a cold launch; returning to the app re-checks a few times a day.
    private func checkForUpdate(force: Bool) async {
        guard availableUpdate == nil, AppUpdateService.shouldCheck(interval: force ? 0 : 6 * 3600) else { return }
        availableUpdate = await AppUpdateService.availableUpdate()
    }

    var body: some View {
        Group {
            switch router.phase {
            case .launching:
                SplashView()
            case .unauthenticated:
                AuthRouter()
            case .onboarding:
                OnboardingView()
            case .ready:
                if tracking.status == .notDetermined || tracking.isRequesting {
                    TrackingPermissionGate()
                } else {
                    MainTabView()
                        .fullScreenCover(isPresented: paywallBinding, onDismiss: { paywallOnScreen = false }) {
                            PostOnboardingPaywall(onUserDismissed: {
                                paywallDismissed = true
                                router.clearTestPaywallOverride()
                            })
                                // Re-inject the environment — `fullScreenCover` in
                                // SwiftUI doesn't always propagate `@Observable`
                                // values through the new presentation host, so the
                                // paywall needs the same stores as the parent.
                                .onAppear { paywallOnScreen = true }
                                .environment(auth)
                                .environment(onboarding)
                                .environment(revenueCat)
                                .environment(proAccess)
                        }
                        .sheet(isPresented: Binding(
                            get: { showRelease },
                            set: { if !$0 && showRelease { seenRelease = true } }
                        )) {
                            WhatsNewView { seenRelease = true }
                        }
                        // Over the tabs only, and never on top of the paywall:
                        // two stacked asks is how both get dismissed unread.
                        .overlay {
                            if let update = availableUpdate, !showRelease, !shouldPresentPaywall {
                                AppUpdatePromptView(update: update) { availableUpdate = nil }
                            }
                        }
                        .task { await checkForUpdate(force: true) }
                }
            }
        }
        .animation(.appStandard, value: router.phase)
        .onChange(of: tracking.status) { _, status in
            if status == .authorized {
                Task { await auth.refreshAdvertisingIdentity() }
            }
        }
        .onChange(of: router.testPaywallOverride) { _, isActive in
            // A tester re-running "Reset Onboarding" within the same session
            // may have already dismissed a paywall earlier — clear that flag
            // so the fresh test run reliably re-presents it.
            if isActive { paywallDismissed = false }
        }
        .onChange(of: router.reopenPaywallRequested) { _, requested in
            // The picks-hold Live Activity was tapped. `paywallDismissed` is
            // still true from the dismissal that started the countdown, so
            // without this the card would just drop them back into the app it
            // was trying to sell them out of.
            guard requested else { return }
            router.reopenPaywallRequested = false
            guard !proAccess.hasSubscription else { return }
            paywallDismissed = false
        }
        .onChange(of: auth.phase) { _, newPhase in
            proAccess.previewMode = .actual
            // Sign-out resets the dismiss flag so the next user (or the same
            // user signing back in without Pro) sees the paywall again.
            if case .unauthenticated = newPhase { paywallDismissed = false }
        }
        .task {
            await tracking.refresh()
            reviewPromptCoordinator.recordAppActive()
            PicksExpiryService.shared.reconcile(isPro: proAccess.hasSubscription)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, case .ready = router.phase { Task { await checkForUpdate(force: false) } }
            if phase == .active {
                Task { await tracking.refresh() }
                reviewPromptCoordinator.recordAppActive()
                // Pull a picks-hold Live Activity the user can no longer act on
                // — they subscribed elsewhere, or the hold lapsed while the app
                // was backgrounded. ActivityKit can't do this on its own: the
                // card goes stale at the deadline but stays on the Lock Screen
                // until something ends it.
                PicksExpiryService.shared.reconcile(isPro: proAccess.hasSubscription)
            }
        }
        // Value events only enqueue. The root waits for the originating sheet,
        // navigation pop, or ticket reveal to settle before asking StoreKit.
        .task(id: reviewPromptCoordinator.pendingRequest?.id) {
            guard let request = reviewPromptCoordinator.pendingRequest else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled,
                  scenePhase == .active,
                  router.phase == .ready,
                  tracking.status != .notDetermined,
                  !tracking.isRequesting,
                  !showRelease, !shouldPresentPaywall
            else {
                reviewPromptCoordinator.cancel(request)
                return
            }
            if reviewPromptCoordinator.claim(request) {
                requestReview()
            }
        }
    }
}

/// Branded launch surface — the cold-start screen the user sees while
/// `RootRouter` resolves auth phase + RevenueCat hydrates. Ports the shape
/// of Honeydew's `LaunchView` / `LoadingSpinnerView`: solid splash backdrop
/// with a centered branded glyph + animated wordmark above a thin gradient
/// progress bar driven by readiness signals. The background is the same
/// `#0F1117` the onboarding flow uses so the handoff to subsequent screens
/// reads as one continuous surface.
private struct SplashView: View {
    @Environment(RootRouter.self) private var router
    @Environment(AuthStore.self) private var auth
    @Environment(RevenueCatStore.self) private var revenueCat

    @State private var launchStart: Date = .init()
    @State private var elapsed: TimeInterval = 0

    /// Same backdrop the onboarding ZStack paints — solid near-black with a
    /// faint brand-green glow rising from the bottom edge. Cold-launch
    /// hands off invisibly into onboarding since both share this base.
    private let splashBackground = Color(hex: 0x0F1117)

    /// Quarter-second tick keeps the progress bar moving smoothly without
    /// burning the CPU on a 60Hz timer.
    private let progressTick: UInt64 = 250_000_000

    /// Treat the launch as "done" when the router has resolved the auth
    /// phase AND RevenueCat is no longer mid-fetch. We don't actually
    /// dismiss the splash here — RootView's phase switch does — but the
    /// progress bar runs to 100% when this flips so the user sees a clean
    /// completion before the next screen swaps in.
    private var isReady: Bool {
        auth.phase != .launching && !revenueCat.isLoading
    }

    /// Mirrors Honeydew's gentle "progress climbs even before we know
    /// what's loading" curve: starts at 10%, climbs to ~36% over 2.6s,
    /// adds bumps as each major signal lands, caps at 96% until isReady.
    private var progress: Double {
        if isReady && elapsed >= 1.6 { return 1.0 }
        var value = 0.10 + min(elapsed / 2.6, 1.0) * 0.26
        if auth.phase != .launching { value += 0.30 }
        if revenueCat.isEntitlementResolved { value += 0.18 }
        if !revenueCat.isLoading { value += 0.18 }
        return min(max(value, 0.10), isReady ? 0.96 : 0.92)
    }

    var body: some View {
        ZStack {
            splashBackground.ignoresSafeArea()

            VStack(spacing: 18) {
                // Wordmark — "Wager" white + "Proof" brand green.
                // Composed via `Text` concatenation so the kerning + base
                // line are perfectly continuous (no HStack gap between
                // the two halves).
                (
                    Text("Wager").foregroundStyle(.white)
                    + Text("Proof").foregroundStyle(Color.appPrimary)
                )
                .font(.system(size: 20, weight: .heavy))
                .tracking(-0.5)

                SplashProgressBar(progress: progress)
                    .frame(width: 120, height: 4)
                    .accessibilityLabel("Loading")
                    .accessibilityValue("\(Int((progress * 100).rounded())) percent")
            }
        }
        .task(id: "splash-progress-clock") {
            launchStart = Date()
            while !Task.isCancelled {
                withAnimation(.linear(duration: 0.22)) {
                    elapsed = Date().timeIntervalSince(launchStart)
                }
                try? await Task.sleep(nanoseconds: progressTick)
            }
        }
    }
}

/// Thin gradient progress bar shown beneath the wordmark while the launch
/// gate resolves. Ports the geometry from Honeydew's
/// `SimpleLaunchProgressBar` with WagerProof brand colors.
private struct SplashProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width * progress, 6)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.10))

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.appPrimary,
                                Color(hex: 0x00B050),
                                Color(hex: 0xBEEB67)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: width)
            }
            .clipShape(Capsule())
        }
    }
}

struct WhatsNewView: View {
    let done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var page = ReleasePage.feed

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Label {
                    Text("What’s New").font(.system(.title3, design: .rounded, weight: .heavy))
                } icon: {
                    Image(systemName: "sparkles").foregroundStyle(Color.appPrimary)
                }
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 44)
                HStack {
                    Spacer()
                    Button { done() } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .semibold))
                            .frame(width: 32, height: 32).background(.quaternary, in: Circle())
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
            }
            .padding(.horizontal, 14).padding(.top, 18).padding(.bottom, 10)

            TabView(selection: $page) {
                ForEach(ReleasePage.allCases, id: \.self) { item in
                    ScrollView {
                        VStack(spacing: 0) {
                            ReleaseDemo(item: item, active: item == page)
                                .aspectRatio(330.0 / 212, contentMode: .fit)
                                .frame(maxWidth: 370)
                            Text(item.title)
                                .font(.system(.title2, design: .rounded, weight: .heavy))
                                .tracking(-0.65).padding(.top, 19).padding(.bottom, 8)
                                .accessibilityAddTraits(.isHeader)
                            Text(item.detail)
                                .font(.callout)
                                .foregroundStyle(.primary.opacity(0.72)).lineSpacing(3)
                                .frame(maxWidth: 310)
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.horizontal, 20)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .tag(item)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 0) {
                ForEach(ReleasePage.allCases, id: \.self) { item in
                    Button { go(to: item) } label: {
                        Capsule()
                            .fill(page == item ? Color.appPrimary : Color.secondary.opacity(0.28))
                            .frame(width: page == item ? 22 : 8, height: 8)
                            .frame(width: 32, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text(item.title))
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
            Button {
                if let next = ReleasePage(rawValue: page.rawValue + 1) { go(to: next) }
                else { done() }
            } label: {
                HStack {
                    if page == .agents { Text("Got it") }
                    else { Text("Next"); Image(systemName: "arrow.right") }
                }
                .font(.system(.headline, design: .rounded, weight: .heavy))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(Color.appPrimary, in: Capsule())
            }
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 10)
        }
        .background(Color(uiColor: .systemBackground))
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(36)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(580), .large])
    }

    private func go(to item: ReleasePage) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) { page = item }
    }
}

private enum ReleasePage: Int, CaseIterable {
    case feed, watchlist, agents

    var title: LocalizedStringKey {
        switch self {
        case .feed: "One unified feed"
        case .watchlist: "Swipe to save"
        case .agents: "Meet Agents v4"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .feed: "Browse game picks and player props in one feed, or filter by sport."
        case .watchlist: "Swipe left on a pick to add it to your Watchlist and track the line."
        case .agents: "See how your agents research picks. With Pro, build unlimited agents and keep up to 10 active each day."
        }
    }

    var accent: Color {
        switch self {
        case .feed: Color(hex: 0x087948)
        case .watchlist: Color(hex: 0x2169E3)
        case .agents: Color(hex: 0x6941C6)
        }
    }

    var background: Color {
        switch self {
        case .feed: Color(hex: 0xCBF7DE)
        case .watchlist: Color(hex: 0xCCE8FF)
        case .agents: Color(hex: 0xE7D9FF)
        }
    }
}

private struct ReleaseDemo: View {
    let item: ReleasePage
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage = 0
    @State private var replay = 0
    private let ink = Color(hex: 0x142038)

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: [item.background, Color(hex: 0xF5FAFF)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                ForEach(1...6, id: \.self) { ring in
                    Circle().stroke(item.accent.opacity(0.09)).frame(width: CGFloat(ring * 58))
                }
                Group {
                    switch item {
                    case .feed:
                        VStack(spacing: 7) {
                            ForEach(0..<3, id: \.self) { i in
                                pick(i)
                                    .offset(y: stage > i ? 0 : 40)
                                    .opacity(stage > i ? 1 : 0)
                            }
                        }
                    case .watchlist: swipe
                    case .agents: roster
                    }
                }
                .accessibilityHidden(true)
                if stage == 3 && !reduceMotion {
                    Button { replay += 1 } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(item.accent)
                            .frame(width: 27, height: 27).background(.white, in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Replay demo")
                    .position(x: 309, y: 190)
                }
            }
            .buttonStyle(.plain)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.layoutDirection, .leftToRight)
            .foregroundStyle(ink)
            .frame(width: 330, height: 212)
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .scaleEffect(proxy.size.width / 330, anchor: .topLeading)
        }
        .task(id: active && !reduceMotion ? replay : -1) {
            stage = reduceMotion ? 3 : 0
            guard active, !reduceMotion else { return }
            let pauses: [Int] = switch item {
            case .feed: [200, 380, 380]
            case .watchlist: [650, 1250, 400]
            case .agents: [350, 620, 620]
            }
            for (i, pause) in pauses.enumerated() {
                do { try await Task.sleep(for: .milliseconds(pause)) } catch { return }
                let timing: Animation = item == .watchlist && i == 0
                    ? .easeInOut(duration: 0.7) : .snappy(duration: 0.35)
                withAnimation(timing) { stage = i + 1 }
            }
        }
    }

    private func pick(_ i: Int) -> some View {
        HStack(spacing: 9) {
            Text(["🏀","🏈","⚾️"][i]).font(.system(size: 24))
            VStack(alignment: .leading, spacing: 2) {
                Text(["NBA  •  SPREAD","NFL  •  PLAYER PROP","MLB  •  TOTAL"][i])
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle([ReleasePage.feed.accent, ReleasePage.agents.accent, ReleasePage.watchlist.accent][i])
                Text(["Boston +3.5","Allen 245+ yds","Over 8.5 runs"][i])
                    .font(.system(size: 14, weight: .bold))
            }
            Spacer(minLength: 0)
            Text(["−110","+105","−115"][i]).font(.system(size: 12, weight: .bold))
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(Color(hex: 0xF1F5F9), in: Capsule())
        }
        .padding(.horizontal, 11)
        .frame(width: 252, height: 49)
        .background(.white, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: ink.opacity(0.09), radius: 6, y: 3)
    }

    private var swipe: some View {
        let open = stage == 1 || reduceMotion
        return ZStack {
            ZStack(alignment: .trailing) {
                VStack(spacing: 2) {
                    Image(systemName: "bolt.fill").font(.title3)
                    Text("Save").font(.system(size: 12, weight: .bold))
                }.foregroundStyle(.white).frame(width: 64)
                HStack(spacing: 12) {
                    Text("🏀").font(.system(size: 30))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("NBA  •  SPREAD").font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(ReleasePage.feed.accent)
                        Text("Boston +3.5").font(.system(size: 16, weight: .bold))
                    }
                    .offset(x: open ? 12 : 0)
                    Spacer()
                    Text("−110").font(.system(size: 14, weight: .bold))
                }
                .padding(.horizontal, 18).frame(width: 272, height: 67)
                .background(.white).offset(x: open ? -64 : 0)
            }
            .frame(width: 272, height: 67)
            .background(item.accent).clipShape(RoundedRectangle(cornerRadius: 17))
            .shadow(color: ink.opacity(0.12), radius: 9, y: 5)
            .offset(y: -15)
            if stage < 2 {
                Image(systemName: "hand.point.up.left.fill").font(.title2)
                    .foregroundStyle(.white).frame(width: 42, height: 42).background(ink, in: Circle())
                    .offset(x: open ? 3 : 93, y: 25)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.appPrimary)
                    Text("Saved to Watchlist").font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(.white).padding(.horizontal, 15).padding(.vertical, 8)
                .background(ink, in: Capsule()).offset(y: 52)
                .transition(.scale.combined(with: .opacity))
            }
        }
    }

    private var roster: some View {
        let count = [0, 5, 8, 10][stage]
        let icons = ["🦊","🤖","🐺","🦉","🐯","🐻","🦁","🐼","🦅","🦈"]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("My agents").font(.system(size: 16, weight: .heavy))
                Spacer()
                Text("\(count) active").foregroundStyle(ReleasePage.feed.accent)
            }
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(0..<5, id: \.self) { col in
                        let i = row * 5 + col
                        Text(icons[i]).font(.system(size: 21)).frame(width: 36, height: 36)
                            .background(ReleasePage.allCases[i % 3].accent.opacity(0.12), in: Circle())
                            .overlay(alignment: .bottomTrailing) {
                                if i < count {
                                    Circle().fill(Color.appPrimary).frame(width: 11, height: 11)
                                        .overlay(Circle().stroke(.white, lineWidth: 2))
                                }
                            }
                            .scaleEffect(i < count ? 1 : 0.78).opacity(i < count ? 1 : 0.32)
                    }
                }
            }
            Text(count == 10 ? "✓  Reviewing today’s games" : "Activating agents…").foregroundStyle(item.accent)
        }
        .font(.system(size: 13, weight: .bold))
        .padding(16).frame(width: 252)
        .background(.white, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: ink.opacity(0.1), radius: 9, y: 5)
    }
}
