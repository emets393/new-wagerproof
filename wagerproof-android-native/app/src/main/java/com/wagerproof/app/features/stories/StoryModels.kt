package com.wagerproof.app.features.stories

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.services.SupabaseClients
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.HomeFeedBuilder
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.HomePick
import com.wagerproof.core.stores.homefeed.SavedPick
import com.wagerproof.core.stores.homefeed.SavedTeam
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.rpc
import kotlinx.coroutines.launch
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.time.Instant
import java.time.ZoneId
import java.time.format.TextStyle
import java.util.Locale
import kotlin.math.roundToInt

// Edge Stories on Android: the same contract as iOS `StoryPage.swift`.
// See .claude/docs/36_edge_stories.md.

/** The bet a story carries, in the one shape every trigger produces (`facts.pick`). */
@Serializable
data class StoryPick(
    val sport: String? = null,
    @SerialName("game_id") val gameId: String? = null,
    @SerialName("starts_at") val startsAt: String? = null,
    val matchup: String? = null,
    val away: Team? = null,
    val home: Team? = null,
    /** `spread`, `moneyline`, `total`, `prop`, or null when there is no bet. */
    val market: String? = null,
    val side: String? = null,
    /** From the picked side's point of view: +12.5 for an away dog. */
    val line: Double? = null,
    val price: Double? = null,
    val period: String? = null,
    val player: String? = null,
    @SerialName("prop_market") val propMarket: String? = null,
    val title: String? = null,
) {
    @Serializable
    data class Team(val name: String? = null, val abbr: String? = null)

    /**
     * The Watchlist item for this pick, or null when it names no bet the
     * Watchlist can hold (a typed pick on a story the owner wrote himself
     * names no game). Built through the same helpers as every other save, so
     * the same bet saved from a game page is the same item.
     */
    fun savedPick(): SavedPick? {
        val sport = GamesStore.Sport.entries.firstOrNull { it.name == this.sport?.lowercase() } ?: return null
        val game = gameId ?: return null
        val date = startsAt.orEmpty().take(10)
        val odds = price?.roundToInt()
        if (market == "prop") {
            // An anytime touchdown has no over or under; the Watchlist files it as a Yes.
            val direction = if (side == "under") HomePick.Side.UNDER else HomePick.Side.OVER
            val key = propMarket ?: return null
            val label = key.removePrefix("player_").split("_").joinToString(" ") { w -> w.replaceFirstChar { it.uppercase() } }
            return SavedPick.playerProp(sport, game, matchup.orEmpty(), date, startsAt, player ?: return null, key, label, direction, line, odds)
        }
        val side = HomePick.Side.entries.firstOrNull { it.raw == side } ?: return null
        val kind = HomePick.Market.entries.firstOrNull { it.raw == market } ?: return null
        val away = away?.name?.let { SavedTeam(it, this.away.abbr ?: it) } ?: return null
        val home = home?.name?.let { SavedTeam(it, this.home.abbr ?: it) } ?: return null
        val code = if (side == HomePick.Side.HOME) home.abbr else away.abbr
        // Worded like the game cards, not with the story's own headline title.
        val row = when (kind) {
            HomePick.Market.TOTAL -> "${if (side == HomePick.Side.OVER) "Over" else "Under"} ${line?.let(HomeFeedFormat::number).orEmpty()}"
            HomePick.Market.MONEYLINE -> "$code ML"
            else -> "$code ${line?.let(HomeFeedFormat::spread).orEmpty()}"
        }
        return SavedPick.matchup(sport, game, date, startsAt, away.name, home.name, kind, side, line, row, odds,
            qualifier = if (period == "h1") "1st Half" else null, awayTeam = away, homeTeam = home)
    }

    /** "Bucks at Thunder · Tonight" for the intro. */
    fun context(now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val sport = GamesStore.Sport.entries.firstOrNull { it.name == this.sport?.lowercase() }
        fun short(team: Team): String? = team.name?.let { name -> sport?.let { HomeFeedBuilder.nickname(name, it) } ?: name } ?: team.abbr
        val teams = if (away != null && home != null) listOfNotNull(short(away), short(home)).takeIf { it.size == 2 }?.joinToString(" at ") ?: matchup
        else matchup
        val time = HomeFeedFormat.instant(startsAt)?.atZone(zone)
        val today = now.atZone(zone).toLocalDate()
        val whenLabel = when (time?.toLocalDate()) {
            null -> null
            today -> if (time.hour >= 17) "Tonight" else "Today"
            today.plusDays(1) -> "Tomorrow"
            else -> time.dayOfWeek.getDisplayName(TextStyle.FULL, Locale.US)
        }
        return listOfNotNull(teams, whenLabel).joinToString(" · ")
    }
}

