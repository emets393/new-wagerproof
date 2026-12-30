import Foundation
import Observation
import WagerproofModels
import WagerproofServices

@Observable
@MainActor
public final class NbaPropBoardStore {
    public private(set) var rows: [NbaSlateProp] = []
    public private(set) var defs: [String: NbaPropDef] = [:]
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    /// Bumps on each successful load. Home rebuilds its feed from it.
    public private(set) var revision = 0
    private var loadedAt: Date?
    @ObservationIgnored private let refreshTasks = InFlightTaskRegistry<GamesStore.Sport>()
    private let loadBoard: @MainActor () async throws -> NbaPropBoardPayload

    public convenience init() {
        self.init { try await NBAPropsService.shared.loadBoard() }
    }

    init(loadBoard: @escaping @MainActor () async throws -> NbaPropBoardPayload) {
        self.loadBoard = loadBoard
    }

    /// Same 5-minute life as the other prop slates.
    public func refreshIfNeeded() async {
        if let loadedAt, Date().timeIntervalSince(loadedAt) < 300 { return }
        await refresh()
    }

    public func refresh() async {
        // The view's filter task may restart while the slate is still loading.
        await refreshTasks.run(key: .nba) { [weak self] in await self?.load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            let payload = try await loadBoard()
            rows = payload.rows
            defs = payload.defs
            loadedAt = Date()
            revision += 1
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
