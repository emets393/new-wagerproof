import Foundation
import Supabase
import WagerproofModels

/// Read the same final scores as the agent grader. No live scores or closing-line grades.
public enum WatchlistResultsService {
    private struct Score: Decodable {
        let game_id: String
        let home_score, away_score, h1_home_score, h1_away_score: Int?
    }

    private struct Baseball: Decodable {
        let game_pk: Int
        let runs_scored, runs_allowed, f5_runs_scored, f5_runs_allowed: Int?
    }

    public static func finals(sport: String, ids: Set<String>, includingStats: Set<String>) async throws -> [String: WatchlistFinal] {
        guard !ids.isEmpty else { return [:] }
        let client = CFBSupabase.shared.client
        let scores: [Score]
        switch sport {
        case "nba", "ncaab", "nfl", "cfb":
            let football = sport == "nfl" || sport == "cfb"
            scores = try await client.from(football ? "football_game_results" : "all_game_results")
                .select("game_id,home_score,away_score,h1_home_score,h1_away_score")
                .eq("league", value: sport.uppercased())
                .in("game_id", values: ids.map { $0.uppercased() })
                .execute().value
        case "mlb":
            let keys = ids.compactMap(Int.init)
            guard !keys.isEmpty else { return [:] }
            let rows: [Baseball] = try await client.from("mlb_training_snapshots")
                .select("game_pk,runs_scored,runs_allowed,f5_runs_scored,f5_runs_allowed")
                .eq("home_away", value: "home").not("result_filled_at", operator: .is, value: "null")
                .in("game_pk", values: keys).execute().value
            scores = rows.map {
                Score(game_id: String($0.game_pk), home_score: $0.runs_scored, away_score: $0.runs_allowed,
                      h1_home_score: $0.f5_runs_scored, h1_away_score: $0.f5_runs_allowed)
            }
        default: return [:]
        }
        var finals: [String: WatchlistFinal] = [:]
        for row in scores {
            guard let home = row.home_score, let away = row.away_score else { continue }
            try Task.checkCancellation()
            let id = row.game_id.lowercased()
            // Stats can arrive after the game result. A missing box must not hide a team grade.
            let stats = includingStats.contains(id) ? (try? await statsForGame(client, sport, row.game_id)) : nil
            finals[id] = WatchlistFinal(home: home, away: away, partialHome: row.h1_home_score,
                                        partialAway: row.h1_away_score, stats: stats ?? [])
        }
        return finals
    }

    private struct Prop: Decodable {
        let player_id: Int?
        let player_name, market: String
        let actual_value: Double?
        let result: String?
    }

    private static func statsForGame(_ client: SupabaseClient, _ sport: String, _ id: String) async throws -> [WatchlistFinal.Stat] {
        if sport == "nfl" { return try await footballStats(client, id) }
        guard sport == "nba" || sport == "mlb", let key = Int(id) else { return [] }
        let nba = sport == "nba"
        let player = nba ? "player_id:athlete_id" : "player_id"
        let rows: [Prop] = try await client.from(nba ? "nba_slate_props" : "mlb_player_prop_grades")
            .select("\(player),player_name,market,actual_value,result")
            .eq(nba ? "game_id" : "game_pk", value: key).execute().value
        return rows.compactMap { row in
            guard let player = row.player_id, row.result != nil else { return nil }
            return .init(playerID: String(player), name: row.player_name, market: row.market,
                         value: row.actual_value, voided: row.result == "void")
        }
    }

    private struct FootballPlayer: Decodable {
        let player_id: String?
        let player_name, market: String
        let season, week: Int
    }

    private struct Log: Decodable {
        let player_id: String
        let pass_yds, pass_tds, rush_yds, rec_yds, receptions: Double?
        let anytime_td: Bool?

        func value(_ market: String) -> Double? {
            switch market {
            case "player_pass_yds": pass_yds
            case "player_pass_tds": pass_tds
            case "player_rush_yds": rush_yds
            case "player_reception_yds": rec_yds
            case "player_receptions": receptions
            case "player_anytime_td": anytime_td.map { $0 ? 1 : 0 }
            default: nil
            }
        }
    }

    private static func footballStats(_ client: SupabaseClient, _ id: String) async throws -> [WatchlistFinal.Stat] {
        let players: [FootballPlayer] = try await client.from("nfl_slate_props")
            .select("season,week,player_id,player_name,market").eq("game_id", value: id).execute().value
        let ids = Set(players.compactMap(\.player_id))
        guard let game = players.first, !ids.isEmpty else { return [] }
        let logs: [Log] = try await client.from("nfl_player_game_logs")
            .select("player_id,pass_yds,pass_tds,rush_yds,rec_yds,receptions,anytime_td")
            .eq("season", value: game.season).eq("week", value: game.week)
            .in("player_id", values: Array(ids)).execute().value
        return players.compactMap { player in
            guard let key = player.player_id, let log = logs.first(where: { $0.player_id == key }),
                  let value = log.value(player.market) else { return nil }
            return .init(playerID: key, name: player.player_name, market: player.market, value: value)
        }
    }
}
