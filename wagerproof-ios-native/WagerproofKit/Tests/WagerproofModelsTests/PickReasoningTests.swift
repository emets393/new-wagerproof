import XCTest
@testable import WagerproofModels

final class PickReasoningTests: XCTestCase {
    /// The saved response for a real NFL ticket. The model projects slightly
    /// above the line on an Under, while the prose calls it a modest edge.
    private static let washington = """
    {
      "bet_type": "team_total",
      "confidence": 3,
      "decision_trace": {
        "leaned_metrics": [
          {
            "metric_key": "signal_season_record",
            "metric_value": "5-2",
            "personality_trait": "I prefer repeatable, lower-variance favorites and proven spots over speculative narratives.",
            "source_tool_call_id": "get_signals",
            "why_it_mattered": "The live signal is winning and directly names this exact team-total side."
          },
          {
            "metric_key": "signal_backtest",
            "metric_value": "69.6% / +32.8% ROI (n=46, 3/3 seasons 69-71%)",
            "personality_trait": "I prioritize evidence-backed reliability because variance is the enemy.",
            "source_tool_call_id": "get_signals",
            "why_it_mattered": "The sizable validated sample supports trusting the under despite the model projection being close to the line."
          },
          {
            "metric_key": "model_away_pred",
            "metric_value": "18.08",
            "personality_trait": "I stay calibrated and reduce exposure when the independent model does not strongly confirm the signal.",
            "source_tool_call_id": "get_model_predictions",
            "why_it_mattered": "The projection is just above 17.5, limiting stake size and keeping this from being a high-confidence play."
          },
          {
            "metric_key": "market_team_total_under_price",
            "metric_value": "17.5 at -128",
            "personality_trait": "I seek disciplined value and only submit fully grounded prices.",
            "source_tool_call_id": "get_market_odds",
            "why_it_mattered": "The fetched line and price provide a playable market rather than requiring an invented spread price."
          }
        ]
      },
      "game_id": "2026_16_WAS_MIN",
      "key_factors": [
        "Bettable December Wall signal: Washington TT Under 17.5, season 5-2",
        "Validated back-test: 69.6% hit rate, +32.8% ROI, n=46",
        "Model away/team projection: Washington 18.08 points",
        "Market price: Under 17.5 at -128"
      ],
      "odds": "-128",
      "period": "full",
      "reasoning": "The bettable December Wall team-total-under signal is 5-2 this season with a 69.6% back-test hit rate and +32.8% ROI across 46 historical cases. Washington's model projection is only 18.08 points against a 17.5 line, so this is a modest rather than aggressive model edge, but the signal quality and -128 price keep the under above my threshold.",
      "selection": "Washington Commanders Under 17.5",
      "units": 1.5
    }
    """

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func metric(_ key: String, _ value: String, why: String = "", source: String? = nil) -> JSONValue {
        var fields: [String: JSONValue] = ["metric_key": .string(key), "metric_value": .string(value), "why_it_mattered": .string(why)]
        if let source { fields["source_tool_call_id"] = .string(source) }
        return .object(fields)
    }

    private func trace(_ metrics: [JSONValue], rationale: String? = nil) -> JSONValue {
        var fields: [String: JSONValue] = ["leaned_metrics": .array(metrics)]
        if let rationale { fields["rationale_summary"] = .string(rationale) }
        return .object(fields)
    }

    private func pick(
        _ selection: String, type: String = "total", matchup: String = "Buffalo Bills @ Kansas City Chiefs",
        sport: AgentSport = .nfl, period: String? = "full", odds: String? = "-110", units: Double = 1,
        trace: JSONValue? = nil, audit: JSONValue? = nil, factors: [String]? = nil, reasoning: String = "",
        propMarket: String? = nil, propLine: Double? = nil, propDirection: String? = nil
    ) -> AgentPick {
        AgentPick(id: "p", avatarId: "a", gameId: "g", sport: sport, matchup: matchup, gameDate: "2026-12-26",
                  betType: type, pickSelection: selection, odds: odds, units: units, confidence: 3, reasoningText: reasoning,
                  keyFactors: factors, result: .pending, actualResult: nil, gradedAt: nil, createdAt: "",
                  aiDecisionTrace: trace, aiAuditPayload: audit, period: period, propPlayer: propMarket == nil ? nil : "Josh Allen",
                  propMarket: propMarket, propLine: propLine, propDirection: propDirection)
    }

    private func reasons(_ pick: AgentPick, _ name: String = "Ace") -> PickReasoning { PickReasoning(pick: pick, agentName: name) }

