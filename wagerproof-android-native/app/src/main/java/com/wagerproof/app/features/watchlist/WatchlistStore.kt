package com.wagerproof.app.features.watchlist

import com.wagerproof.core.services.AnalyticsService

import android.content.Context
import androidx.core.content.edit
import androidx.compose.runtime.*
import com.wagerproof.app.AppGraph
import com.wagerproof.core.stores.homefeed.SavedPick
import com.wagerproof.core.stores.homefeed.WatchlistEstimate
import com.wagerproof.core.stores.homefeed.choose
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.time.Instant

enum class SaveResult(val message: String) {
    SAVED("Saved to Watchlist"),
    ALREADY_SAVED("Already on your Watchlist"),
    STARTED("This game has started"),
    UNAVAILABLE("This bet can’t be saved right now"),
}

/** Each authenticated account has a separate file. Switching accounts also discards transient UI. */
class WatchlistStore(context: Context, owner: String) {
    private val prefs = context.getSharedPreferences("watchlist.v1.$owner", Context.MODE_PRIVATE)
    private val codec = Json { ignoreUnknownKeys = true }
    var saved by mutableStateOf(runCatching {
        codec.decodeFromString<List<SavedPick>>(prefs.getString("picks", null) ?: "[]")
    }.getOrDefault(emptyList()))
        private set
    var presented by mutableStateOf(false)
    var undo by mutableStateOf<List<SavedPick>?>(null)
        private set
    var wager by mutableIntStateOf(prefs.getInt("wager", 10).takeIf { it in WatchlistEstimate.stops } ?: 10)
        private set

    fun stake(amount: Int) {
        wager = amount
        prefs.edit { putInt("wager", amount) }
    }

    private fun write(next: List<SavedPick>) {
        if (next == saved) return
        saved = next
        prefs.edit { putString("picks", codec.encodeToString(next)) }
    }

    fun contains(legs: List<SavedPick>) = legs.isNotEmpty() && legs.all { leg -> saved.any { it.id == leg.id } }

    fun saveAll(legs: List<SavedPick>, now: Instant = Instant.now()): SaveResult {
        if (legs.isEmpty() || legs.distinctBy { it.id }.size != legs.size) return SaveResult.UNAVAILABLE
        if (legs.any { !it.upcoming(now) }) return SaveResult.STARTED
        if (contains(legs)) return SaveResult.ALREADY_SAVED
        undo = null
        val additions = legs.filterNot { contains(listOf(it)) }
        write(saved + additions)
        record("Watchlist Added", additions, "detail")
        return SaveResult.SAVED
    }

    fun toggle(legs: List<SavedPick>, source: String = "feed") {
        val eligible = legs.filter { it.upcoming(Instant.now()) }
        if (eligible.isEmpty()) return
        undo = null
        if (contains(eligible)) remove(eligible, allowUndo = false, source = source)
        else {
            val additions = eligible.distinctBy { it.id }.filterNot { item -> saved.any { it.id == item.id } }
            write(saved + additions)
            record("Watchlist Added", additions, source)
        }
    }

    /** Never removes, so a second double tap or button press cannot lose a pick. */
    fun save(pick: SavedPick?): SaveResult = when {
        pick == null -> SaveResult.UNAVAILABLE
        contains(listOf(pick)) -> SaveResult.ALREADY_SAVED
        !pick.upcoming(Instant.now()) -> SaveResult.STARTED
        else -> {
            undo = null
            write(saved + pick)
            record("Watchlist Added", listOf(pick), "detail")
            SaveResult.SAVED
        }
    }

    fun remove(legs: List<SavedPick>, allowUndo: Boolean = true, source: String = "watchlist") {
        val ids = legs.mapTo(hashSetOf()) { it.id }
        undo = saved.takeIf { allowUndo }
        val removed = saved.filter { it.id in ids }
        write(saved.filterNot { it.id in ids })
        record("Watchlist Removed", removed, source)
        if (removed.isNotEmpty() && saved.isEmpty()) AnalyticsService.track("Watchlist Emptied")
    }

    fun finishRemoval(restore: Boolean) {
        if (restore) undo?.let {
            write(it)
            AnalyticsService.track("Watchlist Removal Undone")
        }
        undo = null
    }

    fun choose(pick: SavedPick, include: Boolean) {
        undo = null
        write(saved.choose(pick, include))
        AnalyticsService.track("Watchlist Selection Changed", mapOf(
            "selection_id" to AnalyticsService.selectionKey(pick.id), "included" to include,
        ))
    }

    private fun record(name: String, changed: List<SavedPick>, source: String) {
        changed.forEach { pick ->
            AnalyticsService.track(name, mapOf(
                "selection_id" to AnalyticsService.selectionKey(pick.id), "market" to pick.market,
                "source" to source, "sport" to pick.sport, "list_size" to saved.size,
            ))
        }
    }

    /** The start belongs to the game. Only an exact selection, including its line, can change a price. */
    fun sync(graph: AppGraph) {
        if (saved.isEmpty()) return
        val feed = graph.homeFeed
        val games = saved.mapTo(hashSetOf()) { it.game }
        val rows = (feed.picks.asSequence() + feed.visible + feed.otherProps)
            .filter { it.gameKey in games }
            .map { SavedPick.from(it, graph.games.lastFetched[it.sport]) }.distinctBy { it.id }.toList()
        val starts = rows.filter { it.start != null }.associate { it.game to it.start }
        val live = rows.associateBy { it.id }
        val now = Instant.now()
        write(saved.map { old ->
            val quote = live[old.id]
            // Saves from before badges pick up their teams here.
            val p = old.copy(start = starts[old.game] ?: old.start, away = old.away ?: quote?.away, home = old.home ?: quote?.home)
            if (p.upcoming(now) && quote?.price != null) p.copy(price = quote.price, quotedAt = quote.quotedAt) else p
        })
    }
}
