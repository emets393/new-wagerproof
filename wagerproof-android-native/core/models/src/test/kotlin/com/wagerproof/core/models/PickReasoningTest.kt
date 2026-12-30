package com.wagerproof.core.models

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Same cases as iOS `PickReasoningTests`. */
class PickReasoningTest {
    private val supports = PickFactor.Role.SUPPORTS
    private val caution = PickFactor.Role.CAUTION
    private val context = PickFactor.Role.CONTEXT

    /**
     * The saved response for a real NFL ticket. The model projects slightly
     * above the line on an Under, while the prose calls it a modest edge.
     */
    private val washington: JsonObject = Json.parseToJsonElement(
        """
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
        """,
    ).jsonObject

    private fun metric(key: String, value: String, why: String = "", source: String? = null): JsonElement = buildJsonObject {
        put("metric_key", key)
        put("metric_value", value)
        put("why_it_mattered", why)
        source?.let { put("source_tool_call_id", it) }
    }

    private fun trace(vararg metrics: JsonElement, rationale: String? = null): JsonElement = buildJsonObject {
        put("leaned_metrics", JsonArray(metrics.toList()))
        rationale?.let { put("rationale_summary", it) }
    }

    private fun pick(
        selection: String, type: String = "total", matchup: String = "Buffalo Bills @ Kansas City Chiefs",
        sport: AgentSport = AgentSport.NFL, period: String? = "full", odds: String? = "-110", units: Double = 1.0,
        trace: JsonElement? = null, audit: JsonElement? = null, factors: List<String>? = null, reasoning: String = "",
        propMarket: String? = null, propLine: Double? = null, propDirection: String? = null,
    ) = AgentPick(
        id = "p", avatarId = "a", gameId = "g", sport = sport, matchup = matchup, gameDate = "2026-12-26", betType = type,
        pickSelection = selection, odds = odds, units = units, reasoningText = reasoning, keyFactors = factors,
        aiDecisionTrace = trace, aiAuditPayload = audit, period = period,
        propPlayer = propMarket?.let { "Josh Allen" }, propMarket = propMarket, propLine = propLine, propDirection = propDirection,
    )

    private fun reasons(pick: AgentPick, name: String = "Ace") = PickReasoning.of(pick, name)
    private fun roles(pick: AgentPick) = reasons(pick).factors.map { it.role }

    private fun washingtonPick(storedPayload: Boolean = true) = pick(
        "Washington Commanders Under 17.5", type = "team_total", matchup = "Washington Commanders @ Minnesota Vikings",
        odds = "-128", units = 1.5, trace = washington["decision_trace"],
        audit = if (storedPayload) JsonObject(mapOf("model_response_payload" to washington)) else null,
        factors = washington.getValue("key_factors").jsonArray.map { it.jsonPrimitive.content },
        reasoning = washington.getValue("reasoning").jsonPrimitive.content,
    )

    @Test
    fun recentAtsRatesStayNeutralAndReadable() {
        for ((key, value) in listOf("recent_home_ats_pct" to "0.586206896551724", "home_ats_recent" to "58.62%")) {
            val factor = reasons(pick("Kansas City Chiefs +3", type = "spread", trace = trace(metric(key, value)))).factors.first()
            assertEquals("58.6%", factor.value)
            assertEquals(context, factor.role)
        }
    }

    // Real ticket

