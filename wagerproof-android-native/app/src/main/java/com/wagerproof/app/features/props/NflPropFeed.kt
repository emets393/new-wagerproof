package com.wagerproof.app.features.props

import com.wagerproof.core.models.NFLPlayerProps
import com.wagerproof.core.models.NFLPropMarket
import com.wagerproof.core.models.NFLPropPlayer

// MARK: - NFL feed filters

/** Narrows NFL prop items by game, market or published signal. */
data class NFLPropFeedFilters(
    val gameId: String? = null,
    val market: String? = null,
    /** When true, only players with a P-flag on the displayed market are shown. */
    val signalsOnly: Boolean = false,
) {
    val isDefault: Boolean get() = gameId == null && market == null && !signalsOnly
}

/** Navigation payload pushed when an NFL prop card is tapped. */
data class NFLPlayerPropSelection(
    val player: NFLPropPlayer,
    /** When set, the detail page opens on this market (feed market filter). */
    val preferredMarket: String?,
    val transitionID: String,
) {
    val id: String get() = transitionID
}

/** One player card in the NFL props feed. */
data class NFLPropFeedItem(
    val player: NFLPropPlayer,
    val displayMarket: NFLPropMarket,
    val metricLabel: String,
    val selection: NFLPlayerPropSelection,
) {
    val id: String get() = selection.transitionID

    val sortDate: String get() = player.gameDate
    val sortTime: String get() = player.sortKey
    val hitRate: Double get() = displayMarket.l10HitRate ?: -1.0
}

object NFLPropFeed {
    fun items(
        players: List<NFLPropPlayer>,
        filters: NFLPropFeedFilters = NFLPropFeedFilters(),
    ): List<NFLPropFeedItem> {
        val scoped = filters.gameId?.let { gid -> players.filter { it.gameId == gid } } ?: players
        return scoped.mapNotNull { player ->
            val market = headlineMarket(player, filters.market, filters.signalsOnly) ?: return@mapNotNull null
            val metricLabel = when {
                filters.signalsOnly -> "SIGNAL"
                filters.market == null -> "BEST"
                else -> NFLPlayerProps.marketLabel(filters.market).uppercase()
            }
            val selection = NFLPlayerPropSelection(
                player = player,
                preferredMarket = market.market,
                transitionID = "nflprop-${player.id}",
            )
            NFLPropFeedItem(
                player = player,
                displayMarket = market,
                metricLabel = metricLabel,
                selection = selection,
            )
        }
    }

    private fun headlineMarket(player: NFLPropPlayer, filter: String?, signalsOnly: Boolean): NFLPropMarket? {
        if (signalsOnly) {
            if (filter != null) {
                val market = player.markets.firstOrNull { it.market == filter } ?: return null
                return if (market.flags.isNotEmpty()) market else null
            }
            return player.markets.firstOrNull { it.flags.isNotEmpty() }
        }
        if (filter != null) return player.markets.firstOrNull { it.market == filter }
        return player.bestMarket
    }
}
