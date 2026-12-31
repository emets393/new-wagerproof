package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.*
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.HomePick.Market
import com.wagerproof.core.stores.homefeed.HomePick.Side

/** Use the displayed quote, never the trend's historical direction. */
object OutlierSelections {
    fun from(card: OutliersTrendsCard, quote: OutliersTrendsBettingLine,
             league: OutliersTrendsSport, game: OutliersTrendsGame?): SavedPick? {
        val time = game?.kickoff ?: return null
        if (card.gameId != game.id) return null
        val sport = if (league == OutliersTrendsSport.NCAAF) GamesStore.Sport.cfb else GamesStore.Sport.valueOf(league.raw)
        val text = quote.lineText.trim().replace('−','-')
        val tokens = (quote.label + " " + text).lowercase().split(Regex("[^a-z]+"))
        val over = "over" in tokens || "yes" in tokens
        val under = "under" in tokens || "no" in tokens
        val direction = if (over == under) null else if (over) Side.OVER else Side.UNDER
        val line = if (text.equals("PK", true)) 0.0 else text.split(Regex("\\s+")).mapNotNull(String::toDoubleOrNull).singleOrNull()
        val odds = SavedPick.parsePrice(quote.oddsText)
        if (card.subjectKind == OutliersTrendsSubjectKind.PLAYER) {
            return SavedPick.playerProp(sport,game.id,game.label,time,time,card.subjectName,card.marketKey,
                card.betTypeLabel,direction ?: return null,line,odds)
        }
        val team = when (val raw = quote.teamAbbr ?: card.teamAbbr) {
            game.awayTeam -> game.awayAb
            game.homeTeam -> game.homeAb
            else -> raw
        }
        return team(sport,game.id,time,game.awayAb,game.homeAb,card.marketKey,team,direction,line,odds)
    }

    fun from(leg: ParlayLeg): SavedPick? {
        val sport = GamesStore.Sport.valueOf(leg.sport.raw)
        val time = leg.gameTimeEt ?: return null
        if (leg.kind == ParlayLeg.Kind.PROP) {
            val over = leg.propOver ?: return null
            return SavedPick.playerProp(sport,leg.gameKey,leg.matchupLabel,time,time,leg.fullPlayerName ?: return null,
                leg.marketKey,leg.marketKey.replace('_',' '),if (over) Side.OVER else Side.UNDER,leg.propLine,leg.odds)
        }
        val teams = leg.matchupLabel.split(" @ ")
        if (teams.size != 2) return null
        return team(sport,leg.gameKey,time,teams[0],teams[1],leg.marketKey,leg.backedTeamAbbr,
            when (leg.totalsSide?.lowercase()) { "over" -> Side.OVER; "under" -> Side.UNDER; else -> null },
            leg.teamLine,leg.odds)
    }

    private fun team(sport: GamesStore.Sport,id: String,time: String,away: String,home: String,
                     key: String,team: String?,direction: Side?,line: Double?,odds: Int?): SavedPick? {
        if (away.isBlank() || home.isBlank() || away.equals(home,true)) return null
        val teamSide = when {
            away.equals(team,true) -> Side.AWAY
            home.equals(team,true) -> Side.HOME
            else -> null
        }
        val qualifier = when {
            key.startsWith("f5_") -> "1st 5"
            key.startsWith("h1_") -> "1st Half"
            key == "team_total" -> if (teamSide != null) "$team Team Total" else return null
            else -> null
        }
        val market = when (key) {
            "moneyline","ml","f5_ml","h1_ml" -> Market.MONEYLINE
            "spread","rl","f5_rl","h1_spread" -> Market.SPREAD
            "total","h1_total","ou","f5_ou","team_total" -> Market.TOTAL
            else -> return null
        }
        val side = (if (market == Market.TOTAL) direction else teamSide) ?: return null
        val title = when (market) {
            Market.MONEYLINE -> "$team ML"
            Market.SPREAD -> "$team ${HomeFeedFormat.spread(line ?: return null)}"
            Market.TOTAL -> "${if (side == Side.OVER) "Over" else "Under"} ${HomeFeedFormat.number(line ?: return null)}"
            else -> return null
        }
        return SavedPick.matchup(sport,id,time,time,away,home,market,side,line,title,odds,qualifier)
    }
}
