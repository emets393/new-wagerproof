package com.wagerproof.app.features.props.detail

import com.wagerproof.core.models.MLBPlayerProps
import com.wagerproof.core.models.NFLPlayerProps
import kotlin.math.max
import kotlin.math.min

/** One market on a player page. [id] is stable across reloads and drives chips, menu, index and scroll. */
internal data class PropMarketOption(val id: String, val label: String)

/** The requested market leads the page. The rest keep their order. */
internal fun <T> List<T>.leading(match: (T) -> Boolean): List<T> = filter(match) + filterNot(match)

/** At most four characters, for the narrow vertical index. */
internal fun PropMarketOption.shortLabel(): String {
    val key = id.substringAfterLast('|') // NBA ids are date|athlete|market
    BASKETBALL[key]?.let { return it }
    val code = if (key.startsWith("player_")) NFLPlayerProps.marketAbbr(key) else MLBPlayerProps.marketAbbr(key)
    if (code.isNotEmpty() && code.length <= 4) return code
    val words = label.split(" ").filter { it.isNotBlank() && it != "+" }
    return (if (words.size == 1) words[0].take(4) else words.take(4).joinToString("") { it.take(1) }).uppercase()
}

private val BASKETBALL = mapOf(
    "player_points" to "PTS", "player_rebounds" to "REB", "player_assists" to "AST", "player_threes" to "3PM",
    "player_steals" to "STL", "player_blocks" to "BLK", "player_turnovers" to "TOV",
    "player_points_rebounds_assists" to "PRA", "player_points_rebounds" to "P+R",
    "player_points_assists" to "P+A", "player_rebounds_assists" to "R+A",
)

/**
 * Reading lines for scroll tracking, in pixels below the compact bar. The line
 * moves down the screen for later markets, so the last one can be reached
 * without a screenful of blank space under it. Same rule as iOS.
 */
internal class PropScrollFocus(private val available: Float, private val density: Float, private val count: Int) {
    fun line(index: Int): Float {
        val start = min(180f * density, available * 0.32f)
        val step = max(0, min(count - 2, index - 1))
        return min(available * 0.66f, start + step * 100f * density)
    }

    /** Where a jump places a market's top edge: always above its own reading line. */
    fun target(index: Int): Float = if (index <= 0) 0f else line(index) / 2

    /** Minimum height that lets the last market scroll up to its reading line. */
    val tail: Float get() = max(0f, available - line(count - 1) + 16f * density)

    /**
     * [tops] maps each visible market's index to its top edge. The active market
     * is the last whose top has passed its line. If none has, the market before
     * the first visible one still fills the reading area.
     */
    fun active(tops: List<Pair<Int, Int>>): Int? {
        val first = tops.minOfOrNull { it.first } ?: return null
        return tops.filter { (index, top) -> top <= line(index) }.maxOfOrNull { it.first } ?: max(0, first - 1)
    }
}
