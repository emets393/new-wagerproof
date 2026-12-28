import XCTest
@testable import WagerproofModels

final class PropLineScaleTests: XCTestCase {
    func testResetAndUnpricedPreview() {
        let scale = PropLineScale(base: 26.5, recent: [19, 27, 33])
        XCTAssertNil(scale.adjustment(at: 26.5))
        XCTAssertNil(scale.adjustment(at: nil))
        XCTAssertNil(scale.adjustment(at: 1000))
        XCTAssertEqual(scale.adjustment(at: 27.5)?.isPreview, true)
        XCTAssertTrue(scale.lines.contains(18.5))
        XCTAssertTrue(scale.lines.contains(33.5))
        XCTAssertEqual(scale.lines, Set(scale.lines).sorted())
    }

    func testBestPricePerExactLineAndSide() throws {
        let first = try XCTUnwrap(PropLinePrice(line: 7, odds: -125, book: "A"))
        let second = try XCTUnwrap(PropLinePrice(line: 7, odds: -105, book: "B"))
        let under = try XCTUnwrap(PropLinePrice(line: 7.5, odds: 120, book: "C"))
        let scale = PropLineScale(base: 6.5, recent: [], overs: [first, second], unders: [under])
        XCTAssertEqual(scale.lines, [6.5, 7, 7.5])
        XCTAssertEqual(scale.adjustment(at: 7)?.over, second)
        XCTAssertNil(scale.adjustment(at: 7)?.under)
        XCTAssertNil(scale.adjustment(at: 7.5)?.over)
        XCTAssertEqual(scale.adjustment(at: 7.5)?.under, under)
    }

    func testMissingAndExtremeInputs() {
        XCTAssertNil(PropLinePrice(line: .nan, odds: -115))
        XCTAssertNil(PropLinePrice(line: 1, odds: 0))
        XCTAssertTrue(PropLineScale(base: nil, recent: [1, 2]).lines.isEmpty)
        XCTAssertEqual(PropLineScale(base: 3.5, recent: []).lines, [3.5])
        XCTAssertEqual(PropLineScale(base: 0.5, recent: [0, 0]).lines.first, 0.5)
        let scale = PropLineScale(base: 255.5, recent: [.infinity, 22, 1e300])
        XCTAssertLessThanOrEqual(scale.lines.count, 301)
        XCTAssertTrue(scale.lines.contains(255.5))
    }
}
