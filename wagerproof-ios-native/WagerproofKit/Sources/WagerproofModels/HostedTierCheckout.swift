import Foundation

/// Identified RevenueCat checkout. The hosted link owns prices. Pass a package
/// to open the plan the customer already chose.
public enum HostedTierCheckout {
    public static func url(baseURL: String?, appUserID: String, authenticatedUserID: UUID, packageID: String? = nil) -> URL? {
        guard appUserID == authenticatedUserID.uuidString.lowercased(),
              let baseURL,
              var components = URLComponents(string: baseURL),
              components.scheme == "https", components.host == "pay.rev.cat",
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil, components.fragment == nil else { return nil }
        let segments = components.path.split(separator: "/")
        guard segments.count == 1, !segments[0].isEmpty else { return nil }
        components.path = "/\(segments[0])/\(appUserID)"
        // Match the USD prices used for the advertised web discount.
        // Without package_id RevenueCat displays every web plan option.
        components.queryItems = [URLQueryItem(name: "currency", value: "USD")]
            + (packageID.map { [URLQueryItem(name: "package_id", value: $0)] } ?? [])
        return components.url
    }
}