    @Test
    fun washingtonShowsSupportAndTheOpposingProjection() {
        val factors = reasons(washingtonPick(), "Frank").factors
        assertEquals(listOf("December Wall", "Historical hit rate", "Model projection", "Market price"), factors.map { it.title })
        assertEquals(listOf<String?>("5–2", "69.6%", "18.08", "-128"), factors.map { it.value })
        assertEquals(
            listOf<String?>(
                "This season’s signal record", "46 cases over 3 seasons", "0.58 points above the line", "Under 17.5 at pick time",
            ),
            factors.map { it.context },
        )
        assertEquals(listOf(supports, supports, caution, context), factors.map { it.role })
        assertEquals(
            listOf("Supports the Under", "Supports the Under", "Caution for the Under", "Price at pick time"),
            factors.map { it.roleLabel },
        )
        assertEquals(
            listOf<String?>("WagerProof signals", "WagerProof signals", "Model predictions", "Market odds"), factors.map { it.source },
        )
        assertEquals(
            listOf<PickFactor.Visual?>(
                PickFactor.Visual.Record(5, 2, 0), PickFactor.Visual.Backtest(69.6, "+32.8%", 46),
                PickFactor.Visual.Comparison(17.5, 18.08), PickFactor.Visual.Price("Under 17.5", "-128"),
            ),
            factors.map { it.visual },
        )
        assertEquals("The model leans Over", factors[2].headline)
        assertEquals("Washington Commanders must score 17 or fewer for this pick to win.", factors[2].detail)
        assertTrue("Caution for the Under" in factors[2].spoken)
        assertEquals("The signal hit between 69% and 71% in each of the 3 seasons tested.", factors[1].detail)
        assertTrue(factors.all { !it.explanation.isNullOrEmpty() && it.hasDetail })
    }

    @Test
    fun washingtonSummaryStatesFactsInsteadOfTheMisleadingEdge() {
        val summary = reasons(washingtonPick(), "Frank").summary
        assertEquals(
            "December Wall, a signal for the Under, is 5–2 this season and hit 69.6% across 46 past cases. " +
                "The model projects 18.08 points, above the 17.5 line, so Frank kept the stake to 1.5 units.",
            summary,
        )
        assertTrue("so Nova kept" in reasons(washingtonPick(), "Nova").summary)
    }

    @Test
    fun personalityTraitsNeverReachTheTicket() {
        val result = reasons(washingtonPick())
        val shown = result.factors.flatMap { listOfNotNull(it.title, it.context, it.detail, it.explanation) } + result.summary
        assertFalse(shown.any { "lower-variance" in it || "variance is the enemy" in it })
    }

    @Test
    fun traceWithoutTheStoredPayloadStillWorks() {
        assertEquals(listOf(supports, supports, caution, context), roles(washingtonPick(storedPayload = false)))
    }

    // Support and caution

    @Test
    fun sameProjectionSwitchesRoleWithTheSide() {
        val saved = trace(metric("model_total_projection", "50.2"))
        val over = reasons(pick("Over 47.5", trace = saved))
        val under = reasons(pick("Under 47.5", trace = saved))
        assertEquals(supports, over.factors[0].role)
        assertEquals("The teams must combine for 48 or more points for this pick to win.", over.factors[0].detail)
        assertEquals(caution, under.factors[0].role)
        assertEquals("The model projects 50.2 points, above the 47.5 line.", over.summary)
        assertEquals("The model projects 50.2 points, above the 47.5 line, which leans Over.", under.summary)
        assertEquals(context, roles(pick("Over 47", trace = trace(metric("pred_total", "47"))))[0])
        assertEquals(
            "The teams must combine for 46 or fewer points for this pick to win.", reasons(pick("Under 47", trace = saved)).factors[0].detail,
        )
    }

    @Test
    fun projectionIsNotComparedWithADifferentBet() {
        // Wrong team, wrong scope and wrong period all leave the direction unknown.
        val team = pick(
            "Buffalo Bills Under 24.5", type = "team_total",
            trace = trace(metric("model_home_pred", "27.1"), metric("model_pred_total", "50")),
        )
        assertEquals(listOf(context, context), roles(team))
        assertEquals("Kansas City Chiefs", reasons(team).factors[0].context)
        assertEquals(context, roles(pick("Under 24.5 1H", period = "h1", trace = trace(metric("model_pred_total", "50"))))[0])
        assertEquals(supports, roles(pick("Under 24.5 1H", period = "h1", trace = trace(metric("h1_pred_total", "20"))))[0])
        assertEquals(context, roles(pick("Bills -3.5", type = "spread", trace = trace(metric("pred_margin", "5.3"))))[0])
        assertNull(reasons(pick("Over 47.5", trace = trace(metric("model_away_pred", "27.1")))).factors[0].visual)
    }

