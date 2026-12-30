import XCTest
@testable import WagerproofModels

final class AgentGradeTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-24T18:00:00Z")!

    private func tickets(_ result: AgentPick.PickResultStatus, _ count: Int, _ odds: String? = "-110",
                         stake: Double = 1, day: String = "2026-12-20") -> [AgentGradeTicket] {
        Array(repeating: .init(result: result, stake: stake, odds: odds, day: day), count: count)
    }

    private func record(_ ledger: AgentGradeLedger) -> AgentPerformance {
        AgentPerformance(avatarId: "a", totalPicks: ledger.settled, wins: ledger.wins,
                         losses: ledger.losses, pushes: ledger.pushes, netUnits: ledger.net)
    }

    private func grade(_ tickets: [AgentGradeTicket], file: StaticString = #filePath, line: UInt = #line) throws -> AgentGrade {
        let ledger = AgentGradeLedger(tickets)
        let status = AgentGradeStatus(performance: record(ledger), ledger: ledger, now: now)
        guard case .graded(let grade) = status else {
            XCTFail("Expected a grade, got \(status)", file: file, line: line)
            throw XCTSkip()
        }
        return grade
    }

    // MARK: Benchmarks

    func testFiftyFivePercentAtStandardOddsIsStrong() throws {
        let grade = try grade(tickets(.won, 55) + tickets(.lost, 45))
        XCTAssertEqual(grade.score, 90)
        XCTAssertEqual(grade.letter, .aMinus)
        XCTAssertEqual(grade.confidence, 1, accuracy: 1e-9)
        XCTAssertNil(grade.cap)
    }

    func testCoinFlipsLoseToTheVig() throws {
        let grade = try grade(tickets(.won, 50) + tickets(.lost, 50))
        XCTAssertEqual(grade.score, 65)
        XCTAssertEqual(grade.letter, .d)
    }

    func testCurveNeverFallsAndStaysInRange() {
        let points = stride(from: -60.0, through: 60, by: 0.5).map(AgentGrade.points)
        XCTAssertEqual(points, points.sorted())
        XCTAssertEqual(points.first, 0)
        XCTAssertEqual(points.last, 100)
        XCTAssertEqual(AgentGrade.points(0), 75)
        XCTAssertEqual(AgentGrade.points(5), 90)
    }

    func testLetterBoundaries() {
        let expected: [(Int, AgentGrade.Letter)] = [
            (100, .aPlus), (97, .aPlus), (96, .a), (93, .a), (92, .aMinus), (90, .aMinus), (89, .bPlus),
            (83, .b), (80, .bMinus), (77, .cPlus), (73, .c), (70, .cMinus), (69, .dPlus), (60, .dMinus), (59, .f), (0, .f),
        ]
        for (score, letter) in expected { XCTAssertEqual(AgentGrade.Letter(score: score), letter, "\(score)") }
        XCTAssertEqual(AgentGrade.Letter.bPlus.spoken, "B plus")
        XCTAssertEqual(AgentGrade.Letter.aMinus.spoken, "A minus")
    }

    // MARK: Odds and stakes

    func testLosingFavoritesCannotHideBehindTheirWinRate() throws {
        // 62% wins at -200 needs 66.7%.
        let grade = try grade(tickets(.won, 62, "-200") + tickets(.lost, 38, "-200"))
        XCTAssertLessThan(grade.ledger.net, 0)
        XCTAssertLessThan(try XCTUnwrap(grade.ledger.adjustedWinRate), 0.5)
        XCTAssertLessThan(grade.score, 60)
    }

    func testUnderdogsAreNotPunishedForWinningLessThanHalf() throws {
        // 38% at +200 needs 33.3%.
        let grade = try grade(tickets(.won, 114, "+200") + tickets(.lost, 186, "+200"))
        XCTAssertGreaterThan(try XCTUnwrap(grade.ledger.adjustedWinRate), 0.55)
        XCTAssertGreaterThanOrEqual(grade.score, 90)
    }

    func testReturnUsesStakesNotTicketCounts() throws {
        // Wins more than it loses, but the losses are the big bets.
        let badSizing = try grade(tickets(.won, 58, stake: 1) + tickets(.lost, 42, stake: 3))
        XCTAssertEqual(badSizing.ledger.risked, 184, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(badSizing.ledger.roi), (58 / 1.1 - 126) / 184, accuracy: 1e-9)
        XCTAssertLessThan(badSizing.score, 60)
        let goodSizing = try grade(tickets(.won, 58, stake: 3) + tickets(.lost, 42, stake: 1))
        XCTAssertGreaterThan(goodSizing.score, 90)
    }

    func testALosingAgentIsCapped() throws {
        // A good win rate with slightly negative units, from one large loss.
        let grade = try grade(tickets(.won, 56) + tickets(.lost, 43) + tickets(.lost, 1, stake: 8))
        XCTAssertLessThan(grade.ledger.net, 0)
        XCTAssertEqual(grade.cap, .losing)
        XCTAssertEqual(grade.score, 72)
    }

    // MARK: Samples and volatility

    func testSmallSamplesAreNotRated() {
        let ledger = AgentGradeLedger(tickets(.won, 19) + tickets(.push, 30) + tickets(.pending, 9))
        XCTAssertEqual(AgentGradeStatus(performance: record(ledger), ledger: ledger, now: now),
                       .unrated(.smallSample(decided: 19)))
    }

    func testAShortHotStreakScoresBelowALongRecord() throws {
        let short = try grade(tickets(.won, 14) + tickets(.lost, 6))
        let long = try grade(tickets(.won, 140) + tickets(.lost, 60))
        XCTAssertLessThan(short.score, 85)
        XCTAssertEqual(long.score, 100)
        XCTAssertEqual(short.confidence, 0.2.squareRoot(), accuracy: 1e-9)
    }

    func testLongshotsNeedMoreResults() throws {
        let longshots = AgentGradeLedger(tickets(.won, 25, "+400") + tickets(.lost, 75, "+400"))
        XCTAssertEqual(longshots.effectiveSample, 100 * (1 / 1.1) / 4, accuracy: 1e-9)
        let favorites = AgentGradeLedger(tickets(.won, 75, "-300") + tickets(.lost, 25, "-300"))
        XCTAssertEqual(favorites.effectiveSample, 100, accuracy: 1e-9)
    }

    func testOneBigBetShrinksTheEffectiveSample() {
        let ledger = AgentGradeLedger(tickets(.won, 10) + tickets(.lost, 10) + tickets(.won, 1, stake: 5))
        XCTAssertEqual(ledger.effectiveSample, 625 / 45, accuracy: 1e-9)
    }

    func testOneLongshotCannotCarryARecord() throws {
        let jackpot = AgentGradeTicket(parlay: .won, stake: 1, combinedOdds: "+2500", settledDecimal: nil, day: "2026-12-20")
        let grade = try grade(tickets(.won, 50) + tickets(.lost, 49) + [jackpot])
        XCTAssertGreaterThan(grade.ledger.net, 0)
        XCTAssertEqual(grade.cap, .oneTicket)
        XCTAssertEqual(grade.score, 79)
    }

    // MARK: Results and inputs

    func testPushesAndPendingTicketsChangeNothing() throws {
        let decided = tickets(.won, 55) + tickets(.lost, 45)
        let plain = try grade(decided)
        let mixed = try grade(decided + tickets(.push, 40, stake: 5) + tickets(.pending, 12, stake: 5))
        XCTAssertEqual(plain.score, mixed.score)
        XCTAssertEqual(mixed.ledger.risked, 100, accuracy: 1e-9)
        XCTAssertEqual(mixed.ledger.pushes, 40)
        XCTAssertEqual(mixed.ledger.pending, 12)
    }

    func testPartialHistoryIsNotGraded() {
        let ledger = AgentGradeLedger(tickets(.won, 30) + tickets(.lost, 20))
        var cached = record(ledger)
        cached.losses += 1
        XCTAssertEqual(AgentGradeStatus(performance: cached, ledger: ledger, now: now), .unrated(.incompleteHistory))
        // Denied rows arrive as an empty list.
        XCTAssertEqual(AgentGradeStatus(performance: cached, ledger: .init(), now: now), .unrated(.incompleteHistory))
        cached.losses -= 2
        guard case .graded = AgentGradeStatus(performance: cached, ledger: ledger, now: now) else {
            return XCTFail("Tickets newer than the cache should still be graded")
        }
    }

    func testMissingRecordsAndTickets() {
        XCTAssertEqual(AgentGradeStatus(performance: nil, ledger: nil), .unrated(.noRecord))
        XCTAssertEqual(AgentGradeStatus(performance: .init(avatarId: "a"), ledger: nil), .unrated(.noRecord))
        XCTAssertEqual(AgentGradeStatus(performance: .init(avatarId: "a", wins: 4, losses: 3), ledger: nil),
                       .unrated(.smallSample(decided: 7)))
        XCTAssertEqual(AgentGradeStatus(performance: .init(avatarId: "a", wins: 14, losses: 13), ledger: nil), .loading)
    }

    func testMissingPricesAndStakes() throws {
        XCTAssertNoThrow(try grade(tickets(.won, 27) + tickets(.lost, 20) + tickets(.lost, 3, nil)))
        for bad in [tickets(.lost, 6, nil), tickets(.lost, 6, "even"), tickets(.lost, 6, "-0"),
                    tickets(.lost, 6, "+50"), tickets(.lost, 6, stake: 0), tickets(.lost, 6, stake: .nan)] {
            let ledger = AgentGradeLedger(tickets(.won, 26) + tickets(.lost, 18) + bad)
            XCTAssertEqual(ledger.decided, 50)
            XCTAssertTrue(ledger.net.isFinite)
            XCTAssertEqual(AgentGradeStatus(performance: record(ledger), ledger: ledger, now: now), .unrated(.missingPrices))
        }
    }

    func testOldResultsAreMarkedStale() throws {
        XCTAssertFalse(try grade(tickets(.won, 55, day: "2026-10-25") + tickets(.lost, 45, day: "2026-09-01")).isStale)
        XCTAssertTrue(try grade(tickets(.won, 55, day: "2026-10-24") + tickets(.lost, 45, day: "2026-09-01")).isStale)
        XCTAssertFalse(try grade(tickets(.won, 55, day: "") + tickets(.lost, 45, day: "")).isStale)
    }

    // MARK: Parity with the unit math used elsewhere

    func testNetUnitsMatchTheSharedFormula() {
        for result in [AgentPick.PickResultStatus.won, .lost, .push, .pending] {
            for odds in ["-110", "+150", "-250", "120", "pk", nil] {
                let pick = AgentBetItem.pick(AgentPick(
                    id: "1", avatarId: "a", gameId: "g", sport: .nfl, matchup: "", gameDate: "2026-12-20", betType: "spread",
                    pickSelection: "", odds: odds, units: 2.5, confidence: 3, reasoningText: "", keyFactors: nil,
                    result: result, actualResult: nil, gradedAt: nil, createdAt: ""
                ))
                XCTAssertEqual(AgentGradeLedger([.init(pick)]).net, pick.netUnitsContribution, accuracy: 1e-9)
                for settled in [nil, 0, 1, 3.64] as [Double?] {
                    let parlay = AgentBetItem.parlay(AgentParlay(
                        id: "1", avatarId: "a", sport: .nfl, legsCount: 2, combinedOdds: odds, units: 1.5, confidence: 3,
                        reasoningText: "", aiAuditPayload: settled.map { .object(["settled_decimal": .double($0)]) },
                        result: result, targetDate: "2026-12-20", createdAt: "", legs: []
                    ))
                    XCTAssertEqual(AgentGradeLedger([.init(parlay)]).net, parlay.netUnitsContribution, accuracy: 1e-9)
                }
            }
        }
    }

    // MARK: Copy

    func testExplanationNamesTheReturnTheNeededRateAndTheLimit() throws {
        let strong = try grade(tickets(.won, 55) + tickets(.lost, 45))
        XCTAssertEqual(strong.explanation, "+5.0u on 100.0u risked, a +5.0% return. Wins 55.0% and needs 52.4% at its odds.")
        XCTAssertEqual(AgentGradeStatus.graded(strong).spoken, "Grade A minus, 90 out of 100")
        let short = try grade(tickets(.won, 14) + tickets(.lost, 6))
        XCTAssertTrue(short.explanation.hasSuffix("Held closer to C− until there are more results."))
        XCTAssertEqual(AgentGradeStatus.unrated(.smallSample(decided: 7)).explanation,
                       "7 of 20 wins and losses needed for a grade.")
    }
}
