package com.wagerproof.core.stores

import com.wagerproof.core.models.*
import com.wagerproof.core.stores.homefeed.HomeFeedFormat

/** Store identifiers rather than player logs. Resolve against the current slate on tap. */
data class SearchMarket(
    val source: Source, val id: String, val player: String, val market: String,
    val title: String, val context: String, val line: Double, private val aliases: String = "",
) {
    sealed interface Source {
        data class Nfl(val key: String) : Source
        data class Mlb(val game: Int, val player: Int) : Source
        data class Nba(val row: String) : Source
    }
    private val name = HomeFeedFormat.fold(player)
    private val words = tokens("$player $market $title $context $aliases")

    companion object {
        private val separator = Regex("[^\\p{L}\\p{N}.]+")
        private val punctuation = Regex("""(?<![0-9])\.|\.(?![0-9])|['’]""")
        private fun tokens(text: String) = HomeFeedFormat.fold(text).replace(punctuation, "")
            .split(separator).mapNotNull {
                when (it) {
                    "", "vs", "versus", "at" -> null
                    "receiving", "reception", "receptions" -> "rec"
                    "passing" -> "pass"
                    "rushing" -> "rush"
                    "yds", "yards" -> "yard"
                    "pts" -> "points"
                    "ast" -> "assists"
                    else -> it
                }
            }

        fun index(nfl: List<NFLPropPlayer>, mlb: List<MLBPropMatchup>, nba: List<NbaSlateProp>, teams: Map<String, String> = emptyMap()): List<SearchMarket> =
            buildList {
                for (p in nfl) for (m in p.markets) {
                    val line = m.closeLine?.takeIf(Double::isFinite) ?: continue
                    val context = listOfNotNull("NFL", p.team, p.opponent).joinToString(" · ")
                    val aliases = listOfNotNull(p.team, p.opponent).mapNotNull(NFLTeams::fullName).joinToString(" ")
                    add(SearchMarket(Source.Nfl(p.id), "nfl-" + p.id + "-" + m.market, p.playerName, m.market, m.label, context, line, aliases))
                }
                for (g in mlb) for (p in g.props) {
                    if (p.isPitcher && p.playerId != g.awayStarter.pitcherId && p.playerId != g.homeStarter.pitcherId) continue
                    val line = MLBPlayerProps.defaultLine(p.lines)?.takeIf(Double::isFinite) ?: continue
                    add(SearchMarket(Source.Mlb(g.gamePk, p.playerId), "mlb-" + g.gamePk + "-" + p.playerId + "-" + p.market,
                        p.playerName, p.market, MLBPlayerProps.marketLabel(p.market), "MLB · " + g.awayAbbr + " @ " + g.homeAbbr, line, g.awayTeamName + " " + g.homeTeamName))
                }
                for (p in nba) {
                    if (p.isOut) continue
                    val name = p.playerName ?: continue
                    val market = p.market ?: continue
                    val line = p.line?.takeIf(Double::isFinite) ?: continue
                    val aliases = listOfNotNull(p.awayAbbr, p.homeAbbr, p.team, p.opponent).joinToString(" ") { teams[it] ?: it }
                    add(SearchMarket(Source.Nba(p.id), "nba-" + p.id, name, market, p.marketLabel ?: market, "NBA · " + p.matchupLabel, line, aliases))
                }
            }.distinctBy { it.id }

        fun results(rows: List<SearchMarket>, query: String, limit: Int): List<SearchMarket> {
            val terms = tokens(query).map { it to it.toDoubleOrNull() }
            if (terms.isEmpty() || limit <= 0) return emptyList()
            val q = HomeFeedFormat.fold(query)
            val direct = mutableListOf<SearchMarket>()
            val related = mutableListOf<SearchMarket>()
            for (row in rows) {
                if (!terms.all { (term, number) ->
                        if (number != null) row.line == number || term in row.words
                        else row.words.any { it.startsWith(term) }
                    }) continue
                if (q in row.name) {
                    direct += row
                    if (direct.size == limit) break
                } else if (related.size < limit) related += row
            }
            return (direct + related).take(limit)
        }
    }
}