/**
 * What `get_story` hands a reader. For a story whose pick is locked to
 * subscribers, a non-subscriber gets the title and teaser and an empty
 * `picks`: the server withholds it, the app does not hide it.
 */
@Serializable
data class StoryPage(
    val id: String,
    val situation: String? = null,
    val title: String? = null,
    val teaser: String? = null,
    @SerialName("dramatic_intro") val dramaticIntro: Boolean = false,
    @SerialName("intro_title") val introTitle: String? = null,
    @SerialName("has_picks") val hasPicks: Boolean = false,
    @SerialName("picks_locked") val picksLocked: Boolean = false,
    val picks: List<StoryPick> = emptyList(),
) {
    /** Bets only: a story can carry a game with nothing to bet on it. */
    val bets: List<StoryPick> get() = picks.filter { it.market != null && !it.title.isNullOrEmpty() }

    /** One entry per game the story is about, bet or not. Two props in one game are two player pages. */
    val games: List<StoryPick> get() = picks.filter { it.gameId != null }
        .distinctBy { "${it.sport}:${it.gameId}" + if (it.market == "prop") "|${it.player}" else "" }
}

/** One row of the public stories list. Nothing here says which side a locked pick is on. */
@Serializable
data class StoryListItem(
    val id: String,
    val situation: String? = null,
    val title: String? = null,
    val teaser: String? = null,
    @SerialName("published_at") val publishedAt: String? = null,
    @SerialName("dramatic_intro") val dramaticIntro: Boolean = false,
    @SerialName("has_picks") val hasPicks: Boolean = false,
)

object StoryReaderService {
    // get_story also returns the page's blocks and fact sheet, which the app
    // does not read: the page itself is rendered by the website.
    private val json = Json { ignoreUnknownKeys = true }

    /** null when the story does not exist or is not published. */
    suspend fun fetch(id: String): StoryPage? {
        val body = SupabaseClients.main.postgrest.rpc("get_story", buildJsonObject { put("p_id", id) }).data
        if (body.isBlank() || body.trim() == "null") return null
        return json.decodeFromString<StoryPage>(body)
    }

    suspend fun list(limit: Int = 40): List<StoryListItem> =
        json.decodeFromString(SupabaseClients.main.postgrest.rpc("list_stories", buildJsonObject { put("p_limit", limit) }).data)
}

object StoryLinks {
    fun page(id: String) = "https://wagerproof.bet/stories/$id"
}

/** Holds the story being shown over the shell. A tapped notification and the Stories list both land here. */
object StoryPresenter {
    var current by mutableStateOf<StoryPage?>(null)
        private set

    /** Does nothing when the story is gone or not published. */
    suspend fun open(id: String) {
        current = runCatching { StoryReaderService.fetch(id) }.getOrNull() ?: return
    }

    /** [open] for callers outside a coroutine (a list row tap). */
    fun show(id: String) { scope.launch { open(id) } }

    fun close() { current = null }

    private val scope = kotlinx.coroutines.MainScope()
}

/** How a trigger type reads on a list row. Unknown ones fall back to a plain word. */
fun storyLabel(situation: String?): String = when (situation) {
    "custom" -> "WagerProof"
    "sharp_split" -> "Sharp money"
    "hot_signal" -> "Hot signal"
    "prop_signal" -> "Prop signal"
    "prop_context", "ncaab_matchup" -> "Matchup edge"
    "recap" -> "Results recap"
    "prop_streak" -> "Player streak"
    "owns_opponent" -> "Owns this opponent"
    "birthday" -> "Birthday"
    "star_out" -> "Star out"
    "book_gap" -> "Book gap"
    "team_streak" -> "Streak"
    "team_spot" -> "Team spot"
    "ref_lean" -> "Referee"
    "weather" -> "Weather"
    "agent_consensus" -> "Agents"
    "hot_agent" -> "Hot agent"
    "hot_agent_combo" -> "Hot agents"
    "agents_model" -> "Agents + model"
    "agents_model_signal" -> "Agents + model + signal"
    "agent_fade" -> "Fade"
    "stacked" -> "Stacked game"
    else -> "Edge"
}
