import Foundation

/// Keep the model's choice separate from the ticket's numbers and direction.
public struct AgentInsight: Hashable, Sendable {
    public let topic: String
    public let lines: [String]

    // If this analyst has the floor, let Apple choose between different
    // facts. On shared picks, reserve each topic for one speaker instead.
    public static func choose(from options: [Self], sharing: Bool, used: inout Set<String>) -> Self? {
        guard let first = options.first(where: { !used.contains($0.topic) }) else { return nil }
        used.insert(first.topic)
        if sharing || first.topic == "model" || first.topic == "form" || first.topic == "price" { return first }
        var seen = Set<String>()
        let distinct = options.filter { seen.insert($0.topic).inserted }
        guard distinct.count > 1 else { return first }
        let shortlist = distinct.prefix(3).map { $0.lines[0] }
        let alternatives = distinct.prefix(3).flatMap { $0.lines.dropFirst() }
        return Self(topic: first.topic, lines: shortlist + alternatives)
    }

    public var prompt: String {
        let options = zip(["A", "B", "C"], lines).map { "\($0). \($1)" }.joined(separator: "\n")
        return """
        Pick the most direct explanation of this selection.
        Prefer a projection compared with the posted line. Keep the time period and units clear.
        \(options)
        Answer with one letter only.
        """
    }

    public func resolve(_ answer: String) -> String {
        let i = ["A", "B", "C"].firstIndex(of: answer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()) ?? 0
        return i < min(lines.count, 3) ? lines[i] : lines[0]
    }