    @Test
    fun stakeIsOnlyExplainedWhenTheAgentSaidSo() {
        fun summary(why: String) = reasons(
            pick(
                "Under 47.5", trace = trace(metric("signal_season_record", "6-1"), metric("model_pred_total", "48", why)),
                factors = listOf("Cold Front signal: Under 47.5"),
            ),
        ).summary
        assertTrue(summary("This reduces my exposure.").endsWith("above the 47.5 line, so Ace kept the stake to 1 unit."))
        assertTrue(summary("Close to the number.").endsWith("above the 47.5 line, which leans Over."))
    }

    @Test
    fun signalDirectionNeedsEvidence() {
        val saved = trace(metric("signal_season_record", "5-2"), metric("signal_backtest", "61% / +9% ROI (n=80)"))
        fun first(vararg points: String) = roles(pick("Under 47.5", trace = saved, factors = points.toList())).take(2)
        assertEquals(listOf(context, context), first())
        assertEquals(listOf(supports, supports), first("Cold Front signal: Under 47.5"))
        assertEquals(listOf(context, context), first("Cold Front signal: Over 47.5"))
        assertEquals(listOf(context, context), first("Fading the Cold Front signal on the Under"))
        assertEquals(listOf(context, context), first("Cold Front signal: Under 47.5", "Pace Up signal: Over 47.5"))
    }

    @Test
    fun hitRateWithoutHistoricalOddsDoesNotImplyProfit() {
        val factor = reasons(
            pick("Under 47.5", odds = "-200", trace = trace(metric("signal_backtest", "61% (n=80)")), factors = listOf("Cold Front signal: Under 47.5")),
        ).factors[0]
        assertEquals(context, factor.role)
        assertEquals("The historical hit rate", factor.headline)
        assertEquals(PickFactor.Visual.Backtest(61.0, null, 80), factor.visual)
    }

    @Test
    fun otherTeamOrDifferentTotalCannotSupportThisTeamTotal() {
        val saved = trace(metric("signal_season_record", "5-2"))
        for (point in listOf("Safe Zone signal: Kansas City Chiefs Under 24.5", "Safe Zone signal: Buffalo Bills Under 30.5")) {
            assertEquals(context, roles(pick("Buffalo Bills Under 24.5", type = "team_total", trace = saved, factors = listOf(point)))[0])
        }
    }

    @Test
    fun malformedNumbersLeaveTheTicketUsable() {
        val saved = trace(metric("signal_season_record", "9223372036854775807-2"), metric("model_total_projection", "51"))
        val result = reasons(pick("Under " + "9".repeat(500), trace = saved))
        assertNull(result.factors[0].visual)
        assertEquals(context, result.factors[1].role)
    }

    @Test
    fun losingSignalIsACaution() {
        val saved = trace(metric("signal_season_record", "2-5"), metric("signal_backtest", "54% / -3.1% ROI (n=120)"))
        val factors = reasons(pick("Under 47.5", trace = saved, factors = listOf("Cold Front signal: Under 47.5"))).factors
        assertEquals(listOf(caution, caution), factors.map { it.role })
        assertEquals(PickFactor.Visual.Backtest(54.0, "-3.1%", 120), factors[1].visual)
        assertEquals("A losing record this season", factors[0].headline)
    }

