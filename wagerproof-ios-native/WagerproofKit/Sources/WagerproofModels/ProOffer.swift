import Foundation

/// The single paid membership. Monthly and annual unlock the same full access.
/// Identifiers are permanent and deliberately outside the `tiers` product
/// prefix, so older builds and the server treat a buyer as a full Pro member.
public enum ProOffer {
    public static let offeringID = "wagerproof_pro_v1"
    public static let trialDays = 7

    public enum Period: String, CaseIterable, Sendable {
        case monthly, annual

        public var packageID: String { self == .monthly ? "$rc_monthly" : "$rc_annual" }
        public var productID: String { "com.wagerproof.mobile.pro.\(self == .monthly ? "monthly" : "yearly")" }
        /// US reference prices. Store prices are always read from StoreKit; these
        /// only confirm that the advertised web saving is still true.
        public var usdCents: Int { self == .monthly ? 2999 : 23999 }
        public var webUSDCents: Int { self == .monthly ? 2399 : 19199 }
        public var suffix: String { self == .monthly ? "/mo" : "/yr" }
    }

    public static func usd(_ cents: Int) -> String {
        String(format: "$%d.%02d", cents / 100, cents % 100)
    }

    /// Whole-percent saving, or nil when there is nothing true to advertise.
    public static func savingsPercent(price: Decimal, comparedWith reference: Decimal) -> Int? {
        guard price > 0, reference > price else { return nil }
        let percent = Int(NSDecimalNumber(decimal: (1 - price / reference) * 100).doubleValue.rounded())
        return percent > 0 ? percent : nil
    }

    /// Web saving against paying monthly in the app.
    public static func webSavingsPercent(_ period: Period) -> Int? {
        let months = period == .monthly ? 1 : 12
        return savingsPercent(price: Decimal(period.webUSDCents), comparedWith: Decimal(Period.monthly.usdCents * months))
    }

    public static func purchaseLabel(trial: Bool) -> String {
        trial ? "Start free trial with Apple" : "Continue with Apple"
    }

    /// One accurate billing line for the choices actually on screen.
    /// - Parameters:
    ///   - trial: the App Store confirmed this customer's free week.
    ///   - webPrice: nil when web checkout is hidden.
    ///   - webTrial: the customer has no earlier subscription of any kind.
    public static func billingLine(period: Period, price: String, trial: Bool, webPrice: String?, webTrial: Bool) -> String {
        let native = price + period.suffix
        let web = webPrice.map { $0 + period.suffix + " via Stripe" }
        guard period == .monthly, trial else {
            return "Billed today at " + [native, web].compactMap { $0 }.joined(separator: " or ")
        }
        guard let web else { return "\(trialDays) days free, then \(native)" }
        return webTrial
            ? "\(trialDays) days free, then \(native) or \(web)"
            : "\(trialDays) days free, then \(native). \(web), billed today"
    }
}

/// Buying again while another store still bills the customer would charge twice.
public enum ProPurchaseConflict: Equatable, Sendable {
    public enum BillingStore: Equatable, Sendable { case apple, google, web, other }

    /// Apple moves a customer between plans in one subscription group, so an
    /// existing Apple plan is an upgrade. Every other store needs its own change.
    public static func blocksApplePurchase(activeStore: BillingStore?) -> Bool {
        guard let activeStore else { return false }
        return activeStore != .apple
    }

    /// Web checkout can never replace an existing plan from any store.
    public static func blocksWebPurchase(activeStore: BillingStore?) -> Bool { activeStore != nil }
}
