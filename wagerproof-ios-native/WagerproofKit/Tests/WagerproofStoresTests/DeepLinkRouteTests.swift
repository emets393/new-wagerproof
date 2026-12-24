import Foundation
import XCTest
@testable import WagerproofStores

final class DeepLinkRouteTests: XCTestCase {
    func testPushRouteMapsKnownHosts() {
        XCTAssertEqual(DeepLinkRoute(pushRoute: "agents"), .agents)
        XCTAssertEqual(DeepLinkRoute(pushRoute: "outliers"), .outliers)
        XCTAssertEqual(DeepLinkRoute(pushRoute: "feed"), .feed)
        XCTAssertEqual(DeepLinkRoute(pushRoute: "unknown"), .feed)
        XCTAssertEqual(DeepLinkRoute(pushRoute: "/agents"), .agents)
        XCTAssertEqual(DeepLinkRoute(pushRoute: "Agents"), .agents)
    }

    func testPushRouteRejectsAuthAndPaywallRoutes() {
        XCTAssertNil(DeepLinkRoute(pushRoute: "reset-password"))
        XCTAssertNil(DeepLinkRoute(pushRoute: "picks-hold"))
    }

    @MainActor
    func testPropsRouteSelectsHomeAndCarriesItsContext() {
        XCTAssertEqual(DeepLinkRoute(pushRoute: "props"), .props(HomePropsLink()))
        XCTAssertEqual(DeepLinkRoute(url: URL(string: "wagerproof://props")!), .props(HomePropsLink()))
        let route = DeepLinkRoute(url: URL(string: "wagerproof://props?sport=NFL&player=Josh%20Allen&market=player_pass_yds")!)!
        let link = HomePropsLink(sport: "nfl", player: "Josh Allen", market: "player_pass_yds")
        XCTAssertEqual(route, .props(link))
        XCTAssertEqual(DeepLinkRoute(url: route.url), route)
        let tabs = MainTabStore()
        tabs.select(.agents)
        XCTAssertEqual(tabs.apply(deepLink: route), .games)
        XCTAssertEqual(tabs.selected, .games)
        XCTAssertEqual(tabs.pendingPropsLink, link)
        XCTAssertEqual(DeepLinkRoute(url: URL(string: "wagerproof://home")!), .feed)
    }

    func testPushRouteURLRoundTrip() {
        XCTAssertEqual(DeepLinkRoute(pushRoute: "agents")?.url, URL(string: "wagerproof://agents"))
        XCTAssertEqual(DeepLinkRoute(url: URL(string: "wagerproof://outliers")!), .outliers)
    }
}
