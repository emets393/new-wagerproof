import Foundation

// Turns the metrics an agent saved with a ticket into facts the ticket can show.
//
// The model writes both the metric keys and the prose, so neither is trusted to
// say which way a number points. A factor only supports or cautions against a
// pick when its own value, compared with the recorded bet, proves it. Anything
// else stays neutral and readable.

/// One thing the agent leaned on.
public struct PickFactor: Identifiable, Sendable, Hashable {
    public enum Role: String, Sendable, Hashable { case supports, caution, context }

    public enum Kind: String, Sendable, Hashable {
        case signal, backtest, projection, edge, probability, market, movement, publicBetting
        case record, injuries, weather, pace, rating, form, headToHead, pitching, note
    }

    public enum Visual: Sendable, Hashable {
        case record(wins: Int, losses: Int, pushes: Int)
        case backtest(hitRate: Double, roi: String?, sample: Int?)
        case comparison(line: Double, projection: Double)
        case share(percent: Double)
        case price(line: String?, odds: String)
    }

    public let id: Int
    public let kind: Kind
    public let role: Role
    /// Row title. Never a raw metric key.
    public let title: String
    /// Short trailing value. Longer values move to `context`.
    public let value: String?
    public let context: String?
    /// "Supports the Under", "Caution for this pick" or "Context".
    public let roleLabel: String
    public let headline: String
    public let detail: String?
    /// The agent's saved explanation, with metric keys written out.
    public let explanation: String?
    public let source: String?
    public let visual: Visual?
    /// The value exactly as saved.
    public let savedValue: String

    /// Nothing to open when the row already shows everything that was saved.
    public var hasDetail: Bool { explanation != nil || visual != nil || source != nil }

    public var symbol: String {
        switch kind {
        case .signal: "calendar.badge.checkmark"
        case .backtest: "clock.arrow.circlepath"
        case .projection: "waveform.path.ecg"
        case .edge: "plus.forwardslash.minus"
        case .probability: "percent"
        case .market: "tag"
        case .movement: "arrow.left.arrow.right"
        case .publicBetting: "person.3"
        case .record: "list.clipboard"
        case .injuries: "cross.case"
        case .weather: "cloud.sun"
        case .pace: "speedometer"
        case .rating: "chart.bar"
        case .form: "chart.line.uptrend.xyaxis"
        case .headToHead: "person.2"
        case .pitching: "figure.baseball"
        case .note: "checklist"
        }
    }

    /// Complete row reading, including the role that sighted users get from color.
    public var spoken: String {
        [title, value.map(Self.spokenValue), context, role == .context ? nil : roleLabel]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// "5–2" is a record, not a subtraction.
    static func spokenValue(_ value: String) -> String {
        value.replacingOccurrences(of: "–", with: " and ").replacingOccurrences(of: "−", with: "minus ")
    }

    /// Four even steps around both numbers, so a small gap still reads as small.
    public static func scale(line: Double, projection: Double) -> (lower: Double, upper: Double, step: Double) {
        let low = min(line, projection), high = max(line, projection)
        for step in [1.0, 2, 5, 10, 25, 50, 100, 250] {
            let lower = max(0, ((low / step) - 1).rounded(.down) * step)
            let upper = lower + step * 4
            if upper >= high + step * 0.4 { return (lower, upper, step) }
        }
        return (low, max(high, low + 1), max(high - low, 1) / 4)
    }
}

/// Why an agent made a pick, as shown on its ticket.
public struct PickReasoning: Sendable, Hashable {
    public let summary: String
    /// The saved prose, when `summary` is only the start of it.
    public let fullText: String?
    public let factors: [PickFactor]

    public init(pick: AgentPick, agentName: String) {
        self.init(bet: Bet(pick), trace: pick.aiDecisionTrace, audit: pick.aiAuditPayload,
                  keyFactors: pick.keyFactors ?? [], reasoning: pick.reasoningText, agentName: agentName)
    }

    /// A parlay has no single side, so its factors never claim to support one.
    public init(parlay: AgentParlay, agentName: String) {
        self.init(bet: Bet(), trace: parlay.aiDecisionTrace, audit: parlay.aiAuditPayload,
                  keyFactors: parlay.keyFactors ?? [], reasoning: parlay.reasoningText, agentName: agentName)
    }

