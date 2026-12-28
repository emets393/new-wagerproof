package com.wagerproof.app.features.home

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.props.MLBPropFeedFilters
import com.wagerproof.app.features.props.NFLPlayerPropSelection
import com.wagerproof.app.features.props.NbaPropDetailScreen
import com.wagerproof.app.features.props.PlayerPropFeed
import com.wagerproof.app.features.props.PlayerPropSelection
import com.wagerproof.app.features.props.detail.NflPropDetailScreen
import com.wagerproof.app.features.props.detail.PlayerPropDetailScreen
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.NbaSlateProp
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.PropsStore
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.HomeFeedStore
import com.wagerproof.core.stores.homefeed.HomePick
import com.wagerproof.core.stores.homefeed.PlayerPropRoute

/** The existing prop page a Home prop row leads to. */
sealed interface HomePropDestination {
    data class Mlb(val selection: PlayerPropSelection) : HomePropDestination
    data class Nfl(val selection: NFLPlayerPropSelection) : HomePropDestination
    data class Nba(val row: NbaSlateProp) : HomePropDestination

    companion object {
        fun resolve(pick: HomePick, props: PropsStore, feed: HomeFeedStore): HomePropDestination? =
            PlayerPropRoute.of(pick)?.let { resolve(it, props, feed) }

        /** The loaded board entry behind a prop, opened on the same market. Null means it is not on the slate. */
        fun resolve(route: PlayerPropRoute, props: PropsStore, feed: HomeFeedStore): HomePropDestination? = when (route.sport) {
            // The game id is exact here: a name and a day fit both halves of a doubleheader.
            GamesStore.Sport.mlb -> route.gameId.toIntOrNull()?.let(props::matchup)?.let { matchup ->
                PlayerPropFeed.items(listOf(matchup), MLBPropFeedFilters(market = route.market))
                    .firstOrNull { route.matchesPlayer(it.selection.playerId.toString(), it.selection.playerName) }?.let { Mlb(it.selection) }
            }
            GamesStore.Sport.nfl -> props.nflPlayers.firstOrNull { player ->
                route.matchesPlayer(player.playerId, player.playerName) &&
                    (player.gameId.equals(route.gameId, ignoreCase = true) || route.matchesDay(player.gameDate, player.kickoff)) &&
                    player.markets.any { it.market == route.market }
            }?.let { Nfl(NFLPlayerPropSelection(player = it, preferredMarket = route.market, transitionID = "prop-${it.id}-${route.market}")) }
            GamesStore.Sport.nba -> feed.nbaRows.firstOrNull { row ->
                row.market == route.market && route.matchesPlayer(row.athleteId, row.playerName) &&
                    (if (route.rowId != null) row.id == route.rowId else route.matchesDay(row.gameDate, row.commenceTime))
            }?.let(::Nba)
            GamesStore.Sport.cfb, GamesStore.Sport.ncaab -> null
        }
    }
}

@Composable
internal fun HomePropPage(destination: HomePropDestination, feed: HomeFeedStore, initialLine: Double? = null, onBack: () -> Unit) {
    when (destination) {
        is HomePropDestination.Mlb -> PlayerPropDetailScreen(selection = destination.selection, initialLine = initialLine, onBack = onBack)
        is HomePropDestination.Nfl -> NflPropDetailScreen(selection = destination.selection, initialLine = initialLine, onBack = onBack)
        is HomePropDestination.Nba -> {
            var row by remember(destination) { mutableStateOf(destination.row) }
            NbaPropDetailScreen(row = row, rows = feed.nbaRows, defs = feed.nbaDefs, onMarket = { row = it }, initialLine = initialLine, onBack = onBack)
        }
    }
}

/**
 * Something pinned above the matchup strip on the game that was tapped.
 * `GameDetailCarousel` reserves room for it and hides it as soon as the user
 * swipes to a different game.
 */
val LocalMatchupAccessory = compositionLocalOf<(@Composable () -> Unit)?> { null }
internal val MatchupAccessoryHeight = 56.dp

/** The tapped prop, carried into its matchup page. One tap opens its full history. */
@Composable
internal fun HomePropContextBar(pick: HomePick, onTap: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .height(MatchupAccessoryHeight - 8.dp)
            .testTag("home.propContext")
            .clip(CircleShape)
            .background(AppColors.appSurfaceElevated)
            .border(0.5.dp, AppColors.appBorder, CircleShape)
            .clickable(onClick = onTap)
            .clearAndSetSemantics {
                contentDescription = pick.accessibilityText
                role = Role.Button
                onClick("Open the player's prop history") { onTap(); true }
            }
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        HomeMarketMark(pick)
        Column(Modifier.weight(1f)) {
            Text(
                pick.title, color = AppColors.appTextPrimary, fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            pick.reasons.firstOrNull()?.let {
                Text(
                    "${it.highlight} · ${it.detail}", color = AppColors.appTextSecondary, fontSize = 11.sp, lineHeight = 14.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
            }
        }
        pick.price?.let { Text(HomeFeedFormat.price(it), color = AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium) }
        Icon(AppIcon.CHEVRON_RIGHT.imageVector, contentDescription = null, tint = AppColors.appTextMuted, modifier = Modifier.size(16.dp))
    }
}
