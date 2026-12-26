package com.wagerproof.core.stores

import android.util.Log
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.models.GameAgentConsensus
import com.wagerproof.core.services.AgentConsensusService
import java.io.File
import java.time.LocalDate
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Public-agent consensus for the games feed, keyed by sport then `game_id`.
 * See .claude/docs/18_agent_consensus.md.
 *
 * Deliberately NOT folded into [GamesStore] or the per-sport card adapters: the
 * flag threshold scales with a whole day's pick volume, so it can only be
 * computed for complete dates. One RPC serves the feed; cards read it back
 * through [consensus].
 *
 * Coverage is tracked PER DATE. Threshold and slate rank are both computed
 * within a date, so dates can be fetched, aged and merged independently: a
 * detail screen adding a day never shrinks or refetches the feed's days.
 *
 * Failure is non-fatal: it is reported through [loadState], and whatever was
 * already on screen stays there.
 *
 * The store owns a scope so shared fetches outlive the composable effect that
 * asked for them; [close] cancels it. All bookkeeping is confined to that
 * scope's main thread and callers' main-thread effects, so it needs no locking.
 */
@Stable
class AgentConsensusStore internal constructor(
    cacheDirectory: (() -> File)?,
    context: CoroutineContext,
    private val clock: () -> Long,
    private val onError: (String, Exception) -> Unit,
    private val fetch: suspend (String, List<String>) -> Map<String, GameAgentConsensus>,
) {
    constructor(cacheDirectory: (() -> File)? = null) : this(
        cacheDirectory = cacheDirectory,
        context = Dispatchers.Main.immediate,
        clock = System::currentTimeMillis,
        onError = { message, error -> Log.w("AgentConsensusStore", message, error) },
        fetch = AgentConsensusService::fetchGameAgentConsensus,
    )

    /** When a date's rows came off the wire, and whether that was a previous process. */
    private data class Coverage(val at: Long, val restored: Boolean)

    private class Call(val dates: Set<String>, val task: Deferred<Unit>)

    private val scope = CoroutineScope(SupervisorJob() + context)
    private val snapshots = cacheDirectory?.let(::AgentConsensusSnapshotCache)
    private val restoreAttempted = mutableSetOf<GamesStore.Sport>()
    private val writeLock = Mutex()

    /** Per-sport `game_id` → consensus. Missing entry = no agents on that game. */
    var bySport: Map<GamesStore.Sport, Map<String, GameAgentConsensus>> by mutableStateOf(emptyMap()); private set

    // Snapshot state, because the load states below are derived from these rather
    // than stored: a stored status drifts once two date ranges load in parallel.
    private var coverage by mutableStateOf<Map<GamesStore.Sport, Map<String, Coverage>>>(emptyMap())
    private var calls by mutableStateOf<Map<GamesStore.Sport, List<Call>>>(emptyMap())
    private var failedDates by mutableStateOf<Map<GamesStore.Sport, Set<String>>>(emptyMap())

    fun close() = scope.cancel()

    fun consensus(sport: GamesStore.Sport, gameId: String): GameAgentConsensus? =
        bySport[sport]?.get(gameId)

    /**
     * - `Loading`: fetching at least one date we hold nothing for.
     * - `Refreshing`: fetching, but every open date already has an answer.
     * - `Loaded`: answered, INCLUDING "no agents have bet this slate".
     * - `Failed`: the last attempt failed; older rows may still be showing.
     */
    fun loadState(sport: GamesStore.Sport): LoadState = stateOf(sport) { true }

    /** Same states for one `yyyy-MM-dd` date, so tomorrow loading doesn't blank today. */
    fun loadState(sport: GamesStore.Sport, date: String): LoadState = stateOf(sport) { it == date }

    /** First load only: false during a refresh over rows (or an empty answer) we already have. */
    fun isLoading(sport: GamesStore.Sport): Boolean = loadState(sport).isLoading

    fun isLoading(sport: GamesStore.Sport, date: String): Boolean = loadState(sport, date).isLoading

    private inline fun stateOf(sport: GamesStore.Sport, match: (String) -> Boolean): LoadState {
        val held = coverage[sport].orEmpty()
        val open = calls[sport].orEmpty().flatMap { it.dates }.filter { match(it) }
        return when {
            open.any { it !in held } -> LoadState.Loading
            open.isNotEmpty() -> LoadState.Refreshing
            failedDates[sport].orEmpty().any { match(it) } -> LoadState.Failed("Failed to load agent consensus")
            held.keys.any { match(it) } -> LoadState.Loaded
            else -> LoadState.Idle
        }
    }

    /**
     * Fetch consensus for a whole slate. [gameDates] is every distinct date in
     * the current feed (MLB spans today AND tomorrow) — pass them all, one call.
     */
    suspend fun refresh(
        sport: GamesStore.Sport,
        gameDates: List<String>,
        force: Boolean = false,
    ) {
        val dates = validDates(gameDates)
        if (dates.isEmpty()) return
        // The feed owns the slate: a date that rolled off it must not pin the
        // sport on Failed, since nothing will ever retry it.
        failedDates = failedDates + (sport to failedDates[sport].orEmpty().intersect(dates))
        load(sport, dates, force)
    }

    /**
     * Cover a single game's date for surfaces that arrive without a feed — a
     * game detail opened from Search or Outliers, where [refresh] may never have
     * run for that sport. Adds to the existing coverage, never replaces it.
     */
    suspend fun ensureLoaded(sport: GamesStore.Sport, date: String) =
        ensureLoaded(sport, listOf(date))

    /** Multi-date variant: a board that knows every date up front widens once. */
    suspend fun ensureLoaded(sport: GamesStore.Sport, dates: List<String>) =
        load(sport, validDates(dates), force = false)

    // The RPC takes date[], so one unparseable key ("TBD") would fail the whole slate.
    private fun validDates(raw: List<String>): Set<String> =
        raw.filter { runCatching { LocalDate.parse(it) }.isSuccess }.toSortedSet()

    private suspend fun load(sport: GamesStore.Sport, dates: Set<String>, force: Boolean) {
        if (dates.isEmpty()) return

        // Pull-to-refresh must reach the server AFTER the gesture, so an older
        // open call doesn't count. Wait it out first so it can't publish over
        // ours; any call open once we resume started later and does count.
        if (force) overlapping(sport, dates).map { it.task }.joinAll()

        val open = overlapping(sport, dates)
        val underway = open.flatMap { it.dates }.toSet()
        val missing = dates.filterTo(sortedSetOf<String>()) { it !in underway && (force || !isFresh(sport, it)) }

        // Only the uncovered dates go out, so a wider caller neither repeats an
        // open call's dates nor waits for it before starting its own.
        val started = if (missing.isEmpty()) null else start(sport, missing)
        (open.map { it.task } + listOfNotNull(started)).joinAll()
    }

    private fun overlapping(sport: GamesStore.Sport, dates: Set<String>): List<Call> =
        calls[sport].orEmpty().filter { call -> call.dates.any { it in dates } }

    private fun start(sport: GamesStore.Sport, dates: Set<String>): Deferred<Unit> {
        // LAZY: on Main.immediate an eager async can finish before the call is
        // registered, leaving a completed task in `calls` forever. The task
        // releases its own slot; a caller's `finally` would run when the caller
        // is cancelled (every sport tap) while the fetch is still going.
        val task = scope.async(start = CoroutineStart.LAZY) { performFetch(sport, dates) }
        calls = calls + (sport to calls[sport].orEmpty() + Call(dates, task))
        task.invokeOnCompletion {
            calls = calls + (sport to calls[sport].orEmpty().filterNot { it.task === task })
        }
        task.start()
        return task
    }

    // Restored rows are never fresh, whatever their age: they exist to paint
    // immediately, and must always be revalidated live. Nor is a date whose last
    // attempt failed, or a failed pull-to-refresh would stay Failed for the TTL.
    /** Resume the remaining TTL after a tab switch or foreground transition. */
    fun refreshDelayMillis(sport: GamesStore.Sport, dates: List<String>): Long {
        val now = clock()
        return dates.mapNotNull { date ->
            val held = coverage[sport]?.get(date) ?: return@mapNotNull null
            if (held.restored || date in failedDates[sport].orEmpty()) return@mapNotNull null
            (CACHE_TTL - (now - held.at)).coerceIn(1_000L, CACHE_TTL)
        }.minOrNull() ?: CACHE_TTL
    }

    private fun isFresh(sport: GamesStore.Sport, date: String): Boolean {
        if (date in failedDates[sport].orEmpty()) return false
        val held = coverage[sport]?.get(date) ?: return false
        return !held.restored && clock() - held.at in 0L until CACHE_TTL
    }

    private suspend fun performFetch(sport: GamesStore.Sport, dates: Set<String>) {
        try {
            if (restoreAttempted.add(sport)) snapshots?.read(sport, clock())?.let { restore(sport, it) }
            publish(sport, dates, fetch(sport.id, dates.toList()))
        } catch (e: Exception) {
            // Rethrows only if WE were cancelled. A network timeout is also a
            // CancellationException and has to land in Failed, not vanish.
            currentCoroutineContext().ensureActive()
            // Coverage stays untouched so the next caller retries at once.
            failedDates = failedDates + (sport to failedDates[sport].orEmpty() + dates)
            onError("agent consensus fetch failed for ${sport.id}", e)
        }
    }

    /** Fills gaps only: a parallel call may already have published live dates. */
    private fun restore(sport: GamesStore.Sport, saved: AgentConsensusSnapshot) {
        val held = coverage[sport].orEmpty()
        val dates = saved.savedByDate.filterKeys { it !in held }
        val rows = saved.rows.filter { it.gameDate in dates }.associateBy { it.gameId }
        bySport = bySport + (sport to rows + bySport[sport].orEmpty())
        coverage = coverage + (sport to held + dates.mapValues { Coverage(it.value, restored = true) })
    }

    private fun publish(sport: GamesStore.Sport, dates: Set<String>, rows: Map<String, GameAgentConsensus>) {
        // Drop the fetched dates' old rows first: a game can lose its last pick,
        // and then the response simply omits it.
        val others = bySport[sport].orEmpty().filterValues { it.gameDate !in dates }
        val stamp = Coverage(clock(), restored = false)
        bySport = bySport + (sport to others + rows)
        coverage = coverage + (sport to coverage[sport].orEmpty() + dates.associateWith { stamp })
        failedDates = failedDates + (sport to failedDates[sport].orEmpty() - dates)

        // Outside the fetch task so disk speed never holds up a waiting caller.
        // Reading state under the lock makes the last write the newest one.
        val cache = snapshots ?: return
        scope.launch { writeLock.withLock { cache.write(sport, snapshot(sport)) } }
    }

    private fun snapshot(sport: GamesStore.Sport): AgentConsensusSnapshot {
        // Original stamps, so restored rows can't have their age reset by a rewrite.
        val saved = coverage[sport].orEmpty().mapValues { it.value.at }
            .filterValues { clock() - it in 0L until AgentConsensusSnapshotCache.MAX_AGE_MS }
        return AgentConsensusSnapshot(saved, bySport[sport].orEmpty().values.filter { it.gameDate in saved })
    }

    private companion object {
        // Shorter than GamesStore's 5-minute slate TTL: counts move through the
        // day as agents generate (~1 new pick/minute on a busy MLB slate) while
        // the slate itself does not.
        private const val CACHE_TTL = 90_000L
    }
}
