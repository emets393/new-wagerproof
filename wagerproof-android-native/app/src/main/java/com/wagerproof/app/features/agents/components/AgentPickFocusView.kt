package com.wagerproof.app.features.agents.components

import com.wagerproof.core.services.AnalyticsService

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.app.nav.propOpener
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.stores.homefeed.PlayerPropRoute
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.PickFactor
import com.wagerproof.core.models.PickReasoning
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch

/** iOS renders the share card at 400 pt. */
private val SHARE_CARD_WIDTH = 400.dp

/** FIDELITY-WAIVER #203: iOS reads the device attitude, this reads the accelerometer. */
private const val MAX_TILT_DEGREES = 2f

/**
 * A sheet with one vertically scrolling ticket per horizontal page. A reason
 * opens its own page inside the same sheet. Port of iOS `AgentPickFocusView`.
 *
 * The set and its order are fixed when the sheet opens, so a check that adds
 * tickets underneath never changes the page being read.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AgentPickFocusView(
    items: List<AgentBetItem>,
    accent: Color,
    agent: Agent?,
    startIndex: Int = 0,
    onAudit: (AgentPick) -> Unit,
    onClose: () -> Unit,
) {
    val tickets = remember { items }
    if (tickets.isEmpty()) {
        // The host still thinks a ticket is open until this is called.
        LaunchedEffect(Unit) { onClose() }
        return
    }
    val context = LocalContext.current
    val haptics = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val graph = appGraph()
    val reviewPrompts = graph.reviewPrompts
    val reduceMotion = remember(context) { isReduceMotionEnabled(context) }
    val maker = remember(agent?.id, agent?.name, agent?.avatarColor, agent?.spriteIndex) { TicketAgent.of(agent) }
    val reasons = remember(maker) { mutableMapOf<String, PickReasoning>() }
    fun reasoning(item: AgentBetItem) = reasons.getOrPut(item.id) { PickReasoning.of(item, maker.name) }

    val pager = rememberPagerState(startIndex.coerceIn(tickets.indices)) { tickets.size }
    LaunchedEffect(pager.settledPage) {
        val ticket = tickets.getOrNull(pager.settledPage) ?: return@LaunchedEffect
        val relationship = when {
            agent == null -> "unknown"
            graph.agents.agents.any { it.agent.id == agent.id } -> "own"
            graph.followedAgents.follows.any { it.avatarId == agent.id } -> "followed"
            else -> "public"
        }
        when (ticket) {
            is AgentBetItem.Pick -> with(ticket.pick) {
                AnalyticsService.track("Pick Opened", mapOf("relationship" to relationship, "source" to "agent", "pick_id" to id,
                    "run_id" to ((aiAuditPayload as? kotlinx.serialization.json.JsonObject)?.get("run_id")
                        as? kotlinx.serialization.json.JsonPrimitive)?.content,
                    "agent_id" to avatarId, "sport" to sport.name.lowercase(), "market" to betType,
                    "result" to result.name.lowercase()))
            }
            is AgentBetItem.Parlay -> AnalyticsService.track("Parlay Opened", mapOf(
                "relationship" to relationship, "source" to "agent", "parlay_id" to ticket.parlay.id, "agent_id" to ticket.parlay.avatarId))
        }
        if (ticket.result.name != "PENDING") AnalyticsService.track("Pick Result Viewed", mapOf(
            "ticket_id" to ticket.id, "result" to ticket.result.name.lowercase()))
    }
    // The page of one factor, over the ticket it belongs to.
    var factorTicket by rememberSaveable { mutableStateOf<String?>(null) }
    var factorId by rememberSaveable { mutableIntStateOf(0) }
    var share by remember { mutableStateOf<AgentBetItem?>(null) }
    var shareToken by remember { mutableIntStateOf(0) }
    val motion = remember { PickTicketMotionState() }
    LaunchedEffect(factorTicket) {
        if (factorTicket != null) AnalyticsService.track("Pick Reasoning Expanded")
    }
    // The ticket can't be seen behind a factor, so it stops leaning there.
    TicketMotionSensor(motion, active = !reduceMotion && factorTicket == null)
    // Counts only once a share target is chosen, not when the chooser opens.
    val shareResult = rememberShareResultSender { AnalyticsService.track("Pick Shared"); reviewPrompts.recordContentShared() }

    LaunchedEffect(pager) {
        snapshotFlow { pager.settledPage }.drop(1).collect { haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove) }
    }

    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    // The page opens behind this sheet, so close it on the way.
    val openProp = propOpener()?.let { open -> { prop: PlayerPropRoute -> onClose(); open(prop) } }
    fun close() {
        scope.launch { sheet.hide() }.invokeOnCompletion { if (!sheet.isVisible) onClose() }
    }
    ModalBottomSheet(onDismissRequest = onClose, sheetState = sheet, containerColor = AppColors.appSurface) {
        BackHandler(enabled = factorTicket != null) { factorTicket = null }
        share?.let { item ->
            key(shareToken) {
                OffscreenCapture(shareToken, SHARE_CARD_WIDTH, onCaptured = { bitmap ->
                    share = null
                    scope.launch {
                        // The image says everything. Text is only for a failed render.
                        shareImage(context, bitmap, "Share ticket", if (bitmap == null) shareFallbackText(item) else null, shareResult())
                    }
                }) { TicketView(item, reasoning(item), maker, forSharing = true) }
            }
        }
        AnimatedContent(
            targetState = factorTicket,
            modifier = Modifier.fillMaxWidth().fillMaxHeight(0.92f),
            transitionSpec = {
                if (reduceMotion) return@AnimatedContent fadeIn(snap()) togetherWith fadeOut(snap())
                val side = if (targetState != null) 1 else -1
                (slideInHorizontally(tween(260)) { side * it / 4 } + fadeIn(tween(220))) togetherWith
                    (slideOutHorizontally(tween(260)) { -side * it / 4 } + fadeOut(tween(140)))
            },
            label = "ticket-factor",
        ) { route ->
            val opened = tickets.firstOrNull { it.id == route }
            if (opened != null) {
                val factors = remember(opened.id) { reasoning(opened).factors.filter { it.hasDetail } }
                TicketFactorDetail(
                    factors, start = factors.indexOfFirst { it.id == factorId }.coerceAtLeast(0), agent = maker,
                    selection = opened.ticketTitle,
                    // Only single picks have an audit.
                    onAudit = (opened as? AgentBetItem.Pick)?.let { { onAudit(it.pick) } },
                    onBack = { factorTicket = null },
                )
            } else {
                Column(Modifier.fillMaxSize()) {
                    TicketHeader(
                        maker, pager.currentPage, tickets.size,
                        onShare = {
                            if (share == null) {
                                shareToken++
                                share = tickets[pager.currentPage]
                            }
                        },
                        onClose = ::close,
                    )
                    if (tickets.size > 1) TicketProgress(pager.currentPage, tickets.size, accent, reduceMotion)
                    HorizontalPager(pager, Modifier.fillMaxWidth().weight(1f), key = { tickets[it].id }) { page ->
                        val item = tickets[page]
                        val scroll = rememberScrollState()
                        val current = page == pager.currentPage
                        val moving = scroll.isScrollInProgress
                        // Turning the card at sensor rate while it scrolls reads as jitter.
                        LaunchedEffect(current, moving) { if (current) motion.setInteractionPaused(moving) }
                        val lean by animateFloatAsState(if (current && !moving) 1f else 0f, tween(120, easing = EaseOut), label = "tilt")
                        Column(
                            Modifier.fillMaxSize().verticalScroll(scroll).padding(horizontal = 16.dp)
                                .padding(top = 16.dp, bottom = 24.dp).navigationBarsPadding(),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Box(
                                Modifier.widthIn(max = 560.dp).graphicsLayer {
                                    rotationX = motion.pitch * MAX_TILT_DEGREES * lean
                                    rotationY = -motion.roll * MAX_TILT_DEGREES * lean
                                },
                            ) {
                                TicketView(
                                    item, reasoning(item), maker, forSharing = false,
                                    onFactor = {
                                        factorId = it.id
                                        factorTicket = item.id
                                    },
                                    onAudit = onAudit,
                                    onProp = openProp,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

private val AgentBetItem.ticketTitle: String
    get() = when (this) {
        is AgentBetItem.Pick -> pick.pickSelection
        is AgentBetItem.Parlay -> "${parlay.displayLegsCount}-leg parlay"
    }

@Composable
private fun TicketView(
    item: AgentBetItem,
    reasoning: PickReasoning,
    agent: TicketAgent,
    forSharing: Boolean,
    onFactor: ((PickFactor) -> Unit)? = null,
    onAudit: ((AgentPick) -> Unit)? = null,
    onProp: ((PlayerPropRoute) -> Unit)? = null,
) {
    when (item) {
        is AgentBetItem.Pick -> ExpandedAgentPickTicket(
            item.pick, reasoning, agent, showsBranding = true, forSharing = forSharing,
            onFactor = onFactor, onAudit = onAudit?.let { audit -> { audit(item.pick) } }, onProp = onProp,
        )
        is AgentBetItem.Parlay -> ExpandedAgentParlayTicket(
            item.parlay, reasoning, agent, showsBranding = true, forSharing = forSharing, onFactor = onFactor, onProp = onProp,
        )
    }
}

@Composable
private fun TicketHeader(agent: TicketAgent, index: Int, count: Int, onShare: () -> Unit, onClose: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(Modifier.clearAndSetSemantics {}) { AgentMascot(agent.sprite, agent.avatarColor, 34.dp, identity = agent.identity) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                agent.name.replaceFirstChar { it.uppercase() }, Modifier.semantics { heading() }, color = AppColors.appTextPrimary,
                fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            Text("Ticket ${index + 1} of $count", color = AppColors.appTextSecondary, fontSize = 12.sp, style = TabularFigures)
        }
        SheetTool(Icons.Rounded.Share, "Share ticket", onClick = onShare)
        SheetTool(Icons.Rounded.Close, "Close ticket", onClick = onClose)
    }
}

@Composable
private fun TicketProgress(index: Int, count: Int, accent: Color, reduceMotion: Boolean) {
    val at by animateFloatAsState(index.toFloat(), if (reduceMotion) snap() else tween(240), label = "ticket-progress")
    Box(
        Modifier.fillMaxWidth().padding(horizontal = 22.dp).height(3.dp).drawBehind {
            val radius = CornerRadius(size.height / 2)
            val step = size.width / count
            val width = maxOf(5.dp.toPx(), step)
            drawRoundRect(Color.White.copy(alpha = 0.1f), cornerRadius = radius)
            drawRoundRect(accent, Offset(minOf(size.width - width, step * at), 0f), Size(width, size.height), radius)
        },
    )
}

/** Samples only while the ticket is on screen and the app is in front. */
@Composable
private fun TicketMotionSensor(motion: PickTicketMotionState, active: Boolean) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    if (!active) return
    DisposableEffect(owner) {
        val manager = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val sensor = manager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) = motion.apply(event.values[0], event.values[1])
            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        }
        fun start() {
            motion.reset()
            if (sensor != null) manager.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_GAME)
        }
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                // Also delivered at once when the owner is already in front.
                Lifecycle.Event.ON_RESUME -> start()
                Lifecycle.Event.ON_PAUSE -> manager?.unregisterListener(listener)
                else -> Unit
            }
        }
        owner.lifecycle.addObserver(observer)
        onDispose {
            owner.lifecycle.removeObserver(observer)
            manager?.unregisterListener(listener)
            motion.reset()
        }
    }
}

