package com.wagerproof.core.models

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull
import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

// Turns the metrics an agent saved with a ticket into facts the ticket can show.
// Port of iOS `PickReasoning.swift`; keep the two and their tests in step.
//
// The model writes both the metric keys and the prose, so neither is trusted to
// say which way a number points. A factor only supports or cautions against a
// pick when its own value, compared with the recorded bet, proves it. Anything
// else stays neutral and readable.

/** One thing the agent leaned on. */
data class PickFactor(
    val id: Int,
    val kind: Kind,
    val role: Role,
    /** Row title. Never a raw metric key. */
    val title: String,
    /** Short trailing value. Longer values move to [context]. */
    val value: String?,
    val context: String?,
    /** "Supports the Under", "Caution for this pick" or "Context". */
    val roleLabel: String,
    val headline: String,
    val detail: String?,
    /** The agent's saved explanation, with metric keys written out. */
    val explanation: String?,
    val source: String?,
    val visual: Visual?,
    /** The value exactly as saved. */
    val savedValue: String,
) {
    enum class Role { SUPPORTS, CAUTION, CONTEXT }

    enum class Kind {
        SIGNAL, BACKTEST, PROJECTION, EDGE, PROBABILITY, MARKET, MOVEMENT, PUBLIC_BETTING,
        RECORD, INJURIES, WEATHER, PACE, RATING, FORM, HEAD_TO_HEAD, PITCHING, NOTE,
    }

    sealed interface Visual {
        data class Record(val wins: Int, val losses: Int, val pushes: Int) : Visual
        data class Backtest(val hitRate: Double, val roi: String?, val sample: Int?) : Visual
        data class Comparison(val line: Double, val projection: Double) : Visual
        data class Share(val percent: Double) : Visual
        data class Price(val line: String?, val odds: String) : Visual
    }

    /** Nothing to open when the row already shows everything that was saved. */
    val hasDetail: Boolean get() = explanation != null || visual != null || source != null

    /** Complete row reading, including the role that sighted users get from color. */
    val spoken: String
        get() = listOfNotNull(
            title,
            // "5–2" is a record, not a subtraction.
            value?.replace("–", " and ")?.replace("−", "minus "),
            context,
            roleLabel.takeIf { role != Role.CONTEXT },
        ).joinToString(", ")

    data class Scale(val lower: Double, val upper: Double, val step: Double)

    companion object {
        /** Four even steps around both numbers, so a small gap still reads as small. */
        fun scale(line: Double, projection: Double): Scale {
            val low = min(line, projection)
            val high = max(line, projection)
            for (step in doubleArrayOf(1.0, 2.0, 5.0, 10.0, 25.0, 50.0, 100.0, 250.0)) {
                val lower = max(0.0, floor((low / step) - 1) * step)
                val upper = lower + step * 4
                if (upper >= high + step * 0.4) return Scale(lower, upper, step)
            }
            return Scale(low, max(high, low + 1), max(high - low, 1.0) / 4)
        }
    }
}

/** Why an agent made a pick, as shown on its ticket. */
data class PickReasoning(
    val summary: String,
    /** The saved prose, when [summary] is only the start of it. */
    val fullText: String?,
    val factors: List<PickFactor>,
) {
    companion object {
        fun of(item: AgentBetItem, agentName: String): PickReasoning = when (item) {
            is AgentBetItem.Pick -> of(item.pick, agentName)
            is AgentBetItem.Parlay -> of(item.parlay, agentName)
        }

        fun of(pick: AgentPick, agentName: String): PickReasoning = build(
            Bet.of(pick), pick.aiDecisionTrace, pick.aiAuditPayload, pick.keyFactors.orEmpty(),
            pick.reasoningText, agentName,
        )

        /** A parlay has no single side, so its factors never claim to support one. */
        fun of(parlay: AgentParlay, agentName: String): PickReasoning = build(
            Bet(), parlay.aiDecisionTrace, parlay.aiAuditPayload, parlay.keyFactors.orEmpty(),
            parlay.reasoningText, agentName,
        )

        private fun build(
            bet: Bet,
            trace: JsonElement?,
            audit: JsonElement?,
            keyFactors: List<String>,
            reasoning: String,
            agentName: String,
        ): PickReasoning {
            val points = keyFactors.map { it.trim() }.filter { it.isNotEmpty() }
            val metrics = SavedMetric.load(trace, audit)
            val signals = SignalContext.of(metrics, points, bet)
            val factors = metrics.mapIndexed { i, metric -> FactorBuilder(metric, bet, signals).build(i) }.toMutableList()

            // Key factors usually repeat the metrics. Keep only those with a new number.
            val known = metrics.flatMapTo(mutableSetOf()) { PickText.numbers(it.value) }
            known += PickText.numbers(bet.selection) + PickText.numbers(bet.odds.orEmpty())
            for (point in points) {
                if (metrics.isNotEmpty() && factors.size >= 5) break
                val numbers = PickText.numbers(point).toSet()
                if (metrics.isNotEmpty() && (numbers - known).isEmpty()) continue
                known += numbers
                factors += FactorBuilder.note(point, factors.size, bet.sport)
            }

            val rationale = SavedMetric.traces(trace, audit)
                .mapNotNull { it["rationale_summary"].string?.trim() }
                .firstOrNull { it.isNotEmpty() }
            val written = reasoning.trim()
            val prose = rationale ?: written
            val facts = summarize(factors, signals, bet, metrics, agentName)

            if (facts.hasSupport) {
                // The numbers can disagree with the prose. State the numbers.
                return PickReasoning(facts.sentences.joinToString(" "), null, factors)
            }
            if (facts.sentences.isNotEmpty()) {
                val rest = PickText.sentences(prose).filter { sentence ->
                    val numbers = PickText.numbers(sentence)
                    facts.cautionNumbers.none { it in numbers }
                }
                val summary = (listOf(PickText.shorten(rest)) + facts.sentences).filter { it.isNotEmpty() }.joinToString(" ")
                return PickReasoning(summary, null, factors)
            }
            val short = PickText.shorten(PickText.sentences(prose))
            val longest = written.ifEmpty { prose }
            return PickReasoning(short, longest.takeIf { it != short }, factors)
        }
    }
}