    /// Different numbers alone don't make the next bubble sound different.
    public static func cadence(_ line: String) -> String {
        line.replacingOccurrences(of: #"\d+(?:\.\d+)?"#, with: "#", options: .regularExpression)
    }

    public static func options(title: String, factors: [String], reason: String) -> [Self] {
        let notes = factors.prefix(8).map { String($0.prefix(180)) }.joined(separator: "\n")
        let text = notes + "\n" + reason.prefix(600)
        let combined = title.localizedCaseInsensitiveContains("pts + reb") && title.localizedCaseInsensitiveContains("ast") || title.localizedCaseInsensitiveContains("points + rebounds + assists") || title.localizedCaseInsensitiveContains(" PRA")
        let stat = combined ? " PRA" : (title.localizedCaseInsensitiveContains("assists") && !title.contains("+") ? " assists" : "")
        let half = title.localizedCaseInsensitiveContains("1H")
        var result: [Self] = []
        func add(_ topic: String, _ lines: String...) {
            let short = lines.filter { $0.count <= 60 }
            if !short.isEmpty { result.append(Self(topic: topic, lines: short)) }
        }
        func find(_ pattern: String, in source: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]),
                  let match = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
                  let range = Range(match.range(at: 1), in: source) else { return nil }
            return String(source[range])
        }
        func number(_ raw: String) -> String {
            guard let value = Double(raw), value.isFinite else { return raw }
            return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
                .replacingOccurrences(of: #"\.0$"#, with: "", options: .regularExpression)
        }
        if let line = find(#" (?:Over|Under) (\d+(?:\.\d+)?) "#, in: title) {
            for games in [5, 10] {
                if let avg = find("^L\(games) average:? +([0-9]+(?:[.][0-9]+)?)", in: notes) {
                    add("form", "He’s averaged \(avg)\(stat) over the last \(games). Line: \(line).",
                        "Last \(games) games: \(avg)\(stat) per game. Line: \(line).")
                    break
                }
            }
            if let avg = find(#"^Season average:?\s+(\d+(?:\.\d+)?)\b"#, in: notes) {
                add("season", "Season average: \(avg)\(stat). Line: \(line).")
            }
        }
        if let projection = find(#"^[\w .’'-]+ projected for (\d+(?:\.\d+)?) points versus"#, in: notes),
           let line = find(#" (?:Over|Under) (\d+(?:\.\d+)?)$"#, in: title),
           notes.localizedCaseInsensitiveContains("team-total line") {
            add("model", "Projected team total: \(number(projection)) vs. \(line).", "I project \(number(projection)) points against a line of \(line).")
        }
        if let projection = find(#"^(?:1H )?model (?:projected )?total:?\s+(\d+(?:\.\d+)?)\b"#, in: notes),
           let line = find(#"^(?:Over|Under) (\d+(?:\.\d+)?)"#, in: title),
           half == notes.localizedCaseInsensitiveContains("1H model") {
            let period = half ? " by halftime" : ""
            add("model", "I project \(number(projection)) points\(period). Line: \(line).",
                "The line is \(line). I project \(number(projection))\(period).")
        }
        if let cushion = find(#" \+(\d+(?:\.\d+)?)$"#, in: title),
           let margin = find(#"\bprojected margin(?: of)?(?: only)?[: ]+[^\n\d]{0,16}(\d+(?:\.\d+)?)\b"#, in: notes),
           let value = Double(margin), value > 0, value < 1, !half {
            add("model", "Projected margin under 1 point. Spread: +\(cushion).",
                "The model has it within 1 point. The line is +\(cushion).")
        }
        if let line = find(#" ([+−-]\d+(?:\.\d+)?)$"#, in: title) {
            let team = title.dropLast(line.count + 1).replacingOccurrences(of: " 1H", with: "")
            let name = NSRegularExpression.escapedPattern(for: String(team))
            let period = half ? "First-half spread" : "Spread"
            let prefix = half ? #"(?:1H|first-half) "# : #"^(?:The |Full-game )?"#
            // A first-half ticket may also cite a full-game projection. Only use
            // the named team's number from a matching period and market.
            let fair = find("^" + (half ? prefix : "") + #"model(?: (?:predicted margin|projected margin|fair spread|margin))?: "# + name + #" ([+-]\d+(?:\.\d+)?)"#, in: notes)
            let fromReason = find(prefix + #"model (?:makes|projects) "# + name + #" (-\d+(?:\.\d+)?) (?:versus|against|vs)"#, in: reason)
            let stated = !half ? find("^" + name + #" is projected (?:to win by |-)(\d+(?:\.\d+)?) (?:points )?(?:against|versus)"#, in: reason) : nil
            // Feed titles can use a nickname while the notes use the city.
            // Accept a shorter label only when it is part of the ticket name.
            let label = find(#"^(?:1H )?model (?:predicted )?margin: ([A-Za-z .'-]+?) -\d"#, in: notes)
                ?? find(#"(?:1H|first-half) model (?:makes|projects) ([A-Za-z .'-]+?) -\d"#, in: reason)
                ?? find(#"^([A-Za-z .'-]+?)['’]s (?:1H|first-half) model"#, in: reason)
            let alias = label.flatMap { team.hasPrefix($0 + " ") ? NSRegularExpression.escapedPattern(for: $0) : nil } ?? name
            let shortSpread = half ? find(prefix + #"model (?:makes|projects) "# + alias + #" (-\d+(?:\.\d+)?) (?:versus|against|vs)"#, in: reason) : nil
            let listed = half ? find(#"^1H model (?:predicted )?margin: "# + alias + #" (-\d+(?:\.\d+)?) vs market "#, in: notes)
                : find(#"^Model fair margin "# + name + #" (-\d+(?:\.\d+)?) versus"#, in: notes)
            let margin = half ? find("^" + alias + #"(?:’s|'s) (?:1H|first-half) model projects (?:an? )?(\d+(?:\.\d+)?)-point margin"#, in: reason)
                : find(#"^Model margin (\d+(?:\.\d+)?) vs market "# + NSRegularExpression.escapedPattern(for: line) + #"(?![\d.])"#, in: notes)
            if let spread = fair ?? listed ?? fromReason ?? shortSpread ?? stated.map({ "-" + $0 }) {
                let projected = number(spread)
                add("model", "\(period): model \(projected), market \(line).",
                    "\(period) is \(line). I project \(projected).")
            } else if let margin {
                let scope = half ? "halftime " : ""
                add("model", "Projected \(scope)margin: \(number(margin)) points. Line: \(line).")
            }
            if let cover = find(#"^Model (?:home[ -]|away[ -])?cover probability:?\s+(\d+(?:\.\d+)?)%"#, in: notes), !half {
                add("model", "The model gives \(line) a \(number(cover))% chance to cover.",
                    "Projected cover probability at \(line): \(number(cover))%.")
            }
        }
        if title.hasSuffix(" ML"), let win = find(#"\bwin probability:?\s+(\d+(?:\.\d+)?)%"#, in: notes) {
            if let price = find(#"^.+(?:ML price|Market price).+?(?:about |\()(\d+(?:\.\d+)?%) implied"#, in: notes) {
                add("price", "Win probability: \(number(win))% vs. \(price) implied by odds.",
                    "Odds imply \(price). My model gives them \(number(win))%.")
            } else {
                add("model", "Projected win probability: \(number(win))%.", "The model gives them a \(number(win))% chance to win.")
            }
        }
        if let teamLine = find(#" Under (\d+(?:\.\d+)?)$"#, in: title),
           let projection = find(#"^Model home projection: (\d+(?:\.\d+)?) points"#, in: notes),
           reason.localizedCaseInsensitiveContains("conflicts with the signal"),
           notes.localizedCaseInsensitiveContains("TT Under"), let value = Double(projection),
           let limit = Double(teamLine), value > limit {
            add("model", "The signal favors under \(teamLine). The model projects \(projection).")
        }
        if let gap = find(#"^(?:(?:1H|First-half) )?(?:model (?:spread )?|spread )edge(?: to [\w ]+)?:?\s+[+-]?(\d+(?:\.\d+)?) points?"#, in: notes),
           title.range(of: #" [−+-]\d"#, options: .regularExpression) != nil,
           half == (notes.localizedCaseInsensitiveContains("1H model") || notes.localizedCaseInsensitiveContains("First-half model") || notes.localizedCaseInsensitiveContains("1H spread edge")) {
            let period = half ? "First-half spread" : "Spread"
            add("model", "\(period): model and market differ by \(number(gap)) points.")
        }
        if title.range(of: #"\b(Over|Under)\b"#, options: .regularExpression) != nil, let raw = find(#"^(?:Game )?total (?:moved|fell) (?:from )?(\d+(?:\.\d+)?(?: open)? to \d+(?:\.\d+)?)"#, in: notes) {
            let move = raw.replacingOccurrences(of: " open", with: "")
            add("market", "The game total moved from \(move).")
        }
        if text.localizedCaseInsensitiveContains("signal"),
           let record = find(#"^(?:[^\n]{0,60}?\bsignal\b[^\n]{0,25}?|[^\n]{0,25}?season record:?\s+)\b(\d+-\d+(?:-\d+)?)\b"#, in: notes),
           text.contains(record + " this season") || text.contains(record + " season") || text.contains("season record: " + record) || text.contains("season record " + record) {
            add("signal", "This signal is \(record) this season.", "Season record for this signal: \(record).")
        }
        if let rate = find(#"^(?:Validated )?back-?test:?\s+(\d+(?:\.\d+)?%)"#, in: notes),
           text.contains(rate + " hit rate") || text.contains(rate + " validated hit rate") || text.contains(rate + " back-test hit rate") {
            add("history", "Backtest hit rate: \(rate).")
        }
        if let wind = find(#"(\d+(?:\.\d+)?) mph wind"#, in: notes), (Double(wind) ?? 0) >= 15 {
            add("weather", "Forecast wind: \(wind) mph.")
        }
        if let pct = find(#"^Public spread money [^\n%]*?(\d+(?:\.\d+)?%) vs "#, in: notes),
           let tickets = find(#"^Public spread money [^\n]*?vs (\d+(?:\.\d+)?%) of tickets"#, in: notes),
           let side = find(#"^Public spread money (?:also )?leans ([A-Za-z ]+) \d"#, in: notes) {
            add("money", "\(side) has \(pct) of the money on \(tickets) of tickets.", "\(side): \(tickets) of tickets, \(pct) of the money.")
        }
        if let record = find(#"^.+ season ATS: (\d+-\d+(?:-\d+)?)$"#, in: notes) {
            add("ats", "They’re \(record) against the spread this season.")
        }
        return result
    }
}
