package com.wagerproof.app.features.onboarding

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.snap
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentAction
import com.wagerproof.app.features.agents.PageAgent
import com.wagerproof.app.features.agents.AgentMotionProvider
import com.wagerproof.core.stores.AgentCreationStore
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.onboarding.components.onboardingIcon
import kotlinx.coroutines.delay

// Shared primitives for the onboarding carousel pages — port of iOS
// `Pages/OnboardingPageKit.swift`. Entrance choreography gated on page
// activation, plus the chip/card/feature-row building blocks every survey page
// composes. Pages own NO chrome — the carousel container's single shell
// provides progress/back/CTA.

// MARK: - Entrance choreography

/**
 * Staggered fade+lift that fires when the page becomes the ACTIVE carousel page.
 * With the button-driven pager that's mount time (the slide-in), but gating on
 * [LocalOnboardingPageIsActive] keeps this correct if a pre-mounting pager ever
 * returns. iOS `spring(response 0.45, damping 0.85)` delayed `min(index, 8) * 0.06`s.
 */
fun Modifier.pageEntrance(index: Int): Modifier = composed {
    val active = LocalOnboardingPageIsActive.current
    val reduceMotion = LocalOnboardingReduceMotion.current
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(active) {
        if (active && !shown) {
            if (!reduceMotion) delay(minOf(index, 8) * 60L)
            shown = true
        }
    }
    val progress by animateFloatAsState(
        targetValue = if (shown) 1f else 0f,
        // response 0.45 → stiffness (2π/0.45)² ≈ 195; keep the iOS damping.
        animationSpec = if (reduceMotion) snap() else spring(dampingRatio = 0.85f, stiffness = 195f),
        label = "onboardingPageEntrance",
    )
    this
        .alpha(progress)
        .graphicsLayer { translationY = (1f - progress) * 14.dp.toPx() }
}

// MARK: - Stamp entrance

/**
 * Rubber-stamp entrance: the element slams in from a larger, transparent state
 * down to rest with a springy thud + haptic, staggered per index. Like
 * [pageEntrance] it fires when the page becomes ACTIVE. iOS additionally blurs
 * the incoming stamp — Compose's `blur` is API 31+ and stutters on mid-tier
 * hardware, so the scale + fade carry the effect (FIDELITY-WAIVER: stamp blur).
 */
fun Modifier.stampEntrance(index: Int): Modifier = composed {
    val active = LocalOnboardingPageIsActive.current
    val reduceMotion = LocalOnboardingReduceMotion.current
    val haptics = LocalHapticFeedback.current
    var stamped by remember { mutableStateOf(false) }
    LaunchedEffect(active) {
        if (active && !stamped) {
            if (!reduceMotion) delay(minOf(index, 8) * 120L)
            stamped = true
            // Each row thuds as it lands — staggered, so the stamps read as a
            // rhythmic cadence rather than one buzz.
            if (!reduceMotion) haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        }
    }
    // response 0.34 → stiffness (2π/0.34)² ≈ 341; iOS damping 0.62 (under-damped
    // so the slight overshoot sells the "stamp pressing down" feel).
    val progress by animateFloatAsState(
        targetValue = if (stamped) 1f else 0f,
        animationSpec = if (reduceMotion) snap() else spring(dampingRatio = 0.62f, stiffness = 341f),
        label = "onboardingStampEntrance",
    )
    this
        .alpha(progress)
        .graphicsLayer {
            val s = 1.35f - 0.35f * progress
            scaleX = s
            scaleY = s
        }
}

// MARK: - Press feedback

/**
 * Shared pressed-state for every tappable onboarding element: a quick
 * scale-down + slight dim with a springy release, plus semantic click handling.
 * Using [Modifier.clickable] rather than a raw pointer detector is intentional:
 * it keeps the same visual choreography while making every shared onboarding
 * control discoverable and operable through TalkBack, Switch Access, keyboard,
 * and D-pad input. Replaces iOS's `Button` + `OnboardingPressStyle` pairing.
 */
