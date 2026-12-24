package com.wagerproof.app.features.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.components.AgentDetailAction
import com.wagerproof.app.features.agents.components.AgentPickFocusView
import com.wagerproof.app.features.agents.components.PickHistorySheet
import com.wagerproof.app.features.agents.creation.AgentBuilderScreen
import com.wagerproof.app.features.agents.creation.AgentCreationPreflight
import com.wagerproof.app.features.agents.creation.runAgentCreationPreflight
import com.wagerproof.app.features.paywall.LocalFeatureGatePreview
import com.wagerproof.app.features.paywall.TieredAccessGate
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.SubscriptionTier
import com.wagerproof.core.services.AgentChatService
import com.wagerproof.core.stores.AgentCreationStore
import com.wagerproof.core.stores.AgentEntitlementsStore
import com.wagerproof.core.stores.AgentPickAuditStore
import com.wagerproof.core.stores.AgentPicksSeenStore
import com.wagerproof.core.stores.AuthStore
import com.wagerproof.core.stores.LoadState
import kotlinx.coroutines.launch

/**
 * Read-only public agent detail with a Follow / Unfollow CTA + responsible-
 * gambling disclaimer. iOS `PublicAgentDetailView`. Mirrors the owner detail
 * layout exactly minus the generation / autopilot / settings chrome.
 */
@Composable
fun PublicAgentDetailScreen(agentId: String, modifier: Modifier = Modifier) {
    TieredAccessGate(SubscriptionTier.PRO, "Agent Picks") {
        AgentMotionProvider(enabled = !LocalFeatureGatePreview.current) {
            PublicAgentDetailScreenContent(agentId, modifier)
        }
    }
}

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun PublicAgentDetailScreenContent(agentId: String, modifier: Modifier = Modifier) {
    val featurePreview = LocalFeatureGatePreview.current
    val graph = appGraph()
    val auth = graph.auth
    val proAccess = graph.proAccess
    val scope = rememberCoroutineScope()
    val nav = LocalAppNavigator.current

    val entitlements = AgentEntitlementsStore(proAccess)
    // Shares the app-scoped registry with the owner surface (and with the
    // Following rail's Copy build), so opening an agent twice reuses one store
    // instead of leaking a fresh SupervisorJob per visit.
    val store = remember(agentId) { graph.agentDetailStores.store(agentId) }
    val auditStore = remember { AgentPickAuditStore() }

    var isFollowing by remember { mutableStateOf(false) }
    var followBusy by remember { mutableStateOf(false) }
    var showHistorySheet by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var focusStartIndex by remember { mutableStateOf<Int?>(null) }
    var isRefreshing by remember { mutableStateOf(false) }
    // "Copy build" hosts the pixelwave builder full-screen over this page,
    // matching iOS's `.fullScreenCover` rather than a nav push (there is no
    // AppRoute that carries a seed draft).
    var copyDraft by remember { mutableStateOf<AgentCreationStore.Draft?>(null) }
    var copyBuildBusy by remember { mutableStateOf(false) }

    val currentUserId = (auth.phase as? AuthStore.Phase.Authenticated)?.userId?.lowercase()
    val agent: Agent? = store.snapshot?.agent
    val isOwnAgent = currentUserId != null && agent?.userId?.lowercase() == currentUserId
    val canSeePicks = entitlements.canViewAgentPicks || isOwnAgent
    val agentTint = agent?.let { AgentColorPalette.primary(it.avatarColor) } ?: AppColors.brandGreenBright

    val historyReloadKey = "$agentId-$canSeePicks-$isOwnAgent-${currentUserId ?: ""}"
    LaunchedEffect(historyReloadKey) {
        if (featurePreview || store.isVisualFixture) return@LaunchedEffect
        // Registry-scoped store: `snapshot` may survive from a previous visit, so
        // re-fetch on entry rather than rendering yesterday's picks. A live
        // generation poll owns the snapshot while it runs.
        if (!store.hasRunInFlight) store.refreshSnapshot()
        store.isFollowingFromSnapshot?.let { isFollowing = it }
        if (canSeePicks) {
            store.loadHistory(isOwner = isOwnAgent)
            store.loadPerformancePicks(isOwner = isOwnAgent)
        }
        // Visiting the agent clears its unread dot on the Following rail —
        // without this the dot never goes away (iOS PublicAgentDetailView:116).
        AgentPicksSeenStore.markSeen(agentId, store.snapshot?.agent?.lastGeneratedAt)
    }

    suspend fun toggleFollow() {
        val userId = currentUserId
        if (userId == null) {
            errorMessage = "Sign in to follow agents."
            return
        }
        followBusy = true
        val next = !isFollowing
        isFollowing = next
        try {
            AgentChatService.setFollow(userId, agentId, next)
            // Refresh the SHARED follow list so the My Agents rail reflects this
            // immediately instead of waiting for a manual pull-to-refresh.
            // Unfollow drops the row locally first so the rail doesn't lag the tap.
            if (!next) graph.followedAgents.removeLocally(agentId)
            graph.followedAgents.refresh()
        } catch (e: Throwable) {
            isFollowing = !next
            errorMessage = e.message ?: "Something went wrong."
        } finally {
            followBusy = false
        }
    }

    suspend fun refreshDetail() {
        if (store.isVisualFixture) return
        isRefreshing = true
        try {
            store.refreshSnapshot()
            store.isFollowingFromSnapshot?.let { isFollowing = it }
            if (canSeePicks) {
                store.loadHistory(isOwner = isOwnAgent)
                store.loadPerformancePicks(isOwner = isOwnAgent)
            }
        } finally {
            isRefreshing = false
        }
    }

    Box(modifier.fillMaxSize().background(AgentDetailBase)) {
        when {
            agent != null -> AgentDetailScaffold(
                agent = agent, store = store, public = true, userId = currentUserId,
                canSeePicks = canSeePicks, accent = agentTint, isRefreshing = isRefreshing,
                onRefresh = { scope.launch { refreshDetail() } },
                onHistory = { showHistorySheet = true },
                onTapItem = { focusStartIndex = it },
                controls = {
                    if (isOwnAgent) {
                        OwnAgentBanner()
                    } else {
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Box(Modifier.weight(1f)) {
                                FollowButton(isFollowing, followBusy) { scope.launch { toggleFollow() } }
                            }
                            Box(Modifier.weight(1f)) {
                                CopyBuildButton(busy = copyBuildBusy) {
                                    if (copyBuildBusy) return@CopyBuildButton
                                    scope.launch {
                                        copyBuildBusy = true
                                        try {
                                            when (
                                                val preflight = runAgentCreationPreflight(
                                                    currentUserId,
                                                    graph.agents,
                                                    entitlements,
                                                )
                                            ) {
                                                AgentCreationPreflight.Allowed -> {
                                                    copyDraft = AgentCreationStore.Draft.copying(
                                                        fromPublicAgent = agent,
                                                    )
                                                }
                                                is AgentCreationPreflight.Blocked -> {
                                                    errorMessage = preflight.message
                                                }
                                            }
                                        } finally {
                                            copyBuildBusy = false
                                        }
                                    }
                                }
                            }
                        }
                    }
                },
                disclaimer = { Disclaimer(Modifier.padding(horizontal = 20.dp, vertical = 12.dp)) },
            )

            else -> AgentDetailStateScaffold {
                PublicAgentStatus(
                    loading = store.snapshotLoadState is LoadState.Loading || store.snapshotLoadState is LoadState.Idle,
                    message = (store.snapshotLoadState as? LoadState.Failed)?.message,
                    onRetry = { scope.launch { refreshDetail() } },
                )
            }
        }

        focusStartIndex?.let { start ->
            AgentPickFocusView(
                agent = agent,
                // todaysBetItems, NOT activeBetItems: the public page's rail shows
                // today only, so the focus pager must share that index space or a
                // tap lands on the wrong ticket (iOS PublicAgentDetailView:143).
                items = store.todaysBetItems,
                accent = agentTint,
                startIndex = start,
                printIntro = false,
                onAudit = { pick -> auditStore.present(pick) },
                onClose = { focusStartIndex = null },
            )
        }

        // Copy build — full-screen over this page (iOS uses a fullScreenCover
        // for the same reason: the builder owns its own chrome + pixelwave).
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

    if (auditStore.isPresented) {
        auditStore.selectedPick?.let { pick ->
            AgentPickPayloadAuditSheet(pick = pick, payload = auditStore.payload, onDismiss = { auditStore.dismiss() })
        }
    }

    if (showHistorySheet) {
        PickHistorySheet(
            items = store.fullBetHistory,
            agentName = agent?.name ?: "Agent",
            agentColor = agentTint,
            onDismiss = { showHistorySheet = false },
        )
    }

    errorMessage?.let { msg ->
        AlertDialog(
            onDismissRequest = { errorMessage = null },
            title = { Text("Error") },
            text = { Text(msg) },
            confirmButton = { TextButton(onClick = { errorMessage = null }) { Text("OK") } },
            containerColor = AppColors.appSurfaceElevated,
        )
    }
}

