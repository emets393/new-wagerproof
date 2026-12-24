import Foundation
import WagerproofServices

/// One generation run in an agent's Activity tab.
public struct AgentActivityRun: Identifiable, Sendable, Hashable {
    public let id: String
    /// ISO timestamp. A run still waiting to start uses the time it was queued.
    public let startedAt: String
    public let finishedAt: String?
    /// Raw ledger status: queued, leased, processing, succeeded,
    /// failed_retryable, failed_terminal or canceled.
    public let status: String
    /// "manual" or "auto".
    public let generationType: String
    public private(set) var targetDate: String? = nil
    public private(set) var startedOnAppOpen = false
    public let isWeekly: Bool
    /// Nil until a run reports a result.
    public let picksGenerated: Int?
    public let note: String?

    public init(
        id: String,
        startedAt: String,
        finishedAt: String? = nil,
        status: String,
        generationType: String,
        isWeekly: Bool = false,
        picksGenerated: Int? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.status = status
        self.generationType = generationType
        self.isWeekly = isWeekly
        self.picksGenerated = picksGenerated
        self.note = note
    }

    init(row: AgentActivityLedgerRow) {
        self.init(
            id: row.id,
            startedAt: row.startedAt ?? row.createdAt,
            finishedAt: row.completedAt,
            status: row.status,
            generationType: row.generationType,
            isWeekly: row.runScope == "weekly",
            picksGenerated: row.picksGenerated,
            note: Self.note(for: row)
        )
        targetDate = row.targetDate
        startedOnAppOpen = row.startedOnAppOpen
    }

    /// The ledger stores no written note, only these two outcome flags. Its
    /// error text is internal, so failed runs carry no note.
    private static func note(for row: AgentActivityLedgerRow) -> String? {
        guard row.status == "succeeded" else { return nil }
        if row.noGames == true { return "No games to analyze." }
        if row.weakSlate == true { return "The slate was too weak to pick from." }
        return nil
    }
}
