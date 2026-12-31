package com.wagerproof.app.features.onboarding.cinematic

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.components.AgentPickTicket
import com.wagerproof.app.features.agents.PageAgent
import com.wagerproof.app.features.agents.AgentMotionProvider
import com.wagerproof.app.features.agents.AgentAction
import com.wagerproof.core.stores.AgentsStore
import com.wagerproof.app.features.agents.components.GenerationLoadingBar
import com.wagerproof.app.features.onboarding.LocalOnboardingReduceMotion
import com.wagerproof.app.features.onboarding.toBuilderDraft
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.services.AgentPicksService
import com.wagerproof.core.stores.AgentCreationStore
import com.wagerproof.core.stores.OnboardingStore
import java.time.LocalDate
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.supervisorScope
import kotlin.math.max

/** Runs the iOS-equivalent 15–30 second scripted theater over real agent creation. */
@Stable
class OnboardingGenesisModel(
    private val onboarding: OnboardingStore,
    private val creation: AgentCreationStore,
    private val agents: AgentsStore,
) {
    data class StatusLine(val id: Int, val text: String)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var runJob: Job? = null
    private var lineSequence = 0
    private var workSettled = false

    var statusLines by mutableStateOf<List<StatusLine>>(emptyList()); private set
    var progressFraction by mutableFloatStateOf(0f); private set
    var toolCallCount by mutableIntStateOf(0); private set
    var hapticTick by mutableIntStateOf(0); private set
    var createdAgent by mutableStateOf<Agent?>(null); private set
    var creationFailed by mutableStateOf(false); private set
    var teaserPicks by mutableStateOf<List<AgentPick>>(emptyList()); private set

    fun start() {
        if (runJob != null) return
        runJob = scope.launch { run() }
    }

    fun cancel() {
        runJob?.cancel()
        runJob = null
        scope.cancel()
    }

    private suspend fun run() = supervisorScope {
        val startedAt = System.currentTimeMillis()
        val work = async { performRealWork() }
        var line = 0
        var lastTool = -2_801L
        while (true) {
            val elapsedMs = System.currentTimeMillis() - startedAt
            pushLine(script[line % script.size])
            line += 1
            progressFraction = minOf(0.95f, elapsedMs / 15_000f)
            if (elapsedMs - lastTool > 2_800 && toolCallCount < 5) {
                lastTool = elapsedMs
                toolCallCount += 1
                hapticTick += 1
            }
            if ((elapsedMs >= 15_000 && workSettled) || elapsedMs >= 30_000) break
            delay(1_100)
        }
        progressFraction = 1f
        val name = creation.draft.name.trim().ifEmpty { "your agent" }
        creationFailed = createdAgent == null
        pushLine(if (creationFailed) "Setup unavailable. Preview $name." else "Done. Meet $name.")
        hapticTick += 1
        delay(900)
        onboarding.advance()
        if (!work.isCompleted) work.cancel()
    }

    private fun pushLine(text: String) {
        lineSequence += 1
        statusLines = (listOf(StatusLine(lineSequence, text)) + statusLines).take(4)
    }

    private suspend fun performRealWork() = supervisorScope {
        val agent = async { createAgentWithRetry() }
        val picks = async { fetchTeaserPicks() }
        createdAgent = agent.await()
        creationFailed = createdAgent == null
        teaserPicks = picks.await()
        workSettled = true
    }

    private suspend fun createAgentWithRetry(): Agent? {
        var result = creation.submit(autoModeForcedOff = false, source = "onboarding")
        if (result == null) {
            delay(1_500)
            result = creation.submit(autoModeForcedOff = false, source = "onboarding", attempt = 2)
        }
        val agent = result ?: return null
        return agents.rememberCreated(agent, creation.draft.spriteIndex)
    }

    private suspend fun fetchTeaserPicks(): List<AgentPick> {
        val sports = creation.draft.preferredSports.toSet()
        return runCatching {
            val rows = AgentPicksService.fetchTopAgentPicksFeed(filterMode = "top10", limit = 40)
            val matching = rows.filter { sports.isEmpty() || it.sport in sports }
            (matching.ifEmpty { rows }).take(3).map { it.asAgentPick }
        }.getOrNull()?.takeIf { it.isNotEmpty() } ?: fixturePicks(sports)
    }

    companion object {
        private val script = listOf(
            "Booting your agent's brain...", "Reading today's board...", "Pulling model probabilities...",
            "Scanning line movement...", "Checking public splits...", "Weighing matchup edges...",
            "Pricing value vs the market...", "Cross-checking injury news...", "Simulating outcomes...",
            "Grading confidence...", "Writing up the reasoning...", "Stamping the tickets...",
        )

        fun fixturePicks(sports: Set<AgentSport> = emptySet()): List<AgentPick> {
            val today = LocalDate.now().toString()
            fun pick(index: Int, sport: AgentSport, matchup: String, type: String, selection: String, odds: String, confidence: Int) = AgentPick(
                id = "onboarding-fixture-$index", avatarId = "onboarding-fixture", gameId = "onboarding-fixture-$index",
                sport = sport, matchup = matchup, gameDate = today, betType = type, pickSelection = selection,
                odds = odds, confidence = confidence, createdAt = today,
            )
            if (sports == setOf(AgentSport.MLB)) return listOf(
                pick(0, AgentSport.MLB, "Yankees @ Red Sox", "moneyline", "Yankees ML", "-125", 4),
                pick(1, AgentSport.MLB, "Dodgers @ Giants", "total", "Under 8.5", "-110", 3),
                pick(2, AgentSport.MLB, "Braves @ Phillies", "run line", "Braves -1.5", "+135", 3),
            )
            val out = mutableListOf<AgentPick>()
            if (sports.isEmpty() || AgentSport.NFL in sports || AgentSport.CFB in sports) out += pick(0, AgentSport.NFL, "Chiefs @ Bills", "spread", "Bills +2.5", "-110", 4)
            if (sports.isEmpty() || AgentSport.NBA in sports || AgentSport.NCAAB in sports) out += pick(1, AgentSport.NBA, "Lakers @ Celtics", "total", "Over 224.5", "-108", 3)
            out += pick(2, AgentSport.NFL, "Cowboys @ Eagles", "moneyline", "Eagles ML", "-135", 4)
            return out.take(3)
        }
    }
}

