import XCTest
import WagerproofModels
@testable import WagerproofServices

/// Pure-function tests for the Parlay God engine: odds math, leg assembly
/// rules (dedup / uniqueness / conflicts / market cap), and ticket building.
/// The extraction rules were validated against live data first — see
/// .context/parlay_god_demo.py for the reference implementation.
final class ParlayGodEngineTests: XCTestCase {
    // MARK: - Odds math

    func testDecimalOddsConversion() {
        XCTAssertEqual(ParlayGodEngine.decimalOdds(100), 2.0, accuracy: 1e-9)
        XCTAssertEqual(ParlayGodEngine.decimalOdds(-110), 1.909, accuracy: 0.001)
        XCTAssertEqual(ParlayGodEngine.decimalOdds(150), 2.5, accuracy: 1e-9)
        XCTAssertEqual(ParlayGodEngine.decimalOdds(-200), 1.5, accuracy: 1e-9)
    }

    func testAmericanTextRoundTrip() {
        XCTAssertEqual(ParlayGodEngine.americanText(fromDecimal: 2.5), "+150")
        XCTAssertEqual(ParlayGodEngine.americanText(fromDecimal: 1.5), "-200")
        XCTAssertEqual(ParlayGodEngine.americanText(fromDecimal: 2.0), "+100")
    }

    func testCombinedOddsMatchesHandMath() {
        // -176, +122, +114 → 1.568 * 2.22 * 2.14 = 7.4497 → +645
        let legs = [
            makeLeg(subject: "A", game: "1", odds: -176),
            makeLeg(subject: "B", game: "2", odds: 122),
            makeLeg(subject: "C", game: "3", odds: 114),
        ]
        XCTAssertEqual(ParlayGodEngine.combinedOddsText(legs), "+645")
    }

    // MARK: - Assembly

    func testAssemblePrefersDeeperStreaks() {
        let pool = [
            makeLeg(subject: "A", game: "1", odds: -110, n: 5),
            makeLeg(subject: "B", game: "2", odds: -110, n: 10),
            makeLeg(subject: "C", game: "3", odds: -110, n: 8),
        ]
        let chosen = ParlayGodEngine.assemble(pool, maxLegs: 2, onePerGame: true)
        XCTAssertEqual(chosen.map(\.subject), ["B", "C"])
    }

    func testAssembleRejectsDuplicateSubjects() {
        let pool = [
            makeLeg(subject: "A", game: "1", odds: -110, n: 10, bet: "X ML"),
            makeLeg(subject: "A", game: "1", odds: -110, n: 8, bet: "X -1.5"),
            makeLeg(subject: "B", game: "2", odds: -110, n: 5),
        ]
        let chosen = ParlayGodEngine.assemble(pool, onePerGame: true)
        XCTAssertEqual(chosen.map(\.subject), ["A", "B"])
    }

    func testAssembleOnePerGame() {
        let pool = [
            makeLeg(subject: "A", game: "1", odds: -110, n: 10),
            makeLeg(subject: "B", game: "1", odds: -110, n: 9),
            makeLeg(subject: "C", game: "2", odds: -110, n: 5),
        ]
        let chosen = ParlayGodEngine.assemble(pool, onePerGame: true)
        XCTAssertEqual(chosen.map(\.subject), ["A", "C"])
        // Same pool without the constraint keeps all three.
        XCTAssertEqual(ParlayGodEngine.assemble(pool, onePerGame: false).count, 3)
    }

    func testAssembleDedupsSameBetFromDifferentSources() {
        // The same "CWS ML" fade can qualify via Team Form AND an H2H record —
        // one ticket must never carry it twice, keeping the deeper sample.
        let pool = [
            makeLeg(subject: "White Sox", game: "1", odds: 114, n: 5, bet: "CWS ML"),
            makeLeg(subject: "White Sox", game: "1", odds: 114, n: 3, bet: "CWS ML"),
        ]
        let chosen = ParlayGodEngine.assemble(pool, onePerGame: false)
        XCTAssertEqual(chosen.count, 1)
        XCTAssertEqual(chosen[0].streakN, 5)
    }

