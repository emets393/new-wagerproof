import Foundation
import Supabase
import WagerproofModels

/// Reads the published research boards in the sports database. Reads only: it
/// never starts research and never touches an agent.
public actor AgentSwarmService {
    public static let shared = AgentSwarmService()

    /// The boards refresh a few times a day. Every agent page shares one copy.
    static let maxAge: TimeInterval = 5 * 60
    private static let pageSize = 1000

    private var cache: [AgentSport: (report: AgentSwarmSportReport, at: Date)] = [:]

    public init() {}

    public func report(for sport: AgentSport, refresh: Bool = false, now: Date = Date()) async -> AgentSwarmSportReport {
        if !refresh, let hit = cache[sport], now.timeIntervalSince(hit.at) < Self.maxAge { return hit.report }
        let report: AgentSwarmSportReport
        do {
            switch sport {
            case .nfl, .cfb: report = try await football(sport, now: now)
            case .nba: report = try await nba(now: now)
            case .ncaab: report = try await ncaab(now: now)
            case .mlb: report = try await mlb(now: now)
            }
        } catch {
            // Without the schedule nothing can be scoped, so nothing is counted.
            return .unavailable(sport)
        }
        let failed = report.gameBoard.status == .unavailable || report.propBoard.status == .unavailable
        if !failed { cache[sport] = (report, now) }
        return report
    }

    // MARK: - Sports

    private func football(_ sport: AgentSport, now: Date) async throws -> AgentSwarmSportReport {
        let client = CFBSupabase.shared.client
        let league = sport.rawValue
        let games: [AgentSwarmRow] = try await client.from("\(league)_slate_feed")
            .select("game:game_id,season,week,start:kickoff")
            .gt("kickoff", value: ISO8601DateFormatter().string(from: now))
            .order("kickoff", ascending: true)
            .limit(300)
            .execute().value
        let slate = AgentSwarmSlate.football(games, now: now)
        let weeks = slate.weeks
        async let picks = source {
            try await Self.weekRows(client, table: "\(league)_slate_picks", weeks: weeks,
                                    columns: "game:game_id,market:bet_type,recommendation,has_play,display_only,updated:created_at")
        }
        async let props: AgentSwarmSource = sport == .cfb ? .notCovered : source {
            try await Self.weekRows(client, table: "nfl_slate_props", weeks: weeks,
                                    columns: "game:game_id,player:player_id,market,tier:rank_tier,rank:rank_pos,updated:created_at")
        }
        return .build(sport: sport, slate: slate, picks: await picks, props: await props, now: now)
    }

    private func nba(now: Date) async throws -> AgentSwarmSportReport {
        struct Definition: Decodable { let signal_key: String; let bet_direction: String? }
        let client = CFBSupabase.shared.client
        let day = AgentSwarmFormat.today(now)
        async let picks = source {
            try await client.from("nba_slate_flags").select("game:game_id,market,side,tier,updated:updated_at")
                .eq("game_date", value: day).execute().value
        }
        async let props = source {
            try await Self.pages { from, to in
                try await client.from("nba_slate_props")
                    .select("game:game_id,player:athlete_id,market,market_label,flags,status:report_status,start:commence_time,updated:updated_at")
                    .eq("game_date", value: day).order("id", ascending: true).range(from: from, to: to).execute().value
            }
        }
        async let definitions: [Definition]? = try? client.from("nba_prop_defs")
            .select("signal_key,bet_direction").execute().value
        let games: [AgentSwarmRow] = try await client.from("nba_input_values_view")
            .select("game:game_id,start:tipoff_time_et").eq("game_date", value: day).execute().value
        let sides = Dictionary((await definitions ?? []).compactMap { row in row.bet_direction.map { (row.signal_key, $0) } },
                               uniquingKeysWith: { first, _ in first })
        return .build(sport: .nba, slate: .today(games, now: now), picks: await picks, props: await props,
                      flagSides: sides, now: now)
    }

    private func ncaab(now: Date) async throws -> AgentSwarmSportReport {
        let client = CFBSupabase.shared.client
        let day = AgentSwarmFormat.today(now)
        async let picks = source {
            try await client.from("ncaab_slate_flags").select("game:game_id,market,side,tier,updated:updated_at")
                .eq("game_date", value: day).execute().value
        }
        let games: [AgentSwarmRow] = try await client.from("v_cbb_input_values")
            .select("game:game_id,start:start_utc").eq("game_date_et", value: day).execute().value
        return .build(sport: .ncaab, slate: .today(games, now: now), picks: await picks, props: .notCovered, now: now)
    }

    private func mlb(now: Date) async throws -> AgentSwarmSportReport {
        let client = CFBSupabase.shared.client
        let day = AgentSwarmFormat.today(now)
        async let picks = source { try await Self.mlbSuggestions(client, day: day) }
        async let props = source {
            // The odds table is everything screened; the picks table is the shortlist.
            async let screened = Self.pages { from, to in
                try await client.from("mlb_player_props")
                    .select("game:game_pk,player:player_id,market,updated:updated_at")
                    .eq("official_date", value: day).order("id", ascending: true).range(from: from, to: to).execute().value
            }
            async let flagged: [AgentSwarmRow] = client.from("mlb_player_prop_picks")
                .select("game:game_pk,player:player_id,market,market_label,tier,start:game_time,updated:last_updated_at")
                .eq("report_date", value: day).execute().value
            return try await screened + flagged
        }
        let games: [AgentSwarmRow] = try await client.from("mlb_games_today")
            .select("game:game_pk,start:game_time_et,completed:is_completed,postponed:is_postponed")
            .eq("official_date", value: day).execute().value
        return .build(sport: .mlb, slate: .today(games, now: now), picks: await picks, props: await props, now: now)
    }

    private static func mlbSuggestions(_ client: SupabaseClient, day: String) async throws -> [AgentSwarmRow] {
        // The report stores its picks as JSON with the table's own column names.
        struct Report: Decodable {
            struct Pick: Decodable { let game_pk: Int; let bet_type: String; let perfect_storm_tier: String? }
            let suggested_picks: [Pick]?
            let generated_at: String?
        }
        let reports: [Report] = try await client.from("mlb_regression_report")
            .select("suggested_picks,generated_at").eq("report_date", value: day).limit(1).execute().value
        return reports.flatMap { report in
            (report.suggested_picks ?? []).map {
                AgentSwarmRow(game: String($0.game_pk), market: $0.bet_type, tier: $0.perfect_storm_tier, updated: report.generated_at)
            }
        }
    }

    // MARK: - Requests

    private nonisolated func source(_ load: @Sendable () async throws -> [AgentSwarmRow]) async -> AgentSwarmSource {
        do { return .rows(try await load()) } catch { return .failed }
    }

    private static func weekRows(_ client: SupabaseClient, table: String, weeks: [AgentSwarmSlate.Week],
                                 columns: String) async throws -> [AgentSwarmRow] {
        var rows: [AgentSwarmRow] = []
        for week in weeks {
            rows += try await pages { from, to in
                try await client.from(table).select(columns)
                    .eq("season", value: week.season).eq("week", value: week.week)
                    .order("id", ascending: true).range(from: from, to: to).execute().value
            }
        }
        return rows
    }

    /// A full NFL week sits right at the server's 1,000-row response limit.
    static func pages(_ load: @Sendable (_ from: Int, _ to: Int) async throws -> [AgentSwarmRow]) async throws -> [AgentSwarmRow] {
        var rows: [AgentSwarmRow] = []
        while true {
            let page = try await load(rows.count, rows.count + pageSize - 1)
            rows += page
            if page.count < pageSize { return rows }
        }
    }
}
