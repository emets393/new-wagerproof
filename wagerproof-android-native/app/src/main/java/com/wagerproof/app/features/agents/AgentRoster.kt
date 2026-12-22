package com.wagerproof.app.features.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.components.SkeletonBlock
import com.wagerproof.core.design.components.SkeletonCircle
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.models.AgentWithPerformance
import com.wagerproof.core.stores.FollowedAgentsStore
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.time.format.FormatStyle
import kotlin.math.roundToInt

internal data class AgentRoster(
    val featured: List<AgentWithPerformance>,
    val rows: List<AgentWithPerformance>,
    val following: List<FollowedAgentsStore.FollowedAgent>,
)

/** The search field being open (even before typing) puts every match in the list. */
internal fun agentRoster(
    sorted: List<AgentWithPerformance>,
    follows: List<FollowedAgentsStore.FollowedAgent>,
    listOnly: Boolean,
    search: String?,
): AgentRoster {
    val query = search.orEmpty().trim()
    fun matches(name: String, sports: List<AgentSport>) =
        name.contains(query, ignoreCase = true) || sports.any { it.label.contains(query, ignoreCase = true) }

    val owned = sorted.filter { matches(it.agent.name, it.agent.preferredSports) }
    val featuredCount = if (listOnly || search != null) 0 else 3
    return AgentRoster(
        featured = owned.take(featuredCount),
        rows = owned.drop(featuredCount),
        following = follows.filter { matches(it.name, it.preferredSports) },
    )
}

internal fun AgentWithPerformance.rosterSummary(sortOption: AgentSortOption = AgentSortOption.WinRate): String {
    if (!agent.isActive) return "Paused"
    val p = performance ?: return if (agent.lastGeneratedAt.isNullOrBlank()) "No record yet" else "Picks available"
    val settled = p.wins + p.losses
    if (settled <= 0) {
        return when {
            p.pushes > 0 -> p.recordLabel
            p.totalPicks > 0 -> "No decisions yet"
            else -> "No record yet"
        }
    }
    val metric = when (sortOption) {
        AgentSortOption.Units -> p.netUnitsLabel
        AgentSortOption.Streak -> if (p.currentStreak == 0) "—" else p.currentStreakLabel
        else -> "${(100.0 * p.wins / settled).roundToInt()}%"
    }
    return "${p.recordLabel} · $metric"
}

internal fun List<AgentSport>.sportSummary(): String =
    take(2).joinToString(", ") { it.label } + if (size > 2) " +${size - 2}" else ""

internal fun activityLabel(
    timestamp: String,
    zone: ZoneId = ZoneId.systemDefault(),
    today: LocalDate = LocalDate.now(zone),
): String? {
    val time = try {
        OffsetDateTime.parse(timestamp).atZoneSameInstant(zone)
    } catch (_: DateTimeParseException) {
        return null
    }
    val date = time.toLocalDate()
    return when {
        date == today -> time.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))
        date == today.minusDays(1) -> "Yesterday"
        else -> time.format(DateTimeFormatter.ofPattern("MMM d"))
    }
}

/** One interaction contract for featured agents, list rows and public search results. */
@Composable
internal fun RosterAgent(
    row: AgentWithPerformance,
    unread: Boolean,
    onTap: (() -> Unit)?,
    modifier: Modifier = Modifier,
    onLongPress: (() -> Unit)? = null,
    sortOption: AgentSortOption = AgentSortOption.WinRate,
    pinned: Boolean = false,
    featured: Boolean = false,
    refreshing: Boolean = false,
    done: Boolean = false,
) {
    val haptics = LocalHapticFeedback.current
    val clickable = if (onTap == null) modifier else modifier
        .background(AppColors.appSurface)
        .combinedClickable(
            role = Role.Button,
            onClick = {
                haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                onTap()
            },
            onLongClickLabel = if (onLongPress == null) null else "Manage agent",
            onLongClick = onLongPress,
        )
    val agent = row.agent
    val sprite = LocalAgentForms.current[agent.id]?.spriteIndex ?: agent.spriteIndex
    if (featured) {
        Column(
            clickable.padding(horizontal = 2.dp, vertical = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            AgentMascot(
                sprite, agent.avatarColor, 84.dp, pinned, unread,
                paused = !agent.isActive, refreshing = refreshing, lastGeneratedAt = agent.lastGeneratedAt,
                identity = agent.id, floating = true, done = done,
            )
            Spacer(Modifier.height(12.dp))
            Text(
                agent.name, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Medium,
                color = AppColors.appTextPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            Text(
                row.rosterSummary(sortOption), modifier = Modifier.padding(top = 3.dp), fontSize = 13.sp, lineHeight = 18.sp,
                color = AppColors.appTextSecondary, textAlign = TextAlign.Center,
            )
        }
    } else {
        Row(
            clickable.fillMaxWidth().heightIn(min = 82.dp).padding(vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            AgentMascot(
                sprite, agent.avatarColor, 52.dp, pinned, unread,
                paused = !agent.isActive, refreshing = refreshing, lastGeneratedAt = agent.lastGeneratedAt,
                identity = agent.id, done = done,
            )
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(
                    agent.name, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.Medium,
                    color = AppColors.appTextPrimary, maxLines = 2, overflow = TextOverflow.Ellipsis,
                )
                val sports = agent.preferredSports.sportSummary()
                val summary = row.rosterSummary(sortOption)
                Text(
                    if (sports.isBlank()) summary else "$sports · $summary",
                    color = AppColors.appTextSecondary, fontSize = 15.sp, lineHeight = 20.sp,
                )
            }
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(5.dp)) {
                agent.lastGeneratedAt?.let { activityLabel(it) }?.let { label ->
                    Text(
                        label, color = AppColors.appTextSecondary, fontSize = 14.sp, lineHeight = 18.sp,
                        modifier = Modifier.semantics { contentDescription = "Last picks $label" },
                    )
                }
                AgentTrendChart(agent.id)
            }
        }
    }
}

@Composable
internal fun AgentRosterShimmer(showFeatured: Boolean) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 16.dp)) {
        if (showFeatured) {
            Row(Modifier.fillMaxWidth()) {
                repeat(3) {
                    Column(
                        Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        SkeletonCircle(84.dp)
                        SkeletonBlock(height = 14.dp, width = 80.dp)
                        SkeletonBlock(height = 12.dp, width = 56.dp)
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
        repeat(5) {
            Row(Modifier.height(82.dp), verticalAlignment = Alignment.CenterVertically) {
                SkeletonCircle(52.dp)
                Spacer(Modifier.width(14.dp))
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SkeletonBlock(height = 16.dp, width = 114.dp)
                    SkeletonBlock(height = 14.dp, width = 174.dp)
                }
            }
        }
    }
}
