// PostOnboardingPaywall.swift
//
// Host for the post-onboarding paywall. Mounts above the main app shell
// once onboarding finishes and the user is not yet a Pro subscriber.
//
// Renderer is remote-configured via the placement offering's metadata
// (dashboard-editable, no app release):
//   - `custom_paywall_enabled` (default true): the fully custom SwiftUI
//     `CustomPaywallView` — RevenueCat as data layer only. `false` is the
//     kill switch back to the legacy `RevenueCatUI.PaywallView` template.
//   - `paywall_close_enabled` (default FALSE = hard): the real onboarding gate
//     ships HARD — no X on either renderer. Set it `true` to soften the gate
//     (e.g. App Review builds). The error/timeout "Continue without
//     subscription" escape survives BOTH modes.
//
// The Secret-Settings debug preview (`isDebugPreview: true`) overrides the above
// and always shows a bright red DEBUG close button, so a tester can escape the
// otherwise-non-dismissible gate and knows the run is a debug invocation.
//
// The host owns:
//   - Gating predicate (auth + onboarding complete + !isPro + !dismissed —
//     evaluated by RootView's `shouldPresentPaywall`).
//   - Placement offering fetch + retry / skip fallbacks if RC is unreachable.
//   - Post-purchase finalization: refresh `RevenueCatStore` so the rest of
//     the app re-renders with the granted entitlement, then dismiss.
//   - Meta analytics fan-out on conversion (attribution-critical path).
//     Mixpanel paywall funnel events fire inside `CustomPaywallView`.
//   - The picks-hold Live Activity: explicit leave-without-buying paths funnel
//     through `dismissWithoutPurchase(_:)`; minimizing starts it from the
//     foreground-capable `.inactive` transition before iOS suspends the app.
//     See .claude/docs/19_picks_expiry_hold.md

import SwiftUI
import RevenueCat
import RevenueCatUI
import WagerproofDesign
import WagerproofServices
import WagerproofStores
import WagerproofModels

struct PostOnboardingPaywall: View {
    @Environment(AuthStore.self) private var authStore
    @Environment(OnboardingStore.self) private var onboarding
    @Environment(RevenueCatStore.self) private var revenueCat
    @Environment(ProAccessStore.self) private var proAccess
    @Environment(\.scenePhase) private var scenePhase

    /// Tells the host (`RootView`) the user is done with the paywall — fires
    /// after a successful purchase/restore, when the dashboard-configured
    /// close button is tapped, OR when the skip fallback is used. The host
    /// flips its own `paywallDismissed` flag, which drops the
    /// `fullScreenCover` binding to `false` and animates the cover away.
    /// Lifting this state out of the paywall avoids the blank-modal trap
    /// where flipping a local `dismissed` flag would render `EmptyView()`
    /// behind a cover the host doesn't know to close.
    let onUserDismissed: () -> Void

    /// True only when presented from Secret Settings for testing. Forces the
    /// paywall closeable via a red DEBUG button so the real (hard) onboarding
    /// gate stays non-dismissible while a tester can still escape the preview.
    var isDebugPreview: Bool = false

    @State private var offering: Offering?
    @State private var isLoadingOffering: Bool = true
    @State private var loadError: String?
    /// True while we're awaiting the post-purchase `refreshCustomerInfo()`.
    /// Forces a spinner over the paywall surface so the user doesn't see a
    /// flash of "free" before the entitlement applies.
    @State private var isFinalizing: Bool = false
    /// Flips after 10s if the offering fetch hasn't resolved — surfaces the
    /// retry/skip affordance so the user is never stuck on a spinner.
    @State private var timedOut: Bool = false

    var body: some View {
        Group {
            if TieredPaywallConfiguration.onboardingPreviewEnabled {
                TieredPaywallView(
                    preview: true,
                    allowClose: false,
                    showsPicksExpiry: true,
                    source: "post_onboarding",
                    placementID: RevenueCatService.Placement.onboarding
                )
            } else {
                paywallSurface
            }
        }
            .preferredColorScheme(.dark)
            .task {
                guard !TieredPaywallConfiguration.onboardingPreviewEnabled else { return }
                await loadOffering()
            }
            .task {
                guard !TieredPaywallConfiguration.onboardingPreviewEnabled else { return }
                await startTimeoutWatchdog()
            }
            // Block the swipe-to-dismiss gesture on the cover sheet so the
            // paywall stays "non-dismissible" unless the user purchases,
            // restores, or hits the dashboard X. Matches RN's
            // `onRequestClose={() => {}}` Modal behavior.
            .interactiveDismissDisabled(true)
            .onChange(of: scenePhase) { _, phase in
                // Request while the app is still inactive/foreground-capable.
                // Waiting for `.background` is too late: ActivityKit rejects a
                // local request after the process has left the foreground.
                guard phase == .inactive, !proAccess.hasSubscription, !isFinalizing else { return }

                // The reveal normally armed the real ticket count already.
                // This fallback also covers a very fast Home swipe while the
                // offering is still loading and CustomPaywallView has not yet
                // appeared to call `ensureWindow` itself.
                let agentName = onboarding.agentDraft.name
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                PicksExpiryService.shared.ensureWindow(
                    pickCount: 3,
                    agentName: agentName.isEmpty ? "Your agent" : agentName
                )
                PicksExpiryService.shared.startLiveActivity(reason: "app_inactive")
            }
    }

