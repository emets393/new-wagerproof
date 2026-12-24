package com.wagerproof.core.services

import com.wagerproof.core.models.NFLPlayerGameLogRow
import com.wagerproof.core.models.NFLPlayerProps
import com.wagerproof.core.models.NFLPropPlayer
import com.wagerproof.core.models.NFLPropPlayerPageRow
import com.wagerproof.core.models.NFLPropRecentGame
import com.wagerproof.core.models.NFLPropTrendsDetail
import com.wagerproof.core.models.NFLPropTrendsDetailRow
import com.wagerproof.core.models.NFLPropTrendsEnrichment
import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import com.wagerproof.core.models.NflBoardLean
import com.wagerproof.core.models.NflCheatEntry
import com.wagerproof.core.models.NflSpotlight
import com.wagerproof.core.models.NFLPropBestQuote
import com.wagerproof.core.models.NFLSlatePropRow
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlin.math.roundToInt

/**
 * Fetches the NFL player-props board from the live 2026 tables on the
 * CFB (research) Supabase project:
 *
 * - `nfl_prop_player_pages` — one row per player per slate week: identity,
 *   posted/pending markets, kickoff.
 * - `nfl_player_prop_trends` — prior-season game log (grades + lines).
 * - `nfl_player_game_logs` — real stat totals merged into that log.
 *
 * Best prices and Spotlight are optional. Player pages remain the source of posted lines.
 */
class NFLPlayerPropsService {

    /** Latest slate's player pages, enriched with L10 game logs. */
    suspend fun fetchPlayers(): List<NFLPropPlayer> {
        NFLTeamsService.ensureLoaded()

        val slate = resolveSlate() ?: return emptyList()
        val raw = SupabaseClients.cfb
            .from("nfl_prop_player_pages")
            .select(
                columns = Columns.raw(
                    "player_id,season,week,player_name,position,team,opponent,is_home,game_label,kickoff,headshot_url,rookie,markets,projection,baseline,fp_cards",
                ),
            ) {
                filter {
                    eq("season", slate.first)
                    eq("week", slate.second)
                }
            }
            .decodeList<NFLPropPlayerPageRow>()

        if (raw.isEmpty()) return emptyList()
        val pages = raw.map { it.toPage() }
        return coroutineScope {
            val spotlights = async {
                optional {
                    SupabaseClients.cfb.from("nfl_prop_spotlight")
                        .select(columns = Columns.raw("season,week,player_id,market,side,n_for")) {
                            filter { eq("season", slate.first); eq("week", slate.second) }
                            order("board_rank", Order.ASCENDING)
                        }.decodeList<NflSpotlight>()
                }.groupBy { it.playerId }
            }
            val books = async {
                optional {
                    SupabaseClients.cfb.from("nfl_slate_props")
                        .select(columns = Columns.raw("player_id,player_name,market,best_over_book,best_over_line,best_over_price,best_under_book,best_under_line,best_under_price")) {
                            filter { eq("season", slate.first); eq("week", slate.second) }
                        }.decodeList<NFLSlatePropRow>()
                }.associateBy { it.playerId to it.market }
            }
            val history = fetchRecentGamesFallback(pages.map { it.playerId })
            val spotlight = spotlights.await()
            val quotes = books.await()
            val indexed = raw.zip(pages).associateBy { it.first.playerId }
            NFLPlayerProps.players(from = pages, recentGames = history).map { player ->
                val playerId = player.playerId ?: return@map player
                val (wire, page) = indexed[playerId] ?: return@map player
                val published = spotlight[playerId]?.firstOrNull()?.boardSide()
                val markets = player.markets.map market@{ row ->
                    val book = quotes[playerId to row.market] ?: return@market row
                    row.copy(
                        bestOver = NFLPropBestQuote(book.bestOverBook, line = book.bestOverLine, price = book.bestOverPrice?.roundToInt()),
                        bestUnder = NFLPropBestQuote(book.bestUnderBook, line = book.bestUnderLine, price = book.bestUnderPrice?.roundToInt()),
                    )
                }
                player.copy(markets = markets, boardSide = published ?: NflBoardLean.best(page, wire.baseline, wire.fpCards))
            }
        }
    }

    private suspend fun <T> optional(block: suspend () -> List<T>): List<T> = try {
        block()
    } catch (cancel: CancellationException) {
        throw cancel
    } catch (_: Exception) {
        emptyList()
    }