    @Test
    fun teamRecordsAndProbabilitiesFollowTheNamedSide() {
        val saved = trace(
            metric("home_ats_record", "3-8"), metric("away_ats_record", "9-2-1"), metric("home_cover_prob", "0.44"),
            metric("spread_cover_prob", "0.61"),
        )
        val factors = reasons(pick("Bills -3.5", type = "spread", trace = saved)).factors
        assertEquals(listOf(supports, supports, supports, context), factors.map { it.role })
        assertEquals("9–2–1", factors[1].value)
        assertEquals("44%", factors[2].value)
        assertEquals(listOf(caution, caution, caution, context), roles(pick("Chiefs +3.5", type = "spread", trace = saved)))
        // A dog under 50% can still be worth its price.
        assertEquals(context, roles(pick("Bills +150", type = "moneyline", trace = trace(metric("model_away_win_prob", "45%"))))[0])
    }

    @Test
    fun propProjectionComparesOnlyTheSameMarket() {
        fun role(key: String) = roles(
            pick(
                "Josh Allen Under 244.5 Passing Yards", type = "prop", trace = trace(metric(key, "231.4")),
                propMarket = "passing_yards", propLine = 244.5, propDirection = "under",
            ),
        )[0]
        assertEquals(supports, role("projected_passing_yards"))
        assertEquals(supports, role("model_projection"))
        assertEquals(context, role("projected_rushing_yards"))
    }

    // Fallbacks

    @Test
    fun unrecognizedMetricsStayReadable() {
        val factors = reasons(
            pick(
                "Over 47.5",
                trace = trace(
                    metric("defensive_epaPerPlay_rank", "4th", "Their red_zone_defense has held up"),
                    metric("travel_note", "Third road game in eleven days for Buffalo", "Fatigue matters."),
                    buildJsonObject { put("metric", "rest_days"); put("metric_value", 9) },
                    buildJsonObject { put("metric_key", "empty") },
                ),
            ),
        ).factors
        assertEquals(listOf("Defensive epa per play rank", "Travel note", "Rest days"), factors.map { it.title })
        assertEquals("Their red zone defense has held up.", factors[0].explanation)
        assertNull(factors[1].value)
        assertEquals("Third road game in eleven days for Buffalo", factors[1].context)
        assertEquals("9", factors[2].value)
        assertFalse(factors[2].hasDetail)
        assertTrue(factors.all { it.role == context })
    }

    @Test
    fun onlyBaseballStartersArePitchers() {
        val saved = trace(metric("starter_rest_days", "3"))
        assertEquals(PickFactor.Kind.PITCHING, reasons(pick("Over 47.5", sport = AgentSport.MLB, trace = saved)).factors[0].kind)
        assertEquals(PickFactor.Kind.NOTE, reasons(pick("Over 47.5", sport = AgentSport.NBA, trace = saved)).factors[0].kind)
        val note = pick("Over 8.5", sport = AgentSport.MLB, factors = listOf("Starter allowed 3 runs in 2 starts"))
        assertEquals(PickFactor.Kind.PITCHING, reasons(note).factors[0].kind)
    }

    @Test
    fun missingTraceUsesKeyFactorsAndWrittenReasoning() {
        val long = "Both teams have played fast over the last four weeks and neither has a healthy secondary going into Sunday. " +
            "The total of 47.5 opened at 45. " +
            "Kansas City averages 28.4 points at home, and Buffalo has cleared 24 in six straight road games. The weather is clear."
        val result = reasons(
            pick("Over 47.5", factors = listOf("Model total: 50.2 vs 47.5 market", "Pace: 4th", " ", "The over hit in 7 of 10 meetings"), reasoning = long),
        )
        assertEquals(listOf("Model total", "Pace", "The over hit in 7 of 10 meetings"), result.factors.map { it.title })
        assertEquals(listOf(null, "4th", null), result.factors.map { it.value })
        assertEquals(
            listOf(PickFactor.Kind.PROJECTION, PickFactor.Kind.PACE, PickFactor.Kind.HEAD_TO_HEAD), result.factors.map { it.kind },
        )
        assertTrue(result.factors.all { it.role == context && !it.hasDetail })
        assertTrue(result.summary.endsWith("opened at 45."))
        assertEquals(long, result.fullText)
    }

