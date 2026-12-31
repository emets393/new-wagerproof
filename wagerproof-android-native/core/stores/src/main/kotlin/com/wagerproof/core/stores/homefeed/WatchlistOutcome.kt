package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.services.GameFinal

enum class Outcome { Won, Lost, Push, Void, Pending, Ungraded }

fun SavedPick.outcome(final: GameFinal?): Outcome {
    if (final == null) return Outcome.Pending
    fun compare(value: Double) = when {
        !value.isFinite() -> Outcome.Ungraded
        value > 0 -> Outcome.Won
        value < 0 -> Outcome.Lost
        else -> Outcome.Push
    }
    fun team(kind: String, side: String, line: Double?, partial: Boolean): Outcome {
        val h = if (partial) final.partialHome ?: return Outcome.Ungraded else final.home
        val a = if (partial) final.partialAway ?: return Outcome.Ungraded else final.away
        if (kind == "spread" || kind == "moneyline") {
            val margin = when (side) { "home" -> h-a; "away" -> a-h; else -> return Outcome.Ungraded }
            return compare(margin + (if (kind == "moneyline") 0.0 else line ?: return Outcome.Ungraded))
        }
        if (side !in listOf("under","over") || line == null) return Outcome.Ungraded
        val total = when {
            kind == "total" -> h+a
            kind != "custom" || !matchup.contains(" @ ") -> return Outcome.Ungraded
            title.startsWith(matchup.substringBefore(" @ ") + " Team Total ", true) -> a
            title.startsWith(matchup.substringAfter(" @ ") + " Team Total ", true) -> h
            else -> return Outcome.Ungraded
        }
        return compare((total-line) * if (side == "over") 1 else -1)
    }
    fun prop(market: String, side: String, line: Double?, player: String?, name: String?): Outcome {
        val stat = final.stats.filter { it.market == market &&
            if (player != null) it.id == player else !name.isNullOrBlank() && HomeFeedFormat.fold(it.name) == name
        }.distinctBy { Triple(it.id,it.value,it.void) }.singleOrNull() ?: return Outcome.Ungraded
        if (side !in listOf("over","under")) return Outcome.Ungraded
        if (stat.void) return Outcome.Void
        val target = if (market == "player_anytime_td") .5 else line ?: return Outcome.Ungraded
        return compare(((stat.value ?: return Outcome.Ungraded)-target) * if (side == "over") 1 else -1)
    }
    if (sameGame != null) {
        val results = sameGame.legs.map {
            if (it.playerId != null) prop(it.marketKey,it.side,it.line,it.playerId,null)
            else team(it.marketKey.removePrefix("f5_"),it.side,it.line,it.marketKey.startsWith("f5_"))
        }
        return listOf(Outcome.Lost, Outcome.Ungraded, Outcome.Won, Outcome.Push, Outcome.Void)
            .firstOrNull { it in results } ?: Outcome.Ungraded
    }
    if (market == "prop") return prop(playerMarket?.substringAfter('|') ?: return Outcome.Ungraded,
        side,line,null,playerMarket.substringBefore('|'))
    if (periodMarket != null) return team(periodMarket,side,line,true)
    if (market == "custom" && line != null && Regex("^(1st Half|1H|1st 5|F5) ",RegexOption.IGNORE_CASE).containsMatchIn(title))
        return team(if (side in listOf("over","under")) "total" else "spread",side,line,true)
    return team(market,side,line,false)
}