    func testAssembleMarketDiversityCap() {
        let pool = (0..<5).map { i in
            makeLeg(subject: "P\(i)", game: "g\(i)", odds: -110, n: 10 - i, market: "batter_hits")
        } + [makeLeg(subject: "Q", game: "g9", odds: -110, n: 3, market: "batter_rbis")]
        let chosen = ParlayGodEngine.assemble(pool, onePerGame: true)
        XCTAssertEqual(chosen.filter { $0.marketKey == "batter_hits" }.count, 2)
        XCTAssertTrue(chosen.contains { $0.marketKey == "batter_rbis" })
    }

    func testAssembleBlocksOppositeTotalsSides() {
        let over = makeLeg(subject: "Overs", game: "1", odds: -105, n: 5,
                           totalsFamily: "ou", totalsSide: "over")
        let under = makeLeg(subject: "Unders", game: "1", odds: -115, n: 4,
                            totalsFamily: "ou", totalsSide: "under")
        let chosen = ParlayGodEngine.assemble([over, under], onePerGame: false)
        XCTAssertEqual(chosen.count, 1)
        XCTAssertEqual(chosen[0].subject, "Overs")
    }

    func testAssembleBlocksOpposingTeamsInSameGame() {
        let home = makeLeg(subject: "Yankees", game: "1", odds: -120, n: 6, backedTeam: "NYY")
        let away = makeLeg(subject: "Red Sox", game: "1", odds: 100, n: 5, backedTeam: "BOS")
        let chosen = ParlayGodEngine.assemble([home, away], onePerGame: false)
        XCTAssertEqual(chosen.count, 1)
        XCTAssertEqual(chosen[0].subject, "Yankees")
    }

    func testAssembleAllowsOpposingTeamsAcrossGames() {
        let a = makeLeg(subject: "Yankees", game: "1", odds: -120, n: 6, backedTeam: "NYY")
        let b = makeLeg(subject: "Red Sox", game: "2", odds: 100, n: 5, backedTeam: "BOS")
        XCTAssertEqual(ParlayGodEngine.assemble([a, b], onePerGame: true).count, 2)
    }

    func testAssembleExclusionSupportsMultipleCards() {
        let pool = [
            makeLeg(subject: "A", game: "1", odds: -110, n: 10),
            makeLeg(subject: "B", game: "1", odds: -110, n: 9),
            makeLeg(subject: "C", game: "1", odds: -110, n: 8),
        ]
        let first = ParlayGodEngine.assemble(pool, maxLegs: 2, onePerGame: false)
        let used = Set(first.map(ParlayGodEngine.exclusionKey))
        let second = ParlayGodEngine.assemble(pool, maxLegs: 2, onePerGame: false, excluding: used)
        XCTAssertEqual(first.map(\.subject), ["A", "B"])
        XCTAssertEqual(second.map(\.subject), ["C"])
    }

    func testAssembleIsDeterministic() {
        let pool = [
            makeLeg(subject: "A", game: "1", odds: -110, n: 5),
            makeLeg(subject: "B", game: "2", odds: -110, n: 5),
            makeLeg(subject: "C", game: "3", odds: -110, n: 5),
        ]
        let runs = (0..<5).map { _ in ParlayGodEngine.assemble(pool, onePerGame: true).map(\.id) }
        XCTAssertTrue(runs.dropFirst().allSatisfy { $0 == runs[0] })
    }

    // MARK: - Tickets