private fun shareFallbackText(item: AgentBetItem): String = when (item) {
    is AgentBetItem.Pick -> buildString {
        val pick = item.pick
        appendLine("WagerProof Pick")
        appendLine("${pick.sport.raw.uppercase()} · ${pick.matchup}")
        append(pick.pickSelection)
        pick.odds?.takeIf { it.isNotBlank() }?.let { append("  $it") }
        appendLine()
        appendLine("${pick.units}u · Confidence ${pick.confidence}/5")
        if (pick.reasoningText.isNotBlank()) append(pick.reasoningText)
    }
    is AgentBetItem.Parlay -> buildString {
        val parlay = item.parlay
        appendLine("WagerProof ${parlay.displayLegsCount}-Leg Parlay")
        parlay.legs.forEachIndexed { legIndex, leg ->
            append("${legIndex + 1}. ${leg.pickSelection}")
            leg.odds?.takeIf { it.isNotBlank() }?.let { append("  $it") }
            if (leg.matchup.isNotBlank()) append(" · ${leg.matchup}")
            appendLine()
        }
        parlay.combinedOdds?.takeIf { it.isNotBlank() }?.let { appendLine("Combined odds: $it") }
        appendLine("${parlay.units}u · Confidence ${parlay.confidence}/5")
        if (parlay.reasoningText.isNotBlank()) append(parlay.reasoningText)
    }
}.trim()