    private init(bet: Bet, trace: JSONValue?, audit: JSONValue?, keyFactors: [String],
                 reasoning: String, agentName: String) {
        let points = keyFactors.map(Text.trim).filter { !$0.isEmpty }
        let metrics = SavedMetric.load(trace: trace, audit: audit)
        let signals = SignalContext(metrics: metrics, points: points, bet: bet)
        var factors = metrics.enumerated().map {
            FactorBuilder(metric: $1, bet: bet, signals: signals).build(id: $0)
        }

        // Key factors usually repeat the metrics. Keep only those with a new number.
        var known = Set(metrics.flatMap { Text.numbers($0.value) })
        known.formUnion(Text.numbers(bet.selection) + Text.numbers(bet.odds ?? ""))
        for point in points where metrics.isEmpty || factors.count < 5 {
            let numbers = Set(Text.numbers(point))
            guard metrics.isEmpty || !numbers.subtracting(known).isEmpty else { continue }
            known.formUnion(numbers)
            factors.append(FactorBuilder.note(point, id: factors.count, sport: bet.sport))
        }
        self.factors = factors

        let rationale = SavedMetric.traces(trace: trace, audit: audit)
            .compactMap { $0["rationale_summary"]?.stringValue }.map(Text.trim).first { !$0.isEmpty }
        let written = Text.trim(reasoning)
        let prose = rationale ?? written
        let facts = SummaryBuilder(factors: factors, signals: signals, bet: bet, metrics: metrics, agentName: agentName)

        if facts.hasSupport {
            // The numbers can disagree with the prose. State the numbers.
            summary = facts.sentences.joined(separator: " ")
            fullText = nil
        } else if !facts.sentences.isEmpty {
            let rest = Text.sentences(prose).filter { sentence in
                !facts.cautionNumbers.contains { Text.numbers(sentence).contains($0) }
            }
            summary = ([Text.shorten(rest)] + facts.sentences).filter { !$0.isEmpty }.joined(separator: " ")
            fullText = nil
        } else {
            let short = Text.shorten(Text.sentences(prose))
            summary = short
            let longest = written.isEmpty ? prose : written
            fullText = longest == short ? nil : longest
        }
    }
}

// MARK: - The bet

/// The parts of a recorded bet that a metric can be compared with.
private struct Bet {
    enum Side: String { case over, under
        var name: String { self == .over ? "Over" : "Under" }
        var other: Side { self == .over ? .under : .over }
    }
    enum Slot { case away, home }
    enum Market { case total, teamTotal, spread, moneyline, prop, other }

    var market: Market = .other
    var side: Side?
    var line: Double?
    var team: Slot?
    var away: String?
    var home: String?
    var period = "full"
    var selection = ""
    var odds: String?
    var units: Double = 0
    var sport: AgentSport?
    var propMarket: String?
    var propPlayer: String?

    init() {}

    init(_ pick: AgentPick) {
        let type = pick.betType.lowercased()
        if type.contains("prop") { market = .prop }
        else if type.contains("team") && type.contains("total") { market = .teamTotal }
        else if type.contains("total") || type == "over" || type == "under" { market = .total }
        else if type.contains("spread") || type.contains("run") { market = .spread }
        else if type.contains("moneyline") || type == "ml" { market = .moneyline }
        selection = pick.pickSelection
        odds = pick.odds
        units = pick.units
        sport = pick.sport
        period = pick.period?.lowercased() ?? "full"
        propMarket = pick.propMarket
        propPlayer = pick.propPlayer
        if let match = Text.match(#"\b(over|under)\s+(\d+(?:\.\d+)?)"#, in: selection) {
            side = Side(rawValue: match[1].lowercased())
            line = Double(match[2])
        }
        if market == .prop {
            side = pick.propDirection.flatMap { Side(rawValue: $0.lowercased()) } ?? side
            line = pick.propLine ?? line
        }
        for separator in [" @ ", " at ", " vs. ", " vs "] {
            let parts = pick.matchup.components(separatedBy: separator).map(Text.trim)
            if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
                away = parts[0]; home = parts[1]
                break
            }
        }
        team = Self.slot(named: selection, away: away, home: home)
    }

    /// The team named in the text, or nil when both or neither fit.
    static func slot(named text: String, away: String?, home: String?) -> Slot? {
        guard let away, let home else { return nil }
        let a = strength(of: away, in: text), h = strength(of: home, in: text)
        return a == h ? nil : (a > h ? .away : .home)
    }

    private static func strength(of team: String, in text: String) -> Int {
        let words = team.split(separator: " ").map(String.init)
        if Text.contains(phrase: team, in: text) { return 1000 + team.count }
        guard words.count > 1 else { return 0 }
        if let last = words.last, last.count > 3, Text.contains(phrase: last, in: text) { return 100 + last.count }
        let city = words.dropLast().joined(separator: " ")
        return Text.contains(phrase: city, in: text) ? city.count : 0
    }

    func name(_ slot: Slot) -> String? { slot == .away ? away : home }
    var hasOverUnder: Bool { side != nil && [.total, .teamTotal, .prop].contains(market) }
    /// "the Under" or "this pick", for role labels.
    var label: String { hasOverUnder ? "the \(side!.name)" : "this pick" }

    /// Words for a game score. Props count something else, so they get none.
    var unit: String { market == .prop ? "" : sport == .mlb ? " runs" : " points" }
    var periodSuffix: String { period == "h1" ? " in the first half" : period == "f5" ? " in the first five innings" : "" }
}

