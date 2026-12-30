package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.PicksWidgetItem
import com.wagerproof.core.models.WidgetFace
import java.net.URLEncoder
import java.time.Instant

/** Keep reserve rows for kickoffs. A search or a filter on Home never changes this order. */
object PicksWidgetProjection {
    fun items(picks: List<HomePick>, now: Instant): List<PicksWidgetItem> =
        HomeFeedRanking.sorted(picks.filter { it.side != HomePick.Side.UNDECIDED }, HomeFeedFilter.Sort.FOR_YOU, now)
            .asSequence().map { pick ->
                val mark = when (pick.side) {
                    HomePick.Side.OVER -> "↑"
                    HomePick.Side.UNDER -> "↓"
                    else -> if (pick.market == HomePick.Market.MONEYLINE) "ML" else "±"
                }
                val link = pick.prop?.let {
                    "wagerproof://props?sport=${pick.sport.id}&player=${encode(it.playerName)}&market=${encode(it.marketKey)}"
                } ?: "wagerproof://feed"
                PicksWidgetItem(
                    title = pick.title, mark = mark, sport = pick.sport.label, matchup = pick.matchup,
                    price = pick.price?.let(HomeFeedFormat::price), startsAt = pick.startsAt?.toEpochMilli(),
                    dateKey = pick.dateKey, reason = pick.reasons.firstOrNull()?.let { "${it.highlight} ${it.detail}".trim() },
                    agents = pick.agents.take(3).map { WidgetFace(it.color, it.spriteIndex) }, url = link,
                )
            }.filter { it.isUpcoming(now) }.take(30).toList()

    private fun encode(value: String) = URLEncoder.encode(value, "UTF-8").replace("+", "%20")
}
