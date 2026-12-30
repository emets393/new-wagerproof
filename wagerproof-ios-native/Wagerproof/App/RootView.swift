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
    @State private var revealed = false
    @State private var saved = false

    var body: some View {
        VStack(spacing: 20) {
            Text("What’s New")
                .font(.largeTitle.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    feature("rectangle.stack.fill", .appPrimary, "One unified feed",
                            "Find game picks and player props from every sport in one place.")
                    Divider()
                    feature("bolt.fill", .appAccentBlue, "Swipe to save",
                            "Swipe left on a pick to add it to your Watchlist.")
                    demo
                    Divider()
                    feature("sparkles", .purple, "Agents v4",
                            "Follow your agents’ research as they review picks. With Pro, create unlimited agents and keep up to 10 active each day.")
                }
            }
            Button(action: done) {
                Text("Got it").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.appPrimary)
            .foregroundStyle(.black)
        }
        .padding(24)
        .padding(.top, 12)
        .background(Color.appSurface)
        .presentationDetents([.height(680), .large])
        .presentationDragIndicator(.visible)
    }

    private func feature(_ symbol: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(color)
                .frame(width: 44, height: 44)
                .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.title3.bold())
                Text(detail).foregroundStyle(Color.appTextSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var demo: some View {
        ZStack(alignment: .trailing) {
            VStack {
                Image(systemName: "bolt.fill")
                Text("Save").font(.caption.bold())
            }.foregroundStyle(.white).frame(width: 82)
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("BOS  @  NYK").font(.caption.bold()).foregroundStyle(Color.appTextSecondary)
                    Text(saved ? "Saved to Watchlist" : "Boston +3.5").font(.headline)
                }
                .offset(x: revealed || reduceMotion ? 82 : 0)
                Spacer()
                Image(systemName: saved ? "checkmark.circle.fill" : "hand.point.up.left.fill")
                    .font(.title2).foregroundStyle(saved ? Color.appPrimary : Color.appTextSecondary)
            }
            .padding().background(Color.appSurfaceElevated)
            .offset(x: revealed || reduceMotion ? -82 : 0)
        }
        .background(Color.appAccentBlue)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityHidden(true)
        .task(id: reduceMotion) {
            revealed = false
            saved = false
            guard !reduceMotion else { return }
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(800))
                    withAnimation(.easeInOut(duration: 0.8)) { revealed = true }
                    try await Task.sleep(for: .milliseconds(1100))
                    withAnimation(.easeOut(duration: 0.32)) { revealed = false }
                    try await Task.sleep(for: .milliseconds(320))
                    saved = true
                    try await Task.sleep(for: .milliseconds(1600))
                    saved = false
                }
            } catch { return }
        }
    }
}
