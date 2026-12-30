package com.wagerproof.app.features.agents

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.components.AgentSectionView
import com.wagerproof.app.features.agents.components.LeaderboardRow
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.stores.AgentEntitlementsStore
import com.wagerproof.core.stores.AgentsStore
import com.wagerproof.core.stores.FavoriteAgentsStore
import com.wagerproof.core.stores.LeaderboardStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.TopAgentPicksFeedStore

internal const val BOARD_PREVIEW = 3
internal const val PICKS_PREVIEW = 5

/**
 * The start of the Leaderboard and Top Picks feeds, below the roster. They read
 * the same stores as the full views, so "View all" opens on the same ranking.
 */
internal fun LazyListScope.rosterDiscovery(
    leaderboard: LeaderboardStore,
    topPicks: TopAgentPicksFeedStore,
    favorites: FavoriteAgentsStore,
    entitlements: AgentEntitlementsStore,
    onOpenTab: (AgentsStore.InnerTab) -> Unit,
    onOpenAgent: (String) -> Unit,
    onRetryBoard: () -> Unit,
    onRetryPicks: () -> Unit,
) {
    item("board-header") {
        DiscoveryHeader(AgentsStore.InnerTab.Leaderboard, boardDetail(leaderboard), onOpenTab)
    }
    val entries = leaderboard.entries.take(BOARD_PREVIEW)
    if (entries.isEmpty()) {
        item("board-status") { DiscoveryStatus(leaderboard.loadState, "No agents in this ranking yet.", onRetryBoard) }
    } else {
        itemsIndexed(entries, key = { _, entry -> "board-${entry.id}" }) { index, entry ->
            LeaderboardRow(
                entry = entry, rank = index + 1, lockStats = !entitlements.canViewAgentPicks,
                isEntitlementsLoading = entitlements.isLoading, isBottomMode = leaderboard.isBottomMode,
                onTap = { onOpenAgent(entry.avatarId) }, modifier = Modifier.padding(horizontal = 18.dp),
            )
        }
    }

    item("top-header") { DiscoveryHeader(AgentsStore.InnerTab.TopPicks, topPicks.filterMode.label, onOpenTab) }
    if (!entitlements.canViewAgentPicks) {
        item("top-locked") { AgentPicksLocked() }
        return
    }
    val sections = topPicks.sections.take(PICKS_PREVIEW)
    if (sections.isEmpty()) {
        item("top-status") { DiscoveryStatus(topPicks.loadState, "No picks in this group yet.", onRetryPicks) }
    } else {
        // One agent can head two sections, so its id alone is not a unique key.
        // Unlike the full feed, nothing here asks for the next page.
        itemsIndexed(sections, key = { index, section -> "top-$index-${section.id}" }) { _, section ->
            AgentSectionView(
                section = section, loadingPickId = null, isFavorite = favorites.isFavorite(section.agentId),
                onAgentTap = { onOpenAgent(section.agentId) },
                onFavoriteToggle = { favorites.toggle(section.agentId) },
                onPickTap = { onOpenAgent(it.avatarId) },
            )
        }
    }
}

private fun boardDetail(store: LeaderboardStore): String = listOfNotNull(
    store.sortMode.label, store.timeframe.label, "10+ picks".takeIf { store.excludeUnder10Picks },
).joinToString(" · ")

@Composable
private fun DiscoveryHeader(tab: AgentsStore.InnerTab, detail: String, onOpen: (AgentsStore.InnerTab) -> Unit) {
    Row(
        Modifier.fillMaxWidth().testTag("agents.viewAll.${tab.raw}")
            .clickable(role = Role.Button, onClickLabel = "View all ${tab.label}") { onOpen(tab) }
            .padding(start = 18.dp, end = 18.dp, top = 18.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(tab.label, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = AppColors.appTextPrimary)
            Text(detail, fontSize = 12.sp, color = AppColors.appTextSecondary)
        }
        Text("View all", fontSize = 15.sp, fontWeight = FontWeight.Medium, color = AppColors.appTextSecondary)
        Icon(AppIcon.CHEVRON_RIGHT.imageVector, null, tint = AppColors.appTextSecondary, modifier = Modifier.size(20.dp))
    }
}

@Composable
private fun DiscoveryStatus(state: LoadState, empty: String, onRetry: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 18.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        when (state) {
            is LoadState.Loaded -> Text(empty, fontSize = 15.sp, color = AppColors.appTextSecondary)
            is LoadState.Failed -> {
                Text("Couldn’t load this section.", Modifier.weight(1f), fontSize = 15.sp, color = AppColors.appTextSecondary)
                TextButton(onClick = onRetry) { Text("Retry", color = AppColors.appPrimary) }
            }
            else -> Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.size(22.dp), color = AppColors.appTextSecondary, strokeWidth = 2.dp)
            }
        }
    }
}