// MARK: - JSON access

private val JsonElement?.string: String?
    get() = (this as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
private val JsonElement?.array: List<JsonElement>? get() = this as? JsonArray

// MARK: - The bet

/** The parts of a recorded bet that a metric can be compared with. */
private data class Bet(
    val market: Market = Market.OTHER,
    val side: Side? = null,
    val line: Double? = null,
    val team: Slot? = null,
    val away: String? = null,
    val home: String? = null,
    val period: String = "full",
    val selection: String = "",
    val odds: String? = null,
    val units: Double = 0.0,
    val sport: AgentSport? = null,
    val propMarket: String? = null,
    val propPlayer: String? = null,
) {
    enum class Side(val label: String) {
        OVER("Over"), UNDER("Under");

        val word: String get() = label.lowercase()
        val other: Side get() = if (this == OVER) UNDER else OVER
    }

    enum class Slot { AWAY, HOME }
    enum class Market { TOTAL, TEAM_TOTAL, SPREAD, MONEYLINE, PROP, OTHER }

    fun name(slot: Slot): String? = if (slot == Slot.AWAY) away else home
    val hasOverUnder: Boolean
        get() = side != null && (market == Market.TOTAL || market == Market.TEAM_TOTAL || market == Market.PROP)

    /** "the Under" or "this pick", for role labels. */
    val label: String get() = if (hasOverUnder) "the ${side!!.label}" else "this pick"

    /** Words for a game score. Props count something else, so they get none. */
    val unit: String get() = if (market == Market.PROP) "" else if (sport == AgentSport.MLB) " runs" else " points"
    val periodSuffix: String
        get() = when (period) {
            "h1" -> " in the first half"
            "f5" -> " in the first five innings"
            else -> ""
        }

    companion object {
        fun of(pick: AgentPick): Bet {
            val type = pick.betType.lowercase()
            val market = when {
                "prop" in type -> Market.PROP
                "team" in type && "total" in type -> Market.TEAM_TOTAL
                "total" in type || type == "over" || type == "under" -> Market.TOTAL
                "spread" in type || "run" in type -> Market.SPREAD
                "moneyline" in type || type == "ml" -> Market.MONEYLINE
                else -> Market.OTHER
            }
            val named = PickText.match("""\b(over|under)\s+(\d+(?:\.\d+)?)""", pick.pickSelection)
            var side = named?.let { side(it[1]) }
            var line = named?.get(2)?.toDoubleOrNull()
            if (market == Market.PROP) {
                side = pick.propDirection?.let(::side) ?: side
                line = pick.propLine ?: line
            }
            var away: String? = null
            var home: String? = null
            for (separator in listOf(" @ ", " at ", " vs. ", " vs ")) {
                val parts = pick.matchup.split(separator).map { it.trim() }
                if (parts.size == 2 && parts.all { it.isNotEmpty() }) {
                    away = parts[0]
                    home = parts[1]
                    break
                }
            }
            return Bet(
                market = market, side = side, line = line, team = slot(pick.pickSelection, away, home),
                away = away, home = home, period = pick.period?.lowercase() ?: "full",
                selection = pick.pickSelection, odds = pick.odds, units = pick.units, sport = pick.sport,
                propMarket = pick.propMarket, propPlayer = pick.propPlayer,
            )
        }

        private fun side(text: String): Side? = Side.entries.firstOrNull { it.word == text.lowercase() }

        /** The team named in the text, or null when both or neither fit. */
        fun slot(named: String, away: String?, home: String?): Slot? {
            if (away == null || home == null) return null
            val a = strength(away, named)
            val h = strength(home, named)
            return if (a == h) null else if (a > h) Slot.AWAY else Slot.HOME
        }

        private fun strength(team: String, text: String): Int {
            if (PickText.contains(team, text)) return 1000 + team.length
            val words = team.split(" ").filter { it.isNotEmpty() }
            if (words.size <= 1) return 0
            val last = words.last()
            if (last.length > 3 && PickText.contains(last, text)) return 100 + last.length
            val city = words.dropLast(1).joinToString(" ")
            return if (PickText.contains(city, text)) city.length else 0
        }
    }
}

// MARK: - Saved metrics

private data class SavedMetric(val key: String, val value: String, val why: String, val source: String?) {
    companion object {
        private val snapshotKeys = setOf(
            "vegas_lines.home_spread", "team_stats.offense_delta", "team_stats.defense_delta",
            "model_predictions.spread_cover_prob",
        )
        private val copiedFactor = Regex("""^key_factor_\d+$""", RegexOption.IGNORE_CASE)

        /** The model's own response first. The normalized column drops each metric's source. */
        fun traces(trace: JsonElement?, audit: JsonElement?): List<JsonElement> =
            listOfNotNull(audit["model_response_payload"]["decision_trace"], audit["decision_trace"], trace)

        fun load(trace: JsonElement?, audit: JsonElement?): List<SavedMetric> {
            for (source in listOf(audit["model_response_payload"]["decision_trace"], audit["decision_trace"])) {
                parse(source, audit).takeIf { it.isNotEmpty() }?.let { return it }
            }
            val metrics = parse(trace, audit)
            // When the agent saved no metrics, the server fills the column from the
            // game snapshot. Those were never the agent's reasons.
            if (audit["model_response_payload"] is JsonObject && metrics.all { it.key in snapshotKeys }) return emptyList()
            return metrics
        }

        private fun parse(trace: JsonElement?, audit: JsonElement?): List<SavedMetric> =
            (trace["leaned_metrics"].array ?: trace["leanedMetrics"].array).orEmpty().mapNotNull { raw ->
                fun text(vararg names: String): String {
                    for (name in names) scalar(raw[name])?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
                    return ""
                }
                val key = text("metric_key", "metricKey", "metric", "key", "name")
                val value = text("metric_value", "metricValue", "value")
                val why = text("why_it_mattered", "whyItMattered", "why", "reason")
                // key_factor_1 is the server's copy of the key factors list.
                if (key.isEmpty() || (value.isEmpty() && why.isEmpty()) || copiedFactor.matches(key)) return@mapNotNull null
                SavedMetric(key, value, why, sourceLabel(text("source_tool_call_id", "source"), audit))
            }

        private fun scalar(element: JsonElement?): String? {
            val primitive = element as? JsonPrimitive ?: return null
            if (primitive.isString) return primitive.content
            if (primitive.booleanOrNull != null) return null
            return primitive.longOrNull?.toString() ?: primitive.doubleOrNull?.let { PickText.number(it) }
        }

        private fun sourceLabel(call: String, audit: JsonElement?): String? {
            if (call.isEmpty()) return null
            // Provider call IDs are opaque. The saved tool trace knows which tool ran.
            val tool = (
                audit["tool_trace"].array?.firstOrNull { it["tool_call_id"].string == call }?.let { it["name"].string } ?: call
                ).lowercase()
            if ("slate" in tool) return "Today’s slate"
            val name = PickText.match("""get_[a-z0-9_]*[a-z0-9]""", tool)?.first() ?: return null
            return when (val base = PickText.match("""^(get_[a-z_]*[a-z])(?:_\d+)?$""", name)?.get(1) ?: name) {
                "get_signals" -> "WagerProof signals"
                "get_props" -> "Player props"
                "get_h2h_history" -> "Head to head"
                "get_ats_trends" -> "Against the spread trends"
                "get_mlb_perfect_storm" -> "Perfect Storm"
                "get_mlb_statcast_signals" -> "Statcast signals"
                else -> PickText.title(base.drop(4))
            }
        }
    }
}

// MARK: - Signals

/**
 * What the ticket says about the signal behind it. A season record and a
 * backtest are separate metrics, and neither value names the side.
 */
private class SignalContext(val name: String?, val namesSide: Boolean) {
    companion object {
        private val generic = setOf(
            "bettable", "validated", "live", "active", "the", "a", "an", "our", "strong", "season",
            "this", "winning", "firing", "proven", "wagerproof", "betting", "key", "primary",
            "over", "under", "total", "team", "nfl", "cfb", "nba", "ncaab", "mlb", "model",
        )

        fun of(metrics: List<SavedMetric>, points: List<String>, bet: Bet): SignalContext {
            val lines = points.filter { PickText.match("""\bsignals?\b""", it) != null }
            val names = lines.mapNotNull(::name).toSet()
            val explanations = metrics
                .filter { metric -> PickText.tokens(metric.key).any { it == "signal" || it == "signals" || it == "backtest" } }
                .map { it.why }
            val sides = (lines + explanations).mapNotNull { points(it, bet) }
            return SignalContext(names.singleOrNull(), true in sides && false !in sides)
        }

        /** "Bettable December Wall signal: …" → "December Wall". */
        private fun name(line: String): String? {
            val match = PickText.match("""((?:[A-Z][\w’'&-]*\s+){1,5})[Ss]ignal\b""", line, ignoreCase = false) ?: return null
            return match[1].split(PickText.space).filter { it.isNotEmpty() && it.lowercase() !in generic }
                .joinToString(" ").ifEmpty { null }
        }

        /** True for this pick's side, false for the other, null when unclear. */
        private fun points(line: String, bet: Bet): Boolean? {
            val turns = """\b(fad\w+|against|oppos\w+|contra\w*|conflict\w*|disagree\w*|despite|although|however|but|not|other side)\b"""
            if (PickText.match(turns, line) != null) return null
            val side = bet.side
            if (bet.hasOverUnder && side != null) {
                // A matching direction alone cannot tie a different line or the
                // opponent's team total to this ticket.
                val threshold = PickText.match("""\b(?:over|under)\s+(\d+(?:\.\d+)?)""", line)?.get(1)?.toDoubleOrNull()
                if (threshold != null && bet.line != null && threshold != bet.line) return false
                if (bet.market == Bet.Market.TEAM_TOTAL && bet.team != null) {
                    val named = Bet.slot(line, bet.away, bet.home)
                    if (named != null && named != bet.team) return false
                }
                val mine = PickText.contains(side.word, line)
                val other = PickText.contains(side.other.word, line)
                return if (mine == other) null else mine
            }
            if (bet.market != Bet.Market.SPREAD && bet.market != Bet.Market.MONEYLINE || bet.team == null) return null
            return Bet.slot(line, bet.away, bet.home)?.let { it == bet.team }
        }
    }
}

// MARK: - Factors

private class FactorBuilder(val metric: SavedMetric, val bet: Bet, val signals: SignalContext) {
    private val words: Set<String> = PickText.tokens(metric.key).toSet()

    private fun has(vararg any: String): Boolean = any.any { it in words }

    /** The team in the key, when it names exactly one. */
    private val subject: Bet.Slot?
        get() {
            val away = has("away", "road", "visitor")
            val home = has("home")
            return if (away == home) null else if (away) Bet.Slot.AWAY else Bet.Slot.HOME
        }
    private val subjectName: String? get() = subject?.let(bet::name)

    private val samePeriod: Boolean
        get() = (if (has("h1", "1h", "half")) "h1" else if (has("f5")) "f5" else "full") == bet.period

    fun build(id: Int): PickFactor {
        val kind = kind(words, bet.sport)
        return when (kind) {
            PickFactor.Kind.SIGNAL, PickFactor.Kind.RECORD -> record(id, kind)
            PickFactor.Kind.BACKTEST -> backtest(id)
            PickFactor.Kind.PROJECTION -> projection(id)
            PickFactor.Kind.PROBABILITY -> probability(id)
            PickFactor.Kind.MARKET -> price(id)
            else -> null
        } ?: plain(id, kind)
    }

    // MARK: Records

    private fun record(id: Int, kind: PickFactor.Kind): PickFactor? {
        val match = PickText.match("""^(\d+)\s*[-–]\s*(\d+)(?:\s*[-–]\s*(\d+))?(?![\d.%])""", metric.value) ?: return null
        val wins = match[1].toIntOrNull() ?: return null
        val losses = match[2].toIntOrNull() ?: return null
        val pushes = match[3].toIntOrNull() ?: 0
        if (wins == 0 && losses == 0) return null
        // Anything past this is a corrupt value, and a sum would overflow.
        if (wins.toLong() + losses + pushes > Int.MAX_VALUE) return null
        val season = has("season", "std")
        val shape = if (wins == losses) "An even" else if (wins > losses) "A winning" else "A losing"
        val value = "$wins–$losses" + if (pushes > 0) "–$pushes" else ""
        val headline = "$shape record${if (season) " this season" else ""}"
        val visual = PickFactor.Visual.Record(wins, losses, pushes)

        if (kind == PickFactor.Kind.SIGNAL) {
            val role = when {
                !signals.namesSide || wins == losses -> PickFactor.Role.CONTEXT
                wins > losses -> PickFactor.Role.SUPPORTS
                else -> PickFactor.Role.CAUTION
            }
            return make(
                id, kind, role, title = signals.name ?: "Signal record", value = value,
                context = if (season) "This season’s signal record" else "Signal record", headline = headline,
                detail = if (signals.namesSide) "${signals.name ?: "The signal"} flagged ${bet.selection}." else null,
                visual = visual,
            )
        }

        // A team's record against the spread bears on a spread pick for or against it.
        var role = PickFactor.Role.CONTEXT
        if (samePeriod && has("ats") && bet.market == Bet.Market.SPREAD && subject != null && bet.team != null && wins != losses) {
            role = if ((wins > losses) == (subject == bet.team)) PickFactor.Role.SUPPORTS else PickFactor.Role.CAUTION
        }
        val team = subjectName
        return make(
            id, kind, role, title = if (has("ats")) "Record against the spread" else title, value = value, context = team,
            headline = headline, detail = team?.let { "$it${if (has("ats")) " against the spread" else ""}." }, visual = visual,
        )
    }

    private fun backtest(id: Int): PickFactor? {
        val seasons = PickText.match(
            """(\d+)\s*/\s*(\d+)\s+seasons(?:\s*\(?(\d+(?:\.\d+)?)\s*[-–]\s*(\d+(?:\.\d+)?)%)?""", metric.value,
        )
        // The per-season range and the ROI are percentages too.
        var text = metric.value
        if (seasons != null) text = text.replace(seasons[0], "")
        val roiMatch = PickText.match("""([+\-−]?\d+(?:\.\d+)?)\s*%\s*ROI\b""", text)
            ?: PickText.match("""\bROI:?\s*(?:of\s*)?([+\-−]?\d+(?:\.\d+)?)\s*%""", text)
        if (roiMatch != null) text = text.replace(roiMatch[0], "")
        val rate = PickText.match("""(\d+(?:\.\d+)?)\s*%""", text)?.get(1)
        val hit = rate?.toDoubleOrNull()
        if (hit == null || hit > 100) return record(id, PickFactor.Kind.SIGNAL)
        val sample = (
            PickText.match("""\bn\s*=\s*(\d+)""", text)
                ?: PickText.match("""\b(\d+)\s+(?:past\s+)?(?:games|cases|bets|picks)\b""", text)
            )?.get(1)?.toIntOrNull()

        // The hit rate alone says nothing about profit without the past prices.
        val roi = roiMatch?.get(1)?.replace("−", "-")?.toDoubleOrNull()
        val role = when {
            !signals.namesSide || roi == null || roi == 0.0 -> PickFactor.Role.CONTEXT
            roi > 0 -> PickFactor.Role.SUPPORTS
            else -> PickFactor.Role.CAUTION
        }

        var context = if (sample != null) "$sample past cases" else "Past results"
        var detail: String? = null
        var headline = if ((roi ?: 0.0) > 0) "A profitable track record" else "The historical hit rate"
        val good = seasons?.get(1)?.toIntOrNull()
        val all = seasons?.get(2)?.toIntOrNull()
        if (seasons != null && good != null && all != null && all > 0) {
            if (sample != null) context = "$sample cases over $all season${if (all == 1) "" else "s"}"
            if (seasons[3].isNotEmpty() && good == all) {
                headline = "A consistent track record"
                detail = "The signal hit between ${seasons[3]}% and ${seasons[4]}% in each of the $all seasons tested."
            } else if (good <= all) {
                detail = "Saved as $good of $all seasons tested."
            }
        }
        return make(
            id, PickFactor.Kind.BACKTEST, role, title = "Historical hit rate", value = "$rate%", context = context,
            headline = headline, detail = detail,
            visual = PickFactor.Visual.Backtest(hit, roiMatch?.let { it[1] + "%" }, sample),
        )
    }

    // MARK: Model

    /** True only when the number projects the same thing the bet is graded on. */
    private val projectsTheBet: Boolean
        get() {
            if (!samePeriod || !bet.hasOverUnder) return false
            if (has("margin", "spread", "cover", "win", "ml", "moneyline", "edge", "opponent", "opp")) return false
            return when (bet.market) {
                Bet.Market.TOTAL -> has("total") && subject == null && !has("team", "tt")
                Bet.Market.TEAM_TOTAL -> subject != null && subject == bet.team
                Bet.Market.PROP -> {
                    val market = PickText.tokens(bet.propMarket.orEmpty()).toMutableSet()
                    if ("yds" in market || "yards" in market) market += listOf("yds", "yards")
                    val plain = setOf(
                        "model", "prop", "player", "line", "value", "pred", "predicted", "prediction",
                        "projection", "projected", "proj",
                    )
                    (plain + market).containsAll(words)
                }
                else -> false
            }
        }

    private fun projection(id: Int): PickFactor? {
        val match = PickText.match("""^(\d+(?:\.\d+)?)(?:\s*(?:points|pts|runs|yards|yds))?\.?$""", metric.value) ?: return null
        val projected = match[1].toDoubleOrNull()?.takeIf { it.isFinite() } ?: return null
        val line = bet.line
        val side = bet.side
        if (!projectsTheBet || line == null || !line.isFinite() || side == null) {
            return make(
                id, PickFactor.Kind.PROJECTION, PickFactor.Role.CONTEXT, title = title, value = match[1],
                context = subjectName ?: "The model’s number", headline = title,
            )
        }
        val leans = if (projected == line) null else if (projected > line) Bet.Side.OVER else Bet.Side.UNDER
        val gap = PickText.number(abs(projected - line))
        val unit = if (gap == "1" && bet.unit.isNotEmpty()) bet.unit.dropLast(1) else bet.unit
        return make(
            id, PickFactor.Kind.PROJECTION,
            role = when (leans) {
                null -> PickFactor.Role.CONTEXT
                side -> PickFactor.Role.SUPPORTS
                else -> PickFactor.Role.CAUTION
            },
            title = "Model projection", value = match[1],
            context = leans?.let { "$gap$unit ${if (it == Bet.Side.OVER) "above" else "below"} the line" } ?: "Matches the line",
            headline = leans?.let { "The model leans ${it.label}" } ?: "The model matches the line",
            detail = target(line, side), visual = PickFactor.Visual.Comparison(line, projected),
        )
    }

    /** "Washington Commanders must score 17 or fewer for this pick to win." */
    private fun target(line: Double, side: Bet.Side): String? {
        val need = if (side == Bet.Side.UNDER) ceil(line) - 1 else floor(line) + 1
        if (need < 0 || need > Int.MAX_VALUE) return null
        val amount = "${need.toInt()} or ${if (side == Bet.Side.UNDER) "fewer" else "more"}"
        return when (bet.market) {
            Bet.Market.TEAM_TOTAL ->
                bet.team?.let(bet::name)?.let { "$it must score $amount${bet.periodSuffix} for this pick to win." }
            Bet.Market.TOTAL -> "The teams must combine for $amount${bet.unit}${bet.periodSuffix} for this pick to win."
            else -> bet.propPlayer?.let { "$it must finish with $amount for this pick to win." }
        }
    }

    private fun probability(id: Int): PickFactor? {
        val match = PickText.match("""^(\d*\.?\d+)\s*(%)?$""", metric.value) ?: return null
        var percent = match[1].toDoubleOrNull() ?: return null
        if (match[2].isEmpty() && percent <= 1) percent *= 100
        if (percent > 100) return null
        // Only a key that names its side says whose probability this is.
        var mine: Boolean? = null
        if (samePeriod) {
            if (bet.market == Bet.Market.TOTAL && !has("team", "tt") && has("over") != has("under")) {
                mine = (if (has("over")) Bet.Side.OVER else Bet.Side.UNDER) == bet.side
            } else if (subject != null && bet.team != null &&
                ((bet.market == Bet.Market.MONEYLINE && has("win", "ml", "moneyline")) || (bet.market == Bet.Market.SPREAD && has("cover")))
            ) {
                mine = subject == bet.team
            }
        }
        // A price can justify a side below 50%, so only the other side's lead is a caution.
        val role = when {
            mine == null || percent == 50.0 -> PickFactor.Role.CONTEXT
            (percent > 50) == mine -> PickFactor.Role.SUPPORTS
            bet.market == Bet.Market.MONEYLINE -> PickFactor.Role.CONTEXT
            else -> PickFactor.Role.CAUTION
        }
        return make(
            id, PickFactor.Kind.PROBABILITY, role, title = title, value = PickText.number(percent, 1) + "%",
            context = subjectName ?: "Model estimate", headline = title, visual = PickFactor.Visual.Share(percent),
        )
    }

    // MARK: Market

    private fun price(id: Int): PickFactor? {
        val odds = PickText.match("""(?<![\d.])([+\-−]\d{3,5})(?![\d.])""", metric.value)?.get(1) ?: return null
        val line = PickText.match("""[+\-−]?\d+(?:\.\d+)?""", metric.value.replace(odds, " "))?.first()
        // Name the side only when the key does, or the line and price are this bet's own.
        var side = if (has("over") == has("under")) null else if (has("over")) Bet.Side.OVER else Bet.Side.UNDER
        if (side == null && line != null && bet.hasOverUnder && line.toDoubleOrNull() == bet.line && PickText.sameOdds(odds, bet.odds)) {
            side = bet.side
        }
        val named = line?.let { if (side == null) it else "${side.label} $it" }
        return make(
            id, PickFactor.Kind.MARKET, PickFactor.Role.CONTEXT, roleLabel = "Price at pick time", title = "Market price", value = odds,
            context = named?.let { if (side == null) "Line $it at pick time" else "$it at pick time" } ?: "At pick time",
            headline = "The price on this ticket", visual = PickFactor.Visual.Price(named, odds),
        )
    }

    // MARK: Everything else

    private val title: String get() = PickText.title(metric.key.substringAfterLast("."))

    private fun plain(id: Int, kind: PickFactor.Kind): PickFactor {
        // Recent ATS rates arrive as fractions or points, occasionally with
        // a percent sign. A historical rate alone does not support a side.
        if (has("ats") && has("pct", "percentage", "recent")) {
            val match = PickText.match("""^(\d*\.?\d+)\s*(%)?$""", metric.value)
            val raw = match?.get(1)?.toDoubleOrNull()
            if (raw != null && raw <= 100) {
                val percent = if (match[2].isEmpty() && raw <= 1) raw * 100 else raw
                val label = if (has("recent")) "Recent cover rate" else "Cover rate"
                return make(
                    id, kind, PickFactor.Role.CONTEXT, title = label, value = PickText.number(percent, 1) + "%",
                    context = subjectName ?: "Against the spread", headline = label, visual = PickFactor.Visual.Share(percent),
                )
            }
        }
        val short = metric.value.length <= 12
        return make(
            id, kind, PickFactor.Role.CONTEXT, title = title, value = metric.value.takeIf { short && it.isNotEmpty() },
            context = if (!short) metric.value else subjectName ?: "At pick time".takeIf { kind == PickFactor.Kind.MARKET },
            headline = title,
        )
    }

    private fun make(
        id: Int, kind: PickFactor.Kind, role: PickFactor.Role, title: String, value: String?, context: String?,
        headline: String, detail: String? = null, visual: PickFactor.Visual? = null, roleLabel: String? = null,
    ) = PickFactor(
        id = id, kind = kind, role = role, title = title, value = value, context = context,
        roleLabel = when (role) {
            PickFactor.Role.SUPPORTS -> "Supports ${bet.label}"
            PickFactor.Role.CAUTION -> "Caution for ${bet.label}"
            PickFactor.Role.CONTEXT -> roleLabel ?: "Context"
        },
        headline = headline, detail = detail, explanation = PickText.readable(metric.why, unless = metric.value),
        source = metric.source, visual = visual, savedValue = metric.value,
    )

    companion object {
        fun kind(words: Set<String>, sport: AgentSport?): PickFactor.Kind {
            fun has(vararg any: String): Boolean = any.any { it in words }
            return when {
                has("backtest", "backtested", "validated") -> PickFactor.Kind.BACKTEST
                has("signal", "signals") ->
                    if (has("hit", "historical", "alltime")) PickFactor.Kind.BACKTEST else PickFactor.Kind.SIGNAL
                has("movement", "move", "moved", "opening", "steam") -> PickFactor.Kind.MOVEMENT
                has("public", "handle", "tickets", "bets", "splits", "polymarket") -> PickFactor.Kind.PUBLIC_BETTING
                has("injury", "injuries", "injured", "qb") -> PickFactor.Kind.INJURIES
                has("weather", "wind", "temperature", "rain", "snow", "roof") -> PickFactor.Kind.WEATHER
                has("prob", "probability") -> PickFactor.Kind.PROBABILITY
                has("edge", "disagreement") -> PickFactor.Kind.EDGE
                has("pred", "predicted", "prediction", "projection", "projected", "projects", "proj", "fair") ->
                    PickFactor.Kind.PROJECTION
                has("h2h", "meetings") -> PickFactor.Kind.HEAD_TO_HEAD
                has("record", "ats") -> PickFactor.Kind.RECORD
                // Every sport has starters. Only baseball's are pitchers.
                has("pitcher", "bullpen", "fip", "xfip", "whip") || (sport == AgentSport.MLB && has("starter", "era")) ->
                    PickFactor.Kind.PITCHING
                has("pace", "tempo") -> PickFactor.Kind.PACE
                has("l3", "l5", "l10", "streak", "form", "trend", "recent") -> PickFactor.Kind.FORM
                has("offense", "defense", "rating", "rank", "ranking", "efficiency") -> PickFactor.Kind.RATING
                has("market", "vegas", "price", "odds") -> PickFactor.Kind.MARKET
                has("model") -> PickFactor.Kind.PROJECTION
                has("line", "ml", "moneyline", "spread") -> PickFactor.Kind.MARKET
                else -> PickFactor.Kind.NOTE
            }
        }

        /** Older tickets and parlays saved plain sentences. */
        fun note(text: String, id: Int, sport: AgentSport?): PickFactor {
            var title = text
            var value: String? = null
            var context: String? = null
            val split = text.indexOf(": ")
            if (split in 1..30) {
                title = text.substring(0, split)
                val rest = text.substring(split + 2).trim()
                if (rest.length <= 12) value = rest else context = rest
            }
            // The label names the factor. "Model total: 50.2 vs 47.5 market" is a projection.
            val labeled = kind(PickText.tokens(title).toSet(), sport)
            return PickFactor(
                id = id,
                kind = if (labeled == PickFactor.Kind.NOTE) kind(PickText.tokens(text).toSet(), sport) else labeled,
                role = PickFactor.Role.CONTEXT, title = PickText.capitalized(title), value = value, context = context,
                roleLabel = "Context", headline = title, detail = null, explanation = null, source = null, visual = null,
                savedValue = text,
            )
        }
    }
}

// MARK: - Summary

private class Facts(val sentences: List<String>, val hasSupport: Boolean, val cautionNumbers: List<String>)

private fun summarize(
    factors: List<PickFactor>, signals: SignalContext, bet: Bet, metrics: List<SavedMetric>, agentName: String,
): Facts {
    val grounded = factors.filter { it.role != PickFactor.Role.CONTEXT }
    val lines = mutableListOf<String>()

    // One sentence for the signal, whichever of its two records were saved.
    val season = grounded.firstOrNull { it.kind == PickFactor.Kind.SIGNAL }
    val history = grounded.firstOrNull { it.kind == PickFactor.Kind.BACKTEST }
    if (season != null || history != null) {
        val claims = mutableListOf<String>()
        season?.value?.let { claims += "is $it" + if (season.context?.contains("season") == true) " this season" else "" }
        history?.value?.let { value ->
            val sample = (history.visual as? PickFactor.Visual.Backtest)?.sample
            claims += "hit $value" + if (sample != null) " across $sample past cases" else " in past results"
        }
        val name = signals.name?.let { "$it, a signal for ${bet.label}," } ?: "The signal for ${bet.label}"
        lines += "$name ${claims.joinToString(" and ")}."
    }

    for (factor in grounded) {
        if (lines.size >= 3) break
        val visual = factor.visual
        when {
            visual is PickFactor.Visual.Comparison -> {
                val above = visual.projection > visual.line
                var text = "The model projects ${factor.value.orEmpty()}${bet.unit}, " +
                    "${if (above) "above" else "below"} the ${PickText.number(visual.line)} line"
                if (factor.role == PickFactor.Role.CAUTION) {
                    // Tie the stake to the caution only when the agent did.
                    text += if (limitsStake(metrics.getOrNull(factor.id)?.why.orEmpty())) {
                        ", so $agentName kept the stake to ${PickText.number(bet.units)} unit${if (bet.units == 1.0) "" else "s"}"
                    } else {
                        ", which leans ${if (above) "Over" else "Under"}"
                    }
                }
                lines += "$text."
            }
            visual is PickFactor.Visual.Share -> {
                val whose = factor.context?.takeIf { it != "Model estimate" }?.let { " for $it" }.orEmpty()
                lines += "${factor.title} is ${factor.value.orEmpty()}$whose."
            }
            visual is PickFactor.Visual.Record && factor.kind == PickFactor.Kind.RECORD ->
                if (factor.context != null && factor.value != null) lines += "${factor.context} is ${factor.value} against the spread."
        }
    }
    return Facts(
        sentences = lines,
        hasSupport = grounded.any { it.role == PickFactor.Role.SUPPORTS },
        cautionNumbers = grounded.filter { it.role == PickFactor.Role.CAUTION }.flatMap { PickText.numbers(it.value.orEmpty()) },
    )
}

private fun limitsStake(why: String): Boolean = PickText.match(
    """\b(?:limit\w*|reduc\w*|lower\w*|trim\w*|cap(?:s|ped|ping)?|smaller|modest)\s+(?:\w+\s+){0,2}(?:stake|units?|exposure|size|sizing)\b""",
    why,
) != null

// MARK: - Text

private object PickText {
    val space = Regex("""\s+""")
    private val number = Regex("""\d+(?:\.\d+)?""")
    private val camel = Regex("([a-z])([A-Z])")
    private val nonWord = Regex("""[^\p{L}\p{N}]+""")
    private val savedKey = Regex("""\b[a-z0-9]+(?:_[a-z0-9]+)+\b""", RegexOption.IGNORE_CASE)

    // Decimals have no following space, and "vs. Kansas City" is not an ending.
    private val sentenceEnd = Regex("""(?<!\bvs)(?<!\bSt)(?<!\bNo)(?<!\bDr)(?<!\bJr)([.!?])\s+(?=[\p{Lu}\d“"])""")
    private val patterns = java.util.concurrent.ConcurrentHashMap<Pair<String, Boolean>, Regex>()

    private val names = mapOf(
        "ml" to "moneyline", "ats" to "against the spread", "ou" to "over/under", "tt" to "team total", "h1" to "first half",
        "1h" to "first half", "f5" to "first five innings", "pct" to "percentage", "prob" to "probability", "pred" to "projection",
        "proj" to "projection", "pts" to "points", "yds" to "yards", "td" to "touchdown", "tds" to "touchdowns", "sp" to "starting pitcher",
        "avg" to "average", "opp" to "opponent", "std" to "season", "l3" to "last 3", "l5" to "last 5", "l10" to "last 10",
        "h2h" to "head to head", "roi" to "ROI", "ev" to "EV", "clv" to "CLV", "qb" to "QB", "rb" to "RB", "wr" to "WR", "te" to "TE",
        "era" to "ERA", "fip" to "FIP", "xfip" to "xFIP", "whip" to "WHIP", "nfl" to "NFL", "cfb" to "CFB", "nba" to "NBA", "mlb" to "MLB",
    )

    /** Capture groups of the first match. Unmatched groups are empty. */
    fun match(pattern: String, text: String, ignoreCase: Boolean = true): List<String>? {
        val regex = patterns.getOrPut(pattern to ignoreCase) {
            if (ignoreCase) Regex(pattern, RegexOption.IGNORE_CASE) else Regex(pattern)
        }
        return regex.find(text)?.groupValues
    }

    // Team names are unbounded, so these patterns stay out of the cache.
    fun contains(phrase: String, text: String): Boolean =
        Regex("""(?<![\p{L}\d])""" + Regex.escape(phrase) + """(?![\p{L}\d])""", RegexOption.IGNORE_CASE).containsMatchIn(text)

    fun numbers(text: String): List<String> = number.findAll(text).map { it.value }.toList()

    fun number(value: Double, places: Int = 2): String {
        if (!value.isFinite()) return value.toString()
        val text = BigDecimal(value).setScale(places, RoundingMode.HALF_EVEN).toPlainString()
        return if ('.' in text) text.trimEnd('0').trimEnd('.') else text
    }

    fun sameOdds(a: String, b: String?): Boolean = a.replace("−", "-") == b?.replace("−", "-")

    /** `model.homeWinProb` and `model_home_win_prob` both become words. */
    fun tokens(key: String): List<String> =
        key.replace(camel, "$1 $2").lowercase().split(nonWord).filter { it.isNotEmpty() }

    fun title(key: String): String {
        val words = tokens(key)
        return if (words.isEmpty()) "Other factor" else capitalized(words.joinToString(" ") { names[it] ?: it })
    }

    fun capitalized(text: String): String = text.take(1).uppercase() + text.drop(1)

    /** The agent's words, without the database keys it sometimes quotes. */
    fun readable(why: String, unless: String): String? {
        val trimmed = why.trim()
        if (trimmed.isEmpty() || trimmed.equals(unless, ignoreCase = true)) return null
        val text = capitalized(
            savedKey.replace(trimmed) { match ->
                val words = title(match.value)
                val lead = words.take(2)
                if (lead == lead.uppercase()) words else words.take(1).lowercase() + words.drop(1)
            },
        )
        return if (text.last() in ".!?”\"") text else "$text."
    }

    fun sentences(text: String): List<String> =
        text.trim().replace(space, " ").replace(sentenceEnd, "$1\n").split("\n").filter { it.isNotEmpty() }

    /** Whole sentences only. A long first sentence stays complete. */
    fun shorten(sentences: List<String>, limit: Int = 220): String {
        val result = StringBuilder()
        for (sentence in sentences) {
            if (result.isNotEmpty() && result.length + sentence.length + 1 > limit) break
            if (result.isNotEmpty()) result.append(' ')
            result.append(sentence)
        }
        return result.toString()
    }
}
