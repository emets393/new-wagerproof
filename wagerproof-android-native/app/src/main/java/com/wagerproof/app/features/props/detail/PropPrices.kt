package com.wagerproof.app.features.props.detail

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.components.AgentAvatarChip
import com.wagerproof.app.features.agents.components.AgentAvatarStack
import com.wagerproof.app.features.gamecards.SportsbookLogoStyle
import com.wagerproof.app.features.gamecards.SportsbookLogoView
import com.wagerproof.app.features.gamecards.matchupSave
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.PropLineAdjustment
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.HomePick
import com.wagerproof.core.stores.homefeed.SavedPick

/** The player and fixture a price belongs to. [playerId] is the feed's own id for that sport. */
internal data class PropSubject(
    val sport: GamesStore.Sport,
    val player: String,
    val playerId: String,
    val gameId: String,
    val team: String,
    val opponent: String,
    val date: String,
    val time: String?,
)

/** One side as shown. [savable] is false when moving the line left this side without a posted price. */
internal data class PropTile(val side: HomePick.Side, val odds: Int?, val book: String?, val savable: Boolean)

/**
 * The price tiles for a line. Empty means there is nothing to offer: no line is
 * posted, or a what-if line that no book prices. An adjusted tile only ever uses
 * the quote at that exact line, never the original line's price.
 */
internal fun propTiles(
    touchdown: Boolean, line: Double?, adjustment: PropLineAdjustment?,
    over: Int?, under: Int?, overBook: String? = null, underBook: String? = null,
): List<PropTile> {
    if (adjustment != null) {
        if (adjustment.isPreview) return emptyList()
        return listOf(
            PropTile(HomePick.Side.OVER, adjustment.over?.odds, adjustment.over?.book, adjustment.over != null),
            PropTile(HomePick.Side.UNDER, adjustment.under?.odds, adjustment.under?.book, adjustment.under != null),
        )
    }
    if (touchdown) {
        if (over == null && under == null) return emptyList()
        return listOfNotNull(
            PropTile(HomePick.Side.OVER, over, overBook, true),
            PropTile(HomePick.Side.UNDER, under, underBook, true).takeIf { under != null },
        )
    }
    if (line == null) return emptyList()
    return listOf(PropTile(HomePick.Side.OVER, over, overBook, true), PropTile(HomePick.Side.UNDER, under, underBook, true))
}

/**
 * Heading, price tiles, line slider and the user's own agents on this exact bet.
 * Double-tap a tile to save that side, line and price. Port of iOS `PropPrices`.
 */
@Composable
internal fun PropPrices(
    subject: PropSubject,
    market: String,
    label: String,
    postedLine: Double?,
    adjustment: PropLineAdjustment?,
    over: Int?,
    under: Int?,
    lean: HomePick.Side? = null,
    overBook: String? = null,
    underBook: String? = null,
    slider: @Composable () -> Unit,
) {
    val feed = appGraph().homeFeed
    val touchdown = market == "player_anytime_td"
    val line = adjustment?.line ?: postedLine
    val game = with(subject) { feed.propGame(sport, gameId, team, opponent, date, time) }
    val row = if (adjustment?.isPreview == true || game == null) null else feed.picks.firstOrNull {
        it.gameKey == game.gameKey && it.prop?.playerId == subject.playerId && it.prop?.marketKey == market && (touchdown || it.line == line)
    }
    // A published lean speaks for the published line only.
    val direction = (lean.takeIf { adjustment == null } ?: row?.side)?.takeIf { it == HomePick.Side.OVER || it == HomePick.Side.UNDER }
    fun title(side: HomePick.Side) = when {
        touchdown -> if (side == HomePick.Side.OVER) "Yes" else "No"
        else -> if (side == HomePick.Side.OVER) "Over" else "Under"
    }
    val heading = listOfNotNull(label, direction?.let(::title), line?.takeUnless { touchdown }?.let(HomeFeedFormat::number)).joinToString(" ")
    val tiles = propTiles(touchdown, line, adjustment, over, under, overBook, underBook)

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        PropHeading(
            heading,
            "Double-tap a price to save that side and line to your Watchlist. The bars run from oldest to newest against this line. Green is above, red is below, and ties are excluded from the over rate. A dash means no price is available." +
                if (touchdown) "" else " Adjust the line to test recent results. What-if lines have no available odds and can’t be saved. Tap the reset arrow to return to the original line.",
        )
        when {
            tiles.isNotEmpty() -> Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                tiles.forEach { tile ->
                    // Each pick is stamped with the time, so building one per recomposition would
                    // restart the tap detector between the two taps.
                    val pick = remember(subject, game, market, label, line, tile) {
                        if (!tile.savable) null else with(subject) {
                            SavedPick.playerProp(sport, gameId, "$team vs $opponent", date, time, player, market, label, tile.side, line, tile.odds, game)
                        }
                    }
                    PriceTile(title(tile.side), tile, tile.side == direction, pick, Modifier.weight(1f))
                }
            }
            adjustment != null -> Row(
                Modifier.fillMaxWidth().heightIn(min = 48.dp).background(AppColors.appTextPrimary.copy(alpha = 0.06f), RoundedCornerShape(14.dp)).padding(horizontal = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("What if", Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                Text("No odds available", color = AppColors.appTextSecondary, fontSize = 14.sp)
            }
            else -> Text(if (touchdown) "No price posted" else "No line posted", color = AppColors.appTextSecondary, fontSize = 14.sp)
        }
        // Above the agent row, so the slider stays under the finger when that row comes and goes.
        slider()
        if (row != null && row.agents.isNotEmpty() && (row.side == HomePick.Side.OVER || row.side == HomePick.Side.UNDER)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("Agents on ${title(row.side)}", Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                AgentAvatarStack(row.agents.take(5).map { AgentAvatarChip(it.id, it.spriteIndex, it.color) }, overflow = (row.agents.size - 5).coerceAtLeast(0), diameter = 28.dp)
            }
        }
    }
}

@Composable
private fun PriceTile(title: String, tile: PropTile, highlighted: Boolean, pick: SavedPick?, modifier: Modifier) {
    val tint = if (highlighted) AppColors.appWin else AppColors.appTextPrimary
    Row(
        modifier
            .clip(RoundedCornerShape(14.dp))
            .background(tint.copy(alpha = if (tile.savable) 0.1f else 0.06f))
            // Saves the exact side, line and price drawn here.
            .then(if (tile.savable) Modifier.matchupSave(pick) else Modifier.alpha(0.6f).semantics(mergeDescendants = true) {})
            .heightIn(min = 48.dp)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        tile.book?.let { SportsbookLogoView(it, null, SportsbookLogoStyle.COMPACT) }
        Text(title, Modifier.weight(1f), color = tint, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        Text(SavedPick.valid(tile.odds)?.let(HomeFeedFormat::price) ?: "—", color = tint, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}
