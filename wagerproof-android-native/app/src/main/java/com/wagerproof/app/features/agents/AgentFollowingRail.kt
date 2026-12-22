package com.wagerproof.app.features.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.components.RowSwipeAction
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentSpriteIndex
import com.wagerproof.core.stores.AgentPicksSeenStore
import com.wagerproof.core.stores.FollowedAgentsStore
import kotlin.math.abs

/** Streaks below this magnitude aren't worth a badge (iOS uses the same cutoff). */
private const val STREAK_BADGE_THRESHOLD = 5

/** The public rail and search matches always route to read-only detail. */
internal fun LazyListScope.followingAgents(
    follows: List<FollowedAgentsStore.FollowedAgent>,
    unreadToken: Int,
    onOpenAgent: (String) -> Unit,
    onSeeAll: () -> Unit,
    showRows: Boolean,
) {
    if (follows.isEmpty()) return
    item("following-header") {
        Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                "Following", fontSize = 16.sp, fontWeight = FontWeight.Medium,
                color = AppColors.appTextPrimary, modifier = Modifier.weight(1f),
            )
            Text(
                "See All", fontSize = 15.sp, color = AppColors.appTextSecondary,
                modifier = Modifier.clickable(onClick = onSeeAll)
                    .semantics { contentDescription = "See all followed agents" }.padding(vertical = 14.dp),
            )
        }
    }
    if (showRows) {
        items(follows, key = { "follow-${it.avatarId}" }) { followed ->
            RosterAgent(
                row = followed.agentWithPerformance,
                unread = hasUnreadPicks(followed, unreadToken),
                onTap = { onOpenAgent(followed.avatarId) },
                modifier = Modifier.padding(horizontal = 18.dp),
            )
        }
    } else {
        item("following-rail") {
            LazyRow(
                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(follows, key = { it.avatarId }) { followed ->
                    FollowedAgentTile(followed, unreadToken) { onOpenAgent(followed.avatarId) }
                }
            }
        }
    }
}

@Composable
private fun FollowedAgentTile(
    followed: FollowedAgentsStore.FollowedAgent,
    unreadToken: Int,
    onTap: () -> Unit,
) {
    val hasUnread = hasUnreadPicks(followed, unreadToken)
    val streak = followed.performance?.currentStreak ?: 0
    Column(
        Modifier.width(80.dp).clickable(onClick = onTap),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(Modifier.size(52.dp)) {
            AgentMascot(
                sprite = LocalAgentForms.current[followed.avatarId]?.spriteIndex ?: AgentSpriteIndex.forSeed(followed.avatarId),
                avatarColor = followed.avatarColor,
                diameter = 52.dp,
                identity = followed.avatarId,
                lastGeneratedAt = followed.lastGeneratedAt,
                unread = hasUnread,
            )
            if (abs(streak) >= STREAK_BADGE_THRESHOLD) {
                StreakBadge(streak, Modifier.align(Alignment.CenterStart).offset(x = (-10).dp))
            }
        }
        Text(
            followed.name,
            color = AppColors.appTextPrimary,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

/** Hot/cold run badge — 🔥 for a win streak, 🧊 for a losing one. */
@Composable
private fun StreakBadge(streak: Int, modifier: Modifier = Modifier) {
    val edge = if (streak > 0) Color(0xFFF97316) else Color(0xFF38BDF8)
    Row(
        modifier
            .clip(CircleShape)
            .background(Color.Black.copy(alpha = 0.82f))
            .border(1.dp, edge.copy(alpha = 0.8f), CircleShape)
            .padding(horizontal = 5.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Text(if (streak > 0) "🔥" else "🧊", fontSize = 10.sp)
        Text("${abs(streak)}", color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.Black)
    }
}

/**
 * "See All" sheet: the full follow list as [RosterAgent]s with the same swipe
 * actions iOS offers — leading Copy build / Details, trailing Unfollow.
 *
 * Opens at the partial (medium) detent with the drag handle showing, matching
 * iOS's `.presentationDetents([.medium, .large])` + drag indicator
 * (AgentsView.swift:756-758), and carries a Done button like iOS's
 * confirmationAction toolbar item (:750-754).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FollowingSheet(
    follows: List<FollowedAgentsStore.FollowedAgent>,
    unreadToken: Int,
    onOpenAgent: (String) -> Unit,
    onCopyBuild: (String) -> Unit,
    onUnfollow: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = false),
        containerColor = AppColors.appSurface,
    ) {
        // Full-height content is what makes the partially-expanded detent
        // reachable — a wrap-height sheet snaps straight to expanded.
        Column(Modifier.fillMaxWidth().fillMaxHeight()) {
            Box(
                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    "Following",
                    color = AppColors.appTextPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center,
                )
                Text(
                    "Done",
                    color = AppColors.appPrimary,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier
                        .align(Alignment.CenterEnd)
                        .clickable(onClick = onDismiss)
                        .padding(horizontal = 4.dp, vertical = 4.dp),
                )
            }
            Spacer(Modifier.height(8.dp))
            LazyColumn(Modifier.fillMaxWidth()) {
                items(follows, key = { it.avatarId }) { followed ->
                    AgentSwipeRow(
                        leadingActions = listOf(
                            RowSwipeAction("copy", "Copy", "doc.on.doc", Color(0xFF6366F1)) {
                                onCopyBuild(followed.avatarId)
                            },
                            RowSwipeAction("details", "Details", "info.circle", Color(0xFF0EA5E9)) {
                                onOpenAgent(followed.avatarId)
                            },
                        ),
                        trailingActions = listOf(
                            RowSwipeAction("unfollow", "Unfollow", "person.badge.minus", AppColors.appLoss) {
                                onUnfollow(followed.avatarId)
                            },
                        ),
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 5.dp),
                    ) {
                        RosterAgent(
                            row = followed.agentWithPerformance,
                            unread = hasUnreadPicks(followed, unreadToken),
                            onTap = { onOpenAgent(followed.avatarId) },
                        )
                    }
                }
                item { Spacer(Modifier.height(24.dp)) }
            }
        }
    }
}

/**
 * Unread state for a followed agent. [unreadToken] is read (and discarded) so a
 * bump after a detail visit recomposes these rows — `AgentPicksSeenStore` is
 * SharedPreferences-backed and therefore not observable on its own.
 */
@Composable
private fun hasUnreadPicks(followed: FollowedAgentsStore.FollowedAgent, unreadToken: Int): Boolean {
    @Suppress("UNUSED_EXPRESSION") unreadToken
    return AgentPicksSeenStore.hasUnread(followed.avatarId, followed.lastGeneratedAt)
}