    @Test
    fun serverFallbacksAreNotShownAsTheAgentsReasons() {
        val copied = trace(metric("key_factor_1", "Bills rested", "Bills rested"), rationale = "Rest edge for Buffalo.")
        val result = reasons(
            pick("Bills -3", type = "spread", trace = copied, factors = listOf("Bills had ten days off"), reasoning = "Rest edge for Buffalo."),
        )
        assertEquals(listOf("Bills had ten days off"), result.factors.map { it.title })
        assertEquals("Rest edge for Buffalo.", result.summary)
        assertNull(result.fullText)

        val snapshot = trace(metric("vegas_lines.home_spread", "3.5", "The spread baseline was set."))
        val stored = JsonObject(mapOf("model_response_payload" to JsonObject(mapOf("selection" to JsonPrimitive("Bills -3.5")))))
        val pick = pick("Bills -3.5", type = "spread", trace = snapshot, audit = stored, factors = listOf("Ten days off for Buffalo"))
        assertEquals(listOf("Ten days off for Buffalo"), reasons(pick).factors.map { it.title })
    }

    @Test
    fun nothingSaved() {
        assertEquals(PickReasoning("", null, emptyList()), reasons(pick("Over 47.5")))
    }

    @Test
    fun additionalKeyFactorsNeedANewNumber() {
        val result = reasons(
            pick(
                "Over 47.5", trace = trace(metric("model_pred_total", "50.2")),
                factors = listOf("Model total 50.2", "Over 47.5 at -110", "Seven of 9 meetings went over"),
            ),
        )
        assertEquals(listOf("Model projection", "Seven of 9 meetings went over"), result.factors.map { it.title })
    }

    @Test
    fun opaqueCallIdsResolveThroughTheToolTrace() {
        val saved = trace(
            metric("a", "1", source = "call_x9"), metric("b", "2", source = "slate"),
            metric("c", "3", source = "functions.get_line_movement:4"), metric("d", "4", source = "call_unknown"),
        )
        val payload = JsonObject(
            mapOf(
                "model_response_payload" to JsonObject(mapOf("decision_trace" to saved)),
                "tool_trace" to JsonArray(listOf(buildJsonObject { put("tool_call_id", "call_x9"); put("name", "get_public_betting") })),
            ),
        )
        assertEquals(
            listOf("Public betting", "Today’s slate", "Line movement", null), reasons(pick("Over 47.5", audit = payload)).factors.map { it.source },
        )
    }

    @Test
    fun parlayKeepsNeutralFactors() {
        val parlay = AgentParlay(
            id = "x", avatarId = "a", legsCount = 2, combinedOdds = "+260", reasoningText = "Two independent games.",
            keyFactors = listOf("Bills signal is 6-1", "Dodgers win probability: 61%"),
            aiDecisionTrace = trace(metric("model_pred_total", "50.2")), targetDate = "2026-12-26",
        )
        val result = PickReasoning.of(parlay, "Ace")
        assertEquals(3, result.factors.size)
        assertTrue(result.factors.all { it.role == context })
        assertEquals("Two independent games.", result.summary)
    }

    @Test
    fun scaleKeepsASmallGapSmall() {
        val small = PickFactor.scale(17.5, 18.08)
        assertEquals(16.0 to 20.0, small.lower to small.upper)
        for ((line, projection) in listOf(0.5 to 0.7, 47.5 to 50.2, 224.5 to 231.0, 244.5 to 188.0, 1.0 to 900.0)) {
            val scale = PickFactor.scale(line, projection)
            assertTrue(scale.lower <= minOf(line, projection))
            assertTrue(scale.upper >= maxOf(line, projection))
        }
    }

    @Test
    fun teamNamesThatShareWords() {
        val college = pick(
            "Michigan Under 24.5", type = "team_total", matchup = "Michigan State @ Michigan", sport = AgentSport.CFB,
            trace = trace(metric("home_pred", "21"), metric("away_pred", "21")),
        )
        assertEquals(listOf(supports, context), roles(college))
    }
}
