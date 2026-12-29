import Foundation
import Supabase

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

    enum CodingKeys: String, CodingKey {
        case market, selection, player, point, price, link, sid
        case bookmakerKey = "bookmaker_key"
        case bookmakerTitle = "bookmaker_title"
        case eventLink = "event_link"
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

    public static func fetch(sport: String, gameId: String) async throws -> [BetslipLinkRow] {
        let cfb = await CFBSupabase.shared.client
        let rows: [BetslipLinkRow] = try await cfb
            .from("betslip_links_live")
            .select("bookmaker_key, bookmaker_title, market, selection, player, point, price, link, sid, event_link")
            .eq("sport", value: sport)
            .ilike("game_id", pattern: gameId)
            .execute()
            .value
        return rows.filter { launchBooks.contains($0.bookmakerKey) && !$0.link.contains("{") }
    }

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

    public static func url(book: String, legs: [BetslipLinkRow]) -> URL? {
        guard BetslipBook(rawValue: book) != nil, !legs.isEmpty else { return nil }
        guard legs.allSatisfy({ $0.bookmakerKey == book && !$0.sid.isEmpty && !$0.link.contains("{") }) else { return nil }
        if legs.count == 1 { return URL(string: legs[0].link) }

        switch book {
        case "draftkings":
            let outcomes = legs.map { $0.sid.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0.sid }.joined(separator: ",")
            return URL(string: "https://sportsbook.draftkings.com/?outcomes=\(outcomes)")
        case "fanduel":
            let marketIds = legs.compactMap { URLComponents(string: $0.link)?.queryItems?.first(where: { $0.name == "marketId" })?.value }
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
                guard let raw = URLComponents(string: leg.link)?.queryItems?.first(where: { $0.name == "deep_link_sub1" })?.value,
                      let data = raw.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let parsed = json["legs"] as? [[String: String]] else { return nil }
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