@Composable
fun OnboardingGenerationCinematic(model: OnboardingGenesisModel?, accent: Color, modifier: Modifier = Modifier) {
    val store = com.wagerproof.app.di.appGraph().onboarding
    val haptics = LocalHapticFeedback.current
    LaunchedEffect(model?.hapticTick) { if ((model?.hapticTick ?: 0) > 0) haptics.performHapticFeedback(HapticFeedbackType.LongPress) }
    val name = store.agentDraft.name.trim().ifEmpty { "Your agent" }
    val failed = model?.creationFailed == true
    val saved = model?.createdAgent != null
    Column(
        modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().verticalScroll(rememberScrollState())
            .padding(horizontal = 24.dp, vertical = 36.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        AgentMotionProvider(enabled = !LocalOnboardingReduceMotion.current) {
            PageAgent(
                store.agentDraft.spriteIndex ?: 0, store.agentDraft.avatarColor, 156.dp,
                identity = name, floating = true,
                action = when {
                    model?.progressFraction != 1f -> AgentAction.Building
                    failed -> AgentAction.Failed
                    else -> AgentAction.Happy
                },
            )
        }
        Text(
            when {
                failed -> "Setup unavailable"
                saved -> "Preparing your preview"
                else -> "Building $name"
            },
            Modifier.padding(top = 56.dp), color = Color.White, fontSize = 30.sp, lineHeight = 36.sp,
            fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
        )
        Text(
            if (failed) "You can still see a sample of how picks look." else
                store.agentDraft.preferredSports.joinToString("  ·  ") { it.name },
            Modifier.padding(vertical = 12.dp), color = Color.White.copy(alpha = .65f), fontSize = 16.sp,
            textAlign = TextAlign.Center,
        )
        if (model != null) {
            GenerationLoadingBar(model.progressFraction, Color.White, Modifier.width(182.dp).padding(top = 12.dp))
        }
    }
}

@Composable
fun OnboardingRevealView(model: OnboardingGenesisModel?, accent: Color, modifier: Modifier = Modifier) {
    val store = com.wagerproof.app.di.appGraph().onboarding
    val draft = store.agentDraft.toBuilderDraft()
    val displayAgent = model?.createdAgent ?: Agent(
        id = "onboarding-draft", userId = "onboarding-draft", name = draft.name.trim().ifEmpty { "Your Agent" },
        avatarEmoji = draft.avatarEmoji, avatarColor = draft.avatarColor, spriteIndexOverride = draft.spriteIndex,
        preferredSports = draft.preferredSports, archetype = draft.archetype,
        personalityParams = draft.personalityParams, customInsights = draft.customInsights,
        autoGenerate = draft.autoGenerate, autoGenerateTime = draft.autoGenerateTime, autoGenerateTimezone = draft.autoGenerateTimezone,
        createdAt = "",
    )
    val tickets = model?.teaserPicks?.takeIf { it.isNotEmpty() } ?: OnboardingGenesisModel.fixturePicks()
    val reduceMotion = LocalOnboardingReduceMotion.current
    var contentAlpha by remember { mutableFloatStateOf(0f) }
    var shownTickets by remember { mutableIntStateOf(0) }
    val animatedAlpha by animateFloatAsState(contentAlpha, tween(650), label = "revealAlpha")
    LaunchedEffect(Unit) {
        contentAlpha = 1f
        if (reduceMotion) {
            shownTickets = tickets.size
            return@LaunchedEffect
        }
        delay(700)
        repeat(tickets.size) { shownTickets = it + 1; delay(260) }
    }
    val failed = model?.creationFailed == true
    Box(modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding(), contentAlignment = Alignment.TopCenter) {
        Column(
            Modifier.widthIn(max = 540.dp).fillMaxSize().padding(bottom = 95.dp)
                .verticalScroll(rememberScrollState()).alpha(animatedAlpha).padding(horizontal = 22.dp, vertical = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            AgentMotionProvider(enabled = !reduceMotion) {
                PageAgent(
                    draft.spriteIndex ?: displayAgent.spriteIndex, displayAgent.avatarColor, 116.dp,
                    identity = displayAgent.id, action = if (failed) AgentAction.Failed else AgentAction.Done,
                )
            }
            Text(
                if (model?.createdAgent != null && !failed) "${displayAgent.name} is ready" else "Meet ${displayAgent.name}",
                Modifier.padding(top = 26.dp), color = Color.White, fontSize = 30.sp, lineHeight = 36.sp,
                textAlign = TextAlign.Center, fontWeight = FontWeight.Bold,
            )
            Text(
                if (failed) "Setup was unavailable. These examples show how picks look." else
                    displayAgent.preferredSports.joinToString("  ·  ") { it.label },
                Modifier.padding(top = 6.dp), color = Color.White.copy(alpha = .62f), fontSize = 16.sp, textAlign = TextAlign.Center,
            )
            if (!failed) {
                Text(
                    "Open your agent in Agents and swipe to request picks.",
                    Modifier.padding(top = 12.dp), color = Color.White.copy(alpha = .72f),
                    fontSize = 16.sp, lineHeight = 21.sp, textAlign = TextAlign.Center,
                )
            }
            Text(
                "Sample picks", Modifier.fillMaxWidth().padding(top = 24.dp, bottom = 12.dp),
                color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.SemiBold,
            )
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                tickets.forEachIndexed { index, pick ->
                    AnimatedVisibility(
                        visible = shownTickets > index,
                        enter = fadeIn(tween(280)) + slideInVertically(tween(360)) { 70 },
                        exit = fadeOut() + slideOutVertically(),
                    ) {
                        AgentPickTicket(pick, Modifier, accent, teaserBlur = true)
                    }
                }
            }
        }
        CinematicCtaButton(
            label = "See everything",
            trailingGlyph = "→",
            onClick = store::advance,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .padding(horizontal = 24.dp)
                .padding(bottom = 20.dp),
        )
    }
}