    private func washingtonPick(storedPayload: Bool = true) throws -> AgentPick {
        let payload = try json(Self.washington)
        return pick("Washington Commanders Under 17.5", type: "team_total", matchup: "Washington Commanders @ Minnesota Vikings",
                    odds: "-128", units: 1.5, trace: payload["decision_trace"],
                    audit: storedPayload ? .object(["model_response_payload": payload]) : nil,
                    factors: payload["key_factors"]?.arrayValue?.compactMap(\.stringValue),
                    reasoning: payload["reasoning"]?.stringValue ?? "")
    }

    func testRecentATSRatesStayNeutralAndReadable() throws {
        for (key, value) in [("recent_home_ats_pct", "0.586206896551724"), ("home_ats_recent", "58.62%")] {
            let ticket = pick("Kansas City Chiefs +3", type: "spread", trace: trace([metric(key, value)]))
            let factor = try XCTUnwrap(reasons(ticket).factors.first)
            XCTAssertEqual(factor.value, "58.6%")
            XCTAssertEqual(factor.role, .context)
        }
    }

    // MARK: Real ticket

    func testWashingtonShowsSupportAndTheOpposingProjection() throws {
        let factors = reasons(try washingtonPick(), "Frank").factors
        XCTAssertEqual(factors.map(\.title), ["December Wall", "Historical hit rate", "Model projection", "Market price"])
        XCTAssertEqual(factors.map(\.value), ["5–2", "69.6%", "18.08", "-128"])
        XCTAssertEqual(factors.map(\.context), ["This season’s signal record", "46 cases over 3 seasons",
                                               "0.58 points above the line", "Under 17.5 at pick time"])
        XCTAssertEqual(factors.map(\.role), [.supports, .supports, .caution, .context])
        XCTAssertEqual(factors.map(\.roleLabel), ["Supports the Under", "Supports the Under", "Caution for the Under", "Price at pick time"])
        XCTAssertEqual(factors.map(\.source), ["WagerProof signals", "WagerProof signals", "Model predictions", "Market odds"])
        XCTAssertEqual(factors.map(\.visual), [
            .record(wins: 5, losses: 2, pushes: 0), .backtest(hitRate: 69.6, roi: "+32.8%", sample: 46),
            .comparison(line: 17.5, projection: 18.08), .price(line: "Under 17.5", odds: "-128")
        ])
        XCTAssertEqual(factors[2].headline, "The model leans Over")
        XCTAssertEqual(factors[2].detail, "Washington Commanders must score 17 or fewer for this pick to win.")
        XCTAssertTrue(factors[2].spoken.contains("Caution for the Under"))
        XCTAssertEqual(factors[1].detail, "The signal hit between 69% and 71% in each of the 3 seasons tested.")
        XCTAssertTrue(factors.allSatisfy { $0.explanation?.isEmpty == false && $0.hasDetail })
    }

    func testWashingtonSummaryStatesFactsInsteadOfTheMisleadingEdge() throws {
        let summary = reasons(try washingtonPick(), "Frank").summary
        XCTAssertEqual(summary, "December Wall, a signal for the Under, is 5–2 this season and hit 69.6% across 46 past cases. "
                       + "The model projects 18.08 points, above the 17.5 line, so Frank kept the stake to 1.5 units.")
        XCTAssertFalse(summary.contains("edge"))
        XCTAssertTrue(reasons(try washingtonPick(), "Nova").summary.contains("so Nova kept"))
    }

    func testPersonalityTraitsNeverReachTheTicket() throws {
        let result = reasons(try washingtonPick())
        let shown = [result.summary] + result.factors.flatMap { [$0.title, $0.context ?? "", $0.detail ?? "", $0.explanation ?? ""] }
        XCTAssertFalse(shown.contains { $0.contains("lower-variance") || $0.contains("variance is the enemy") })
    }

    func testTraceWithoutTheStoredPayloadStillWorks() throws {
        XCTAssertEqual(reasons(try washingtonPick(storedPayload: false)).factors.map(\.role), [.supports, .supports, .caution, .context])
    }

    // MARK: Support and caution