/**
 * Accelerometer lean state — SensorManager port of iOS PickTicketMotion. Emits a
 * normalized, smoothed, self-centering lean in [-1, 1]. FIDELITY-WAIVER #203.
 */
private class PickTicketMotionState {
    var roll by mutableFloatStateOf(0f)
    var pitch by mutableFloatStateOf(0f)

    private var baselineRoll: Float? = null
    private var baselinePitch: Float? = null
    private var interactionPaused = false
    private val maxUnits = 4.5f       // accel units mapping to full ±1 lean
    private val smoothing = 0.09f
    private val baselineDrift = 0.04f

    /**
     * Freeze the lean while the ticket's own scroller is moving. On release the
     * neutral attitude is re-primed so whatever pose the phone ended the drag in
     * becomes "flat" — otherwise the card snaps to the tilt the scroll gesture
     * put the device into.
     */
    fun setInteractionPaused(paused: Boolean) {
        if (interactionPaused == paused) return
        interactionPaused = paused
        // Drop the accumulated lean either way — the view owns the visible 0.12s
        // flatten, and a frozen value must never reappear when the tilt fades
        // back in before the next sensor sample lands.
        roll = 0f
        pitch = 0f
        if (!paused) {
            baselineRoll = null
            baselinePitch = null
        }
    }

