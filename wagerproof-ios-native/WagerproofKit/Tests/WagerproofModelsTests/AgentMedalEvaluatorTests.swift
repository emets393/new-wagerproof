import XCTest
@testable import WagerproofModels

final class AgentMedalEvaluatorTests: XCTestCase {
    private typealias Status = AgentPick.PickResultStatus
    private let today = "2026-12-24"
    private var nextID = 0

    override func setUp() { nextID = 0 }

    /// Day `offset` counted from 1 January 2025.
    private func day(_ offset: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.date(from: DateComponents(year: 2025, month: 1, day: 1))!
        let parts = calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: offset, to: start)!)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    private func pick(_ day: String, _ result: Status, game: String? = nil, sport: AgentSport = .nfl, type: String = "spread",
                      odds: String? = "+100", units: Double = 1, confidence: Int = 3, period: String? = nil,
                      created: String = "", player: String? = nil, line: Double? = nil) -> AgentBetItem {
        nextID += 1
        let id = String(format: "%06d", nextID)
        return .pick(AgentPick(
            id: id, avatarId: "a", gameId: game ?? "g\(id)", sport: sport, matchup: "", gameDate: day, betType: type,
            pickSelection: "s\(id)", odds: odds, units: units, confidence: confidence, reasoningText: "", keyFactors: nil,
            result: result, actualResult: nil, gradedAt: nil, createdAt: created, period: period, propPlayer: player,
            propMarket: player == nil ? nil : "player_pass_yds", propLine: line, propDirection: player == nil ? nil : "over"))
    }

    private func parlay(_ day: String, _ result: Status, legs: [Status], sports: [AgentSport] = [.nfl], scope: AgentParlayScope = .daily,
                        count: Int? = nil, odds: String? = "+600", settled: Double? = nil) -> AgentBetItem {
        nextID += 1
        let id = "p\(nextID)"
        return .parlay(AgentParlay(
            id: id, avatarId: "a", sport: .multi, legsCount: count ?? legs.count, combinedOdds: odds, units: 1, confidence: 3,
            reasoningText: "", aiAuditPayload: settled.map { .object(["settled_decimal": .double($0)]) }, result: result,
            targetDate: day, scope: scope, createdAt: "",
            legs: legs.enumerated().map { index, leg in
                AgentParlayLeg(id: "\(id)-\(index)", parlayId: id, gameId: "g\(index)", sport: sports[index % sports.count], matchup: "",
                               gameDate: day, betType: "spread", pickSelection: "", odds: "-110", legResult: leg, createdAt: "")
            }))
    }

    private func earned(_ items: [AgentBetItem], today: String? = nil) -> [String: String] {
        AgentMedalEvaluator.earned(items: items, today: today ?? self.today)
    }

    /// Repeats a pattern, `perDay` picks a day: "wwl" is two wins then a loss.
    private func run(_ pattern: String, count: Int, perDay: Int, from start: Int = 0,
                     make: ((String, Status) -> AgentBetItem)? = nil) -> [AgentBetItem] {
        let results = pattern.map { $0 == "w" ? Status.won : .lost }
        return (0..<count).map { index in
            let date = day(start + index / perDay), result = results[index % results.count]
            return make?(date, result) ?? pick(date, result)
        }
    }

    // MARK: - Foundation

    func testDaysWorkedCountsPushesParlaysAndBadOddsButNotPending() {
        var items = (0..<7).map { pick(day($0), .push, odds: nil) }
        items += [pick(day(6), .won), pick(day(7), .pending), parlay(day(8), .lost, legs: [.lost, .won])]
        items += [pick(day(9), .lost, odds: "EVEN")]
        XCTAssertNil(earned(items)["agent.foundation.cornerstone"])
        items.append(pick(day(12), .won))
        XCTAssertEqual(earned(items)["agent.foundation.cornerstone"], day(12))
    }

    // MARK: - Edge

    func testFlintNeedsTwoCheckpointsInARow() {
        // 20% ROI. The first checkpoint is 100, the second is 150.
        let items = run("wwwll", count: 145, perDay: 5)
        XCTAssertNil(earned(items)["agent.edge.flint"])
        XCTAssertEqual(earned(items + run("wwwll", count: 5, perDay: 5, from: 29))["agent.edge.flint"], day(29))
    }

    func testADayThatCrossesTwoMultiplesIsOneCheckpoint() {
        let items = run("wwwll", count: 95, perDay: 5) + run("wwwll", count: 60, perDay: 60, from: 40)
        XCTAssertNil(earned(items)["agent.edge.flint"])
    }

    func testAFailedCheckpointResetsTheRun() {
        // 100 passes, 150 fails, 200 and 250 pass.
        let items = run("wwwll", count: 100, perDay: 10) + run("l", count: 50, perDay: 10, from: 10)
            + run("w", count: 100, perDay: 10, from: 15)
        XCTAssertEqual(earned(items)["agent.edge.flint"], day(24))
    }

    func testConfidenceIsMeasuredByGame() {
        // The same 300 results: 300 separate games, then only 25.
        let separate = run("wwwll", count: 300, perDay: 10)
        XCTAssertNotNil(earned(separate)["agent.edge.chisel"])
        var index = 0
        let grouped = run("wwwll", count: 300, perDay: 12) { date, result in
            index += 1
            return self.pick(date, result, game: "g", type: "prop", player: "player \(index)")
        }
        XCTAssertNotNil(earned(grouped)["agent.edge.flint"])
        XCTAssertNil(earned(grouped)["agent.edge.chisel"])
    }

    func testAPendingPickHoldsItsDayOpenForSevenDays() {
        // Day 29 brings the second checkpoint.
        func flint(pendingOn open: Int, today: Int) -> String? {
            earned(run("wwwll", count: 150, perDay: 5) + [pick(day(open), .pending)], today: day(today))["agent.edge.flint"]
        }
        XCTAssertNil(flint(pendingOn: 29, today: 35))
        XCTAssertEqual(flint(pendingOn: 29, today: 36), day(29))
        // An earlier open day also holds back everything after it.
        XCTAssertNil(flint(pendingOn: 25, today: 31))
        XCTAssertEqual(flint(pendingOn: 25, today: 32), day(29))
    }

    // MARK: - Positions and odds

    func testSpreadAndMoneylineOnOneGameAreOnePosition() {
        // The lower stake is dropped even though it won.
        func star(_ kept: Status, _ dropped: Status) -> String? {
            earned([pick(day(0), .won), pick(day(0), .won), pick(day(0), kept, game: "x", units: 2),
                    pick(day(0), dropped, game: "x", type: "moneyline", units: 1)])["agent.orbit.shooting-star"]
        }
        XCTAssertEqual(star(.won, .lost), day(0))
        XCTAssertNil(star(.lost, .won))
        // Two positions are not three.
        XCTAssertNil(earned([pick(day(0), .won), pick(day(0), .won, game: "x"),
                             pick(day(0), .won, game: "x", type: "moneyline")])["agent.orbit.shooting-star"])
    }

    func testTheSamePropAtAMovedLineKeepsTheEarliest() {
        func star(_ first: Status, _ second: Status) -> String? {
            earned([pick(day(0), .won), pick(day(0), .won),
                    pick(day(0), second, game: "x", type: "prop", units: 5, created: "2025-01-01T12", player: "Josh Allen", line: 260.5),
                    pick(day(0), first, game: "x", type: "prop", created: "2025-01-01T09", player: "Josh Allen", line: 250.5)])["agent.orbit.shooting-star"]
        }
        XCTAssertEqual(star(.won, .lost), day(0))
        XCTAssertNil(star(.lost, .won))
    }

    func testUnusableOddsNeverCountTowardPerformance() {
        for odds in [nil, "EVEN", "-50", "1.91", "+99", "10001", ""] as [String?] {
            let items = (0..<3).map { _ in pick(day(0), .won, odds: odds) }
            XCTAssertNil(earned(items)["agent.orbit.shooting-star"], odds ?? "nil")
        }
        XCTAssertNotNil(earned((0..<3).map { _ in pick(day(0), .won, odds: "-110") })["agent.orbit.shooting-star"])
    }

    // MARK: - Treasury

    func testSeedlingNeedsUnitsAndTicketsTogether() {
        XCTAssertNil(earned(run("w", count: 24, perDay: 6))["agent.treasury.seedling"])
        XCTAssertEqual(earned(run("w", count: 25, perDay: 5))["agent.treasury.seedling"], day(4))
    }

    func testParlayLossesCountEvenThoughTheGraderStoresZeroForThem() {
        // +25 from picks, then 21 parlay losses on the same day.
        let wins = run("w", count: 25, perDay: 25)
        let losses = (0..<21).map { _ in parlay(day(0), .lost, legs: [.lost, .won], settled: 0) }
        XCTAssertNil(earned(wins + losses)["agent.treasury.seedling"])
        XCTAssertNotNil(earned(wins)["agent.treasury.seedling"])
    }

    func testOneHugeWinCannotCarryTheStack() {
        let base = run("wl", count: 74, perDay: 2)
        let items = base + [parlay(day(40), .won, legs: [.won, .won], settled: 31)]
        XCTAssertEqual(earned(items)["agent.treasury.seedling"], day(40))
        XCTAssertNil(earned(items)["agent.treasury.stack"])
        XCTAssertNotNil(earned(base + run("w", count: 20, perDay: 20, from: 40))["agent.treasury.stack"])
    }

    // MARK: - Composure

    func testReboundAndPlumbLine() {
        let steady = run("wwl", count: 201, perDay: 3)
        XCTAssertEqual(earned(steady)["agent.composure.plumb-line"], day(66))
        XCTAssertNil(earned(steady)["agent.composure.rebound"])

        // +20, down 10, then above +20 on day 6.
        let fall = run("w", count: 40, perDay: 20) + run("l", count: 10, perDay: 10, from: 2)
        XCTAssertNil(earned(fall + run("w", count: 10, perDay: 10, from: 3))["agent.composure.rebound"])
        let back = fall + run("w", count: 11, perDay: 11, from: 3)
        XCTAssertEqual(earned(back)["agent.composure.rebound"], day(3))
        // A fall deeper than 10 stakes rules out Plumb Line for the record so far.
        let deep = run("l", count: 11, perDay: 11) + run("w", count: 200, perDay: 20, from: 1)
        XCTAssertNil(earned(deep)["agent.composure.plumb-line"])
    }

    func testEvenKeelComparesStakesAfterLossesAndWins() {
        func keel(chase: Double) -> String? {
            // Win day, loss day, win day... A win day always follows a loss.
            earned((0..<60).flatMap { index -> [AgentBetItem] in
                let won = index % 2 == 0
                return (0..<2).map { _ in pick(day(index), won ? .won : .lost, units: won ? chase : 1) }
            })["agent.composure.even-keel"]
        }
        XCTAssertEqual(keel(chase: 1.05), day(49))
        XCTAssertNil(keel(chase: 1.1))
    }

    func testTruePitchComparesConfidenceGroups() {
        func pitch(_ sure: String, _ unsure: String) -> String? {
            earned(run(sure, count: 75, perDay: 5) { self.pick($0, $1, confidence: 4) }
                + run(unsure, count: 75, perDay: 5) { self.pick($0, $1, confidence: 2) })["agent.composure.true-pitch"]
        }
        XCTAssertEqual(pitch("wwwll", "wwlll"), day(14))
        XCTAssertNil(pitch("wwwll", "wwwll"))
        XCTAssertNil(pitch("wwlll", "l"), "beating the other group is not enough without a profit")
    }

    // MARK: - Orbit

    func testShootingStarIgnoresPushesAndWaitsForPending() {
        let wins = (0..<3).map { _ in pick(day(0), .won) }
        XCTAssertEqual(earned(wins + [pick(day(0), .push)])["agent.orbit.shooting-star"], day(0))
        XCTAssertNil(earned(wins + [pick(day(0), .lost)])["agent.orbit.shooting-star"])
        XCTAssertNil(earned(wins + [pick(day(0), .pending)], today: day(1))["agent.orbit.shooting-star"])
        XCTAssertNotNil(earned(wins + [pick(day(0), .pending)], today: day(7))["agent.orbit.shooting-star"])
    }

    func testCrescentSkipsEmptyDaysAndBreaksOnALosingDay() {
        let streak = run("w", count: 10, perDay: 2)
        XCTAssertEqual(earned(streak + [pick(day(2), .push)])["agent.orbit.crescent"], day(4))
        let gap = run("w", count: 4, perDay: 2) + [pick(day(3), .push)] + run("w", count: 6, perDay: 2, from: 5)
        XCTAssertEqual(earned(gap)["agent.orbit.crescent"], day(7))
        XCTAssertNil(earned(run("w", count: 9, perDay: 2))["agent.orbit.crescent"])
        let broken = run("w", count: 8, perDay: 2) + run("l", count: 2, perDay: 2, from: 4) + run("w", count: 2, perDay: 2, from: 5)
        XCTAssertNil(earned(broken)["agent.orbit.crescent"])
    }

    func testMonthsMustBeFinishedAndConsecutiveAcrossAYearEnd() {
        func month(_ prefix: String) -> [AgentBetItem] {
            (0..<20).map { pick(prefix + String(format: "-%02d", $0 + 1), $0 % 5 < 3 ? .won : .lost) }
        }
        let winter = month("2025-11") + month("2025-12") + month("2026-01")
        let medals = earned(winter)
        XCTAssertEqual(medals["agent.orbit.full-moon"], "2025-11-20")
        XCTAssertEqual(medals["agent.orbit.constellation"], "2026-01-20")
        XCTAssertNil(earned(winter, today: "2026-01-31")["agent.orbit.constellation"])
        XCTAssertNil(earned(month("2025-11"), today: "2025-11-30")["agent.orbit.full-moon"])
        XCTAssertNil(earned(month("2025-10") + month("2025-12") + month("2026-01"))["agent.orbit.constellation"])
    }

    func testSolarYearNeedsNineMonthsInsideTheWindow() {
        // One pick a day at 20% ROI: 300 decided by day 299, in October.
        XCTAssertEqual(earned(run("wwwll", count: 340, perDay: 1))["agent.orbit.solar-year"], day(299))
        XCTAssertNil(earned(run("wwwll", count: 340, perDay: 2))["agent.orbit.solar-year"], "six months")
        XCTAssertNil(earned(run("wl", count: 340, perDay: 1))["agent.orbit.solar-year"])
        // 300 picks in total, never 300 in any 365 days.
        let sparse = (0..<300).map { pick(day($0 * 2), $0 % 5 < 3 ? .won : .lost) }
        XCTAssertNil(earned(sparse)["agent.orbit.solar-year"])
    }

    // MARK: - Specialist and Market Craft

    func testGradesUnlockSeparatelyAndTheMedalKeepsTheFirstDate() {
        let items = run("wwwll", count: 550, perDay: 5) { self.pick($0, $1, sport: .mlb, type: "total", period: "f5") }
        let grades = AgentMedalEvaluator.earnedGrades(items: items, today: today)
        // Second checkpoints fall at 100, 225 and 525 decided picks.
        XCTAssertEqual(grades["agent.specialist.nine-innings"], [1: day(19), 2: day(44), 3: day(104)])
        XCTAssertEqual(Set(grades.keys), ["agent.specialist.nine-innings"], "Market Craft totals need full games")
        XCTAssertEqual(earned(items)["agent.specialist.nine-innings"], day(19))
    }

    func testSlingshotOnlyCountsMoneylinesAtPlus120OrLonger() {
        func slingshot(_ odds: String, _ type: String = "moneyline") -> String? {
            earned(run("wl", count: 100, perDay: 5) { self.pick($0, $1, type: type, odds: odds) })["agent.craft.slingshot"]
        }
        XCTAssertEqual(slingshot("+120"), day(19))
        XCTAssertNil(slingshot("+119"))
        XCTAssertNil(slingshot("+120", "spread"))
    }

    // MARK: - Range

    func testParlayMedalsNeedEveryLegToWin() {
        XCTAssertEqual(earned([parlay(day(0), .won, legs: [.won, .won, .won])]), ["agent.range.interlock": day(0)])
        XCTAssertEqual(Set(earned([parlay(day(0), .won, legs: [.won, .won, .won, .won], sports: [.nfl, .nba], scope: .weekly)]).keys),
                       ["agent.range.interlock", "agent.range.domino-run", "agent.range.long-haul", "agent.range.passport"])
        // Paid, but one leg pushed. Then a leg that is missing from the payload.
        XCTAssertEqual(earned([parlay(day(0), .won, legs: [.won, .won, .won, .push])]), [:])
        XCTAssertEqual(earned([parlay(day(0), .won, legs: [.won, .won, .won], count: 4)]), [:])
        XCTAssertEqual(earned([parlay(day(0), .won, legs: [.won, .won])]), [:])
    }

    func testAllRounderNeedsThreeProfitableSports() {
        func sport(_ sport: AgentSport, _ pattern: String = "wwwll") -> [AgentBetItem] {
            run(pattern, count: 75, perDay: 5) { self.pick($0, $1, sport: sport) }
        }
        XCTAssertEqual(earned(sport(.nfl) + sport(.mlb) + sport(.cfb))["agent.range.all-rounder"], day(14))
        XCTAssertNil(earned(sport(.nfl) + sport(.mlb) + sport(.cfb, "lw"))["agent.range.all-rounder"])
    }

    // MARK: - The whole record

    func testOrderAndRepeatedRowsDoNotMatterAndALosingRunRemovesNothing() {
        let items = run("wwwll", count: 400, perDay: 4) + [parlay(day(3), .won, legs: [.won, .won, .won])]
        let expected = earned(items)
        XCTAssertGreaterThan(expected.count, 8)
        XCTAssertEqual(earned(items.reversed() + items), expected)
        let after = earned(items + run("l", count: 300, perDay: 4, from: 120))
        for (id, date) in expected { XCTAssertEqual(after[id], date, id) }
    }

    func testNothingIsAwardedWithoutProof() {
        XCTAssertEqual(earned([]), [:])
        XCTAssertEqual(earned((0..<5).map { _ in pick("bad date", .won) }), [:])
        XCTAssertEqual(earned((0..<5).map { _ in pick("2027-01-01", .won) }), [:], "future days")
        let ids = earned(run("wwwll", count: 3_000, perDay: 6) { self.pick($0, $1, confidence: 5) }).keys
        XCTAssertTrue(ids.contains("agent.edge.lightcutter"))
        XCTAssertFalse(ids.contains { $0.hasPrefix("agent.standing.") || $0 == "agent.composure.patience" })
    }
}
