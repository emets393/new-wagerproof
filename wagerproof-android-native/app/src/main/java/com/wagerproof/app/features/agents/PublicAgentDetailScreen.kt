package com.wagerproof.app.features.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.components.AgentDetailAction
import com.wagerproof.app.features.agents.components.AgentPausedLabel
import com.wagerproof.app.features.agents.components.AgentPickFeedbackCard
import com.wagerproof.app.features.agents.components.AgentTicketFocus
import com.wagerproof.app.features.agents.components.PickHistorySheet
import com.wagerproof.app.features.agents.creation.AgentBuilderScreen
import com.wagerproof.app.features.agents.creation.AgentCreationPreflight
import com.wagerproof.app.features.agents.creation.runAgentCreationPreflight
import com.wagerproof.app.features.agents.sheets.AgentSharePreview
import com.wagerproof.app.features.agents.sheets.AgentShareSheet
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.services.AgentChatService
import com.wagerproof.core.stores.AgentCreationStore
import com.wagerproof.core.stores.AgentEntitlementsStore
import com.wagerproof.core.stores.AgentPicksSeenStore
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.LoadState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/**
 * Someone else's agent: the owner's page without its review, schedule and
 * settings controls, plus Follow and Copy build. iOS `PublicAgentDetailView`.
 */
@Composable
fun PublicAgentDetailScreen(agentId: String, modifier: Modifier = Modifier) {
    TieredAccessGate(SubscriptionTier.PRO, "Agent Picks") {
        AgentMotionProvider(enabled = !LocalFeatureGatePreview.current) {
            PublicAgentDetail(agentId, modifier)
        }
    }
}