    /// Remote hard/soft switch (offering metadata `paywall_close_enabled`).
    /// Metadata booleans arrive as NSNumber from the dashboard JSON — the
    /// `as? Bool` bridge handles true/false and 0/1. Absent key = HARD (no X);
    /// the real onboarding gate ships hard, a remote `true` softens it. The
    /// debug preview always allows closing (via the red DEBUG button).
    private var closeEnabled: Bool {
        if isDebugPreview { return true }
        return (offering?.metadata["paywall_close_enabled"] as? Bool) ?? false
    }

    /// Remote renderer switch (offering metadata `custom_paywall_enabled`).
    /// Absent key = custom paywall; explicit `false` = legacy RC template.
    private var customPaywallEnabled: Bool {
        (offering?.metadata["custom_paywall_enabled"] as? Bool) ?? true
    }

    private var isShowingCustomPaywall: Bool {
        (customPaywallEnabled || offering?.identifier == TieredPaywallConfiguration.offeringID) && offering != nil && !isLoadingOffering && loadError == nil
    }

    @ViewBuilder
    private var paywallSurface: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let offering, !isLoadingOffering, loadError == nil {
                if offering.identifier == TieredPaywallConfiguration.offeringID {
                    TieredPaywallView(
                        allowClose: false,
                        showsPicksExpiry: true,
                        source: "post_onboarding",
                        placementID: RevenueCatService.Placement.onboarding,
                        offering: offering,
                        onPurchaseFinalized: { transaction, info in
                            Task { await finalize(transaction: transaction, customerInfo: info) }
                        },
                        onRequestClose: { dismissWithoutPurchase("tiered_close") }
                    )
                } else if customPaywallEnabled {
                    CustomPaywallView(
                        offering: offering,
                        allowClose: closeEnabled,
                        source: "post_onboarding",
                        // Monetization stays on the core WagerProof green so
                        // plan selection and purchase always read as the same
                        // product, regardless of the temporary onboarding tint.
                        accent: .appPrimary,
                        agentName: onboarding.agentDraft.name,
                        spriteIndex: onboarding.agentDraft.spriteIndex ?? 0,
                        avatarColor: onboarding.agentDraft.avatarColor,
                        researchBucketRaw: onboarding.survey.researchTimeBucket,
                        stakesBucketRaw: onboarding.survey.weeklyStakesBucket,
                        onPurchaseFinalized: { transaction, customerInfo in
                            Task { await finalize(transaction: transaction, customerInfo: customerInfo) }
                        },
                        onRequestClose: { dismissWithoutPurchase("custom_close") },
                        debugClose: isDebugPreview
                    )
                } else {
                    // Legacy dashboard-owned template (kill-switch path).
                    // `displayCloseButton` only renders on V1 templates.
                    PaywallView(offering: offering, displayCloseButton: closeEnabled)
                        .onPurchaseCompleted { transaction, customerInfo in
                            Task { await finalize(transaction: transaction, customerInfo: customerInfo) }
                        }
                        .onRestoreCompleted { customerInfo in
                            // Restore can complete WITHOUT a granted entitlement
                            // (e.g. user restored on a device with no purchase
                            // history). Only collapse the paywall when the WagerProof
                            // Pro entitlement is actually active. Matches the RN
                            // guard `customerInfo?.entitlements?.active?.['WagerProof Pro']`.
                            guard customerInfo.entitlements.active[RevenueCatService.entitlementIdentifier] != nil else {
                                return
                            }
                            Task { await finalize(transaction: nil, customerInfo: customerInfo) }
                        }
                        .onRequestedDismissal {
                            // Dashboard-configured close button — explicit user
                            // intent to bail. Let them through.
                            dismissWithoutPurchase("legacy_template_close")
                        }
                }
            }

            if isLoadingOffering || isFinalizing {
                loadingOverlay
            } else if loadError != nil || offering == nil {
                errorOverlay
            }