// MARK: - Saved metrics

private struct SavedMetric {
    let key: String
    let value: String
    let why: String
    let source: String?

    static let snapshotKeys: Set<String> = [
        "vegas_lines.home_spread", "team_stats.offense_delta", "team_stats.defense_delta",
        "model_predictions.spread_cover_prob"
    ]

    /// The model's own response first. The normalized column drops each metric's source.
    static func traces(trace: JSONValue?, audit: JSONValue?) -> [JSONValue] {
        [audit?["model_response_payload"]?["decision_trace"], audit?["decision_trace"], trace].compactMap { $0 }
    }

    static func load(trace: JSONValue?, audit: JSONValue?) -> [SavedMetric] {
        for source in [audit?["model_response_payload"]?["decision_trace"], audit?["decision_trace"]] {
            let metrics = parse(source, audit: audit)
            if !metrics.isEmpty { return metrics }
        }
        let metrics = parse(trace, audit: audit)
        // When the agent saved no metrics, the server fills the column from the
        // game snapshot. Those were never the agent's reasons.
        if audit?["model_response_payload"]?.objectValue != nil,
           metrics.allSatisfy({ snapshotKeys.contains($0.key) }) { return [] }
        return metrics
    }

    private static func parse(_ trace: JSONValue?, audit: JSONValue?) -> [SavedMetric] {
        (trace?["leaned_metrics"]?.arrayValue ?? trace?["leanedMetrics"]?.arrayValue ?? []).compactMap { raw in
            func text(_ names: String...) -> String {
                for name in names {
                    guard let value = raw[name] else { continue }
                    let text = value.stringValue ?? value.intValueIfWhole ?? value.doubleValue.map(Text.number)
                    if let text, !Text.trim(text).isEmpty { return Text.trim(text) }
                }
                return ""
            }
            let key = text("metric_key", "metricKey", "metric", "key", "name")
            let value = text("metric_value", "metricValue", "value")
            let why = text("why_it_mattered", "whyItMattered", "why", "reason")
            // key_factor_1 is the server's copy of the key factors list.
            guard !key.isEmpty, !(value.isEmpty && why.isEmpty),
                  Text.match(#"^key_factor_\d+$"#, in: key) == nil else { return nil }
            let call = text("source_tool_call_id", "source")
            return SavedMetric(key: key, value: value, why: why, source: sourceLabel(call, audit: audit))
        }
    }

    private static func sourceLabel(_ call: String, audit: JSONValue?) -> String? {
        guard !call.isEmpty else { return nil }
        var tool = call.lowercased()
        // Provider call IDs are opaque. The saved tool trace knows which tool ran.
        if let entry = audit?["tool_trace"]?.arrayValue?.first(where: { $0["tool_call_id"]?.stringValue == call }),
           let name = entry["name"]?.stringValue { tool = name.lowercased() }
        if tool.contains("slate") { return "Today’s slate" }
        guard let name = Text.match(#"get_[a-z0-9_]*[a-z0-9]"#, in: tool)?.first else { return nil }
        let base = Text.match(#"^(get_[a-z_]*[a-z])(?:_\d+)?$"#, in: name)?[1] ?? name
        switch base {
        case "get_signals": return "WagerProof signals"
        case "get_props": return "Player props"
        case "get_h2h_history": return "Head to head"
        case "get_ats_trends": return "Against the spread trends"
        case "get_mlb_perfect_storm": return "Perfect Storm"
        case "get_mlb_statcast_signals": return "Statcast signals"
        default: return Text.title(String(base.dropFirst(4)))
        }
    }
}

private extension JSONValue {
    var intValueIfWhole: String? { if case .int(let value) = self { return String(value) }; return nil }
}

// MARK: - Signals

/// What the ticket says about the signal behind it. A season record and a
/// backtest are separate metrics, and neither value names the side.
private struct SignalContext {
    let name: String?
    let namesSide: Bool

    init(metrics: [SavedMetric], points: [String], bet: Bet) {
        let lines = points.filter { Text.match(#"\bsignals?\b"#, in: $0) != nil }
        let names = Set(lines.compactMap(Self.name))
        name = names.count == 1 ? names.first : nil

        let explanations = metrics
            .filter { Text.tokens($0.key).contains { $0 == "signal" || $0 == "signals" || $0 == "backtest" } }.map(\.why)
        var agrees = false, disagrees = false
        for line in lines + explanations {
            switch Self.points(line, to: bet) {
            case true?: agrees = true
            case false?: disagrees = true
            case nil: break
            }
        }
        namesSide = agrees && !disagrees
    }

    /// "Bettable December Wall signal: …" → "December Wall".
    private static func name(_ line: String) -> String? {
        guard let match = Text.match(#"((?:[A-Z][\w’'&-]*\s+){1,5})[Ss]ignal\b"#, in: line, ignoringCase: false) else { return nil }
        let generic: Set<String> = ["bettable", "validated", "live", "active", "the", "a", "an", "our", "strong", "season",
                                    "this", "winning", "firing", "proven", "wagerproof", "betting", "key", "primary",
                                    "over", "under", "total", "team", "nfl", "cfb", "nba", "ncaab", "mlb", "model"]
        let words = match[1].split(separator: " ").map(String.init).filter { !generic.contains($0.lowercased()) }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// True for this pick's side, false for the other, nil when unclear.
    private static func points(_ line: String, to bet: Bet) -> Bool? {
        let turns = #"\b(fad\w+|against|oppos\w+|contra\w*|conflict\w*|disagree\w*|despite|although|however|but|not|other side)\b"#
        guard Text.match(turns, in: line) == nil else { return nil }
        if bet.hasOverUnder, let side = bet.side {
            // A matching direction alone cannot tie a different line or the
            // opponent’s team total to this ticket.
            if let named = Text.match(#"\b(?:over|under)\s+(\d+(?:\.\d+)?)"#, in: line),
               let threshold = Double(named[1]), let recorded = bet.line, threshold != recorded { return false }
            if bet.market == .teamTotal, let recorded = bet.team,
               let named = Bet.slot(named: line, away: bet.away, home: bet.home), named != recorded { return false }
            let mine = Text.contains(phrase: side.rawValue, in: line)
            let other = Text.contains(phrase: side.other.rawValue, in: line)
            return mine == other ? nil : mine
        }
        guard bet.market == .spread || bet.market == .moneyline, let team = bet.team else { return nil }
        return Bet.slot(named: line, away: bet.away, home: bet.home).map { $0 == team }
    }
}

// MARK: - Factors

private struct FactorBuilder {
    let metric: SavedMetric
    let bet: Bet
    let signals: SignalContext
    private let tokens: [String]
    private let words: Set<String>

    init(metric: SavedMetric, bet: Bet, signals: SignalContext) {
        self.metric = metric
        self.bet = bet
        self.signals = signals
        tokens = Text.tokens(metric.key)
        words = Set(tokens)
    }

    private func has(_ any: String...) -> Bool { any.contains(where: words.contains) }

    /// The team in the key, when it names exactly one.
    private var subject: Bet.Slot? {
        switch (has("away", "road", "visitor"), has("home")) {
        case (true, false): .away
        case (false, true): .home
        default: nil
        }
    }

    private var samePeriod: Bool {
        let period = has("h1", "1h", "half") ? "h1" : has("f5") ? "f5" : "full"
        return period == bet.period
    }

    func build(id: Int) -> PickFactor {
        let kind = Self.kind(words, sport: bet.sport)
        switch kind {
        case .signal, .record: if let factor = record(id, kind) { return factor }
        case .backtest: if let factor = backtest(id) { return factor }
        case .projection: if let factor = projection(id) { return factor }
        case .probability: if let factor = probability(id) { return factor }
        case .market: if let factor = price(id) { return factor }
        default: break
        }
        return plain(id, kind)
    }

    static func kind(_ words: Set<String>, sport: AgentSport?) -> PickFactor.Kind {
        func has(_ any: String...) -> Bool { any.contains(where: words.contains) }
        if has("backtest", "backtested", "validated") { return .backtest }
        if has("signal", "signals") { return has("hit", "historical", "alltime") ? .backtest : .signal }
        if has("movement", "move", "moved", "opening", "steam") { return .movement }
        if has("public", "handle", "tickets", "bets", "splits", "polymarket") { return .publicBetting }
        if has("injury", "injuries", "injured", "qb") { return .injuries }
        if has("weather", "wind", "temperature", "rain", "snow", "roof") { return .weather }
        if has("prob", "probability") { return .probability }
        if has("edge", "disagreement") { return .edge }
        if has("pred", "predicted", "prediction", "projection", "projected", "projects", "proj", "fair") { return .projection }
        if has("h2h", "meetings") { return .headToHead }
        if has("record", "ats") { return .record }
        // Every sport has starters. Only baseball's are pitchers.
        if has("pitcher", "bullpen", "fip", "xfip", "whip") || (sport == .mlb && has("starter", "era")) { return .pitching }
        if has("pace", "tempo") { return .pace }
        if has("l3", "l5", "l10", "streak", "form", "trend", "recent") { return .form }
        if has("offense", "defense", "rating", "rank", "ranking", "efficiency") { return .rating }
        if has("market", "vegas", "price", "odds") { return .market }
        if has("model") { return .projection }
        if has("line", "ml", "moneyline", "spread") { return .market }
        return .note
    }

    // MARK: Records

    private func record(_ id: Int, _ kind: PickFactor.Kind) -> PickFactor? {
        guard let match = Text.match(#"^(\d+)\s*[-–]\s*(\d+)(?:\s*[-–]\s*(\d+))?(?![\d.%])"#, in: metric.value),
              let wins = Int(match[1]), let losses = Int(match[2]), wins > 0 || losses > 0 else { return nil }
        let pushes = Int(match[3]) ?? 0
        guard wins <= Int.max - losses, wins + losses <= Int.max - pushes else { return nil }
        let season = has("season", "std")
        let shape = wins == losses ? "An even" : wins > losses ? "A winning" : "A losing"
        let value = "\(wins)–\(losses)" + (pushes > 0 ? "–\(pushes)" : "")

        if kind == .signal {
            let role: PickFactor.Role = !signals.namesSide || wins == losses ? .context : wins > losses ? .supports : .caution
            return make(id, kind, role, title: signals.name ?? "Signal record", value: value,
                        context: season ? "This season’s signal record" : "Signal record",
                        headline: "\(shape) record\(season ? " this season" : "")",
                        detail: signals.namesSide ? "\(signals.name ?? "The signal") flagged \(bet.selection)." : nil,
                        visual: .record(wins: wins, losses: losses, pushes: pushes))
        }

        // A team's record against the spread bears on a spread pick for or against it.
        var role: PickFactor.Role = .context
        if samePeriod, has("ats"), bet.market == .spread, let subject, let team = bet.team, wins != losses {
            role = (wins > losses) == (subject == team) ? .supports : .caution
        }
        let team = subject.flatMap(bet.name)
        return make(id, kind, role, title: has("ats") ? "Record against the spread" : title, value: value, context: team,
                    headline: "\(shape) record\(season ? " this season" : "")",
                    detail: team.map { "\($0)\(has("ats") ? " against the spread" : "")." },
                    visual: .record(wins: wins, losses: losses, pushes: pushes))
    }

    private func backtest(_ id: Int) -> PickFactor? {
        let seasons = Text.match(#"(\d+)\s*/\s*(\d+)\s+seasons(?:\s*\(?(\d+(?:\.\d+)?)\s*[-–]\s*(\d+(?:\.\d+)?)%)?"#, in: metric.value)
        // The per-season range and the ROI are percentages too.
        var text = metric.value
        if let clause = seasons?[0] { text = text.replacingOccurrences(of: clause, with: "") }
        let roiMatch = Text.match(#"([+\-−]?\d+(?:\.\d+)?)\s*%\s*ROI\b"#, in: text)
            ?? Text.match(#"\bROI:?\s*(?:of\s*)?([+\-−]?\d+(?:\.\d+)?)\s*%"#, in: text)
        if let clause = roiMatch?[0] { text = text.replacingOccurrences(of: clause, with: "") }
        guard let rate = Text.match(#"(\d+(?:\.\d+)?)\s*%"#, in: text), let hit = Double(rate[1]), hit <= 100 else {
            return record(id, .signal)
        }
        let roi = roiMatch.map { $0[1] + "%" }
        let sample = (Text.match(#"\bn\s*=\s*(\d+)"#, in: text) ?? Text.match(#"\b(\d+)\s+(?:past\s+)?(?:games|cases|bets|picks)\b"#, in: text))
            .flatMap { Int($0[1]) }

        // The hit rate alone says nothing about profit without the past prices.
        let roiValue = roiMatch.flatMap { Double($0[1].replacingOccurrences(of: "−", with: "-")) }
        let role: PickFactor.Role
        if signals.namesSide, let roiValue, roiValue != 0 {
            role = roiValue > 0 ? .supports : .caution
        } else {
            role = .context
        }

        var context = "Past results"
        if let sample { context = "\(sample) past cases" }
        var detail: String?
        var headline = (roiValue ?? 0) > 0 ? "A profitable track record" : "The historical hit rate"
        if let seasons, let good = Int(seasons[1]), let all = Int(seasons[2]), all > 0 {
            if let sample { context = "\(sample) cases over \(all) season\(all == 1 ? "" : "s")" }
            if !seasons[3].isEmpty, good == all {
                headline = "A consistent track record"
                detail = "The signal hit between \(seasons[3])% and \(seasons[4])% in each of the \(all) seasons tested."
            } else if good <= all {
                detail = "Saved as \(good) of \(all) seasons tested."
            }
        }
        return make(id, .backtest, role, title: "Historical hit rate", value: rate[1] + "%", context: context,
                    headline: headline, detail: detail, visual: .backtest(hitRate: hit, roi: roi, sample: sample))
    }

    // MARK: Model

    /// True only when the number projects the same thing the bet is graded on.
    private var projectsTheBet: Bool {
        guard samePeriod, bet.hasOverUnder,
              !has("margin", "spread", "cover", "win", "ml", "moneyline", "edge", "opponent", "opp") else { return false }
        switch bet.market {
        case .total: return has("total") && subject == nil && !has("team", "tt")
        case .teamTotal: return subject != nil && subject == bet.team
        case .prop:
            var market = Set(Text.tokens(bet.propMarket ?? ""))
            if market.contains("yds") || market.contains("yards") { market.formUnion(["yds", "yards"]) }
            let plain: Set<String> = ["model", "prop", "player", "line", "value", "pred", "predicted", "prediction",
                                      "projection", "projected", "proj"]
            return words.isSubset(of: plain.union(market))
        default: return false
        }
    }

    private func projection(_ id: Int) -> PickFactor? {
        guard let match = Text.match(#"^(\d+(?:\.\d+)?)(?:\s*(?:points|pts|runs|yards|yds))?\.?$"#, in: metric.value),
              let projected = Double(match[1]), projected.isFinite else { return nil }
        guard projectsTheBet, let line = bet.line, line.isFinite, let side = bet.side else {
            return make(id, .projection, .context, title: title, value: match[1],
                        context: subject.flatMap(bet.name) ?? "The model’s number", headline: title, detail: nil, visual: nil)
        }
        let leans: Bet.Side? = projected == line ? nil : projected > line ? .over : .under
        let gap = Text.number(abs(projected - line))
        let unit = gap == "1" && !bet.unit.isEmpty ? String(bet.unit.dropLast()) : bet.unit
        return make(id, .projection, leans == nil ? .context : leans == side ? .supports : .caution,
                    title: "Model projection", value: match[1],
                    context: leans.map { "\(gap)\(unit) \($0 == .over ? "above" : "below") the line" } ?? "Matches the line",
                    headline: leans.map { "The model leans \($0.name)" } ?? "The model matches the line",
                    detail: target(line: line, side: side), visual: .comparison(line: line, projection: projected))
    }

    /// "Washington Commanders must score 17 or fewer for this pick to win."
    private func target(line: Double, side: Bet.Side) -> String? {
        let threshold = side == .under ? ceil(line) - 1 : floor(line) + 1
        guard let need = Int(exactly: threshold), need >= 0 else { return nil }
        let amount = "\(need) or \(side == .under ? "fewer" : "more")"
        switch bet.market {
        case .teamTotal: return bet.team.flatMap(bet.name).map { "\($0) must score \(amount)\(bet.periodSuffix) for this pick to win." }
        case .total: return "The teams must combine for \(amount)\(bet.unit)\(bet.periodSuffix) for this pick to win."
        default: return bet.propPlayer.map { "\($0) must finish with \(amount) for this pick to win." }
        }
    }

    private func probability(_ id: Int) -> PickFactor? {
        guard let match = Text.match(#"^(\d*\.?\d+)\s*(%)?$"#, in: metric.value), var percent = Double(match[1]) else { return nil }
        if match[2].isEmpty && percent <= 1 { percent *= 100 }
        guard percent <= 100 else { return nil }
        // Only a key that names its side says whose probability this is.
        var mine: Bool?
        if samePeriod {
            if bet.market == .total, !has("team", "tt"), has("over") != has("under") {
                mine = (has("over") ? Bet.Side.over : .under) == bet.side
            } else if let subject, let team = bet.team,
                      (bet.market == .moneyline && has("win", "ml", "moneyline")) || (bet.market == .spread && has("cover")) {
                mine = subject == team
            }
        }
        // A price can justify a side below 50%, so only the other side's lead is a caution.
        let role: PickFactor.Role = mine == nil || percent == 50 ? .context
            : (percent > 50) == mine! ? .supports : bet.market == .moneyline ? .context : .caution
        return make(id, .probability, role, title: title, value: Text.number(percent, places: 1) + "%",
                    context: subject.flatMap(bet.name) ?? "Model estimate", headline: title, detail: nil,
                    visual: .share(percent: percent))
    }

    // MARK: Market

    private func price(_ id: Int) -> PickFactor? {
        guard let match = Text.match(#"(?<![\d.])([+\-−]\d{3,5})(?![\d.])"#, in: metric.value) else { return nil }
        let odds = match[1]
        let rest = metric.value.replacingOccurrences(of: odds, with: " ")
        let line = Text.match(#"[+\-−]?\d+(?:\.\d+)?"#, in: rest)?.first
        // Name the side only when the key does, or the line and price are this bet's own.
        var side: Bet.Side? = has("over") == has("under") ? nil : has("over") ? .over : .under
        if side == nil, let line, bet.hasOverUnder, Double(line) == bet.line, Text.sameOdds(odds, bet.odds) { side = bet.side }
        let named = line.map { side == nil ? $0 : "\(side!.name) \($0)" }
        return make(id, .market, .context, roleLabel: "Price at pick time", title: "Market price", value: odds,
                    context: named.map { side == nil ? "Line \($0) at pick time" : "\($0) at pick time" } ?? "At pick time",
                    headline: "The price on this ticket", detail: nil, visual: .price(line: named, odds: odds))
    }

    // MARK: Everything else

    private var title: String { Text.title(metric.key.components(separatedBy: ".").last ?? metric.key) }

    private func plain(_ id: Int, _ kind: PickFactor.Kind) -> PickFactor {
        // Recent ATS rates arrive as fractions or points, occasionally with
        // a percent sign. A historical rate alone does not support a side.
        if has("ats"), has("pct", "percentage", "recent"),
           let match = Text.match(#"^(\d*\.?\d+)\s*(%)?$"#, in: metric.value),
           let raw = Double(match[1]), raw <= 100 {
            let percent = match[2].isEmpty && raw <= 1 ? raw * 100 : raw
            let label = has("recent") ? "Recent cover rate" : "Cover rate"
            return make(id, kind, .context, title: label, value: Text.number(percent, places: 1) + "%",
                        context: subject.flatMap(bet.name) ?? "Against the spread",
                        headline: label, detail: nil, visual: .share(percent: percent))
        }
        let short = metric.value.count <= 12
        let team = subject.flatMap(bet.name)
        let context: String? = !short ? metric.value : team ?? (kind == .market ? "At pick time" : nil)
        return make(id, kind, .context, title: title, value: short && !metric.value.isEmpty ? metric.value : nil,
                    context: context, headline: title, detail: nil, visual: nil)
    }

    private func make(_ id: Int, _ kind: PickFactor.Kind, _ role: PickFactor.Role, roleLabel: String? = nil, title: String,
                      value: String?, context: String?, headline: String, detail: String?, visual: PickFactor.Visual?) -> PickFactor {
        let label = switch role {
        case .supports: "Supports \(bet.label)"
        case .caution: "Caution for \(bet.label)"
        case .context: roleLabel ?? "Context"
        }
        return PickFactor(id: id, kind: kind, role: role, title: title, value: value, context: context, roleLabel: label,
                          headline: headline, detail: detail, explanation: Text.readable(metric.why, unless: metric.value),
                          source: metric.source, visual: visual, savedValue: metric.value)
    }

    /// Older tickets and parlays saved plain sentences.
    static func note(_ text: String, id: Int, sport: AgentSport?) -> PickFactor {
        var title = text, value: String?, context: String?
        if let split = text.range(of: ": "), (1...30).contains(text.distance(from: text.startIndex, to: split.lowerBound)) {
            title = String(text[..<split.lowerBound])
            let rest = Text.trim(String(text[split.upperBound...]))
            if rest.count <= 12 { value = rest } else { context = rest }
        }
        // The label names the factor. "Model total: 50.2 vs 47.5 market" is a projection.
        let labeled = kind(Set(Text.tokens(title)), sport: sport)
        return PickFactor(id: id, kind: labeled == .note ? kind(Set(Text.tokens(text)), sport: sport) : labeled, role: .context, title: Text.capitalized(title), value: value,
                          context: context, roleLabel: "Context", headline: title, detail: nil, explanation: nil,
                          source: nil, visual: nil, savedValue: text)
    }
}

// MARK: - Summary

private struct SummaryBuilder {
    let sentences: [String]
    let hasSupport: Bool
    let cautionNumbers: [String]

    init(factors: [PickFactor], signals: SignalContext, bet: Bet, metrics: [SavedMetric], agentName: String) {
        let grounded = factors.filter { $0.role != .context }
        hasSupport = grounded.contains { $0.role == .supports }
        cautionNumbers = grounded.filter { $0.role == .caution }.flatMap { Text.numbers($0.value ?? "") }
        var lines: [String] = []

        // One sentence for the signal, whichever of its two records were saved.
        let season = grounded.first { $0.kind == .signal }
        let history = grounded.first { $0.kind == .backtest }
        if season != nil || history != nil {
            var claims: [String] = []
            if let season, let value = season.value {
                claims.append("is \(value)" + (season.context?.contains("season") == true ? " this season" : ""))
            }
            if let history, let value = history.value {
                var claim = "hit \(value)"
                if case .backtest(_, _, let sample?) = history.visual { claim += " across \(sample) past cases" }
                else { claim += " in past results" }
                claims.append(claim)
            }
            let name = signals.name.map { "\($0), a signal for \(bet.label)," } ?? "The signal for \(bet.label)"
            lines.append("\(name) \(claims.joined(separator: " and ")).")
        }

        for factor in grounded where lines.count < 3 {
            switch factor.visual {
            case .comparison(let line, let projection):
                var text = "The model projects \(factor.value ?? "")\(bet.unit), \(projection > line ? "above" : "below") the \(Text.number(line)) line"
                if factor.role == .caution {
                    // Tie the stake to the caution only when the agent did.
                    let why = metrics.indices.contains(factor.id) ? metrics[factor.id].why : ""
                    text += Self.limitsStake(why)
                        ? ", so \(agentName) kept the stake to \(Text.number(bet.units)) unit\(bet.units == 1 ? "" : "s")"
                        : ", which leans \(projection > line ? "Over" : "Under")"
                }
                lines.append(text + ".")
            case .share:
                lines.append("\(factor.title) is \(factor.value ?? "")\(factor.context.map { $0 == "Model estimate" ? "" : " for \($0)" } ?? "").")
            case .record where factor.kind == .record:
                if let team = factor.context, let value = factor.value { lines.append("\(team) is \(value) against the spread.") }
            default: break
            }
        }
        sentences = lines
    }

    static func limitsStake(_ why: String) -> Bool {
        Text.match(#"\b(?:limit\w*|reduc\w*|lower\w*|trim\w*|cap(?:s|ped|ping)?|smaller|modest)\s+(?:\w+\s+){0,2}(?:stake|units?|exposure|size|sizing)\b"#, in: why) != nil
    }
}

// MARK: - Text

private enum Text {
    static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Capture groups of the first match. Unmatched groups are empty.
    static func match(_ pattern: String, in text: String, ignoringCase: Bool = true) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: ignoringCase ? [.caseInsensitive] : []),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    static func contains(phrase: String, in text: String) -> Bool {
        match(#"(?<![\p{L}\d])"# + NSRegularExpression.escapedPattern(for: phrase) + #"(?![\p{L}\d])"#, in: text) != nil
    }

    static func numbers(_ text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\d+(?:\.\d+)?"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    static func number(_ value: Double) -> String { number(value, places: 2) }

    static func number(_ value: Double, places: Int) -> String {
        var text = String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
        while text.contains("."), text.hasSuffix("0") || text.hasSuffix(".") { text.removeLast() }
        return text
    }

    static func sameOdds(_ a: String, _ b: String?) -> Bool {
        a.replacingOccurrences(of: "−", with: "-") == b?.replacingOccurrences(of: "−", with: "-")
    }

    /// `model.homeWinProb` and `model_home_win_prob` both become words.
    static func tokens(_ key: String) -> [String] {
        key.replacingOccurrences(of: #"([a-z])([A-Z])"#, with: "$1 $2", options: .regularExpression)
            .lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    static func title(_ key: String) -> String {
        let names = ["ml": "moneyline", "ats": "against the spread", "ou": "over/under", "tt": "team total", "h1": "first half",
                     "1h": "first half", "f5": "first five innings", "pct": "percentage", "prob": "probability", "pred": "projection",
                     "proj": "projection", "pts": "points", "yds": "yards", "td": "touchdown", "tds": "touchdowns", "sp": "starting pitcher",
                     "avg": "average", "opp": "opponent", "std": "season", "l3": "last 3", "l5": "last 5", "l10": "last 10",
                     "h2h": "head to head", "roi": "ROI", "ev": "EV", "clv": "CLV", "qb": "QB", "rb": "RB", "wr": "WR", "te": "TE",
                     "era": "ERA", "fip": "FIP", "xfip": "xFIP", "whip": "WHIP", "nfl": "NFL", "cfb": "CFB", "nba": "NBA", "mlb": "MLB"]
        let words = tokens(key)
        return words.isEmpty ? "Other factor" : capitalized(words.map { names[$0] ?? $0 }.joined(separator: " "))
    }

    static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// The agent's words, without the database keys it sometimes quotes.
    static func readable(_ why: String, unless value: String) -> String? {
        var text = trim(why)
        guard !text.isEmpty, text.caseInsensitiveCompare(value) != .orderedSame else { return nil }
        while let key = match(#"\b[a-z0-9]+(?:_[a-z0-9]+)+\b"#, in: text)?.first {
            let words = title(key)
            text = text.replacingOccurrences(of: key, with: words.prefix(2) == words.prefix(2).uppercased() ? words : words.prefix(1).lowercased() + words.dropFirst())
        }
        text = capitalized(text)
        return text.last.map { ".!?”\"".contains($0) } == true ? text : text + "."
    }

    static func sentences(_ text: String) -> [String] {
        let flat = trim(text).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        // Decimals have no following space, and "vs. Kansas City" is not an ending.
        let marked = flat.replacingOccurrences(of: #"(?<!\bvs)(?<!\bSt)(?<!\bNo)(?<!\bDr)(?<!\bJr)([.!?])\s+(?=[\p{Lu}\d“"])"#,
                                               with: "$1\n", options: .regularExpression)
        return marked.components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    /// Whole sentences only. A long first sentence stays complete.
    static func shorten(_ sentences: [String], limit: Int = 220) -> String {
        var result = ""
        for sentence in sentences {
            if !result.isEmpty, result.count + sentence.count + 1 > limit { break }
            result += (result.isEmpty ? "" : " ") + sentence
        }
        return result
    }
}