    /** Starts flat, wherever the phone is held. */
    fun reset() {
        interactionPaused = false
        roll = 0f
        pitch = 0f
        baselineRoll = null
        baselinePitch = null
    }

    fun apply(x: Float, y: Float) {
        if (interactionPaused) return
        val bRoll = baselineRoll
        val bPitch = baselinePitch
        if (bRoll == null || bPitch == null) {
            baselineRoll = x
            baselinePitch = y
            roll = 0f
            pitch = 0f
            return
        }
        val targetRoll = clamp(x - bRoll) / maxUnits
        val targetPitch = clamp(y - bPitch) / maxUnits
        baselineRoll = bRoll + (x - bRoll) * baselineDrift
        baselinePitch = bPitch + (y - bPitch) * baselineDrift
        roll += (targetRoll - roll) * smoothing
        pitch += (targetPitch - pitch) * smoothing
    }

    private fun clamp(v: Float): Float = v.coerceIn(-maxUnits, maxUnits)
}

/**
 * The ticket pager with its own audit sheet, for a host that only knows which
 * tickets to show. [tickets] stay fixed while it is open.
 */
@Composable
internal fun AgentTicketFocus(tickets: List<AgentBetItem>, start: Int, agent: Agent?, accent: Color, onClose: () -> Unit) {
    val audit = remember { com.wagerproof.core.stores.AgentPickAuditStore() }
    AgentPickFocusView(tickets, accent, agent, start, onAudit = { audit.present(it) }, onClose = onClose)
    val pick = audit.selectedPick
    if (audit.isPresented && pick != null) {
        com.wagerproof.app.features.agents.AgentPickPayloadAuditSheet(pick, audit.payload) { audit.dismiss() }
    }
}