fun Modifier.onboardingPressable(
    enabled: Boolean = true,
    role: Role? = Role.Button,
    onClickLabel: String? = null,
    onClick: () -> Unit,
): Modifier = composed {
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed && enabled) 0.965f else 1f,
        animationSpec = spring(dampingRatio = 0.7f, stiffness = 500f),
        label = "onboardingPressScale",
    )
    val dim by animateFloatAsState(
        targetValue = if (pressed && enabled) 0.85f else 1f,
        animationSpec = spring(dampingRatio = 0.7f, stiffness = 500f),
        label = "onboardingPressDim",
    )
    this
        .graphicsLayer {
            scaleX = scale
            scaleY = scale
            this.alpha = dim
        }
        .clickable(
            interactionSource = interactionSource,
            indication = null,
            enabled = enabled,
            role = role,
            onClickLabel = onClickLabel,
            onClick = onClick,
        )
}

// MARK: - Page scaffold

/** Reactions follow answer changes. Entering a new page starts in a relaxed pose. */
@Composable
fun OnboardingFace(
    modifier: Modifier = Modifier,
    size: Dp = 80.dp,
    draft: AgentCreationStore.Draft? = null,
) {
    val store = appGraph().onboarding
    val step = remember { store.currentStep }
    val (shape, tint) = when (step) {
        OnboardingStep.TERMS -> 0 to "#15BC79"
        OnboardingStep.BETTOR_TYPE -> 3 to "#FF7810"
        OnboardingStep.BETTING_PITFALLS -> 2 to "#18B9D2"
        OnboardingStep.ACQUISITION_SOURCE -> 1 to "#437BFA"
        OnboardingStep.PRIMARY_GOAL -> 4 to "#F261A1"
        OnboardingStep.RESEARCH_TIME, OnboardingStep.RESEARCH_COST -> 7 to "#945CFF"
        OnboardingStep.WEEKLY_STAKES, OnboardingStep.RESEARCH_RECLAIM -> 5 to "#15BC79"
        else -> 0 to "#437BFA"
    }
    val input = draft?.hashCode() ?: if (step == OnboardingStep.TERMS) {
        store.hasCheckedTerms.hashCode()
    } else {
        store.survey.hashCode()
    }
    var lastInput by remember { mutableIntStateOf(input) }
    var reactions by remember { mutableIntStateOf(0) }
    LaunchedEffect(input) {
        if (lastInput != input) {
            reactions++
            lastInput = input
        }
    }
    val action = when {
        reactions == 0 -> if (step == OnboardingStep.TERMS) AgentAction.Waking else AgentAction.Idle
        reactions % 3 == 1 -> AgentAction.Wink
        reactions % 3 == 2 -> AgentAction.Nod
        else -> AgentAction.Bounce
    }
    AgentMotionProvider(LocalOnboardingPageIsActive.current && !LocalOnboardingReduceMotion.current) {
        Box(modifier.onboardingPressable(onClickLabel = "Play agent animation") { reactions++ }) {
            PageAgent(
                draft?.spriteIndex ?: shape, draft?.avatarColor ?: tint, size,
                identity = "onboarding-${step.raw}", floating = true, action = action, reaction = reactions,
            )
        }
    }
}

@Composable
fun OnboardingPageScaffold(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    showFace: Boolean = true,
    draft: AgentCreationStore.Draft? = null,
    content: @Composable () -> Unit,
) {
    Column(
        modifier.widthIn(max = 580.dp).fillMaxWidth().verticalScroll(rememberScrollState()),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        if (showFace) OnboardingFace(Modifier.padding(top = 20.dp, bottom = 18.dp), draft = draft)
        Text(
            title, fontSize = 30.sp, fontWeight = FontWeight.Bold, color = Color.White,
            textAlign = TextAlign.Center, lineHeight = 36.sp,
            modifier = Modifier.padding(horizontal = 24.dp).padding(top = if (showFace) 0.dp else 14.dp)
                .semantics { heading() }.pageEntrance(0),
        )
        if (subtitle != null) {
            Text(
                subtitle, fontSize = 16.sp, color = Color.White.copy(alpha = .62f),
                textAlign = TextAlign.Center, lineHeight = 22.sp,
                modifier = Modifier.padding(horizontal = 26.dp).padding(top = 8.dp).pageEntrance(1),
            )
        }
        Spacer(Modifier.size(18.dp))
        content()
    }
}

