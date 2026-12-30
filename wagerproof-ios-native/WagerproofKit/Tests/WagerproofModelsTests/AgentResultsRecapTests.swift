import XCTest
@testable import WagerproofModels

final class AgentResultsRecapTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-24T18:00:00Z")!

    private func ticket(_ id: String, _ result: AgentPick.PickResultStatus, odds: String? = "-110", stake: Double = 1,
                        agent: String = "a", day: String = "2026-12-23", hoursAgo: Double = 1,
                        kind: AgentSettledTicket.Kind = .pick, settled: Double? = nil) -> AgentSettledTicket {
        AgentSettledTicket(kind: kind, ticketID: id, agentID: agent, selection: "Bills -1.5", matchup: "KC @ BUF",
                           sport: "nfl", day: day, odds: odds, settledDecimal: settled, stake: stake, result: result,
                           actualResult: nil, gradedAt: now.addingTimeInterval(-hoursAgo * 3600))
    }
    private func ledger(_ seen: [AgentSettledTicket] = [], daysAgo: Double = 1) -> AgentResultsLedger {
        AgentResultsLedger(baseline: seen, now: now.addingTimeInterval(-daysAgo * 86_400))
    }

    func testTotalsUseRecordedPricesAndCountAParlayOnce() throws {
        let recap = try XCTUnwrap(ledger().reconcile([
            ticket("1", .won, odds: "+150", stake: 2), ticket("2", .lost, stake: 1.5), ticket("3", .push),
            ticket("4", .won, odds: "+900", kind: .parlay, settled: 3.5), ticket("5", .pending),
        ], now: now).recap)
        XCTAssertEqual(recap.tally.record, "2–1–1")
        XCTAssertEqual(recap.tally.netUnits, 3 - 1.5 + 2.5, accuracy: 1e-9)
        XCTAssertFalse(recap.hasEstimatedPrice)
    }

    func testNetUnitsMatchTheAgentPage() throws {
        for (odds, result) in [("-110", "won"), ("+150", "won"), ("junk", "won"), ("-200", "lost"), ("+100", "push")] {
            let status = try XCTUnwrap(AgentPick.PickResultStatus(rawValue: result))
            let pick = AgentPick(id: "1", avatarId: "a", gameId: "g", sport: .nfl, matchup: "", gameDate: "2026-12-23",
                                 betType: "spread", pickSelection: "", odds: odds, units: 1.5, confidence: 3, reasoningText: "",
                                 keyFactors: nil, result: status, actualResult: nil, gradedAt: nil, createdAt: "")
            let row = ticket("1", status, odds: odds, stake: 1.5)
            XCTAssertEqual(row.netUnits, AgentBetItem.pick(pick).netUnitsContribution, accuracy: 1e-9)
            XCTAssertEqual(row.isPriceEstimated, odds == "junk")
        }
        XCTAssertEqual(ticket("1", .won, odds: nil, stake: 2, kind: .parlay).netUnits, 2)
    }

    func testSeenResultsNeverRepeat() {
        let seen = ticket("1", .won)
        let first = ledger().reconcile([seen], now: now)
        XCTAssertEqual(first.recap?.settled.count, 1)
        let second = first.ledger.reconcile([seen], now: now)
        XCTAssertNil(second.recap)
        XCTAssertEqual(second.ledger, first.ledger)
        // A pick and a parlay with the same ID are different tickets.
        XCTAssertEqual(first.ledger.reconcile([ticket("1", .won, kind: .parlay)], now: now).recap?.settled.count, 1)
    }

    func testCorrectionsStayOutOfTheTotals() throws {
        let start = ledger([ticket("1", .push, hoursAgo: 40), ticket("2", .won, hoursAgo: 40)])
        let result = start.reconcile([ticket("1", .won), ticket("2", .won), ticket("3", .lost)], now: now)
        let recap = try XCTUnwrap(result.recap)
        XCTAssertEqual(recap.tally.record, "0–1")
        XCTAssertEqual(recap.corrections.map(\.previousResult), [.push])
        XCTAssertEqual(try XCTUnwrap(recap.corrections.first).netUnitsChange, 100.0 / 110.0, accuracy: 1e-9)
        XCTAssertNil(result.ledger.reconcile([ticket("1", .won)], now: now).recap)
        // The same result at a different price is a correction too.
        XCTAssertEqual(result.ledger.reconcile([ticket("2", .won, odds: "+120")], now: now).recap?.corrections.count, 1)
    }

    func testLateRowsBehindTheNewestAreStillFound() {
        let first = ledger().reconcile([ticket("1", .won, hoursAgo: 1)], now: now).ledger
        XCTAssertLessThan(AgentResultsLedger.readStart(for: first, now: now), now.addingTimeInterval(-26 * 3600))
        XCTAssertEqual(first.reconcile([ticket("1", .won, hoursAgo: 1), ticket("2", .lost, hoursAgo: 2)], now: now).recap?.settled.map(\.ticketID), ["2"])
    }

    func testABulkRegradeOfOldGamesIsQuiet() {
        let old = ticket("1", .won, day: "2026-10-01")
        let result = ledger().reconcile([old], now: now)
        XCTAssertNil(result.recap)
        XCTAssertNotNil(result.ledger.outcomes[old.id])
        // Older than the grading by more than a month, long after first use.
        XCTAssertNil(ledger(daysAgo: 200).reconcile([old], now: now).recap)
        // A game from just before first use that settles late is still news.
        XCTAssertNotNil(ledger().reconcile([ticket("2", .won, day: "2026-12-18")], now: now).recap)
    }

    func testReadsNeverGoPastAMonthOrTrustAFutureClock() {
        let floor = now.addingTimeInterval(-AgentResultsLedger.window)
        XCTAssertEqual(AgentResultsLedger.readStart(for: nil, now: now), floor)
        XCTAssertEqual(AgentResultsLedger.readStart(for: ledger(daysAgo: 90), now: now), floor)
        XCTAssertEqual(AgentResultsLedger.readStart(for: ledger(daysAgo: -300), now: now), now.addingTimeInterval(-AgentResultsLedger.overlap))
    }

    func testGroupsAndSavedDataAreStable() throws {
        let result = ledger().reconcile([ticket("1", .won, agent: "b"), ticket("2", .won, agent: "a"), ticket("3", .lost, agent: "b")], now: now)
        XCTAssertEqual(result.recap?.groups.map(\.agentID), ["b", "a"])
        let data = try JSONEncoder().encode(result.ledger)
        XCTAssertEqual(try JSONDecoder().decode(AgentResultsLedger.self, from: data), result.ledger)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("Bills") || text.contains("BUF"))
    }

    func testTheSeenListIsBounded() {
        let many = (0..<(AgentResultsLedger.maximumOutcomes + 10)).map { ticket("\($0)", .lost, hoursAgo: Double($0) / 100) }
        let kept = AgentResultsLedger(baseline: many, now: now).outcomes
        XCTAssertEqual(kept.count, AgentResultsLedger.maximumOutcomes)
        XCTAssertNotNil(kept["pick_0"])
    }

    func testRecapOnlyCelebratesNewAgentMilestones() throws {
        let history = (1...11).map { day in
            AgentBetItem.pick(AgentPick(id: String(day), avatarId: "a", gameId: "g" + String(day),
                sport: .nfl, matchup: "", gameDate: String(format: "2026-12-%02d", day + 12),
                betType: "spread", pickSelection: "", odds: "-110", units: 1, confidence: 3,
                reasoningText: "", keyFactors: nil, result: .push, actualResult: nil, gradedAt: nil, createdAt: ""))
        }
        let first = try XCTUnwrap(ledger().reconcile([ticket("10", .push)], now: now).recap)
        let earned = AgentMedalUnlocks.newAwards(in: first, histories: ["a": Array(history.prefix(10))])
        XCTAssertEqual(earned.first { $0.achievementID == "agent.foundation.cornerstone" },
                       AgentMedalUnlock(agentID: "a", achievementID: "agent.foundation.cornerstone", grade: 1, earnedOn: "2026-12-22"))
        let later = try XCTUnwrap(ledger().reconcile([ticket("11", .push)], now: now).recap)
        XCTAssertTrue(AgentMedalUnlocks.newAwards(in: later, histories: ["a": history]).isEmpty)
        XCTAssertTrue(AgentMedalUnlocks.newAwards(in: first, histories: ["b": history]).isEmpty)
    }

    func testLastWinClosesAPerfectDay() throws {
        let today = Date()
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = TimeZone(identifier: "America/New_York")
        date.dateFormat = "yyyy-MM-dd"
        let day = date.string(from: today)
        let history = (1...4).map { i in
            AgentBetItem.pick(AgentPick(id: String(i), avatarId: "a", gameId: "g" + String(i),
                sport: .nfl, matchup: "", gameDate: day, betType: "spread", pickSelection: "A -3.5",
                odds: "-110", units: 1, confidence: 3, reasoningText: "", keyFactors: nil, result: .won,
                actualResult: nil, gradedAt: nil, createdAt: day))
        }
        let last = AgentSettledTicket(kind: .pick, ticketID: "4", agentID: "a", selection: "A -3.5",
            matchup: "", sport: "nfl", day: day, odds: "-110", stake: 1, result: .won, actualResult: nil, gradedAt: today)
        let baseline = AgentResultsLedger(baseline: [], now: today.addingTimeInterval(-7200))
        let recap = try XCTUnwrap(baseline.reconcile([last], now: today).recap)
        let awards = AgentMedalUnlocks.newAwards(in: recap, histories: ["a": history])
        XCTAssertEqual(awards.first { $0.achievementID == "agent.orbit.shooting-star" }?.earnedOn, day)
    }

    func testMedalsJoinTheirAgentOrStandAlone() throws {
        func medal(_ agent: String, _ id: String = "agent.standing.beacon") -> AgentMedalUnlock {
            AgentMedalUnlock(agentID: agent, achievementID: id, grade: 1, earnedOn: "2026-12-24")
        }
        let results = try XCTUnwrap(ledger().reconcile([ticket("1", .won, agent: "b")], now: now).recap)
        let both = results.adding(medals: [medal("b"), medal("C"), medal("a")])
        XCTAssertEqual(both.id, results.id)
        XCTAssertEqual(both.groups.map(\.agentID), ["b", "a", "c"])
        XCTAssertEqual(both.groups.map(\.tickets.count), [1, 0, 0])
        XCTAssertEqual(both.medals(for: "c"), [medal("c")])
        XCTAssertEqual(both.tally, results.tally)

        let alone = AgentResultsRecap(medals: [medal("a")], since: now)
        XCTAssertFalse(alone.hasResults)
        XCTAssertEqual(alone.groups.map(\.agentID), ["a"])
        XCTAssertEqual(alone.tally.settled, 0)
    }

    func testServerRowsShowTheBestGradeAndFixedFinishesHaveNone() {
        func row(_ id: String, _ grade: Int, _ day: String) -> AgentMedalUnlock {
            AgentMedalUnlock(agentID: "a", achievementID: id, grade: grade, earnedOn: day)
        }
        let best = AgentMedalAward.best([
            row("agent.specialist.gridiron", 2, "2026-11-01"), row("agent.specialist.gridiron", 1, "2026-10-01"),
            row("agent.craft.caliper", 9, "2026-10-01"), row("agent.composure.patience", 1, "2026-12-01"),
        ])
        XCTAssertEqual(best, [
            "agent.specialist.gridiron": AgentMedalAward(date: "2026-11-01", grade: 2),
            "agent.craft.caliper": AgentMedalAward(date: "2026-10-01", grade: 3),
            "agent.composure.patience": AgentMedalAward(date: "2026-12-01", grade: nil),
        ])
    }
}
