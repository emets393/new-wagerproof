import Foundation
import Observation
import WagerproofSharedKit

/// Top-level router that drives the root view's phase switch
/// (launching / auth / onboarding / main app). Mirrors RN's
/// `RootNavigator` + `OnboardingGuard` double-check in `app/_layout.tsx`.
@Observable
@MainActor
public final class RootRouter {
    public enum Phase: Equatable {
        case launching
        case unauthenticated
        case onboarding
        case ready
    }

    /// TEMPORARY: hard-bypasses the onboarding wizard so authenticated users
    /// land straight in the app. Added 2026-05-29 to unblock a creator who was
    /// stuck on an onboarding screen during testing. Flip back to `false` (or
    /// delete this flag and restore the plain ternary in `resolve`) to
    /// re-enable onboarding.
    public static let temporarilyDisableOnboarding = true

    /// Set by Secret Settings' "Reset Onboarding" so testers can re-enter the
    /// wizard even while `temporarilyDisableOnboarding` is active. In-memory
    /// only — cleared when onboarding completes; a relaunch falls back to the
    /// bypass, so this can never leak the wizard to real users.
    public private(set) var forceOnboardingForTesting = false

    /// Also set by "Reset Onboarding" — unlike `forceOnboardingForTesting`
    /// (which only re-enters the wizard and clears itself the instant
    /// onboarding completes), this survives into `.ready` so `RootView` can
    /// force `PostOnboardingPaywall` to show even for a Pro/admin tester.
    /// In-memory only; `RootView` calls `clearTestPaywallOverride()` the
    /// moment the paywall is dismissed or purchased, so it never outlives
    /// that single test run.
    public private(set) var testPaywallOverride = false

    public private(set) var phase: Phase = .launching

    /// The deep-link path captured before auth resolved. After auth completes,
    /// the root view replays it via `consumePendingDeepLink()`.
    public private(set) var pendingDeepLinkRoute: DeepLinkRoute?

    /// Set when the picks-hold Live Activity is tapped, so `RootView` can clear
    /// its `paywallDismissed` flag and put the paywall back up. A separate flag
    /// rather than a `pendingDeepLinkRoute` observer: `MainTabView` consumes
    /// (and nils) that route, so two readers would race over one value.
    /// See .claude/docs/19_picks_expiry_hold.md
    public var reopenPaywallRequested = false

    public init() {}

    public func resolve(authPhase: AuthStore.Phase, onboardingComplete: Bool) {
        switch authPhase {
        case .launching:
            phase = .launching
        case .unauthenticated:
            // Sign-out ends a forced test run — the next account shouldn't
            // inherit the wizard override.
            forceOnboardingForTesting = false
            testPaywallOverride = false
            phase = .unauthenticated
        case .authenticated:
            // Completing the wizard ends a forced test run so subsequent
            // resolves fall back to normal (bypassed) routing.
            if onboardingComplete { forceOnboardingForTesting = false }
            // TEMPORARY onboarding bypass — see `temporarilyDisableOnboarding`.
            // The bypass yields to `forceOnboardingForTesting` so the Secret
            // Settings reset can still run the wizard end-to-end.
            let bypass = Self.temporarilyDisableOnboarding && !forceOnboardingForTesting
            phase = (onboardingComplete || bypass) ? .ready : .onboarding
        }
    }

    /// Debug affordance backing Secret Settings' "Reset Onboarding": flips the
    /// router straight into `.onboarding`, overriding the temporary bypass.
    /// Callers must reset `OnboardingStore` first so the wizard starts at
    /// step 1 with a clean draft.
    public func forceOnboardingForTestingNow() {
        forceOnboardingForTesting = true
        testPaywallOverride = true
        phase = .onboarding
    }

    /// Called by `RootView` once the test paywall presentation ends
    /// (dismissed or purchased) so the override never outlives that run.
    public func clearTestPaywallOverride() {
        testPaywallOverride = false
    }

    public func handle(deepLink url: URL) {
        guard let route = DeepLinkRoute(url: url) else { return }
        // Paywall re-entry, not navigation. Deliberately does NOT land in
        // `pendingDeepLinkRoute` — that queue belongs to the tab shell, and a
        // route with no tab meaning would just be consumed and dropped.
        if route == .picksHold {
            reopenPaywallRequested = true
            return
        }
        switch phase {
        case .ready:
            pendingDeepLinkRoute = route
        default:
            // Queue until auth resolves.
            pendingDeepLinkRoute = route
        }
    }

    /// Read+clear. Called by the root view's onChange(of: phase) handler once
    /// `.ready` is reached.
    public func consumePendingDeepLink() -> DeepLinkRoute? {
        defer { pendingDeepLinkRoute = nil }
        return pendingDeepLinkRoute
    }
}

/// Mirrors the deep-link map in `app/(drawer)/_layout.tsx`.
public enum DeepLinkRoute: Equatable, Sendable {
    case agents
    case outliers
    case feed
    /// Player props: Home with its Props filter on. `wagerproof://props` can name
    /// a `sport`, `player`, `market` or `prop_id`.
    case props(HomePropsLink)
    /// Tap target of the picks-hold Live Activity. Not in the RN map — this one
    /// is ours, and it re-presents the paywall rather than selecting a tab.
    case picksHold
    case resetPassword
    /// An Edge Story, opened over whatever tab is showing. `wagerproof://story/<id>`.
    case story(UUID)

    public init?(url: URL) {
        guard url.scheme == "wagerproof" else { return nil }
        let host = url.host ?? url.pathComponents.dropFirst().first
        switch host {
        case "agents": self = .agents
        case "outliers": self = .outliers
        case "feed", "home", "games": self = .feed
        case "props":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            self = .props(HomePropsLink(sport: value("sport"), player: value("player"), market: value("market"), propId: value("prop_id")))
        case "picks-hold": self = .picksHold
        case "story":
            // An id that does not parse is not worth an error screen: open the feed.
            guard let id = UUID(uuidString: url.lastPathComponent) else { self = .feed; return }
            self = .story(id)
        case "reset-password": self = .resetPassword
        default: self = .feed   // matches RN's default
        }
    }

    /// Push payloads send `route` as a custom APNs key (`feed` | `props` |
    /// `agents` | `outliers`). Never maps to `reset-password` or `picks-hold` — those
    /// are not notification targets.
    public init?(pushRoute: String) {
        let host = pushRoute
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        switch host {
        case "reset-password", "picks-hold":
            return nil
        case "agents":
            self = .agents
        case "outliers":
            self = .outliers
        case "props":
            self = .props(HomePropsLink())
        default:
            self = .feed
        }
    }

    public var url: URL {
        if case .props(let link) = self {
            var parts = URLComponents(string: "wagerproof://props")!
            let items = [("sport", link.sport), ("player", link.player), ("market", link.market), ("prop_id", link.propId)]
                .compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
            if !items.isEmpty { parts.queryItems = items }
            return parts.url!
        }
        if case .story(let id) = self { return URL(string: "wagerproof://story/\(id.uuidString.lowercased())")! }
        let host: String = switch self {
        case .agents: "agents"
        case .outliers: "outliers"
        case .feed: "feed"
        case .props: "props"
        case .picksHold: "picks-hold"
        case .resetPassword: "reset-password"
        case .story: "story"
        }
        return URL(string: "wagerproof://\(host)")!
    }
}
