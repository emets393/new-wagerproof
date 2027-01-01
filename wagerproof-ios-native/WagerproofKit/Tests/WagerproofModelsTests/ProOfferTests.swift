import XCTest
@testable import WagerproofModels

final class ProOfferTests: XCTestCase {
    func testPermanentIdentifiers() {
        XCTAssertEqual(ProOffer.offeringID, "wagerproof_pro_v1")
        XCTAssertEqual(ProOffer.Period.monthly.packageID, "$rc_monthly")
        XCTAssertEqual(ProOffer.Period.annual.packageID, "$rc_annual")
        XCTAssertEqual(ProOffer.Period.monthly.productID, "com.wagerproof.mobile.pro.monthly")
        XCTAssertEqual(ProOffer.Period.annual.productID, "com.wagerproof.mobile.pro.yearly")
    }

    func testBuyersAreFullProAndNeverEnrolledInTiers() {
        let products = Set(ProOffer.Period.allCases.map(\.productID))
        XCTAssertEqual(SubscriptionTier.resolve(activeEntitlementIDs: ["WagerProof Pro"]), .pro)
        XCTAssertFalse(SubscriptionTier.isTieredCustomer(productIDs: products, entitlementIDs: ["WagerProof Pro"]))
    }

    func testAdvertisedSavings() {
        XCTAssertEqual(ProOffer.savingsPercent(price: 239.99, comparedWith: 29.99 * 12), 33)
        XCTAssertEqual(ProOffer.webSavingsPercent(.monthly), 20)
        XCTAssertEqual(ProOffer.webSavingsPercent(.annual), 47)
        XCTAssertNil(ProOffer.savingsPercent(price: 30, comparedWith: 30))
        XCTAssertNil(ProOffer.savingsPercent(price: 0, comparedWith: 30))
    }

    func testWebPricesAreTwentyPercentOff() {
        for period in ProOffer.Period.allCases {
            XCTAssertEqual(period.webUSDCents, Int((Double(period.usdCents) * 0.8).rounded()))
        }
    }

    func testBillingLineWhenBothTrialsApply() {
        XCTAssertEqual(
            ProOffer.billingLine(period: .monthly, price: "$29.99", trial: true, webPrice: "$23.99", webTrial: true),
            "7 days free, then $29.99/mo or $23.99/mo via Stripe"
        )
    }

    func testIneligibleCustomerIsNeverPromisedATrial() {
        let line = ProOffer.billingLine(period: .monthly, price: "$29.99", trial: false, webPrice: "$23.99", webTrial: false)
        XCTAssertEqual(line, "Billed today at $29.99/mo or $23.99/mo via Stripe")
        XCTAssertFalse(line.contains("free"))
        XCTAssertEqual(ProOffer.purchaseLabel(trial: false), "Continue with Apple")
    }

    func testWebChargeTodayIsDisclosedWhenOnlyAppleOffersTheTrial() {
        let line = ProOffer.billingLine(period: .monthly, price: "$29.99", trial: true, webPrice: "$23.99", webTrial: false)
        XCTAssertTrue(line.hasSuffix("$23.99/mo via Stripe, billed today"))
    }

    func testAnnualNeverMentionsATrial() {
        XCTAssertEqual(
            ProOffer.billingLine(period: .annual, price: "$239.99", trial: true, webPrice: "$191.99", webTrial: true),
            "Billed today at $239.99/yr or $191.99/yr via Stripe"
        )
        XCTAssertEqual(
            ProOffer.billingLine(period: .annual, price: "$239.99", trial: false, webPrice: nil, webTrial: false),
            "Billed today at $239.99/yr"
        )
    }

    func testDoubleSubscriptionsAreBlocked() {
        XCTAssertFalse(ProPurchaseConflict.blocksApplePurchase(activeStore: nil))
        XCTAssertFalse(ProPurchaseConflict.blocksApplePurchase(activeStore: .apple))
        for store in [ProPurchaseConflict.BillingStore.web, .google, .other] {
            XCTAssertTrue(ProPurchaseConflict.blocksApplePurchase(activeStore: store))
        }
        XCTAssertFalse(ProPurchaseConflict.blocksWebPurchase(activeStore: nil))
        XCTAssertTrue(ProPurchaseConflict.blocksWebPurchase(activeStore: .apple))
        XCTAssertTrue(ProPurchaseConflict.blocksWebPurchase(activeStore: .web))
    }
}
