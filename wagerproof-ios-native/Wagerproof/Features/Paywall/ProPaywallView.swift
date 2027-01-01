import SwiftUI
import StoreKit
import RevenueCat
import WagerproofDesign
import WagerproofServices
import WagerproofStores
import WagerproofModels

/// The single WagerProof Pro membership, billed monthly or annually.
/// Design reference: docs/wagerproof-pro/iPhone.
///
/// Prices always come from StoreKit. A trial is only shown after the App Store
/// confirms this customer is eligible, and is checked again before purchase so
/// a promised free week can never turn into an immediate charge.
struct ProPaywallView: View {
    var preview = false
    var source = "generic_feature"
    var placementID = RevenueCatService.Placement.genericFeature
    var offering: Offering?
    var onPurchaseFinalized: (StoreTransaction?, CustomerInfo) -> Void = { _, _ in }
    var onRequestClose: () -> Void = {}

    @Environment(AuthStore.self) private var auth
    @Environment(RevenueCatStore.self) private var revenueCat
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var period = ProOffer.Period.monthly
    @State private var trialEligible = false
    @State private var storefrontIsUS = false
    @State private var busy = false
    @State private var loading = true
    @State private var awaitingBrowser = false
    @State private var message: String?
    @State private var managementURL: URL?
    @State private var reaction = 0
    @State private var checkoutHeight: CGFloat = 250

    private static let mint = Color(red: 0.53, green: 0.965, blue: 0.663)
    private static let background = Color(red: 0.035, green: 0.043, blue: 0.047)
    private static let secondary = Color(red: 0.694, green: 0.733, blue: 0.722)
    private static let mascot = Color(red: 0.537, green: 0.506, blue: 1)

    /// US App Store listing, verified 2026-12-31. Refresh with each release.
    private static let rating = 4.7
    private static let ratingCount = 206
    private static let reviews: [(quote: String, author: String)] = [
        ("So much information to help you make better decisions.", "EveeD525"),
        ("…it takes complicated data and makes it easy to read…", "SpaceGuy4"),
        ("…tons of data for every game…", "Esoler393"),
    ]

    // MARK: - Catalog

    private var catalogReady: Bool {
        offering?.identifier == ProOffer.offeringID && offering?.metadata["pro_catalog_ready"] as? Bool == true
    }

    private func package(_ item: ProOffer.Period) -> Package? {
        guard catalogReady else { return nil }
        return offering?.availablePackages.first {
            $0.identifier == item.packageID && $0.storeProduct.productIdentifier == item.productID
        }
    }

    private func price(_ item: ProOffer.Period) -> String {
        package(item)?.storeProduct.localizedPriceString ?? (preview ? ProOffer.usd(item.usdCents) : "—")
    }

    private var annualSavings: Int? {
        if preview { return ProOffer.savingsPercent(price: Decimal(ProOffer.Period.annual.usdCents), comparedWith: Decimal(ProOffer.Period.monthly.usdCents * 12)) }
        guard let annual = package(.annual)?.storeProduct, let monthly = package(.monthly)?.storeProduct,
              annual.currencyCode == monthly.currencyCode else { return nil }
        return ProOffer.savingsPercent(price: annual.price, comparedWith: monthly.price * 12)
    }

    private var showsTrial: Bool { period == .monthly && trialEligible }

    // MARK: - Existing plans

    private var activeStore: ProPurchaseConflict.BillingStore? {
        guard let info = revenueCat.customerInfo,
              let tier = RevenueCatService.shared.subscriptionTier(info),
              let entitlement = info.entitlements.active[tier.entitlementID] else { return nil }
        switch entitlement.store {
        case .appStore, .macAppStore: return .apple
        case .playStore: return .google
        case .stripe, .rcBilling: return .web
        default: return .other
        }
    }

    // MARK: - Stripe

    private var hostedCheckoutURL: URL? {
        guard RevenueCatService.shared.isConfigured, case .authenticated(let userID) = auth.phase else { return nil }
        return HostedTierCheckout.url(
            baseURL: offering?.metadata["pro_hosted_web_url"] as? String,
            appUserID: Purchases.shared.appUserID,
            authenticatedUserID: userID,
            packageID: period.packageID
        )
    }

