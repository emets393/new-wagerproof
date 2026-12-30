package com.wagerproof.core.stores

import com.wagerproof.core.models.*
import kotlin.io.path.createTempDirectory
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json

class GamesSnapshotTest {
    @Test fun roundTripAndExpiry() = runBlocking {
        val dir = createTempDirectory().toFile()
        try {
            val cache = GamesSnapshotCache { dir }
            val now = 1_800_000_000_000L
            val feed = GamesStore.SportFeed(
                nfl = listOf(Json.decodeFromString(NFLPrediction.serializer(), """{"id":"1","home_team":"Chicago","home_spread":-2.5}""")),
                mlb = listOf(MLBGame("2", 2, "2026-07-01")),
                cfb = listOf(CFBPrediction("3", "A", "B", gameDate = "date", gameTime = "time", trainingKey = "k", uniqueId = "3", convictionTierRaw = "", mammoth = false, flags = emptyList())),
                nba = listOf(NBAGame("4", 4, "A", "B", "A", "B", gameDate = "date", gameTime = "time", trainingKey = "k", uniqueId = "4")),
                ncaab = listOf(NCAABGame("5", 5, "A", "B", gameDate = "date", gameTime = "time", trainingKey = "k", uniqueId = "5")),
            )
            val value = GamesSnapshot(now, feed, mapOf("1" to SignalBoardRank(5.0, 2)))
            val sport = GamesStore.Sport.nfl
            cache.write(sport, value)
            assertEquals(value, cache.read(sport, now))
            assertNull(cache.read(sport, now - 1))
            assertNull(cache.read(sport, now + 900_000))
            val store = GamesStore()
            store.restore(sport, value)
            assertEquals(feed.nfl, store.games.nfl)
            assertEquals(emptyList(), store.games.mlb)
            assertNull(store.lastFetched[sport])
            assertEquals(value.ranks, store.signalRanks[sport])
            dir.listFiles()!!.single().writeText("bad")
            assertNull(cache.read(sport, now))
        } finally {
            dir.deleteRecursively()
        }
    }
}
