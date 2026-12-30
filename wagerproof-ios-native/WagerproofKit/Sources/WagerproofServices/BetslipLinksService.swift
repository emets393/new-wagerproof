import Foundation

public struct BetslipLinkRow: Decodable, Hashable, Sendable {
    public let bookmakerKey: String
    public let bookmakerTitle: String
    public let market: String
    public let selection: String
    public let player: String
    public let point: Double?
    public let price: Int?
    public let link: String
    public let sid: String
    public let eventLink: String?
    public let updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case market, selection, player, point, price, link, sid
        case bookmakerKey = "bookmaker_key"
        case bookmakerTitle = "bookmaker_title"
        case eventLink = "event_link"
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bookmakerKey = try c.decode(String.self, forKey: .bookmakerKey)
        bookmakerTitle = (try? c.decode(String.self, forKey: .bookmakerTitle)) ?? bookmakerKey
        market = try c.decode(String.self, forKey: .market)
        selection = try c.decode(String.self, forKey: .selection)
        player = (try? c.decode(String.self, forKey: .player)) ?? ""
        point = try? c.decode(Double.self, forKey: .point)
        price = try? c.decode(Int.self, forKey: .price)
        link = try c.decode(String.self, forKey: .link)
        sid = (try? c.decode(String.self, forKey: .sid)) ?? ""
        eventLink = try? c.decode(String.self, forKey: .eventLink)
        let timestamp = try? c.decode(String.self, forKey: .updatedAt)
        updatedAt = timestamp.flatMap { value in
            (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(value, strategy: .iso8601))
        }
    }
}

public enum BetslipBook: String, CaseIterable, Sendable {
    case draftkings, fanduel, williamhill_us, fanatics

    public var title: String {
        switch self {
        case .draftkings: return "DraftKings"
        case .fanduel: return "FanDuel"
        case .williamhill_us: return "Caesars"
        case .fanatics: return "Fanatics"
        }
    }

    public static func preferred(_ keys: Set<String>) -> BetslipBook {
        for book in BetslipBook.allCases where keys.contains(book.rawValue) {
            return book
        }
        return .draftkings
    }
}

public enum BetslipLinksService {
    public static let launchBooks = Set(BetslipBook.allCases.map(\.rawValue))

    public static func gameId(fromGameKey key: String) -> (sport: String, gameId: String)? {
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return (parts[0], parts[1])
    }

    public static func market(for watchMarket: String) -> String? {
        switch watchMarket {
        case "spread": return "spreads"
        case "moneyline": return "h2h"
        case "total": return "totals"
        case "prop": return nil
        default: return nil
        }
    }

    public static func hides(market: String, title: String) -> Bool {
        if market == "custom" { return true }
        let text = title.lowercased()
        return text.contains("1h") || text.contains("first half") || text.contains("team total")
    }

    public static func match(
        rows: [BetslipLinkRow],
        market: String,
        selection: String,
        player: String?,
        propMarket: String?
    ) -> [BetslipLinkRow] {
        rows.filter { row in
            guard row.selection == selection else { return false }
            if market == "prop" {
                let wantedPlayer = (player ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let wantedMarket = (propMarket ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return row.player.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wantedPlayer
                    && row.market == wantedMarket
            }
            return row.player.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && row.market == market
        }
    }

    public static func label(for row: BetslipLinkRow) -> String {
        let book = row.bookmakerKey == "williamhill_us" ? "Caesars" : row.bookmakerTitle
        var parts = [book]
        if let point = row.point, row.market != "h2h" {
            if row.market == "spreads" {
                parts.append(point > 0 ? "+\(point)" : "\(point)")
            } else {
                parts.append("\(row.selection == "under" ? "U" : "O") \(point)")
            }
        }
        if let price = row.price {
            parts.append(price > 0 ? "(+\(price))" : "(\(price))")
        }
        return parts.joined(separator: " ")
    }

    private static func marketID(_ row: BetslipLinkRow) -> String? {
        URLComponents(string: row.link)?.queryItems?.first(where: { $0.name == "marketId" && $0.value?.isEmpty == false })?.value
    }

    private static func fanaticsLegs(_ row: BetslipLinkRow) -> [[String: String]]? {
        guard let raw = URLComponents(string: row.link)?.queryItems?.first(where: { $0.name == "deep_link_sub1" })?.value,
              let json = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let legs = json["legs"] as? [[String: String]], legs.count == 1, legs.first?.isEmpty == false else { return nil }
        return legs
    }

    public static func canCombine(_ row: BetslipLinkRow) -> Bool {
        switch BetslipBook(rawValue: row.bookmakerKey) {
        case .fanduel: marketID(row) != nil
        case .fanatics: fanaticsLegs(row) != nil
        case .draftkings, .williamhill_us: !row.sid.isEmpty
        case nil: false
        }
    }

    public static func url(book: String, legs: [BetslipLinkRow]) -> URL? {
        guard BetslipBook(rawValue: book) != nil, !legs.isEmpty else { return nil }
        guard legs.allSatisfy({ $0.bookmakerKey == book && !$0.sid.isEmpty && !$0.link.contains("{") }) else { return nil }
        if legs.count == 1 { return URL(string: legs[0].link) }

        switch book {
        case "draftkings":
            let outcomes = legs.map { $0.sid.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0.sid }.joined(separator: ",")
            return URL(string: "https://sportsbook.draftkings.com/?outcomes=\(outcomes)")
        case "fanduel":
            let marketIds = legs.compactMap(marketID)
            guard marketIds.count == legs.count else { return nil }
            let markets = marketIds.map { $0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0 }.joined(separator: ",")
            let sids = legs.map { $0.sid.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0.sid }.joined(separator: ",")
            return URL(string: "https://sportsbook.fanduel.com/addToBetslip?marketIds=\(markets)&selectionIds=\(sids)")
        case "williamhill_us":
            let sids = legs.map { $0.sid.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0.sid }.joined(separator: ",")
            return URL(string: "https://sportsbook.caesars.com/betslip?selectionIds=\(sids)&dl=betslip")
        case "fanatics":
            var combined: [[String: String]] = []
            for leg in legs {
                guard let parsed = fanaticsLegs(leg) else { return nil }
                combined.append(contentsOf: parsed)
            }
            guard var components = URLComponents(string: legs[0].link),
                  let payload = try? JSONSerialization.data(withJSONObject: ["legs": combined]),
                  let text = String(data: payload, encoding: .utf8) else { return nil }
            var items = components.queryItems ?? []
            items.removeAll { $0.name == "deep_link_sub1" }
            items.append(URLQueryItem(name: "deep_link_sub1", value: text))
            components.queryItems = items
            return components.url
        default:
            return nil
        }
    }
}