    /// Hidden unless every condition is certain: US storefront, a verified web
    /// catalog, the exact reference price, and no plan already being billed.
    private var showsStripe: Bool {
        if preview { return true }
        guard storefrontIsUS, catalogReady, offering?.metadata["pro_hosted_web_ready"] as? Bool == true,
              hostedCheckoutURL != nil, !ProPurchaseConflict.blocksWebPurchase(activeStore: activeStore),
              let product = package(period)?.storeProduct else { return false }
        return product.currencyCode == "USD" && product.price == Decimal(period.usdCents) / 100
    }

    /// The web trial is for people who have never subscribed anywhere.
    private var webTrialEligible: Bool {
        preview || revenueCat.customerInfo?.allPurchasedProductIdentifiers.isEmpty == true
    }

    private var billingLine: String {
        guard preview || package(period) != nil else { return " " }
        return ProOffer.billingLine(
            period: period, price: price(period), trial: trialEligible,
            webPrice: showsStripe ? ProOffer.usd(period.webUSDCents) : nil, webTrial: webTrialEligible
        )
    }

    // MARK: - Body

    var body: some View {
        ZStack(alignment: .bottom) {
            Self.background.ignoresSafeArea()
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(spacing: 0) {
                        hero
                        benefits.padding(.top, 20).padding(.bottom, 22)
                        Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
                        reviews(scroller)
                        if !preview && !loading && !catalogReady { unavailable }
                    }
                    .padding(.horizontal, 17)
                    .padding(.bottom, checkoutHeight + 14)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("proPaywall.scroll")
            }
            checkout
        }
        .overlay(alignment: .topTrailing) { closeButton }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(busy)
        .alert("WagerProof Pro", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil; managementURL = nil } })) {
            if let managementURL { Button("Manage plan") { openURL(managementURL) } }
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
        .task { await load() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                storefrontIsUS = await StoreKit.Storefront.current?.countryCode == "USA"
                if awaitingBrowser { await reconcileBrowser() }
            }
        }
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .bold))
                .frame(width: 32, height: 32)
                .background(Color.black.opacity(0.7), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.19)))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .padding(.trailing, 8).padding(.top, 4)
        .accessibilityLabel("Close paywall")
        .accessibilityHint("Continue with free access")
        .accessibilityIdentifier("proPaywall.close")
    }

    private var hero: some View {
        VStack(spacing: 8) {
            (Text("Wager").foregroundColor(.white) + Text("Proof").foregroundColor(Color(red: 0, green: 0.902, blue: 0.463)))
                .font(.system(size: 36, weight: .heavy)).tracking(-1.8)
            HStack(spacing: 10) {
                rule(from: .leading)
                Text("PRO").font(.system(size: 13, weight: .bold)).tracking(3)
                    .foregroundStyle(Color(red: 0.757, green: 1, blue: 0.859))
                rule(from: .trailing)
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 10, y: 2)
        .padding(.top, 34)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("WagerProof Pro")
        .accessibilityAddTraits(.isHeader)
        .background(alignment: .top) {
            Image("ProPaywallHero").resizable().scaledToFill()
                .frame(height: 250).frame(maxWidth: .infinity)
                .opacity(0.6)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.1), .init(color: .clear, location: 0.9)], startPoint: .top, endPoint: .bottom))
                .overlay(RadialGradient(colors: [Color(red: 0.012, green: 0.086, blue: 0.06).opacity(0.95), .clear], center: .center, startRadius: 10, endRadius: 190))
                .padding(.horizontal, -40)
                .offset(y: -70)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func rule(from edge: HorizontalEdge) -> some View {
        let green = Color(red: 0.44, green: 0.953, blue: 0.6).opacity(0.7)
        return LinearGradient(colors: edge == .leading ? [.clear, green] : [green, .clear], startPoint: .leading, endPoint: .trailing)
            .frame(width: 34, height: 1)
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 16) {
            benefit("Build your own agents", "Set their sports, markets and strategy.") {
                Button { reaction += 1 } label: {
                    AgentMascot(index: 7, color: Self.mascot, size: 54, mode: .featured, reaction: reaction)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Make the agent react")
            }
            benefit("Get daily picks on autopilot", "See the reasoning behind each pick.") {
                Image("ProPaywallPicks").resizable().scaledToFit().accessibilityHidden(true)
            }
            benefit("Copy top winning agents globally", "Use their setup or customize it.") {
                Image("ProPaywallAgents").resizable().scaledToFit().accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func benefit(_ title: String, _ detail: String, @ViewBuilder art: () -> some View) -> some View {
        HStack(spacing: 14) {
            art().frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(.callout, weight: .semibold))
                Text(detail).font(.system(.footnote)).foregroundStyle(Self.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    private func reviews(_ scroller: ScrollViewProxy) -> some View {
        VStack(spacing: 9) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { scroller.scrollTo("reviews.end", anchor: .bottom) }
            } label: {
                HStack(spacing: 9) {
                    Text(Self.rating.formatted()).font(.system(size: 19, weight: .bold))
                    stars
                    Text("\(Self.ratingCount) App Store ratings").font(.system(size: 13, weight: .medium)).foregroundStyle(Self.secondary)
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Self.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 53)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(Self.rating.formatted()) out of 5 from \(Self.ratingCount) App Store ratings. Read reviews")
            ForEach(Self.reviews, id: \.author) { review in
                VStack(alignment: .leading, spacing: 10) {
                    Text("“\(review.quote)”").font(.system(.callout)).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text(review.author).fontWeight(.medium)
                        Spacer()
                        Text("App Store").foregroundStyle(Self.secondary)
                    }
                    .font(.system(.caption))
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 0.075, green: 0.09, blue: 0.094), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.07)))
                .accessibilityElement(children: .combine)
            }
            Link("View on the US App Store", destination: URL(string: "https://apps.apple.com/us/app/id6757089957")!)
                .font(.system(.caption)).foregroundStyle(Self.secondary)
                .frame(minHeight: 34)
                .id("reviews.end")
        }
    }

    /// Clips the gold row to the true rating instead of rounding up to five.
    private var stars: some View {
        let row = HStack(spacing: 2) { ForEach(0..<5, id: \.self) { _ in Image(systemName: "star.fill").font(.system(size: 14)) } }
        return row.foregroundStyle(Color(red: 0.384, green: 0.341, blue: 0.224))
            .overlay {
                row.foregroundStyle(Color(red: 1, green: 0.808, blue: 0.349)).mask(alignment: .leading) {
                    GeometryReader { Rectangle().frame(width: $0.size.width * Self.rating / 5) }
                }
            }
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            Text("Subscription options could not be loaded.").font(.system(.subheadline))
            Button("Try again") { Task { await load() } }.font(.system(.subheadline, weight: .semibold))
            Button("Continue with free access", action: close).font(.system(.subheadline))
        }
        .padding(.vertical, 18)
    }

    // MARK: - Checkout

    private var checkout: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                planCard(.monthly, title: "Monthly", tag: trialEligible ? "\(ProOffer.trialDays) days free" : nil)
                planCard(.annual, title: "Annual", tag: annualSavings.map { "Save \($0)%" })
            }
            Button { Task { await buy() } } label: {
                Text(busy ? "Processing…" : ProOffer.purchaseLabel(trial: showsTrial))
                    .font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(Color(red: 0.027, green: 0.086, blue: 0.055))
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(LinearGradient(colors: [Color(red: 0.635, green: 0.969, blue: 0.663), Color(red: 0.412, green: 0.937, blue: 0.62)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(busy || (!preview && (loading || package(period) == nil)))
            .opacity(!preview && package(period) == nil ? 0.5 : 1)
            .accessibilityHint(billingLine)
            .accessibilityIdentifier("proPaywall.continue")
            .padding(.top, 10)
            if showsStripe { stripeButton.padding(.top, 7) }
            Text(billingLine)
                .font(.system(size: 12.5)).foregroundStyle(Color(red: 0.8, green: 0.84, blue: 0.82))
                .multilineTextAlignment(.center).minimumScaleFactor(0.75).lineLimit(2)
                .frame(maxWidth: .infinity)
                .padding(.top, 9)
                .accessibilityIdentifier("proPaywall.billing")
            Text("Renews automatically until canceled in your App Store settings.")
                .font(.system(size: 10.5)).foregroundStyle(Self.secondary.opacity(0.85))
                .multilineTextAlignment(.center).padding(.top, 2)
            HStack(spacing: 18) {
                Link("Terms", destination: URL(string: "https://wagerproof.bet/terms-and-conditions")!)
                Link("Privacy", destination: URL(string: "https://wagerproof.bet/privacy-policy")!)
                Button("Restore purchases") { Task { await restore() } }.disabled(busy)
            }
            .font(.system(size: 12)).foregroundStyle(Self.secondary)
            .frame(minHeight: 30)
        }
        .padding(.horizontal, 17).padding(.top, 20).padding(.bottom, 4)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                .fill(Color(red: 0.055, green: 0.067, blue: 0.067).opacity(reduceTransparency ? 1 : 0.97))
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24).strokeBorder(.white.opacity(0.13))
                }
                .shadow(color: .black.opacity(0.45), radius: 18, y: -8)
                .ignoresSafeArea(edges: .bottom)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { checkoutHeight = $0 }
    }

    private func planCard(_ item: ProOffer.Period, title: String, tag: String?) -> some View {
        let selected = item == period
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { period = item }
            record("paywall_plan_selected")
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 4)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(selected ? Color(red: 0.039, green: 0.145, blue: 0.086) : .gray, Self.mint)
                }
                (Text(price(item)).font(.system(size: 21, weight: .bold)) + Text(item.suffix).font(.system(size: 12.5)))
                    .lineLimit(1).minimumScaleFactor(0.6).monospacedDigit()
            }
            .padding(.horizontal, 12).padding(.top, 13).padding(.bottom, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color(red: 0.067, green: 0.153, blue: 0.114) : Color(red: 0.098, green: 0.11, blue: 0.118), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Self.mint : .white.opacity(0.14), lineWidth: selected ? 1.5 : 1))
            .overlay(alignment: .topLeading) {
                if let tag {
                    Text(tag.uppercased()).font(.system(size: 10, weight: .heavy)).tracking(0.3).lineLimit(1)
                        .foregroundStyle(selected ? Color(red: 0.055, green: 0.196, blue: 0.106) : Color(red: 0.627, green: 1, blue: 0.753))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(selected ? Self.mint : Color(red: 0.141, green: 0.286, blue: 0.204), in: RoundedRectangle(cornerRadius: 6))
                        .offset(x: 12, y: -10)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, price(item) + (item == .monthly ? " per month" : " per year"), tag].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("proPaywall.\(item.rawValue)")
    }

    private var stripeButton: some View {
        Button { Task { await continueInBrowser() } } label: {
            HStack(spacing: 6) {
                Text("Pay with").font(.system(size: 15, weight: .semibold))
                Image("StripeWordmark").resizable().scaledToFit().frame(width: 46, height: 20)
                if let percent = ProOffer.webSavingsPercent(period) {
                    Text("Save \(percent)%").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(red: 0.8, green: 0.77, blue: 1))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color(red: 0.22, green: 0.19, blue: 0.353), in: RoundedRectangle(cornerRadius: 6))
                }
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(red: 0.7, green: 0.67, blue: 0.9))
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(Color(red: 0.114, green: 0.114, blue: 0.149), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(red: 0.255, green: 0.243, blue: 0.333)))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pay with Stripe, \(ProOffer.usd(period.webUSDCents)) \(period == .monthly ? "per month" : "per year")")
        .accessibilityHint("Opens secure checkout in your browser")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("proPaywall.stripe")
    }

    // MARK: - Actions

    private func close() {
        record("paywall_dismissed")
        onRequestClose()
    }

    private func load() async {
        loading = true
        defer { loading = false }
        if preview { trialEligible = true; return }
        storefrontIsUS = await StoreKit.Storefront.current?.countryCode == "USA"
        guard RevenueCatService.shared.isConfigured, catalogReady else { return }
        trialEligible = await confirmTrialEligibility()
        AnalyticsService.shared.track("paywall_presented", properties: [
            "source": source, "placement": placementID, "variant": "pro_v1", "trial_eligible": trialEligible,
        ])
        PaywallConversionTracker.shared.trackPaywallView(source: source, offering: offering)
    }

    /// Anything other than a definite yes for a seven-day free trial is a no.
    private func confirmTrialEligibility() async -> Bool {
        guard let monthly = package(.monthly),
              let intro = monthly.storeProduct.introductoryDiscount, intro.paymentMode == .freeTrial else { return false }
        let days = switch intro.subscriptionPeriod.unit {
        case .day: intro.subscriptionPeriod.value
        case .week: intro.subscriptionPeriod.value * 7
        default: 0
        }
        guard days == ProOffer.trialDays else { return false }
        return await Purchases.shared.checkTrialOrIntroDiscountEligibility(packages: [monthly])[monthly]?.status == .eligible
    }

    private func record(_ event: String) {
        guard !preview else { return }
        AnalyticsService.shared.track(event, properties: [
            "source": source, "variant": "pro_v1", "plan": "pro", "yearly": period == .annual, "trial": showsTrial,
        ])
    }

    private func buy() async {
        if preview { message = "Design preview. No purchase was started."; return }
        guard !busy, let selected = package(period) else { return }
        guard !ProPurchaseConflict.blocksApplePurchase(activeStore: activeStore) else {
            managementURL = revenueCat.customerInfo?.managementURL
            message = "Your current plan is billed outside the App Store. Cancel it there first so you aren't charged twice, then come back to upgrade."
            return
        }
        busy = true
        defer { busy = false }
        // Eligibility can change after this screen opened. Show the new terms
        // and let the customer decide again rather than charging unexpectedly.
        if showsTrial, await !confirmTrialEligibility() {
            trialEligible = false
            message = "The free trial is no longer available on this Apple account. Monthly is \(price(.monthly)), billed today."
            return
        }
        record("paywall_checkout_started")
        PaywallConversionTracker.shared.trackCheckoutStarted(source: source, package: selected)
        do {
            let result = try await Purchases.shared.purchase(package: selected)
            guard !result.userCancelled else { record("paywall_purchase_cancelled"); return }
            guard RevenueCatService.shared.hasProEntitlement(result.customerInfo) else {
                message = "Your purchase is processing. Restore purchases to refresh your access."
                return
            }
            await revenueCat.refreshCustomerInfo()
            PaywallConversionTracker.shared.trackConversion(source: source, transaction: result.transaction, customerInfo: result.customerInfo, package: selected, offering: offering)
            record("paywall_converted")
            finish(result.transaction, result.customerInfo)
        } catch {
            switch (error as NSError).asErrorCode {
            case .purchaseCancelledError:
                record("paywall_purchase_cancelled")
            case .paymentPendingError:
                record("paywall_purchase_pending")
                message = "Your purchase is waiting for approval. Pro unlocks as soon as it is approved."
            default:
                record("paywall_purchase_failed")
                message = error.localizedDescription
            }
        }
    }

    private func restore() async {
        if preview { message = "Restore is available with the live subscription catalog."; return }
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            record("paywall_restore_tapped")
            let info = try await Purchases.shared.restorePurchases()
            await revenueCat.refreshCustomerInfo()
            if RevenueCatService.shared.hasProEntitlement(info) || revenueCat.isPro {
                record("paywall_restore_completed")
                finish(nil, info)
            } else if let tier = RevenueCatService.shared.subscriptionTier(info) {
                message = "Your WagerProof \(tier.title) plan was restored. Upgrade to Pro for full access."
            } else {
                message = "No active WagerProof subscription was found for this Apple account."
            }
        } catch { message = error.localizedDescription }
    }

    private func continueInBrowser() async {
        if preview { message = "Design preview. Web checkout was not opened."; return }
        storefrontIsUS = await StoreKit.Storefront.current?.countryCode == "USA"
        guard showsStripe, let url = hostedCheckoutURL else { return }
        record("paywall_web_checkout_tapped")
        awaitingBrowser = true
        openURL(url) { accepted in
            if !accepted {
                awaitingBrowser = false
                message = "Your browser could not be opened. Please try again."
            }
        }
    }

    /// Returning from the browser proves nothing. Only a fresh entitlement for
    /// the same signed-in account unlocks Pro.
    private func reconcileBrowser() async {
        guard !busy, RevenueCatService.shared.isConfigured, case .authenticated(let userID) = auth.phase else { return }
        busy = true
        defer { busy = false }
        Purchases.shared.invalidateCustomerInfoCache()
        guard let info = try? await Purchases.shared.customerInfo(),
              Purchases.shared.appUserID == userID.uuidString.lowercased(),
              RevenueCatService.shared.hasProEntitlement(info) else { return }
        awaitingBrowser = false
        await revenueCat.refreshCustomerInfo()
        record("paywall_web_checkout_completed")
        finish(nil, info)
    }

    private func finish(_ transaction: StoreTransaction?, _ info: CustomerInfo) {
        PicksExpiryService.shared.reconcile(isPro: true)
        onPurchaseFinalized(transaction, info)
    }
}
