import Foundation

/// A newer App Store release than the one running.
public struct AppUpdate: Equatable, Identifiable, Sendable {
    public let version: String
    public let currentVersion: String
    /// The App Store's "What's New" text, when it has one.
    public let releaseNotes: String?
    public let storeURL: URL

    public var id: String { version }

    public init(version: String, currentVersion: String, releaseNotes: String?, storeURL: URL) {
        self.version = version
        self.currentVersion = currentVersion
        self.releaseNotes = releaseNotes
        self.storeURL = storeURL
    }
}

/// Asks the App Store what the newest release is, so the "update available"
/// prompt needs no backend flag that someone has to remember to bump on every
/// release. See `.claude/docs/37_app_update_prompt.md`.
public enum AppUpdateService {
    private static let suppressedKey = "appUpdate.suppressedVersion"
    private static let lastCheckKey = "appUpdate.lastCheck"

    private struct Lookup: Decodable {
        struct App: Decodable {
            let version: String
            let trackId: Int
            let releaseNotes: String?
        }
        let results: [App]
    }

    /// The newer release, or nil when the app is current, the user asked not to
    /// be told about this release, or the lookup failed. A failed lookup is
    /// silent on purpose: an update prompt is never worth an error on launch.
    public static func availableUpdate(
        bundleId: String? = Bundle.main.bundleIdentifier,
        currentVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
        defaults: UserDefaults = .standard
    ) async -> AppUpdate? {
        guard let bundleId, let currentVersion,
              var parts = URLComponents(string: "https://itunes.apple.com/lookup") else { return nil }
        parts.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleId),
            // The lookup is cached hard at the edge; a changing value gets a fresh answer.
            URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970 / 3600))),
        ]
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let app = (try? JSONDecoder().decode(Lookup.self, from: data))?.results.first,
              isNewer(app.version, than: currentVersion),
              defaults.string(forKey: suppressedKey) != app.version,
              let store = URL(string: "https://apps.apple.com/app/id\(app.trackId)") else { return nil }
        return AppUpdate(version: app.version, currentVersion: currentVersion,
                         releaseNotes: app.releaseNotes, storeURL: store)
    }

    /// "Stop showing this to me". Scoped to this one release: the next release
    /// prompts again, otherwise one tap would hide every future update forever.
    public static func stopShowing(_ update: AppUpdate, defaults: UserDefaults = .standard) {
        defaults.set(update.version, forKey: suppressedKey)
    }

    /// True at most once every `interval`, so coming back to the app all day
    /// does not mean a lookup each time.
    public static func shouldCheck(now: Date = Date(), interval: TimeInterval = 6 * 3600,
                                   defaults: UserDefaults = .standard) -> Bool {
        let last = defaults.double(forKey: lastCheckKey)
        guard now.timeIntervalSince1970 - last >= interval else { return false }
        defaults.set(now.timeIntervalSince1970, forKey: lastCheckKey)
        return true
    }

    /// Numeric, part by part: 3.10.0 is newer than 3.9.2, and 3.6 equals 3.6.0.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
