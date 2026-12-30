import Supabase

extension BetslipLinksService {
    public static func fetch(sport: String, gameId: String) async throws -> [BetslipLinkRow] {
        let cfb = CFBSupabase.shared.client
        let rows: [BetslipLinkRow] = try await cfb
            .from("betslip_links_live")
            .select("bookmaker_key, bookmaker_title, market, selection, player, point, price, link, sid, event_link")
            .eq("sport", value: sport)
            .ilike("game_id", pattern: gameId)
            .execute()
            .value
        return rows.filter { launchBooks.contains($0.bookmakerKey) && !$0.link.contains("{") }
    }
}