@Composable
fun OnboardingChip(
    label: String,
    isSelected: Boolean,
    modifier: Modifier = Modifier,
    icon: String? = null,
    accent: Color = Color.White,
    onClick: () -> Unit,
) {
    Row(
        modifier.heightIn(min = 50.dp)
            .background(if (isSelected) accent else Color.White.copy(alpha = .055f), CircleShape)
            .border(1.dp, if (isSelected) accent else Color.White.copy(alpha = .1f), CircleShape)
            .semantics { selected = isSelected }
            .onboardingPressable(onClickLabel = label, onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val fg = if (isSelected) Color.Black else Color.White
        if (icon != null) Icon(onboardingIcon(icon), null, tint = fg, modifier = Modifier.size(17.dp))
        Text(label, fontSize = 15.sp, fontWeight = FontWeight.Medium, color = fg, textAlign = TextAlign.Center)
    }
}

@Composable
fun OnboardingOptionCard(
    title: String,
    isSelected: Boolean,
    modifier: Modifier = Modifier,
    detail: String? = null,
    icon: String? = null,
    accent: Color = Color.White,
    onClick: () -> Unit,
) {
    Column(modifier.fillMaxWidth().semantics { selected = isSelected }
        .onboardingPressable(role = Role.RadioButton, onClickLabel = title, onClick = onClick)) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(horizontal = 2.dp, vertical = 15.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (icon != null) {
                Icon(onboardingIcon(icon), null, tint = if (isSelected) accent else Color.White.copy(alpha = .62f), modifier = Modifier.size(23.dp))
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                if (detail != null) Text(detail, fontSize = 15.sp, color = Color.White.copy(alpha = .62f), lineHeight = 20.sp)
            }
            Box(Modifier.size(24.dp)) {
                if (isSelected) Icon(Icons.Rounded.Check, null, tint = Color.White)
                else Box(Modifier.size(19.dp).align(Alignment.Center).border(1.5.dp, Color.White.copy(alpha = .28f), CircleShape))
            }
        }
        HorizontalDivider(color = Color.White.copy(alpha = .09f))
    }
}

// MARK: - Inline markdown emphasis

/**
 * Splits a one-line markdown string into `(text, isBold)` runs on `**…**`.
 * Deliberately tiny — the onboarding copy only ever uses strong emphasis, and a
 * full markdown parser would be dead weight. An unterminated `**` is treated as
 * literal text so half-typed copy renders instead of vanishing.
 */
fun parseEmphasisRuns(markdown: String): List<Pair<String, Boolean>> {
    val runs = mutableListOf<Pair<String, Boolean>>()
    var index = 0
    val plain = StringBuilder()
    fun flushPlain() {
        if (plain.isNotEmpty()) {
            runs += plain.toString() to false
            plain.clear()
        }
    }
    while (index < markdown.length) {
        if (markdown.startsWith("**", index)) {
            val close = markdown.indexOf("**", index + 2)
            if (close > index + 1) {
                flushPlain()
                val bold = markdown.substring(index + 2, close)
                if (bold.isNotEmpty()) runs += bold to true
                index = close + 2
                continue
            }
        }
        plain.append(markdown[index])
        index += 1
    }
    flushPlain()
    return runs
}

// MARK: - Feature row (icon + title + copy)

@Composable
fun OnboardingFeatureRow(
    icon: String,
    title: String,
    text: String,
    modifier: Modifier = Modifier,
    accent: Color = Color.White,
) {
    Column(modifier.fillMaxWidth()) {
        Row(
            Modifier.padding(vertical = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.Top,
        ) {
            Icon(onboardingIcon(icon), null, tint = accent.copy(alpha = .76f), modifier = Modifier.size(22.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                Text(text, fontSize = 15.sp, color = Color.White.copy(alpha = .62f), lineHeight = 20.sp)
            }
        }
        HorizontalDivider(color = Color.White.copy(alpha = .09f))
    }
}
