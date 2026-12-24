package com.wagerproof.app.features.agents

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.SportsFootball
import androidx.compose.material.icons.rounded.SportsBasketball
import androidx.compose.material.icons.rounded.SportsBaseball
import androidx.compose.material3.Icon
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.layout.size
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.CornerRadius
import com.wagerproof.app.di.appGraph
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateOf
import com.wagerproof.core.stores.AgentPicksSeenStore
import kotlinx.coroutines.delay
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
    pins: List<String> = sorted.take(3).map { it.id },
): AgentRoster {
    val query = search.orEmpty().trim()
    fun matches(name: String, sports: List<AgentSport>) =
        name.contains(query, ignoreCase = true) || sports.any { it.label.contains(query, ignoreCase = true) }

    val owned = sorted.filter { matches(it.agent.name, it.agent.preferredSports) }
    val featured = if (listOnly || search != null) emptyList() else pins.distinct().mapNotNull { id ->
        owned.find { it.id == id } ?: follows.find { it.avatarId == id }?.agentWithPerformance
    }.take(6)
    val visible = featured.map { it.id }.toSet()
    return AgentRoster(
        featured = featured,
        rows = owned.filterNot { it.id in visible },
        following = follows.filter { it.avatarId !in visible && matches(it.name, it.preferredSports) },
    )
}

internal fun movePinned(ids: List<String>, id: String, delta: Int): List<String> {
    val index = ids.indexOf(id)
    if (index < 0) return ids
    return ids.toMutableList().apply {
        removeAt(index)
        add((index + delta).coerceIn(0, size), id)
    }
}

internal fun weeklyRate(wins: Int, losses: Int): String =
    if (wins + losses == 0) "—" else ((100.0 * wins / (wins + losses)).roundToInt().toString() + "%")

@Composable
private fun FollowMark() {
    val accent = AppColors.appPrimary
    val surface = AppColors.appSurface
    Canvas(Modifier.size(18.dp, 15.dp).semantics { contentDescription = "Following" }) {
        val u = size.width / 20f
        drawCircle(accent.copy(alpha = .5f), u * 5.5f, Offset(u * 5.5f, u * 6.5f))
        drawRoundRect(surface, Offset(u * 5, u * 2), Size(u * 16, u * 14), CornerRadius(6 * u))
        drawRoundRect(accent, Offset(u * 6, u * 3), Size(u * 14, u * 12), CornerRadius(5 * u))
        for (x in listOf(10, 14)) drawRoundRect(surface, Offset(u * x, u * 6), Size(u * 2, u * 5), CornerRadius(u))
    }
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
        else -> return p.recordLabel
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
    followed: Boolean = false,
    compactPins: Boolean = false,
    latestPick: String? = null,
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
    val visibleSince = remember(agent.id) { System.currentTimeMillis() }
    val nod = remember(agent.id) { mutableStateOf(false) }
    val clock = LocalAgentClock.current
    LaunchedEffect(agent.id, latestPick, agent.isActive) {
        if (!agent.isActive || latestPick == null || !AgentPicksSeenStore.hasUnread(agent.id, latestPick)) return@LaunchedEffect
        val created = runCatching { OffsetDateTime.parse(latestPick).toInstant().toEpochMilli() }.getOrNull()
            ?: return@LaunchedEffect
        if (clock.claimArrival(agent.id, created, visibleSince, clock.time.longValue)) {
            nod.value = true
            try { delay(1230) } finally { nod.value = false }
        }
    }
    val crown = appGraph().agentsLeaderboard.crownRanks[agent.id.lowercase()]
    val sprite = LocalAgentForms.current[agent.id]?.spriteIndex ?: agent.spriteIndex
    if (featured) {
        Column(
            clickable.padding(horizontal = 2.dp, vertical = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            AgentMascot(
                sprite, agent.avatarColor, if (compactPins) 68.dp else 84.dp, false, unread,
                crownRank = crown, paused = !agent.isActive, action = if (nod.value && agent.isActive) AgentAction.Nod else null,
                identity = agent.id, floating = true, done = done,
            )
            Spacer(Modifier.height(12.dp))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (followed) FollowMark()
                    Text(
                agent.name, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Medium,
                color = AppColors.appTextPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
                }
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
                crownRank = crown, paused = !agent.isActive, action = if (nod.value && agent.isActive) AgentAction.Nod else null,
                identity = agent.id, done = done,
            )
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (followed) FollowMark()
                    Text(
                    agent.name, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.Medium,
                    color = AppColors.appTextPrimary, maxLines = 2, overflow = TextOverflow.Ellipsis,
                )
                }
                AgentRecord(agent.preferredSports, row.rosterSummary(sortOption))
            }
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(5.dp)) {
                val days = LocalAgentForms.current[agent.id]?.days.orEmpty()
                val rate = weeklyRate(days.sumOf { it.wins }, days.sumOf { it.losses })
                Text("L7D $rate", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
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

@Composable
internal fun AgentRecord(sports: List<AgentSport>, record: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy((-5).dp)) {
            sports.forEach { sport ->
                val (icon, tint) = when (sport) {
                    AgentSport.NFL -> Icons.Rounded.SportsFootball to Color(0xFFB57A54)
                    AgentSport.CFB -> Icons.Rounded.SportsFootball to Color(0xFFD54F61)
                    AgentSport.NBA -> Icons.Rounded.SportsBasketball to Color(0xFFE88832)
                    AgentSport.NCAAB -> Icons.Rounded.SportsBasketball to Color(0xFF7774DB)
                    AgentSport.MLB -> Icons.Rounded.SportsBaseball to Color(0xFF508FEC)
                }
                Box(Modifier.size(22.dp).background(AppColors.appSurfaceMuted, CircleShape)
                    .border(1.5.dp, AppColors.appSurface, CircleShape), contentAlignment = Alignment.Center) {
                    Icon(icon, sport.label, tint = tint, modifier = Modifier.size(14.dp))
                }
            }
        }
        Text(record, fontSize = 15.sp, lineHeight = 20.sp, color = AppColors.appTextSecondary)
    }
}
