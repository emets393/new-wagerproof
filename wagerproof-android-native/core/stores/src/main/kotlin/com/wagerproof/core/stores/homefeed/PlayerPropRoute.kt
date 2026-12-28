package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentParlayLeg
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.models.ParlayLeg
import com.wagerproof.core.models.ParlaySport
import com.wagerproof.core.stores.GamesStore

/**
 * A tapped prop, with enough context to find it again on a refreshed board. When
 * its game has left the slate the page says so; another game is never substituted.
 * iOS `PlayerPropRoute`.
 */
data class PlayerPropRoute(
    val sport: GamesStore.Sport,
    val gameId: String,
    /** `yyyy-MM-dd` in Eastern Time. */
    val date: String,
    /** Null when the source names the player only. */
    val playerId: String?,
    val player: String,
    val market: String,
    val line: Double?,
    val title: String,
    /** Row on the NBA board, whose ids carry the day. */
    val rowId: String? = null,
) {
    /** An id is decisive when the source has one: two players can share a name. */
    fun matchesPlayer(id: String?, name: String?): Boolean =
        if (playerId != null) playerId == (id ?: name) else name != null && HomeFeedFormat.fold(name) == HomeFeedFormat.fold(player)

    /** The start decides, because a late game's UTC date is already tomorrow. */
    fun matchesDay(day: String?, start: String?): Boolean =
        (HomeFeedFormat.instant(start)?.let(HomeFeedFormat::dateKey) ?: day?.take(10)) == date

    companion object {
        private val leagues = listOf(GamesStore.Sport.nfl, GamesStore.Sport.nba, GamesStore.Sport.mlb)

        fun of(pick: HomePick): PlayerPropRoute? = pick.prop?.let {
            PlayerPropRoute(pick.sport, pick.gameId, pick.dateKey, it.playerId, it.playerName, it.marketKey, pick.line, pick.title, it.sourceRowId)
        }

        fun of(pick: AgentPick): PlayerPropRoute? =
            named(pick.sport, pick.gameId, pick.gameDate, pick.propPlayer, pick.propMarket, pick.propLine, pick.pickSelection)

        fun of(leg: AgentParlayLeg): PlayerPropRoute? =
            named(leg.sport, leg.gameId, leg.gameDate, leg.propPlayer, leg.propMarket, leg.propLine, leg.pickSelection)

        /** Only an open single pick: a graded one has left the board, so its ticket opens instead. */
        fun of(item: AgentBetItem): PlayerPropRoute? =
            (item as? AgentBetItem.Pick)?.pick?.takeIf { it.result == AgentPick.PickResultStatus.PENDING }?.let { of(it) }

        fun of(leg: ParlayLeg): PlayerPropRoute? {
            if (leg.kind != ParlayLeg.Kind.PROP) return null
            val time = leg.gameTimeEt
            return PlayerPropRoute(
                if (leg.sport == ParlaySport.MLB) GamesStore.Sport.mlb else GamesStore.Sport.nfl, leg.gameKey,
                HomeFeedFormat.instant(time)?.let(HomeFeedFormat::dateKey) ?: time.orEmpty().take(10),
                leg.propPlayerId ?: return null, leg.subject, leg.marketKey, leg.propLine, "${leg.subject} · ${leg.betText}",
            )
        }

        fun of(pick: SavedPick): PlayerPropRoute? {
            val key = pick.playerMarket ?: return null
            val sport = leagues.firstOrNull { it.name == pick.game.substringBefore('|') } ?: return null
            // The saved name is folded and contains no separator, unlike some market keys.
            val player = key.substringBefore('|')
            val market = key.substringAfter('|', "")
            if (player.isBlank() || market.isBlank()) return null
            return PlayerPropRoute(sport, pick.game.substringAfter('|'), pick.date, null, player, market, pick.line, pick.title)
        }

        private fun named(
            sport: AgentSport, game: String, date: String, player: String?, market: String?, line: Double?, title: String,
        ): PlayerPropRoute? {
            val league = leagues.firstOrNull { it.name == sport.raw } ?: return null
            if (player.isNullOrBlank() || market.isNullOrBlank()) return null
            return PlayerPropRoute(league, game, date.take(10), null, player, market, line, title)
        }
    }
}