    /** Read the larger historical and matchup reports only while browsing NFL props. */
    suspend fun spotlightHistory(): List<NflSpotlight> = optional {
        SupabaseClients.cfb.from("nfl_prop_spotlight")
            .select(columns = Columns.raw("season,week,player_id,player_name,market,market_label,side,line,result,actual_value,units")) {
                order("season", Order.DESCENDING)
                order("week", Order.DESCENDING)
                order("board_rank", Order.ASCENDING)
            }.decodeList<NflSpotlight>()
    }

    suspend fun cheatSheet(season: Int, week: Int): List<NflCheatEntry> = optional {
        SupabaseClients.cfb.from("nfl_prop_cheatsheet")
            .select(columns = Columns.raw("table_key,team,opponent,headline,side,player,metrics")) {
                filter { eq("season", season); eq("week", week) }
            }.decodeList<NflCheatEntry>()
    }

    /**
     * The week the props surface shows: soonest UPCOMING kickoff, not max week. The Monday
     * preview build publishes next week's pages while this week's Monday-night props are
     * still bettable. Same rule as [NFLPropPageService] and the web hooks.
     */
    private suspend fun resolveSlate(): Pair<Int, Int>? {
        val row = FootballSlateAnchor.currentWeek(SupabaseClients.cfb, "nfl_prop_player_pages")
            ?: return null
        return row.season to row.week
    }

    /**
     * Website parity for Week 1: trends are queried by player only (no
     * current-season filter), so the card can show the last ten games from
     * the prior season until the new season has results.
     */
    private suspend fun fetchRecentGamesFallback(
        playerIds: List<String>,
    ): Map<String, List<NFLPropRecentGame>> {
        val uniqueIds = playerIds.distinct()
        if (uniqueIds.isEmpty()) return emptyMap()

        val trends = mutableListOf<NFLPropTrendsDetail>()
        for (chunk in uniqueIds.chunked(120)) {
            val rows = optional {
                SupabaseClients.cfb.from("nfl_player_prop_trends")
                    .select(columns = Columns.raw("player_id,recent_game_log,matchups,splits")) {
                        filter { isIn("player_id", chunk) }
                    }
                    .decodeList<NFLPropTrendsDetailRow>()
                    .map { it.toDetail() }
            }
            trends += rows
        }
        if (trends.isEmpty()) return emptyMap()

        val seasons = trends.flatMap { trend -> trend.recentGameLog.map { it.season } }.distinct()
        val weeks = trends.flatMap { trend -> trend.recentGameLog.map { it.week } }.distinct()
        if (seasons.isEmpty() || weeks.isEmpty()) return emptyMap()

        val logs = mutableListOf<NFLPlayerGameLogRow>()
        for (chunk in uniqueIds.chunked(120)) {
            val rows = optional {
                SupabaseClients.cfb.from("nfl_player_game_logs")
                    .select(
                        columns = Columns.raw(
                            "player_id,season,week,pass_yds,pass_tds,rush_yds,rush_tds,rec_yds,rec_tds,receptions,pass_attempts,carries,completions",
                        ),
                    ) {
                        filter {
                            isIn("player_id", chunk)
                            isIn("season", seasons)
                            isIn("week", weeks)
                        }
                    }
                    .decodeList<NFLPlayerGameLogRow>()
            }
            logs += rows
        }
        val logsByPlayer = logs.groupBy { it.playerId }

        val result = mutableMapOf<String, List<NFLPropRecentGame>>()
        trends.forEach { trend ->
            val enriched = NFLPropTrendsEnrichment.enrich(
                trend.recentGameLog,
                logsByPlayer[trend.playerId].orEmpty(),
            )
            val markets = enriched.flatMap { it.actuals.keys + it.markets.keys }.toSet()
            markets.forEach { market ->
                val games = enriched.take(10).asReversed().mapNotNull { game ->
                    val actual = game.actuals[market] ?: return@mapNotNull null
                    // Don't bake last year's O/U letter in as `cleared` —
                    // the widget grades actuals against THIS week's line.
                    NFLPropRecentGame(game.opp, game.week, actual, cleared = null)
                }
                if (games.isNotEmpty()) result["${trend.playerId}|$market"] = games
            }
        }
        return result
    }

    companion object {
        val shared = NFLPlayerPropsService()
    }
}
