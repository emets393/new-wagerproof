package com.wagerproof.core.stores

import com.wagerproof.core.models.GameAgentConsensus
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * One sport's consensus as last seen live. Ages are kept PER DATE because dates
 * are fetched independently; a date present with no rows means "no agent picks
 * that day", which is an answer worth restoring, not a gap.
 */
@Serializable
internal data class AgentConsensusSnapshot(
    val savedByDate: Map<String, Long>,
    val rows: List<GameAgentConsensus>,
)

internal class AgentConsensusSnapshotCache(private val directory: () -> File) {
    private fun file(sport: GamesStore.Sport) = File(directory(), "agent-consensus-v1-${sport.name}.json")

    /** Only the dates still inside [MAX_AGE_MS]; null when nothing usable remains. */
    suspend fun read(sport: GamesStore.Sport, now: Long): AgentConsensusSnapshot? =
        withContext(Dispatchers.IO) {
            runCatching {
                val saved = Json.decodeFromString(AgentConsensusSnapshot.serializer(), file(sport).readText())
                val dates = saved.savedByDate.filterValues { now - it in 0L until MAX_AGE_MS }
                AgentConsensusSnapshot(dates, saved.rows.filter { it.gameDate in dates })
                    .takeIf { dates.isNotEmpty() }
            }.getOrNull()
        }

    suspend fun write(sport: GamesStore.Sport, value: AgentConsensusSnapshot) = withContext(Dispatchers.IO) {
        // Best effort: a full cache directory must not turn a good refresh into a failure.
        runCatching {
            val target = file(sport)
            val temp = File.createTempFile("agent-consensus-", ".tmp", target.parentFile)
            try {
                temp.writeText(Json.encodeToString(AgentConsensusSnapshot.serializer(), value))
                Files.move(
                    temp.toPath(), target.toPath(),
                    StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING,
                )
            } finally {
                temp.delete()
            }
        }
        Unit
    }

    companion object {
        const val MAX_AGE_MS = 15 * 60_000L
    }
}
