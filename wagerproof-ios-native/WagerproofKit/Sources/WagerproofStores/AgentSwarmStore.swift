import Foundation
import Observation
import WagerproofModels
import WagerproofServices

/// The Agent Swarm research shown on one agent's page.
@Observable
@MainActor
public final class AgentSwarmStore {
    public private(set) var report: AgentSwarmReport?
    public private(set) var isLoading = false

    @ObservationIgnored private var request = 0
    @ObservationIgnored private var sports: [AgentSport] = []
    @ObservationIgnored private let fetch: @Sendable (_ sport: AgentSport, _ refresh: Bool) async -> AgentSwarmSportReport
    #if DEBUG
    @ObservationIgnored private var isPreview = false

    /// Deterministic data for fixtures. Later loads are ignored.
    public func debugSet(_ report: AgentSwarmReport) {
        isPreview = true
        self.report = report
    }
    #endif

    public init(
        fetch: @escaping @Sendable (_ sport: AgentSport, _ refresh: Bool) async -> AgentSwarmSportReport = {
            await AgentSwarmService.shared.report(for: $0, refresh: $1)
        }
    ) {
        self.fetch = fetch
    }

    /// Loads only the sports this agent covers, all at once.
    public func load(sports requested: [AgentSport], refresh: Bool = false) async {
        #if DEBUG
        if isPreview { return }
        #endif
        let sports = AgentSport.allCases.filter(requested.contains)
        request += 1
        let current = request
        if sports != self.sports {
            // Never show one set of sports under another.
            report = nil
            self.sports = sports
        }
        isLoading = true
        let fetch = fetch
        let reports = await withTaskGroup(of: AgentSwarmSportReport.self) { group in
            for sport in sports { group.addTask { await fetch(sport, refresh) } }
            return await group.reduce(into: [AgentSport: AgentSwarmSportReport]()) { $0[$1.sport] = $1 }
        }
        guard current == request else { return }
        isLoading = false
        guard !Task.isCancelled else { return }
        let next = AgentSwarmReport(sports: sports.compactMap { reports[$0] })
        // A failed refresh keeps the research already on screen, which still
        // carries its own time.
        if next.isUnavailable, let report, !report.isUnavailable { return }
        report = next
    }
}