    func testSameProjectionSwitchesRoleWithTheSide() {
        let saved = trace([metric("model_total_projection", "50.2")])
        let over = reasons(pick("Over 47.5", trace: saved)), under = reasons(pick("Under 47.5", trace: saved))
        XCTAssertEqual(over.factors[0].role, .supports)
        XCTAssertEqual(over.factors[0].detail, "The teams must combine for 48 or more points for this pick to win.")
        XCTAssertEqual(under.factors[0].role, .caution)
        XCTAssertEqual(over.summary, "The model projects 50.2 points, above the 47.5 line.")
        XCTAssertEqual(under.summary, "The model projects 50.2 points, above the 47.5 line, which leans Over.")
        XCTAssertEqual(reasons(pick("Over 47", trace: trace([metric("pred_total", "47")]))).factors[0].role, .context)
        XCTAssertEqual(reasons(pick("Under 47", trace: saved)).factors[0].detail, "The teams must combine for 46 or fewer points for this pick to win.")
    }

    func testProjectionIsNotComparedWithADifferentBet() {
        // Wrong team, wrong scope and wrong period all leave the direction unknown.
        let team = pick("Buffalo Bills Under 24.5", type: "team_total", trace: trace([metric("model_home_pred", "27.1"), metric("model_pred_total", "50")]))
        XCTAssertEqual(reasons(team).factors.map(\.role), [.context, .context])
        XCTAssertEqual(reasons(team).factors[0].context, "Kansas City Chiefs")
        XCTAssertEqual(reasons(pick("Under 24.5 1H", period: "h1", trace: trace([metric("model_pred_total", "50")]))).factors[0].role, .context)
        XCTAssertEqual(reasons(pick("Under 24.5 1H", period: "h1", trace: trace([metric("h1_pred_total", "20")]))).factors[0].role, .supports)
        XCTAssertEqual(reasons(pick("Bills -3.5", type: "spread", trace: trace([metric("pred_margin", "5.3")]))).factors[0].role, .context)
        XCTAssertNil(reasons(pick("Over 47.5", trace: trace([metric("model_away_pred", "27.1")]))).factors[0].visual)
    }

    func testStakeIsOnlyExplainedWhenTheAgentSaidSo() {
        let signal = metric("signal_season_record", "6-1")
        let point = ["Cold Front signal: Under 47.5"]
        func summary(_ why: String) -> String {
            reasons(pick("Under 47.5", trace: trace([signal, metric("model_pred_total", "48", why: why)]), factors: point)).summary
        }
        XCTAssertTrue(summary("This reduces my exposure.").hasSuffix("above the 47.5 line, so Ace kept the stake to 1 unit."))
        XCTAssertTrue(summary("Close to the number.").hasSuffix("above the 47.5 line, which leans Over."))
    }

    func testSignalDirectionNeedsEvidence() {
        let saved = trace([metric("signal_season_record", "5-2"), metric("signal_backtest", "61% / +9% ROI (n=80)")])
        func roles(_ points: [String]?) -> [PickFactor.Role] { Array(reasons(pick("Under 47.5", trace: saved, factors: points)).factors.map(\.role).prefix(2)) }
        XCTAssertEqual(roles(nil), [.context, .context])
        XCTAssertEqual(roles(["Cold Front signal: Under 47.5"]), [.supports, .supports])
        XCTAssertEqual(roles(["Cold Front signal: Over 47.5"]), [.context, .context])
        XCTAssertEqual(roles(["Fading the Cold Front signal on the Under"]), [.context, .context])
        XCTAssertEqual(roles(["Cold Front signal: Under 47.5", "Pace Up signal: Over 47.5"]), [.context, .context])
    }

    func testHitRateWithoutHistoricalOddsDoesNotImplyProfit() {
        let saved = trace([metric("signal_backtest", "61% (n=80)")])
        let result = reasons(pick("Under 47.5", odds: "-200", trace: saved, factors: ["Cold Front signal: Under 47.5"]))
        XCTAssertEqual(result.factors[0].role, .context)
        XCTAssertEqual(result.factors[0].headline, "The historical hit rate")
        XCTAssertEqual(result.factors[0].visual, .backtest(hitRate: 61, roi: nil, sample: 80))
    }

    func testOtherTeamOrDifferentTotalCannotSupportThisTeamTotal() {
        let saved = trace([metric("signal_season_record", "5-2")])
        for point in ["Safe Zone signal: Kansas City Chiefs Under 24.5", "Safe Zone signal: Buffalo Bills Under 30.5"] {
            let result = reasons(pick("Buffalo Bills Under 24.5", type: "team_total", trace: saved, factors: [point]))
            XCTAssertEqual(result.factors[0].role, .context)
        }
    }

    func testMalformedNumbersLeaveTheTicketUsable() {
        let saved = trace([metric("signal_season_record", "9223372036854775807-2"), metric("model_total_projection", "51")])
        let result = reasons(pick("Under " + String(repeating: "9", count: 500), trace: saved))
        XCTAssertNil(result.factors[0].visual)
        XCTAssertEqual(result.factors[1].role, .context)
    }

