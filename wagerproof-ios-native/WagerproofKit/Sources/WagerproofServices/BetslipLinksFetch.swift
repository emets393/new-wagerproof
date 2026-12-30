import Foundation
import Supabase

extension BetslipLinksService {
    public static func fetch(sport: String, gameId: String) async throws -> [BetslipLinkRow] {
        let cfb = CFBSupabase.shared.client
        let rows: [BetslipLinkRow] = try await cfb
            .from("betslip_links_live")
            .select("bookmaker_key, bookmaker_title, market, selection, player, point, price, link, sid, event_link, updated_at")
            .eq("sport", value: sport)
            .ilike("game_id", pattern: gameId.replacingOccurrences(of: "_", with: "\\_"))
            .execute()
            .value
        return rows.filter { launchBooks.contains($0.bookmakerKey) && !$0.link.contains("{") }
    }

    public static func refresh(sport: String, gameId: String, markets: [String]) async throws -> [BetslipLinkRow]? {
        struct Request: Encodable { let sport: String; let game: String; let markets: [String] }
        struct Reply: Decodable { let status: String }
        let main = MainSupabase.shared.client
        let session = try await main.auth.session
        guard !session.user.isAnonymous else { return nil }
        let options = FunctionInvokeOptions(method: .post, headers: ["Authorization": "Bearer \(session.accessToken)"],
                                            body: Request(sport: sport, game: gameId, markets: markets))
        let reply: Reply = try await main.functions.invoke("watchlist-refresh", options: options)
        guard reply.status == "refreshed" || reply.status == "cached" else { return nil }
        return try await fetch(sport: sport, gameId: gameId)
    }
}
