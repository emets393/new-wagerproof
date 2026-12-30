import Foundation
import Observation
import WagerproofModels
import WagerproofServices

/// Agent consensus for every game in the current games feed, keyed by game id.
/// Mirrors web's `useAgentConsensus` hook. See `.claude/docs/18_agent_consensus.md`.
///
/// Deliberately NOT fetched inside the per-sport card adapters: the flag
/// threshold scales with the WHOLE slate's volume, so it can only be computed
/// once the full set of games for a date is known. One RPC serves the entire
/// feed; the cards are pure lookups.
@Observable
@MainActor
public final class AgentConsensusStore {
    /// sport → (game_id → consensus). A sport with an empty map is a valid,
    /// expected state (no agents have bet that slate yet), not an error.
    public private(set) var bySport: [GamesStore.Sport: [String: GameAgentConsensus]] = [:] {
        didSet { revision += 1 }
    }
    /// Bumps with `bySport`, so a list cache can compare one number.
    public private(set) var revision = 0

    /// Shorter than the feed's 5-minute TTL: counts move through the day as
    /// agents generate (~1 new pick/minute on a busy MLB slate) while the slate
    /// itself does not.
    private let ttl: TimeInterval = 90

    // Dates are independent. Loading one from detail must not discard the
    // other days of a cached slate, even after a failed live revalidation.
    private var saved: [GamesStore.Sport: [String: Date]] = [:]
    private var validated: [GamesStore.Sport: Set<String>] = [:]
    private var failed: [GamesStore.Sport: Set<String>] = [:]
    private var inFlight: [GamesStore.Sport: [String: Task<Void, Never>]] = [:]
    private var attemptedRestore: Set<GamesStore.Sport> = []

    public enum Phase: Equatable, Sendable {
        case idle, loading, refreshing, loaded, failed
    }

    public func phase(for sport: GamesStore.Sport, date: String) -> Phase {
        guard Self.validDate(date) else { return .failed }
        let known = saved[sport]?[date] != nil
        if inFlight[sport]?[date] != nil { return known ? .refreshing : .loading }
        if failed[sport]?.contains(date) == true { return .failed }
        return known ? .loaded : .idle
    }

    // Returning to Games shouldn't restart a full TTL when the last response
    // is already 80 seconds old. Failed dates retry on the normal cadence.
    public func refreshDelay(sport: GamesStore.Sport, dates: [String]) -> TimeInterval {
        let now = Date()
        return dates.compactMap { date -> TimeInterval? in
            guard validated[sport]?.contains(date) == true, let stamp = saved[sport]?[date] else { return nil }
            return max(1, min(ttl, ttl - now.timeIntervalSince(stamp)))
        }.min() ?? ttl
    }

    private static func validDate(_ date: String) -> Bool {
        date.count == 10 && (try? Date.ISO8601FormatStyle().year().month().day().parse(date)) != nil
    }

    private let cache: ConsensusSnapshotCache
    typealias Fetch = @Sendable (String, [String]) async -> [String: GameAgentConsensus]?
    private let fetch: Fetch

    public convenience init() {
        self.init(cache: ConsensusSnapshotCache()) { sport, dates in
            await AgentConsensusService.fetch(sport: sport, dates: dates)
        }
    }

    init(cache: ConsensusSnapshotCache, fetch: @escaping Fetch) {
        self.cache = cache
        self.fetch = fetch
    }

    /// Left-join lookup for a single card. `nil` is the normal case for a game
    /// no public agent has bet.
    public func consensus(for sport: GamesStore.Sport, gameId: String) -> GameAgentConsensus? {
        bySport[sport]?[gameId]
    }

    /// Load consensus for `sport` across every distinct date in its feed.
    /// `dates` are `yyyy-MM-dd` ET keys — the same keys the feed groups its
    /// date sections by.
    public func load(sport: GamesStore.Sport, dates: [String], force: Bool = false) async {
        let wanted = Set(dates.filter { Self.validDate($0) })
        guard !wanted.isEmpty else { return }
        if force {
            for task in Set(wanted.compactMap({ inFlight[sport]?[$0] })) { await task.value }
        }
        let open = Set(wanted.compactMap { inFlight[sport]?[$0] })
        let missing = wanted.filter { date in
            guard inFlight[sport]?[date] == nil else { return false }
            guard !force, validated[sport]?.contains(date) == true,
                  let stamp = saved[sport]?[date] else { return true }
            return !(0..<ttl).contains(Date().timeIntervalSince(stamp))
        }
        if !missing.isEmpty {
            let task = Task { @MainActor in await self.performLoad(sport, dates: missing) }
            for date in missing { inFlight[sport, default: [:]][date] = task }
            await task.value
        }
        for task in open { await task.value }
    }

    private func performLoad(_ sport: GamesStore.Sport, dates: Set<String>) async {
        defer { for date in dates { inFlight[sport]?[date] = nil } }
        if attemptedRestore.insert(sport).inserted, let snapshot = await cache.read(sport) {
            let restored = snapshot.saved.filter { saved[sport]?[$0.key] == nil }
            saved[sport, default: [:]].merge(restored, uniquingKeysWith: { live, _ in live })
            let rows = snapshot.rows.filter { restored[$0.value.gameDate] != nil }
            bySport[sport, default: [:]].merge(rows, uniquingKeysWith: { live, _ in live })
        }
        guard let rows = await fetch(sport.rawValue, dates.sorted()) else {
            failed[sport, default: []].formUnion(dates)
            validated[sport]?.subtract(dates)
            return
        }
        let now = Date()
        var merged = bySport[sport, default: [:]].filter { !dates.contains($0.value.gameDate) }
        merged.merge(rows, uniquingKeysWith: { _, new in new })
        bySport[sport] = merged
        for date in dates { saved[sport, default: [:]][date] = now }
        validated[sport, default: []].formUnion(dates)
        failed[sport]?.subtract(dates)
        let recent = saved[sport, default: [:]].filter { (0..<900).contains(now.timeIntervalSince($0.value)) }
        let snapshot = ConsensusSnapshotCache.Snapshot(
            saved: recent, rows: merged.filter { recent[$0.value.gameDate] != nil })
        await cache.write(snapshot, for: sport)
    }

    /// Cover a single game's date for surfaces that arrive without a feed —
    /// game detail reached from Search/WagerBot, or the Outliers matchup grid.
    ///
    /// Widens the existing coverage instead of replacing it: `load` is
    /// authoritative for a whole slate, and a detail page must never shrink the
    /// feed's map down to one day. Still one RPC per slate, never per card.
    public func ensureLoaded(sport: GamesStore.Sport, date: String) async {
        await ensureLoaded(sport: sport, dates: [date])
    }

    /// Multi-date variant — the Outliers grid knows every date on its board up
    /// front, so it can widen once rather than once per tile.
    public func ensureLoaded(sport: GamesStore.Sport, dates: [String]) async {
        await load(sport: sport, dates: dates)
    }

    /// Preview / screenshot-harness seeding. Also marks dates fresh so a seeded
    /// store's `.task` doesn't immediately fire a real RPC over the fixtures.
    /// Returns `self` so it can be chained inside a `@ViewBuilder` preview —
    /// Swift 6 rejects bare `Void` expressions there.
    @discardableResult
    public func debugSet(sport: GamesStore.Sport, rows: [String: GameAgentConsensus]) -> AgentConsensusStore {
        bySport[sport] = rows
        let dates = Set(rows.values.map(\.gameDate))
        validated[sport] = dates
        saved[sport] = Dictionary(uniqueKeysWithValues: dates.map { ($0, Date()) })
        return self
    }
}