@Composable
private fun PublicAgentDetail(agentId: String, modifier: Modifier) {
    val graph = appGraph()
    val scope = rememberCoroutineScope()
    val nav = LocalAppNavigator.current
    val entitlements = AgentEntitlementsStore(graph.proAccess)
    // Shares the app-scoped registry with the owner surface (and with the
    // Following rail's Copy build), so opening an agent twice reuses one store
    // instead of leaking a fresh SupervisorJob per visit.
    val store = remember(agentId) { graph.agentDetailStores.store(agentId) }
    val offline = LocalFeatureGatePreview.current || store.isVisualFixture

    val currentUserId = (graph.auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase()
    val latestUserId by rememberUpdatedState(currentUserId)
    var showHistorySheet by remember { mutableStateOf(false) }
    var sharing by remember { mutableStateOf<AgentSharePreview?>(null) }
    var notice by remember { mutableStateOf<AgentNotice?>(null) }
    // Fixed at the tap, so a refresh can't move the page under the reader.
    var focus by remember { mutableStateOf<Pair<List<AgentBetItem>, Int>?>(null) }
    var isRefreshing by remember { mutableStateOf(false) }
    // "Copy build" hosts the builder full-screen over this page, because no
    // route carries a seed draft.
    var copyDraft by remember { mutableStateOf<AgentCreationStore.Draft?>(null) }
    var copyBusy by remember { mutableStateOf(false) }
    var followBusy by remember { mutableStateOf(false) }
    /** The tapped state, until the shared follow list has confirmed it. */
    var followOverride by remember(agentId, currentUserId) { mutableStateOf<Boolean?>(null) }

    val agent: Agent? = store.snapshot?.agent
    val isOwnAgent = currentUserId != null && agent?.userId?.lowercase() == currentUserId
    val canSeePicks = entitlements.canViewAgentPicks || isOwnAgent
    val accent = agent?.let { AgentColorPalette.primary(it.avatarColor) } ?: AppColors.brandGreenBright
    val isFollowing = followOverride
        ?: followedIn(graph.followedAgents, agentId, currentUserId)
        ?: store.isFollowingFromSnapshot
        ?: false

    suspend fun loadHistory() = coroutineScope {
        if (canSeePicks) {
            launch { store.loadHistory(isOwner = isOwnAgent) }
            launch { store.loadPerformancePicks(isOwner = isOwnAgent) }
        }
    }

    var isFresh by remember(agentId, currentUserId) { mutableStateOf(false) }
    LaunchedEffect(agentId, canSeePicks, isOwnAgent, currentUserId, offline) {
        if (offline) return@LaunchedEffect
        // Registry-scoped store: its snapshot may survive from a previous visit, so
        // fetch on entry rather than showing yesterday's picks. A live generation
        // poll owns the snapshot while it runs.
        if (!isFresh && !store.hasRunInFlight) {
            store.refreshSnapshot()
            isFresh = store.snapshotLoadState == LoadState.Loaded
        }
        loadHistory()
        // Visiting clears the unread dot on the Following rail.
        AgentPicksSeenStore.markSeen(agentId, store.snapshot?.agent?.lastGeneratedAt)
    }

    fun refresh() {
        if (offline || isRefreshing) return
        scope.launch {
            isRefreshing = true
            try {
                store.refreshSnapshot()
                loadHistory()
            } finally {
                isRefreshing = false
            }
        }
    }

    fun toggleFollow() {
        if (followBusy) return
        val userId = currentUserId
        val next = !isFollowing
        if (offline) { followOverride = next; return }
        if (userId == null) {
            notice = AgentNotice("Sign in", "Sign in to follow agents.")
            return
        }
        followBusy = true
        followOverride = next
        scope.launch {
            try {
                AgentChatService.setFollow(userId, agentId, next)
                // The account can change while the request is in flight.
                if (latestUserId != userId) return@launch
                // Update the shared list, so the Following rail shows this at once.
                graph.followedAgents.bind(userId)
                if (!next) graph.followedAgents.removeLocally(agentId)
                graph.followedAgents.refresh()
                if (graph.followedAgents.loadState == LoadState.Loaded) followOverride = null
            } catch (cancellation: CancellationException) {
                throw cancellation
            } catch (error: Throwable) {
                if (latestUserId != userId) return@launch
                followOverride = null
                notice = AgentNotice(if (next) "Couldn’t follow agent" else "Couldn’t unfollow agent", error.message ?: "Something went wrong.")
            } finally {
                followBusy = false
            }
        }
    }

    fun copyBuild(source: Agent) {
        if (copyBusy || offline) return
        copyBusy = true
        scope.launch {
            try {
                when (val check = runAgentCreationPreflight(currentUserId, graph.agents, entitlements)) {
                    AgentCreationPreflight.Allowed -> copyDraft = AgentCreationStore.Draft.copying(fromPublicAgent = source)
                    is AgentCreationPreflight.Blocked -> notice = AgentNotice("Can’t copy this build", check.message)
                }
            } finally {
                copyBusy = false
            }
        }
    }

    Box(modifier.fillMaxSize().background(AgentDetailBase)) {
        if (agent == null) {
            AgentDetailStateScaffold {
                val load = store.snapshotLoadState
                val failed = load is LoadState.Failed
                // A loaded snapshot without an agent means it was deleted or made private.
                AgentLoadStatus(
                    failed || load == LoadState.Loaded, if (failed) "Couldn’t load agent" else "Agent not found",
                    onRetry = if (failed) ::refresh else null,
                )
            }
        } else {
            // Only today's tickets are public here. The owner's page also carries the weekly parlay.
            val tickets = if (canSeePicks) store.todaysBetItems else emptyList()
            AgentDetailScaffold(
                agent = agent, store = store, owner = false, canSeePicks = canSeePicks, accent = accent,
                todayItems = tickets, generating = false, isRefreshing = isRefreshing, onRefresh = ::refresh,
                onHistory = { showHistorySheet = true },
                onSelect = { items, index -> focus = items to index },
                onShare = if (isOwnAgent || agent.isPublic) ({ sharing = sharePreview(store, agent, canSeePicks) }) else null,
                canShare = store.snapshotLoadState == LoadState.Loaded,
                // Schedule and pause controls stay on the owner's page.
                status = if (agent.isActive) null else ({ AgentPausedLabel() }),
                controls = {
                    if (isOwnAgent) OwnProfileLabel() else Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        AgentDetailAction(
                            if (isFollowing) "Following" else "Follow", if (isFollowing) Icons.Outlined.Check else Icons.Outlined.Add,
                            ::toggleFollow, Modifier.weight(1f), busy = followBusy, primary = !isFollowing,
                        )
                        AgentDetailAction("Copy build", Icons.Outlined.ContentCopy, { copyBuild(agent) }, Modifier.weight(1f), busy = copyBusy)
                    }
                },
                today = { NoPicksYet("Check back after the next run.") },
                feedback = { AgentPickFeedbackCard(currentUserId, agent, tickets.ifEmpty { store.fullBetHistory.take(20) }) },
                footer = { Disclaimer() },
            )
        }

        copyDraft?.let { seed ->
            AgentBuilderScreen(
                modifier = Modifier.fillMaxSize(),
                initialDraft = seed,
                onCreated = { created ->
                    copyDraft = null
                    nav.popAgents()
                    nav.openAgentDetail(created.id, isPublic = false)
                },
                onCancel = { copyDraft = null },
            )
        }
    }

    focus?.let { (items, index) -> AgentTicketFocus(items, index, agent, accent) { focus = null } }
    sharing?.let { AgentShareSheet(it, onDismiss = { sharing = null }) }
    if (showHistorySheet) PickHistorySheet(AgentTally.items(store), agent, accent, ownerStore = null) { showHistorySheet = false }
    notice?.let { AgentNoticeDialog(it) { notice = null } }
}

/**
 * What the shared follow list knows. A partly loaded list can prove a follow,
 * but only a loaded one can rule it out. Null when it can't say.
 */
internal fun followedIn(follows: com.wagerproof.core.stores.FollowedAgentsStore, agentId: String, userId: String?): Boolean? {
    if (userId == null || !follows.userId.equals(userId, ignoreCase = true)) return null
    if (follows.follows.any { it.avatarId.equals(agentId, ignoreCase = true) }) return true
    return if (follows.loadState == LoadState.Loaded) false else null
}

@Composable
private fun OwnProfileLabel() {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 44.dp),
        horizontalArrangement = Arrangement.spacedBy(7.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Outlined.AccountCircle, null, Modifier.size(18.dp), tint = AppColors.appTextSecondary)
        Text("Your public profile", color = AppColors.appTextSecondary, fontSize = 15.sp)
    }
}

@Composable
private fun Disclaimer() {
    Row(Modifier.fillMaxWidth().alpha(0.7f), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.Top) {
        Icon(agentSymbol("info.circle"), contentDescription = null, tint = AppColors.appTextSecondary, modifier = Modifier.size(12.dp))
        Text(
            "AI agents analyze data — they do not constitute betting advice. Verify independently and wager responsibly.",
            color = AppColors.appTextSecondary, fontSize = 11.sp, lineHeight = 15.sp,
        )
    }
}