            // Guaranteed X overlay for the LEGACY branch (V2 RC templates
            // ignore `displayCloseButton` and use whatever the dashboard
            // configured) and for the loading state. The custom paywall
            // draws its own metadata-gated X, so the overlay would double
            // up there. Hidden entirely in hard mode — the error surface's
            // "Continue without subscription" remains the escape hatch.
            if closeEnabled && !isShowingCustomPaywall {
                closeOverlay
            }
        }
    }

    private var closeOverlay: some View {
        VStack {
            HStack {
                Spacer()
                Button(action: { dismissWithoutPurchase("overlay_close") }) {
                    if isDebugPreview {
                        // Matches CustomPaywallView.debugCloseLabel so the escape
                        // hatch reads the same whether the custom paywall or the
                        // loading/legacy surface is on screen.
                        HStack(spacing: 5) {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .heavy))
                            Text("DEBUG")
                                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                .tracking(0.5)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(Capsule().fill(Color.red))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
                    } else {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(
                                Circle().fill(Color.black.opacity(0.55))
                            )
                            .overlay(
                                Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                            )
                    }
                }
                .padding(.trailing, 16)
                .padding(.top, 8)
                .accessibilityLabel(isDebugPreview ? "Close debug paywall" : "Close paywall")
            }
            Spacer()
        }
    }

    // MARK: - Overlays

    private var loadingOverlay: some View {
        VStack(spacing: Spacing.md) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(Color.appPrimary)
                .scaleEffect(1.4)

            Text(isFinalizing ? "Finalizing your subscription..." : "Loading subscription options...")
                .font(.system(size: 16))
                .foregroundStyle(Color.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }

    private var errorOverlay: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(Color.appPrimary)

            VStack(spacing: 12) {
                Text("Unable to load subscription options")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                if let loadError {
                    Text(loadError)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
            }

            Spacer()

            VStack(spacing: 12) {
                OnboardingLiquidGlassButton(title: "Retry") {
                    Task { await loadOffering() }
                }
                OnboardingLiquidGlassButton(
                    title: "Continue without subscription",
                    tint: Color.white.opacity(0.18)
                ) {
                    // Same escape hatch as the RN "skip" button — keeps the
                    // user moving when the network is down so onboarding
                    // can't strand them on a dead paywall.
                    dismissWithoutPurchase("plans_unavailable")
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }

    // MARK: - Logic

    /// The user is leaving without buying — the exact moment the 3-hour hold on
    /// their picks becomes a live countdown they can watch from outside the app.
    /// Starting the Live Activity here (rather than inside `CustomPaywallView`)
    /// covers the legacy-template and plans-unavailable exits too, and keeps the
    /// purchase path — which ENDS the activity — cleanly separate.
    private func dismissWithoutPurchase(_ reason: String) {
        PicksExpiryService.shared.startLiveActivity(reason: reason)
        onUserDismissed()
    }

    private func loadOffering() async {
        isLoadingOffering = true
        loadError = nil
        timedOut = false

        offering = nil
        defer { isLoadingOffering = false }
        if revenueCat.isPro && !isDebugPreview { onUserDismissed(); return }
        do {
            let fetched = try await revenueCat.fetchOffering(forPlacement: RevenueCatService.Placement.onboarding)
            guard !Task.isCancelled else { return }
            switch PaywallPlacementRoute.resolve(
                offeringID: fetched?.identifier,
                tieredEnabled: TieredPaywallConfiguration.enabled,
                catalogReady: fetched?.metadata["tiered_catalog_ready"] as? Bool == true
            ) {
            case .none:
                // Respect an intentional No Offering without substituting a paywall.
                onUserDismissed()
            case .unavailable:
                loadError = "These plans are not available yet. Please try again later."
            case .legacy, .tiered:
                offering = fetched
            }
        } catch {
            guard !Task.isCancelled else { return }
            loadError = "Couldn't reach the subscription service. Check your connection and try again."
        }
    }

    /// Safety watchdog — if the offering fetch hasn't finished within 10s,
    /// flip into the error/retry surface so the user isn't trapped behind a
    /// spinner. Matches the RN `setTimeout(() => setTimedOut(true), 10000)`.
    private func startTimeoutWatchdog() async {
        try? await Task.sleep(nanoseconds: 10_000_000_000)
        guard !Task.isCancelled else { return }
        guard isLoadingOffering && offering == nil else { return }
        timedOut = true
        isLoadingOffering = false
        if loadError == nil {
            loadError = "Subscription options are taking longer than expected to load."
        }
    }

    private func finalize(transaction: StoreTransaction?, customerInfo: CustomerInfo) async {
        isFinalizing = true
        // Trusted refresh from RC servers — `RevenueCatStore.refreshCustomerInfo`
        // is allowed to flip granted/denied (the trust-downgrade guard only
        // protects against stream updates), so the rest of the app sees the
        // new entitlement immediately after this returns.
        await revenueCat.refreshCustomerInfo()

        // Fan out Meta analytics so ad-network LTV / Subscribe events fire
        // before the user is dropped into the main app. Best-effort — never
        // blocks the dismissal. Deduped by order id inside the tracker, so a
        // StoreKit-observer catch-up for the same purchase is a no-op.
        PaywallConversionTracker.shared.trackConversion(
            source: "post_onboarding",
            transaction: transaction,
            customerInfo: customerInfo,
            package: nil,
            offering: offering
        )

        // Paid — the hold is moot. Clears the window AND pulls any Live
        // Activity a previous dismissal left on the Lock Screen, so a new
        // subscriber is never chased by a countdown they already answered.
        PicksExpiryService.shared.reconcile(isPro: true)

        isFinalizing = false
        onUserDismissed()
    }
}