    func testLosingSignalIsACaution() {
        let saved = trace([metric("signal_season_record", "2-5"), metric("signal_backtest", "54% / -3.1% ROI (n=120)")])
        let result = reasons(pick("Under 47.5", trace: saved, factors: ["Cold Front signal: Under 47.5"]))
        XCTAssertEqual(result.factors.map(\.role), [.caution, .caution])
        XCTAssertEqual(result.factors[1].visual, .backtest(hitRate: 54, roi: "-3.1%", sample: 120))
        XCTAssertEqual(result.factors[0].headline, "A losing record this season")
    }

    func testTeamRecordsAndProbabilitiesFollowTheNamedSide() {
        let saved = trace([metric("home_ats_record", "3-8"), metric("away_ats_record", "9-2-1"), metric("home_cover_prob", "0.44"), metric("spread_cover_prob", "0.61")])
        let result = reasons(pick("Bills -3.5", type: "spread", trace: saved))
        XCTAssertEqual(result.factors.map(\.role), [.supports, .supports, .supports, .context])
        XCTAssertEqual(result.factors[1].value, "9–2–1")
        XCTAssertEqual(result.factors[2].value, "44%")
        XCTAssertEqual(reasons(pick("Chiefs +3.5", type: "spread", trace: saved)).factors.map(\.role), [.caution, .caution, .caution, .context])
        // A dog under 50% can still be worth its price.
        let dog = reasons(pick("Bills +150", type: "moneyline", trace: trace([metric("model_away_win_prob", "45%")])))
        XCTAssertEqual(dog.factors[0].role, .context)
    }

    func testPropProjectionComparesOnlyTheSameMarket() {
        func roles(_ key: String) -> PickFactor.Role {
            reasons(pick("Josh Allen Under 244.5 Passing Yards", type: "prop", trace: trace([metric(key, "231.4")]),
                         propMarket: "passing_yards", propLine: 244.5, propDirection: "under")).factors[0].role
        }
        XCTAssertEqual(roles("projected_passing_yards"), .supports)
        XCTAssertEqual(roles("model_projection"), .supports)
        XCTAssertEqual(roles("projected_rushing_yards"), .context)
    }

    // MARK: Fallbacks

    func testUnrecognizedMetricsStayReadable() {
        let saved = trace([
            metric("defensive_epaPerPlay_rank", "4th", why: "Their red_zone_defense has held up"),
            metric("travel_note", "Third road game in eleven days for Buffalo", why: "Fatigue matters."),
            .object(["metric": .string("rest_days"), "metric_value": .int(9)]),
            .object(["metric_key": .string("empty")])
        ])
        let factors = reasons(pick("Over 47.5", trace: saved)).factors
        XCTAssertEqual(factors.map(\.title), ["Defensive epa per play rank", "Travel note", "Rest days"])
        XCTAssertEqual(factors[0].explanation, "Their red zone defense has held up.")
        XCTAssertNil(factors[1].value)
        XCTAssertEqual(factors[1].context, "Third road game in eleven days for Buffalo")
        XCTAssertEqual(factors[2].value, "9")
        XCTAssertFalse(factors[2].hasDetail)
        XCTAssertTrue(factors.allSatisfy { $0.role == .context })
    }

    func testOnlyBaseballStartersArePitchers() {
        let saved = trace([metric("starter_rest_days", "3")])
        XCTAssertEqual(reasons(pick("Over 47.5", sport: .mlb, trace: saved)).factors[0].kind, .pitching)
        XCTAssertEqual(reasons(pick("Over 47.5", sport: .nba, trace: saved)).factors[0].kind, .note)
        XCTAssertEqual(reasons(pick("Over 8.5", sport: .mlb, factors: ["Starter allowed 3 runs in 2 starts"])).factors[0].kind, .pitching)
    }

    func testMissingTraceUsesKeyFactorsAndWrittenReasoning() {
        let long = "Both teams have played fast over the last four weeks and neither has a healthy secondary going into Sunday. "
            + "The total of 47.5 opened at 45. " + "Kansas City averages 28.4 points at home, and Buffalo has cleared 24 in six straight road games. "
            + "The weather is clear."
        let result = reasons(pick("Over 47.5", factors: ["Model total: 50.2 vs 47.5 market", "Pace: 4th", " ", "The over hit in 7 of 10 meetings"], reasoning: long))
        XCTAssertEqual(result.factors.map(\.title), ["Model total", "Pace", "The over hit in 7 of 10 meetings"])
        XCTAssertEqual(result.factors.map(\.value), [nil, "4th", nil])
        XCTAssertEqual(result.factors.map(\.kind), [.projection, .pace, .headToHead])
        XCTAssertTrue(result.factors.allSatisfy { $0.role == .context && !$0.hasDetail })
        XCTAssertTrue(result.summary.hasSuffix("opened at 45."))
        XCTAssertEqual(result.fullText, long)
    }