    func testSlateTicketsDropThinCategories() {
        // Two recent-form legs (below minLegs) + three team-form legs.
        let pool = [
            makeLeg(subject: "A", game: "1", odds: -110, n: 10, category: .recentForm),
            makeLeg(subject: "B", game: "2", odds: -110, n: 10, category: .recentForm),
            makeLeg(subject: "C", game: "3", odds: -110, n: 5, category: .teamForm),
            makeLeg(subject: "D", game: "4", odds: -110, n: 5, category: .teamForm),
            makeLeg(subject: "E", game: "5", odds: -110, n: 5, category: .teamForm),
        ]
        let tickets = ParlayGodEngine.slateTickets(from: pool)
        XCTAssertEqual(tickets.count, 1)
        XCTAssertEqual(tickets.first?.category, .teamForm)
        XCTAssertEqual(tickets.first?.legs.count, 3)
    }

    func testSlateTicketsExcludePropLegs() {
        // Parlay God (Outliers/Search) is game-markets only; props belong to
        // Props Cheats. Three deep prop legs must not leak onto the slate rail.
        let pool = [
            makeLeg(subject: "P1", game: "1", odds: -110, n: 10, category: .dayNight, kind: .prop),
            makeLeg(subject: "P2", game: "2", odds: -110, n: 10, category: .dayNight, kind: .prop),
            makeLeg(subject: "P3", game: "3", odds: -110, n: 10, category: .dayNight, kind: .prop),
            makeLeg(subject: "A", game: "4", odds: -110, n: 5, category: .teamForm, kind: .team),
            makeLeg(subject: "B", game: "5", odds: -110, n: 5, category: .teamForm, kind: .team),
            makeLeg(subject: "C", game: "6", odds: -110, n: 5, category: .teamForm, kind: .team),
        ]
        let tickets = ParlayGodEngine.slateTickets(from: pool)
        XCTAssertEqual(tickets.map(\.category), [.teamForm])
        XCTAssertTrue(tickets.allSatisfy { $0.legs.allSatisfy { $0.kind == .team } })
    }

    func testSlateTicketsKeepStaleSlatesSeparate() {
        // A slate with no parseable kickoffs — or entirely past dates, like
        // the NFL dry-run — never merges: each sport fields its own card
        // (MLB first) so a merged ticket is always a placeable parlay.
        let now = isoDate("2026-07-20T12:00:00+00:00")
        let pool = [
            makeLeg(subject: "A", game: "1", odds: -110, n: 5, category: .teamForm),
            makeLeg(subject: "B", game: "2", odds: -110, n: 5, category: .teamForm),
            makeLeg(subject: "C", game: "3", odds: -110, n: 5, category: .teamForm),
            makeLeg(subject: "D", game: "2025_12_A_B", odds: -110, n: 8, category: .teamForm, sport: .nfl, kickoff: "2025-11-23T18:00:00+00:00"),
            makeLeg(subject: "E", game: "2025_12_C_D", odds: -110, n: 8, category: .teamForm, sport: .nfl, kickoff: "2025-11-23T18:00:00+00:00"),
            makeLeg(subject: "F", game: "2025_12_E_F", odds: -110, n: 8, category: .teamForm, sport: .nfl, kickoff: "2025-11-23T18:00:00+00:00"),
        ]
        let tickets = ParlayGodEngine.slateTickets(from: pool, now: now)
        XCTAssertEqual(tickets.map(\.sports), [[.mlb], [.nfl]])
        XCTAssertTrue(tickets.allSatisfy { ticket in
            ticket.legs.allSatisfy { $0.sport == ticket.sports[0] }
        })
        XCTAssertEqual(ParlayGodEngine.sports(in: tickets), [.mlb, .nfl])
    }

