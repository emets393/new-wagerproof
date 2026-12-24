import Foundation
import Supabase

public struct AgentRosterTrend: Equatable, Sendable {
    public struct Day: Equatable, Sendable {
        public let wins: Int
        public let losses: Int

        public init(wins: Int, losses: Int) {
            self.wins = wins
            self.losses = losses
        }
    }

    /// Seven device-local calendar days, oldest first, ending today.
    public let days: [Day]
    public let spriteIndex: Int?

    /// The app and widgets share the same baseline and day boundaries. An
    /// ungraded week has no line. A tied week with grades ends at zero.
    public var cumulativeForm: [Int] {
        guard days.count == 7, days.contains(where: { $0.wins + $0.losses > 0 }) else { return [] }
        return days.reduce(into: [0]) { points, day in
            points.append((points.last ?? 0) + day.wins - day.losses)
        }
    }

    public init(days: [Day], spriteIndex: Int? = nil) {
        self.days = days
        self.spriteIndex = spriteIndex
    }
}

/// Minimal projection for cards whose payload lacks the saved agent identity.
public struct AgentAppearance: Decodable, Sendable {
    public let id: String
    public let spriteIndex: Int?
    public let avatarColor: String?

    enum CodingKeys: String, CodingKey {
        case id
        case spriteIndex = "sprite_index"
        case avatarColor = "avatar_color"
    }
}

extension AgentService {
    public static func fetchAppearances(agentIDs: [String]) async throws -> [AgentAppearance] {
        let ids = Set(agentIDs.filter { UUID(uuidString: $0) != nil })
        guard !ids.isEmpty else { return [] }
        return try await MainSupabase.shared.client
            .from("avatar_profiles")
            .select("id, sprite_index, avatar_color")
            .in("id", values: ids.sorted())
            .execute()
            .value
    }

    /// Read with the current user's RLS permissions. A failed batch is omitted
    /// so an incomplete record never appears as a week of zeroes.
    public static func fetchRosterTrends(agentIDs: [String], includeProfiles: Bool = true) async throws -> [String: AgentRosterTrend] {
        let ids = Array(Set(agentIDs.filter { UUID(uuidString: $0) != nil })).sorted()
        guard !ids.isEmpty else { return [:] }
        let window = RosterTrendWindow()
        guard window.dates.count == 7 else { return [:] }
        let main = MainSupabase.shared.client
        var trends: [String: AgentRosterTrend] = [:]
        var lastError: Error?
        let batchSize = 30
        for start in stride(from: 0, to: ids.count, by: batchSize) {
            try Task.checkCancellation()
            let batch = Array(ids[start...].prefix(batchSize))
            do {
                async let singles = window.grades(client: main, ids: batch, table: "avatar_picks", dateColumn: "game_date")
                // Each ticket contributes one grade. Do not join its legs.
                async let tickets = window.grades(client: main, ids: batch, table: "avatar_parlays", dateColumn: "target_date")
                // Leaderboard rows can lack a saved character even for agents
                // with no recent grades. This projection is optional.
                async let profiles = try? await fetchAppearances(agentIDs: includeProfiles ? batch : [])
                let result = try await window.summarize(
                    ids: batch, singles: singles, tickets: tickets, profiles: profiles ?? []
                )
                trends.merge(result) { _, new in new }
            } catch {
                try Task.checkCancellation()
                lastError = error
            }
        }
        try Task.checkCancellation()
        if trends.isEmpty, let lastError { throw lastError }
        return trends
    }
}

struct RosterTrendWindow {
    struct Grade: Decodable, Sendable {
        let id: String
        let avatarID: String
        let day: String
        let result: String

        enum CodingKeys: String, CodingKey {
            case id, day, result
            case avatarID = "avatar_id"
        }
    }

    let dates: [String]

    init(now: Date = Date(), timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        dates = (-6...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: now).map(formatter.string(from:))
        }
    }

    func grades(client: SupabaseClient, ids: [String], table: String, dateColumn: String) async throws -> [Grade] {
        let pageSize = 500
        var rows: [Grade] = []
        while true {
            try Task.checkCancellation()
            let query = client.from(table)
                .select("id, avatar_id, day:\(dateColumn), result")
                .in("avatar_id", values: ids)
                .in("result", values: ["won", "lost"])
                .gte(dateColumn, value: dates[0])
                .lte(dateColumn, value: dates[6])
            // A unique cursor keeps page boundaries stable as rows settle.
            if let last = rows.last { _ = query.gt("id", value: last.id) }
            let page: [Grade] = try await query
                .order("id", ascending: true)
                .limit(pageSize)
                .execute()
                .value
            rows.append(contentsOf: page)
            if page.count < pageSize { return rows }
        }
    }

    func summarize(ids: [String], singles: [Grade], tickets: [Grade], profiles: [AgentAppearance]) -> [String: AgentRosterTrend] {
        var daysByID: [String: [AgentRosterTrend.Day]] = [:]
        let empty = Array(repeating: AgentRosterTrend.Day(wins: 0, losses: 0), count: 7)
        for grade in singles + tickets {
            guard let day = dates.firstIndex(of: grade.day),
                  grade.result == "won" || grade.result == "lost" else { continue }
            let key = grade.avatarID.lowercased()
            let current = daysByID[key, default: empty][day]
            daysByID[key, default: empty][day] = .init(
                wins: current.wins + (grade.result == "won" ? 1 : 0),
                losses: current.losses + (grade.result == "lost" ? 1 : 0)
            )
        }
        var trends: [String: AgentRosterTrend] = [:]
        for id in ids {
            let key = id.lowercased()
            let sprite = profiles.first { $0.id.lowercased() == key }?.spriteIndex
            trends[id] = AgentRosterTrend(days: daysByID[key] ?? empty, spriteIndex: sprite)
        }
        return trends
    }
}
