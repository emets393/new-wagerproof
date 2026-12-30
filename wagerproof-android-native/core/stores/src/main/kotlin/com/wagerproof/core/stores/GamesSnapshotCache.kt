package com.wagerproof.core.stores

import com.wagerproof.core.models.NBAFirstHalfMarket
import com.wagerproof.core.models.NBASlateSignal
import com.wagerproof.core.models.SignalBoardRank
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
internal data class GamesSnapshot(
    val saved: Long,
    val feed: GamesStore.SportFeed,
    val ranks: Map<String, SignalBoardRank> = emptyMap(),
    val counts: Map<Int, Int> = emptyMap(),
    val signals: Map<Int, List<NBASlateSignal>> = emptyMap(),
    val signalsByTeam: Map<String, List<NBASlateSignal>> = emptyMap(),
    val halves: Map<Int, List<NBAFirstHalfMarket>> = emptyMap(),
    val halvesByTeam: Map<String, List<NBAFirstHalfMarket>> = emptyMap(),
)

internal class GamesSnapshotCache(private val directory: () -> File) {
    private fun file(sport: GamesStore.Sport) = File(directory(), "games-v1-${sport.name}.json")

    suspend fun read(sport: GamesStore.Sport, now: Long = System.currentTimeMillis()): GamesSnapshot? =
        withContext(Dispatchers.IO) {
            runCatching {
                Json.decodeFromString(GamesSnapshot.serializer(), file(sport).readText())
                    .takeIf { now - it.saved in 0L until 900_000L }
            }.getOrNull()
        }

    suspend fun write(sport: GamesStore.Sport, value: GamesSnapshot) = withContext(Dispatchers.IO) {
        // A full cache directory must never turn a successful refresh into an error.
        runCatching {
            val target = file(sport)
            val temp = File.createTempFile("games-", ".tmp", target.parentFile)
            try {
                temp.writeText(Json.encodeToString(GamesSnapshot.serializer(), value))
                Files.move(temp.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
            } finally {
                temp.delete()
            }
        }
        Unit
    }
}