    func testSlateTicketsMergeConcurrentLiveSlates() {
        // Both slates live (upcoming games) → ONE cross-sport card per
        // category, deepest streaks first regardless of league.
        let now = isoDate("2026-09-20T12:00:00+00:00")
        let mlbKick = "2026-09-20T23:00:00+00:00"
        let nflKick = "2026-09-21T17:00:00+00:00"
        let pool = [
            makeLeg(subject: "A", game: "1", odds: -110, n: 5, category: .teamForm, kickoff: mlbKick),
            makeLeg(subject: "B", game: "2", odds: -110, n: 4, category: .teamForm, kickoff: mlbKick),
            makeLeg(subject: "C", game: "2026_03_A_B", odds: -110, n: 8, category: .teamForm, sport: .nfl, kickoff: nflKick),
            makeLeg(subject: "D", game: "2026_03_C_D", odds: -110, n: 3, category: .teamForm, sport: .nfl, kickoff: nflKick),
        ]
        let tickets = ParlayGodEngine.slateTickets(from: pool, now: now)
        XCTAssertEqual(tickets.count, 1)
        XCTAssertEqual(tickets[0].sports, [.mlb, .nfl])
        XCTAssertEqual(tickets[0].legs.map(\.subject), ["C", "A", "B", "D"])
    }

