import XCTest
@testable import WagerproofServices

final class AppUpdateServiceTests: XCTestCase {
    func testComparesVersionsNumerically() {
        XCTAssertTrue(AppUpdateService.isNewer("3.10.0", than: "3.9.2"))
        XCTAssertTrue(AppUpdateService.isNewer("3.6.1", than: "3.6"))
        XCTAssertFalse(AppUpdateService.isNewer("3.6.0", than: "3.6"))
        XCTAssertFalse(AppUpdateService.isNewer("3.5.9", than: "3.6.0"))
        // A TestFlight build ahead of the store must never be told to "update".
        XCTAssertFalse(AppUpdateService.isNewer("3.6.1", than: "3.7.0"))
    }

    func testStopShowingIsRememberedPerRelease() {
        let defaults = UserDefaults(suiteName: "appUpdateTests")!
        defaults.removePersistentDomain(forName: "appUpdateTests")
        let update = AppUpdate(version: "3.7.0", currentVersion: "3.6.1", releaseNotes: nil,
                               storeURL: URL(string: "https://apps.apple.com")!)
        AppUpdateService.stopShowing(update, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: "appUpdate.suppressedVersion"), "3.7.0")
    }

    func testThrottlesRepeatChecks() {
        let defaults = UserDefaults(suiteName: "appUpdateThrottle")!
        defaults.removePersistentDomain(forName: "appUpdateThrottle")
        let now = Date()
        XCTAssertTrue(AppUpdateService.shouldCheck(now: now, defaults: defaults))
        XCTAssertFalse(AppUpdateService.shouldCheck(now: now.addingTimeInterval(60), defaults: defaults))
        XCTAssertTrue(AppUpdateService.shouldCheck(now: now.addingTimeInterval(7 * 3600), defaults: defaults))
    }
}
