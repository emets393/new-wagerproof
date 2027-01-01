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
// Every renderer has a close action. The debug preview labels it explicitly.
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
    /// after a successful purchase/restore, when the
    /// close button is tapped, OR when the skip fallback is used. The host
    /// flips its own `paywallDismissed` flag, which drops the
    /// `fullScreenCover` binding to `false` and animates the cover away.
    /// Lifting this state out of the paywall avoids the blank-modal trap
    /// where flipping a local `dismissed` flag would render `EmptyView()`
    /// behind a cover the host doesn't know to close.
    let onUserDismissed: () -> Void

    /// Secret Settings uses a labeled DEBUG close control.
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
                ProPaywallView(
                    preview: true,
                    source: "post_onboarding",
                    placementID: RevenueCatService.Placement.onboarding,
                    onRequestClose: { dismissWithoutPurchase("preview_close") }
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
            // Route dismissal through the explicit close action.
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

    /// Remote renderer switch (offering metadata `custom_paywall_enabled`).
    /// Absent key = custom paywall; explicit `false` = legacy RC template.
    private var customPaywallEnabled: Bool {
        (offering?.metadata["custom_paywall_enabled"] as? Bool) ?? true
    }

    private var isShowingCustomPaywall: Bool {
        (customPaywallEnabled || [TieredPaywallConfiguration.offeringID, ProOffer.offeringID].contains(offering?.identifier)) && offering != nil && !isLoadingOffering && loadError == nil
    }

    @ViewBuilder
    private var paywallSurface: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let offering, !isLoadingOffering, loadError == nil {
                if offering.identifier == ProOffer.offeringID {
                    ProPaywallView(
                        source: "post_onboarding",
                        placementID: RevenueCatService.Placement.onboarding,
                        offering: offering,
                        onPurchaseFinalized: { transaction, info in
                            Task { await finalize(transaction: transaction, customerInfo: info) }
                        },
                        onRequestClose: { dismissWithoutPurchase("pro_close") }
                    )
                } else if offering.identifier == TieredPaywallConfiguration.offeringID {
                    TieredPaywallView(
                        allowClose: true,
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
                        allowClose: true,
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
                    PaywallView(offering: offering, displayCloseButton: false)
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

            // Custom and tiered renderers supply their own close control.
            if !isShowingCustomPaywall && !isFinalizing {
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
                catalogReady: fetched?.metadata["tiered_catalog_ready"] as? Bool == true,
                proCatalogReady: fetched?.metadata["pro_catalog_ready"] as? Bool == true
            ) {
            case .none:
                // Respect an intentional No Offering without substituting a paywall.
                onUserDismissed()
            case .unavailable:
                loadError = "These plans are not available yet. Please try again later."
            case .legacy, .tiered, .pro:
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
