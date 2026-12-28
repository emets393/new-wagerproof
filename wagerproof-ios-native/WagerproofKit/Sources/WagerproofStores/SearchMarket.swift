import Foundation
import WagerproofModels

/// A lightweight index of the posted markets. Detail screens resolve the original
/// player and game at selection time, so no game logs are copied into results.
public struct SearchMarket: Sendable, Identifiable {
    public enum Source: Sendable {
        case nfl(String), mlb(Int, Int), nba(String)
    }
    public let source: Source
    public let id: String
    public let player: String
    public let market: String
    public let title: String
    public let context: String
    public let line: Double
    private let words: [String]
    private let name: String

    init(_ source: Source, _ id: String, _ player: String, _ market: String, _ title: String, _ context: String, _ line: Double, aliases: String = "") {
        self.source = source
        self.id = id
        self.player = player
        self.market = market
        self.title = title
        self.context = context
        self.line = line
        name = HomeFeedFormat.fold(player)
        words = Self.tokens("\(player) \(market) \(title) \(context) \(aliases)")
    }

    static func tokens(_ text: String) -> [String] {
        // Keep decimal lines intact while collapsing initials like A.J.
        let folded = HomeFeedFormat.fold(text).replacingOccurrences(
            of: #"(?<![0-9])\.|\.(?![0-9])|['’]"#, with: "", options: .regularExpression
        )
        return folded.split { !$0.isLetter && !$0.isNumber && $0 != "." }.compactMap { token in
            switch token {
            case "vs", "versus", "at": return nil
            case "receiving", "reception", "receptions": return "rec"
            case "passing": return "pass"
            case "rushing": return "rush"
            case "yds", "yards": return "yard"
            case "pts": return "points"
            case "ast": return "assists"
            default: return String(token)
            }
        }
    }

    public static func index(nfl: [NFLPropPlayer], mlb: [MLBPropMatchup], nba: [NbaSlateProp], teams: [String: String] = [:]) -> [Self] {
        var rows: [Self] = []
        for p in nfl {
            let aliases = [p.team, p.opponent].compactMap { $0 }.compactMap { NFLTeams.fullName(for: $0) }.joined(separator: " ")
            for m in p.markets {
                guard let line = m.closeLine, line.isFinite else { continue }
                let context = ["NFL", p.team, p.opponent].compactMap { $0 }.joined(separator: " · ")
                rows.append(Self(.nfl(p.id), "nfl-\(p.id)-\(m.market)", p.playerName, m.market, m.label, context, line, aliases: aliases))
            }
        }
        for game in mlb {
            for p in game.props {
                if p.isPitcher && p.playerId != game.awayStarter.pitcherId && p.playerId != game.homeStarter.pitcherId { continue }
                guard let line = MLBPlayerProps.defaultLine(p.lines), line.isFinite else { continue }
                rows.append(Self(.mlb(game.gamePk, p.playerId), "mlb-\(game.gamePk)-\(p.id)", p.playerName,
                                 p.market, MLBPlayerProps.marketLabel(p.market), "MLB · \(game.awayAbbr) @ \(game.homeAbbr)", line, aliases: game.awayTeamName + " " + game.homeTeamName))
            }
        }
        for p in nba where !p.isOut {
            guard let name = p.playerName, let key = p.market, let line = p.line, line.isFinite else { continue }
            let aliases = [p.awayAbbr, p.homeAbbr, p.team, p.opponent].compactMap { $0 }.map { teams[$0] ?? $0 }.joined(separator: " ")
            rows.append(Self(.nba(p.id), "nba-\(p.id)", name, key, p.marketLabel ?? key, "NBA · \(p.matchupLabel)", line, aliases: aliases))
        }
        var seen = Set<String>()
        return rows.filter { seen.insert($0.id).inserted }
    }

    public static func results(_ rows: [Self], query: String, limit: Int) -> [Self] {
        let terms = tokens(query).map { ($0, Double($0)) }
        guard !terms.isEmpty, limit > 0 else { return [] }
        let q = HomeFeedFormat.fold(query)
        var direct: [Self] = [], related: [Self] = []
        for row in rows where terms.allSatisfy({ term, number in
            if let number { return row.line == number || row.words.contains(term) }
            return row.words.contains { $0.hasPrefix(term) }
        }) {
            if row.name.contains(q) {
                direct.append(row)
                if direct.count == limit { break }
            } else if related.count < limit {
                related.append(row)
            }
        }
        return Array((direct + related).prefix(limit))
    }
}
