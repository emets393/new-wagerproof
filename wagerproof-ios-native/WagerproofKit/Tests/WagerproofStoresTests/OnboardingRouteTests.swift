import XCTest
import WagerproofStores

final class OnboardingRouteTests: XCTestCase {
    typealias Step = OnboardingStore.Step

    func testOneWayHandoffAfterCreation() {
        XCTAssertEqual(Step.agentValueIntro.next, .agentLeaderboard)
        XCTAssertEqual(Step.agentLeaderboard.next, .builderSports)
        XCTAssertEqual(Step.builderSports.previous, .agentLeaderboard)
        XCTAssertEqual(Step.builderIdentity.next, .generation)
        XCTAssertEqual(Step.generation.next, .reveal)
        XCTAssertEqual(Step.reveal.next, .attPriming)
        XCTAssertEqual(Step.attPriming.next, .timeSummary)
        XCTAssertNil(Step.timeSummary.next)
        XCTAssertNil(Step.attPriming.carouselIndex)
        XCTAssertNil(Step(rawValue: 12))
        XCTAssertNil(Step(rawValue: 26))
    }

    func testAllBuilderStepsAndProgress() {
        XCTAssertEqual(Step.allCases.count, 24)
        XCTAssertEqual(Step.carouselPageCount, 20)
        XCTAssertEqual(Step.carouselSteps.suffix(8).map(\.rawValue), Array(15...22))
        for (index, step) in Step.carouselSteps.enumerated() {
            XCTAssertEqual(step.carouselIndex, index)
            XCTAssertEqual(step.progress, Double(index + 1) / 20)
            XCTAssertEqual(step.next?.previous, step)
        }
    }

    func testStableEventsWithContiguousFunnelPositions() {
        XCTAssertEqual(Step.analyticsTotalSteps, 23)
        XCTAssertNil(Step.attPriming.analyticsPosition)
        XCTAssertNil(Step.attPriming.analyticsStepNumber)
        XCTAssertEqual(Step.allCases.compactMap(\.analyticsPosition), Array(1...23))
        XCTAssertEqual(Step.allCases.compactMap(\.analyticsStepNumber), Array(1...11) + Array(13...24))
    }
}