    func testServerFallbacksAreNotShownAsTheAgentsReasons() {
        let copied = trace([metric("key_factor_1", "Bills rested", why: "Bills rested")], rationale: "Rest edge for Buffalo.")
        let result = reasons(pick("Bills -3", type: "spread", trace: copied, factors: ["Bills had ten days off"], reasoning: "Rest edge for Buffalo."))
        XCTAssertEqual(result.factors.map(\.title), ["Bills had ten days off"])
        XCTAssertEqual(result.summary, "Rest edge for Buffalo.")
        XCTAssertNil(result.fullText)

        let snapshot = trace([metric("vegas_lines.home_spread", "3.5", why: "The spread baseline was set.")])
        let stored: JSONValue = .object(["model_response_payload": .object(["selection": .string("Bills -3.5")])])
        XCTAssertEqual(reasons(pick("Bills -3.5", type: "spread", trace: snapshot, audit: stored, factors: ["Ten days off for Buffalo"])).factors.map(\.title),
                       ["Ten days off for Buffalo"])
    }

    func testNothingSaved() {
        let result = reasons(pick("Over 47.5"))
        XCTAssertTrue(result.summary.isEmpty)
        XCTAssertTrue(result.factors.isEmpty)
        XCTAssertNil(result.fullText)
    }

    func testAdditionalKeyFactorsNeedANewNumber() {
        let result = reasons(pick("Over 47.5", trace: trace([metric("model_pred_total", "50.2")]),
                                  factors: ["Model total 50.2", "Over 47.5 at -110", "Seven of 9 meetings went over"]))
        XCTAssertEqual(result.factors.map(\.title), ["Model projection", "Seven of 9 meetings went over"])
    }

    func testOpaqueCallIDsResolveThroughTheToolTrace() {
        let payload: JSONValue = .object([
            "model_response_payload": .object(["decision_trace": trace([
                metric("a", "1", source: "call_x9"), metric("b", "2", source: "slate"),
                metric("c", "3", source: "functions.get_line_movement:4"), metric("d", "4", source: "call_unknown")
            ])]),
            "tool_trace": .array([.object(["tool_call_id": .string("call_x9"), "name": .string("get_public_betting")])])
        ])
        XCTAssertEqual(reasons(pick("Over 47.5", audit: payload)).factors.map(\.source), ["Public betting", "Today’s slate", "Line movement", nil])
    }

    func testParlayKeepsNeutralFactors() {
        let parlay = AgentParlay(id: "x", avatarId: "a", sport: .multi, legsCount: 2, combinedOdds: "+260", units: 1, confidence: 3,
                                 reasoningText: "Two independent games.", keyFactors: ["Bills signal is 6-1", "Dodgers win probability: 61%"],
                                 aiDecisionTrace: trace([metric("model_pred_total", "50.2")]),
                                 result: .pending, targetDate: "2026-12-26", createdAt: "", legs: [])
        let result = PickReasoning(parlay: parlay, agentName: "Ace")
        XCTAssertEqual(result.factors.count, 3)
        XCTAssertTrue(result.factors.allSatisfy { $0.role == .context })
        XCTAssertEqual(result.summary, "Two independent games.")
    }

    func testScaleKeepsASmallGapSmall() {
        let scale = PickFactor.scale(line: 17.5, projection: 18.08)
        XCTAssertEqual(scale.lower, 16)
        XCTAssertEqual(scale.upper, 20)
        for (line, projection) in [(0.5, 0.7), (47.5, 50.2), (224.5, 231), (244.5, 188), (1, 900)] {
            let scale = PickFactor.scale(line: line, projection: projection)
            XCTAssertLessThanOrEqual(scale.lower, min(line, projection))
            XCTAssertGreaterThanOrEqual(scale.upper, max(line, projection))
        }
    }

    func testTeamNamesThatShareWords() {
        let college = pick("Michigan Under 24.5", type: "team_total", matchup: "Michigan State @ Michigan", sport: .cfb,
                           trace: trace([metric("home_pred", "21"), metric("away_pred", "21")]))
        XCTAssertEqual(reasons(college).factors.map(\.role), [.supports, .context])
    }
}