    private func isoDate(_ raw: String) -> Date {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: raw)!
    }

    func testPropsTicketsExcludeTeamLegs() {
        let pool = [
            makeLeg(subject: "A", game: "1", odds: -110, n: 10, category: .recentForm, kind: .prop),
            makeLeg(subject: "B", game: "1", odds: -110, n: 9, category: .recentForm, kind: .prop),
            makeLeg(subject: "C", game: "2", odds: -110, n: 8, category: .recentForm, kind: .prop),
            makeLeg(subject: "Team", game: "3", odds: -110, n: 10, category: .recentForm, kind: .team),
        ]
        let tickets = ParlayGodEngine.propsTickets(from: pool)
        XCTAssertEqual(tickets.count, 1)
        XCTAssertFalse(tickets.first?.legs.contains { $0.kind == .team } ?? true)
    }

    func testGameTicketsSeparateAlternateLinesOnTheSameProp() {
        func hits(_ player: Int, _ line: Double) -> ParlayLeg {
            ParlayLeg(kind: .prop, category: .alternateLines, gameKey: "g", matchupLabel: "A @ B",
                      gameTimeEt: nil, subject: "Player", teamAbbr: "A", playerId: player,
                      propLine: line, propOver: true, betText: "Over \(line) hits", odds: 120,
                      evidence: "", streakN: 5, marketKey: "batter_hits")
        }
        XCTAssertTrue(ParlayGodEngine.conflicts(hits(1, 0.5), hits(1, 1.5)))
        XCTAssertFalse(ParlayGodEngine.conflicts(hits(1, 0.5), hits(2, 1.5)))
    }

    func testGameTicketsScopeAndCascade() {
        let pool = [
            makeLeg(subject: "A", game: "g", odds: -110, n: 10),
            makeLeg(subject: "B", game: "g", odds: -110, n: 9),
            makeLeg(subject: "C", game: "g", odds: -110, n: 8),
            makeLeg(subject: "D", game: "other", odds: -110, n: 10),
        ]
        let tickets = ParlayGodEngine.gameTickets(from: pool, gameKey: "g")
        XCTAssertEqual(tickets.count, 1)
        XCTAssertTrue(tickets.first?.legs.allSatisfy { $0.gameKey == "g" } ?? false)
        XCTAssertEqual(tickets.first?.legs.count, 3)
    }

    func testGameTicketsAllowRepeatSubjectsForTeamOnlyPools() {
        // A game only has two team subjects — same-game cards may stack one
        // team across markets (ML + F5 ML + Over), which is a legitimate SGP.
        let pool = [
            makeLeg(subject: "Yankees", game: "g", odds: -120, n: 6, bet: "NYY ML", market: "ml", backedTeam: "NYY"),
            makeLeg(subject: "Yankees", game: "g", odds: -110, n: 5, bet: "F5 NYY ML", market: "f5_ml", backedTeam: "NYY"),
            makeLeg(subject: "Yankees", game: "g", odds: -105, n: 4, bet: "Over 8.5", market: "ou", totalsFamily: "ou", totalsSide: "over"),
        ]
        let tickets = ParlayGodEngine.gameTickets(from: pool, gameKey: "g")
        XCTAssertEqual(tickets.first?.legs.count, 3)
    }

    // MARK: - Bet text

    func testPropBetTextThresholdStyle() {
        XCTAssertEqual(ParlayGodEngine.propBetText(market: "batter_hits", line: 0.5, over: true).hasPrefix("1+"), true)
        XCTAssertEqual(ParlayGodEngine.propBetText(market: "batter_hits", line: 1.5, over: true).hasPrefix("2+"), true)
        XCTAssertTrue(ParlayGodEngine.propBetText(market: "batter_hits", line: 1.5, over: false).hasPrefix("Under 1.5"))
    }

    func testShortName() {
        XCTAssertEqual(ParlayGodEngine.shortName("Aaron Judge"), "A. Judge")
        XCTAssertEqual(ParlayGodEngine.shortName("Luis Gurriel Jr."), "L. Gurriel Jr.")
        XCTAssertEqual(ParlayGodEngine.shortName("Ichiro"), "Ichiro")
    }

    // MARK: - Helpers

    /// Default market is unique per subject so the per-market diversity cap
    /// stays out of tests that aren't exercising it (pass `market:` to opt in).
    private func makeLeg(
        subject: String,
        game: String,
        odds: Int,
        n: Int = 5,
        bet: String? = nil,
        market: String? = nil,
        category: ParlayGodCategory = .teamForm,
        kind: ParlayLeg.Kind = .team,
        sport: ParlaySport = .mlb,
        kickoff: String? = nil,
        backedTeam: String? = nil,
        totalsFamily: String? = nil,
        totalsSide: String? = nil
    ) -> ParlayLeg {
        ParlayLeg(
            kind: kind,
            sport: sport,
            category: category,
            gameKey: game,
            matchupLabel: "AWY @ HOM",
            gameTimeEt: kickoff,
            subject: subject,
            teamAbbr: backedTeam,
            playerId: nil,
            betText: bet ?? "\(subject) bet",
            odds: odds,
            evidence: "Won \(n) straight",
            streakN: n,
            marketKey: market ?? "mkt-\(subject)",
            backedTeamAbbr: backedTeam,
            totalsFamily: totalsFamily,
            totalsSide: totalsSide
        )
    }

    // MARK: - Streak date ranges

    /// A streak has to say WHEN. Willis's real pass-TD run was 2024 wk2, wk3 and 2025 wk17 —
    /// "Hit in 3 straight" read as recent form and wasn't.
    func testSpanLabelCrossesSeasons() {
        let g = [
            NFLPropRecentGame(opp: "IND", week: 2, actual: 1, line: 0.5, season: 2024),
            NFLPropRecentGame(opp: "TEN", week: 3, actual: 1, line: 0.5, season: 2024),
            NFLPropRecentGame(opp: "BAL", week: 17, actual: 1, line: 0.5, season: 2025),
        ]
        XCTAssertEqual(ParlayGodEngine.spanLabel(g), " — 2024 wk2 to 2025 wk17")
    }

    func testSpanLabelWithinOneSeason() {
        let g = [
            NFLPropRecentGame(opp: "SEA", week: 6, actual: 14, line: 6.5, season: 2025),
            NFLPropRecentGame(opp: "ARI", week: 12, actual: 12, line: 2.5, season: 2025),
        ]
        XCTAssertEqual(ParlayGodEngine.spanLabel(g), " — 2025 wks 6-12")
    }

    func testSpanLabelSingleGameAndUndated() {
        XCTAssertEqual(
            ParlayGodEngine.spanLabel([NFLPropRecentGame(opp: "GB", week: 4, actual: 3, season: 2026)]),
            " — 2026 wk4")
        // No season/week -> no claim about when.
        XCTAssertEqual(ParlayGodEngine.spanLabel([NFLPropRecentGame(opp: "GB", week: nil, actual: 3)]), "")
        XCTAssertEqual(ParlayGodEngine.spanLabel([]), "")
    }
}
