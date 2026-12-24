import Foundation
import XCTest
import WagerproofServices

final class PushOptOutTests: XCTestCase {
    func testOptOutSurvivesNewSessionAndIsScopedToOneAccount() throws {
        let key = "push-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let owner = UUID(), other = UUID()
        XCTAssertFalse(NotificationService.pushDisabled(for: owner, defaults: defaults))
        NotificationService.setPushDisabled(true, for: owner, defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: key))
        XCTAssertTrue(NotificationService.pushDisabled(for: owner, defaults: reopened))
        XCTAssertFalse(NotificationService.pushDisabled(for: other, defaults: reopened))
        NotificationService.setPushDisabled(false, for: owner, defaults: reopened)
        XCTAssertFalse(NotificationService.pushDisabled(for: owner, defaults: defaults))
    }
}
