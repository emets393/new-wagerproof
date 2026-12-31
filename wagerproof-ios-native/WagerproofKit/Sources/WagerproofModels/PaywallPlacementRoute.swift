/// Renderer selection after RevenueCat resolves a placement for the customer.
/// Flags can disable the new catalog, but cannot enroll someone in its audience.
public enum PaywallPlacementRoute: Equatable, Sendable {
    case none, unavailable, legacy, tiered, pro

    public static func resolve(offeringID: String?, tieredEnabled: Bool, catalogReady: Bool, proCatalogReady: Bool = false) -> Self {
        guard let offeringID else { return .none }
        // The Pro offering never falls back to an older renderer, which would
        // show its products without the trial and renewal disclosures.
        if offeringID == ProOffer.offeringID { return proCatalogReady ? .pro : .unavailable }
        guard offeringID == "wagerproof_tiers_v1" else { return .legacy }
        return tieredEnabled && catalogReady ? .tiered : .unavailable
    }
}
