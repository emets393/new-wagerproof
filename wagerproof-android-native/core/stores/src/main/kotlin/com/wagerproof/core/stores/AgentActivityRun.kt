package com.wagerproof.core.stores

import com.wagerproof.core.services.AgentActivityLedgerRow

/** One generation run in an agent's Activity tab. iOS `AgentActivityRun`. */
data class AgentActivityRun(
    val id: String,
    /** ISO timestamp. A run still waiting to start uses the time it was queued. */
    val startedAt: String,
    val finishedAt: String? = null,
    /**
     * Raw ledger status: queued, leased, processing, succeeded,
     * failed_retryable, failed_terminal or canceled.
     */
    val status: String,
    /** "manual" or "auto". */
    val generationType: String,
    val targetDate: String? = null,
    val startedOnAppOpen: Boolean = false,
    val isWeekly: Boolean = false,
    /** Null until a run reports a result. */
    val picksGenerated: Int? = null,
    val note: String? = null,
) {
    constructor(row: AgentActivityLedgerRow) : this(
        id = row.id,
        startedAt = row.startedAt ?: row.createdAt,
        finishedAt = row.completedAt,
        status = row.status,
        generationType = row.generationType,
        targetDate = row.targetDate,
        startedOnAppOpen = row.startedOnAppOpen,
        isWeekly = row.runScope == "weekly",
        picksGenerated = row.picksGenerated,
        // The ledger stores no written note, only these two outcome flags. Its
        // error text is internal, so failed runs carry no note.
        note = when {
            row.status != "succeeded" -> null
            row.noGames == true -> "No games to analyze."
            row.weakSlate == true -> "The slate was too weak to pick from."
            else -> null
        },
    )
}