@Composable
private fun FollowButton(isFollowing: Boolean, busy: Boolean, onClick: () -> Unit) {
    AgentDetailAction(
        if (isFollowing) "Following" else "Follow",
        if (isFollowing) Icons.Outlined.Check else Icons.Outlined.Add, onClick,
        busy = busy, primary = !isFollowing,
    )
}

@Composable
private fun CopyBuildButton(busy: Boolean, onClick: () -> Unit) {
    AgentDetailAction(if (busy) "Checking…" else "Copy build", Icons.Outlined.ContentCopy, onClick, busy = busy)
}

@Composable
private fun OwnAgentBanner() {
    Row(
        Modifier
            .fillMaxWidth()
            .background(AppColors.appWin.copy(alpha = 0.1f), RoundedCornerShape(12.dp))
            .padding(12.dp),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(agentSymbol("person.crop.circle.badge.checkmark"), contentDescription = null, tint = AppColors.appWin, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text("This is your agent", color = AppColors.appWin, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun Disclaimer(modifier: Modifier = Modifier) {
    // 0.7 alpha over the whole row (iOS PublicAgentDetailView:467) — the legal
    // line sits under the content, not beside it.
    Row(modifier.fillMaxWidth().alpha(0.7f), verticalAlignment = Alignment.Top) {
        Icon(agentSymbol("info.circle"), contentDescription = null, tint = AppColors.appTextSecondary, modifier = Modifier.size(12.dp))
        Spacer(Modifier.width(6.dp))
        Text(
            "AI agents analyze data — they do not constitute betting advice. Verify independently and wager responsibly.",
            color = AppColors.appTextSecondary,
            fontSize = 11.sp,
        )
    }
}

@Composable
private fun PublicAgentStatus(loading: Boolean, message: String?, onRetry: () -> Unit) {
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        AgentStatusGlyph(blocked = !loading)
        if (loading) return@Column
        Spacer(Modifier.height(12.dp))
        Text(if (message == null) "Agent not found" else "Couldn't load this agent", color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        message?.let {
            Spacer(Modifier.height(4.dp))
            Text(it, color = AppColors.appTextSecondary, fontSize = 13.sp)
            TextButton(onClick = onRetry) { Text("Try Again") }
        }
    }
}
