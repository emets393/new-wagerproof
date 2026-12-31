package com.wagerproof.app.features.onboarding.pages

import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.platform.LocalDensity
import com.wagerproof.app.features.agents.creation.AgentNameSuggestions
import com.wagerproof.app.features.agents.creation.LocalAgentDock
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ShowChart
import androidx.compose.material.icons.outlined.Shield
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.GpsFixed
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.SwapHoriz
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.SportsFootball
import androidx.compose.material.icons.rounded.SportsBasketball
import androidx.compose.material.icons.rounded.SportsBaseball
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentAction
import com.wagerproof.app.features.agents.agentTapAction
import com.wagerproof.app.features.agents.creation.inputs.LocalOddsEdit
import com.wagerproof.app.features.agents.AgentIdentityPicker
import com.wagerproof.app.features.agents.PageAgent
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.app.features.agents.AgentMotionProvider
import com.wagerproof.app.features.onboarding.LocalOnboardingPageIsActive
import com.wagerproof.app.features.onboarding.LocalOnboardingReduceMotion
import com.wagerproof.app.features.onboarding.onboardingPressable
import com.wagerproof.app.features.onboarding.pageEntrance
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.AgentPersonalityParams
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.stores.AgentCreationStore
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val secondary = Color.White.copy(alpha = .62f)
private val separator = Color.White.copy(alpha = .09f)

@Composable
internal fun SetupHeading(title: String, subtitle: String) {
    Column(
        Modifier.fillMaxWidth().padding(top = 6.dp, bottom = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Text(
            title, Modifier.semantics { heading() }, color = Color.White, fontSize = 30.sp,
            lineHeight = 34.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
        )
        Text(subtitle, color = secondary, fontSize = 16.sp, lineHeight = 21.sp, textAlign = TextAlign.Center)
    }
}

private fun AgentPersonalityParams.sliderPositions() = intArrayOf(
    riskTolerance, underdogLean, overUnderLean, confidenceThreshold, maxPicksPerDay,
    parlayAppetite, trustModel, trustPolymarket, publicThreshold ?: 3, weatherSensitivity ?: 3,
    trustTeamRatings ?: 3, weightRecentForm ?: 3, homeCourtBoost,
)

private fun tuningReaction(before: AgentPersonalityParams, after: AgentPersonalityParams, sequence: Int): AgentAction {
    val old = before.sliderPositions()
    val next = after.sliderPositions()
    val moved = old.indices.firstOrNull { old[it] != next[it] }
    if (moved != null) return if (next[moved] > old[moved]) AgentAction.TuneUp else AgentAction.TuneDown
    return when (sequence % 4) {
        0 -> AgentAction.Bounce
        1 -> AgentAction.Wink
        2 -> AgentAction.Excited
        else -> AgentAction.Nod
    }
}

/** One pinned face for all eight screens. The keyboard and scrolled controls never cover it. */
@Composable
internal fun AgentSetupPage(
    draft: AgentCreationStore.Draft,
    modifier: Modifier,
    title: String? = null,
    subtitle: String? = null,
    selection: Int = 0,
    style: Boolean = false,
    content: @Composable () -> Unit,
) {
    val active = LocalOnboardingPageIsActive.current && !LocalOnboardingReduceMotion.current
    val haptics = LocalHapticFeedback.current
    val scroll = rememberScrollState()
    var focused by remember { mutableStateOf(false) }
    var previous by remember { mutableStateOf(draft) }
    var previousSelection by remember { mutableIntStateOf(selection) }
    var taps by remember { mutableIntStateOf(0) }
    var sequence by remember { mutableIntStateOf(0) }
    var reaction by remember { mutableStateOf<AgentAction?>(AgentAction.Waking) }
    fun react(action: AgentAction) {
        if (active) {
            reaction = action
            sequence++
        }
    }
    fun type() = react(if (sequence % 2 == 0) AgentAction.TypingLeft else AgentAction.TypingRight)

    LaunchedEffect(draft, selection) {
        val old = previous
        val changed = selection != previousSelection
        previous = draft
        previousSelection = selection
        when {
            style && changed -> react(AgentAction.Spin)
            old.preferredSports != draft.preferredSports -> react(when {
                old.preferredSports.size > draft.preferredSports.size -> AgentAction.Nod
                draft.preferredSports.size % 2 == 0 -> AgentAction.Bounce
                else -> AgentAction.Wink
            })
            old.name != draft.name || old.customInsights != draft.customInsights -> type()
            old.spriteIndex != draft.spriteIndex -> react(AgentAction.Bounce)
            old.avatarColor != draft.avatarColor -> react(AgentAction.Wink)
            old.personalityParams != draft.personalityParams ->
                react(tuningReaction(old.personalityParams, draft.personalityParams, sequence))
        }
    }
    LaunchedEffect(sequence, active) {
        if (!active) {
            reaction = null
            return@LaunchedEffect
        }
        delay(when (reaction) {
            AgentAction.Done -> 6200L
            AgentAction.Spin -> 1600L
            AgentAction.Wink -> 1300L
            AgentAction.Nod -> 850L
            AgentAction.TuneUp, AgentAction.TuneDown -> 450L
            AgentAction.TypingLeft, AgentAction.TypingRight -> 310L
            else -> 950L
        })
        reaction = null
    }

    BoxWithConstraints(modifier.widthIn(max = 580.dp).fillMaxWidth()) {
        val size = if (title == null) (maxHeight * .18f).coerceIn(44.dp, 116.dp)
                   else (maxHeight * .145f).coerceIn(44.dp, 96.dp)
        @Composable fun face(diameter: androidx.compose.ui.unit.Dp, offset: androidx.compose.ui.unit.Dp) {
            AgentMotionProvider(enabled = active) {
                val play = if (active) {
                    Modifier.semantics { contentDescription = "Agent preview" }
                        .onboardingPressable(onClickLabel = "Play agent animation") {
                            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            taps++
                            react(agentTapAction(taps) ?: AgentAction.Wink)
                        }
                } else Modifier
                Box(
                    Modifier.offset(y = offset).size(diameter * 1.32f).then(play),
                    contentAlignment = Alignment.Center,
                ) {
                    PageAgent(
                        draft.spriteIndex ?: 0, draft.avatarColor, diameter, identity = "builder",
                        floating = true, reaction = sequence,
                        action = reaction ?: when {
                            scroll.isScrollInProgress -> AgentAction.WatchControls
                            focused -> AgentAction.Listening
                            else -> AgentAction.Idle
                        },
                    )
                }
            }
        }
        val space = size * 1.32f + 12.dp
        val dock = LocalAgentDock.current
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
            if (dock == null) Box(Modifier.height(space), contentAlignment = Alignment.Center) { face(size, 0.dp) }
            Column(
                Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(scroll)
                    .onFocusChanged { focused = it.hasFocus }.focusGroup(),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                if (dock != null) Spacer(Modifier.height(space))
                if (title != null && subtitle != null) {
                    Box(Modifier.padding(horizontal = 24.dp).pageEntrance(0)) {
                        SetupHeading(title, subtitle)
                    }
                }
                // Partial odds are local input until they are valid.
                CompositionLocalProvider(LocalOddsEdit provides { type() }) { content() }
            }
        }
        if (dock != null) {
            // The form's spacer stays full height. Moving only the staged preview
            // prevents the scroll range changing as the face shrinks.
            val offset = with(LocalDensity.current) { scroll.value.toDp() }
            val fraction = if (LocalOnboardingReduceMotion.current) {
                if (offset > 16.dp) 1f else 0f
            } else (offset / space).coerceIn(0f, 1f)
            SideEffect { dock.progress = fraction }
            Box(Modifier.fillMaxWidth().height(space), contentAlignment = Alignment.Center) {
                face(size + (40.dp - size) * fraction, -(space / 2f + 30.dp) * fraction)
            }
        }
    }
}

@Composable
private fun SetupChoices(
    creation: AgentCreationStore,
    title: String,
    subtitle: String,
    modifier: Modifier,
    style: Boolean = false,
    content: @Composable (react: () -> Unit) -> Unit,
) {
    val haptics = LocalHapticFeedback.current
    var selection by remember { mutableIntStateOf(0) }
    AgentSetupPage(creation.draft, modifier, selection = selection, style = style) {
        Column(Modifier.padding(horizontal = 24.dp).pageEntrance(0)) {
            SetupHeading(title, subtitle)
            content {
                selection++
                haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            }
        }
    }
}

@Composable
fun OnboardingBuilderSportsPage(creation: AgentCreationStore, modifier: Modifier = Modifier) {
    SetupChoices(
        creation, "Choose your sports", "Select one or more leagues for your agent to follow.", modifier,
    ) { react ->
        AgentSport.entries.forEachIndexed { index, sport ->
            val selected = sport in creation.draft.preferredSports
            if (index > 0) HorizontalDivider(color = separator)
            Row(
                Modifier.fillMaxWidth().toggleable(selected, role = Role.Checkbox) {
                    creation.toggleSport(sport)
                    react()
                }.heightIn(min = 60.dp).padding(horizontal = 6.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                val symbol = when (sport) {
                    AgentSport.NFL, AgentSport.CFB -> Icons.Rounded.SportsFootball
                    AgentSport.NBA, AgentSport.NCAAB -> Icons.Rounded.SportsBasketball
                    AgentSport.MLB -> Icons.Rounded.SportsBaseball
                }
                Icon(symbol, null, tint = if (selected) Color.White else secondary, modifier = Modifier.size(24.dp))
                Text(sport.label, Modifier.weight(1f), fontSize = 18.sp, fontWeight = FontWeight.Medium, color = Color.White)
                ChoiceMark(selected)
            }
        }
    }
}

/** A filled check when chosen, an empty circle when not, so a row reads as a choice. */
@Composable
private fun ChoiceMark(selected: Boolean) = Icon(
    if (selected) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked, null,
    tint = if (selected) Color.White else Color.White.copy(alpha = .28f), modifier = Modifier.size(24.dp),
)

@Composable
internal fun SetupStyleRow(
    title: String,
    detail: String,
    selected: Boolean,
    onSelect: () -> Unit,
    icon: @Composable () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().selectable(selected, role = Role.RadioButton, onClick = onSelect)
            .heightIn(min = 65.dp).padding(vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Box(Modifier.size(38.dp), contentAlignment = Alignment.Center) { icon() }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Medium)
            Text(detail, color = secondary, fontSize = 14.sp, lineHeight = 18.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        ChoiceMark(selected)
    }
    HorizontalDivider(color = separator)
}

@Composable
fun OnboardingBuilderArchetypePage(
    creation: AgentCreationStore,
    modifier: Modifier = Modifier,
    copySelected: Boolean = false,
    onSelectOtherStyle: () -> Unit = {},
    copyRow: (@Composable (react: () -> Unit) -> Unit)? = null,
) {
    val store = appGraph().onboarding
    val scope = rememberCoroutineScope()
    val selectedPreset = creation.draft.archetype?.raw
    val customSelected = store.hasChosenArchetype && !copySelected && selectedPreset == null
    SetupChoices(creation, "Pick a style", "Choose how your agent evaluates bets.", modifier, style = true) { react ->
        copyRow?.invoke(react)
        SetupStyleRow(
            "Custom", "Start with balanced settings.", customSelected,
            onSelect = {
                if (!customSelected) {
                    creation.clearArchetype()
                    creation.draft = creation.draft.copy(copySource = null)
                    onSelectOtherStyle()
                    store.setArchetypeChosen()
                }
                react()
            },
        ) { Icon(Icons.Rounded.Tune, null, tint = if (customSelected) Color.White else secondary, modifier = Modifier.size(25.dp)) }
        when (creation.archetypesLoadState) {
            AgentCreationStore.ArchetypesLoadState.Idle,
            AgentCreationStore.ArchetypesLoadState.Loading -> Row(
                Modifier.fillMaxWidth().heightIn(min = 65.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                AgentMascot(0, creation.draft.avatarColor, 38.dp, action = AgentAction.Thinking)
                Text("Loading styles…", color = secondary, fontSize = 15.sp)
            }
            is AgentCreationStore.ArchetypesLoadState.Failed -> Row(
                Modifier.fillMaxWidth().heightIn(min = 65.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("Couldn’t load presets. Custom is still available.", Modifier.weight(1f), color = secondary)
                TextButton(onClick = { scope.launch { creation.loadArchetypesIfNeeded() } }) {
                    Text("Retry", color = Color.White, fontWeight = FontWeight.SemiBold)
                }
            }
            AgentCreationStore.ArchetypesLoadState.Loaded -> creation.archetypeRows.take(3).forEachIndexed { index, row ->
                val selected = !copySelected && store.hasChosenArchetype && selectedPreset == row.id
                val detail = when (row.id) {
                    "contrarian" -> "Looks for value against the crowd."
                    "chalk_grinder" -> "Favors teams expected to win."
                    "plus_money_hunter" -> "Looks for underdogs and plus odds."
                    else -> row.description
                }
                SetupStyleRow(row.name, detail, selected, onSelect = select@{
                    // Coming back to a preset after tuning must not reset its custom settings.
                    if (selected) return@select react()
                    val sports = creation.draft.preferredSports
                    creation.applyArchetype(row)
                    creation.draft = creation.draft.copy(
                        preferredSports = sports.ifEmpty { creation.draft.preferredSports },
                        spriteIndex = if (creation.hasCustomizedAppearance) creation.draft.spriteIndex else index,
                        avatarColor = if (creation.hasCustomizedAppearance) creation.draft.avatarColor else row.color,
                        copySource = null,
                    )
                    onSelectOtherStyle()
                    store.setArchetypeChosen()
                    react()
                }) {
                    val icon = when (row.id) {
                        "contrarian" -> Icons.Rounded.SwapHoriz
                        "chalk_grinder" -> Icons.Outlined.Shield
                        "plus_money_hunter" -> Icons.Rounded.GpsFixed
                        else -> Icons.AutoMirrored.Rounded.ShowChart
                    }
                    Icon(icon, null, tint = if (selected) Color.White else secondary, modifier = Modifier.size(25.dp))
                }
            }
        }
    }
}

@Composable
fun OnboardingBuilderIdentityPage(creation: AgentCreationStore, modifier: Modifier = Modifier) {
    AgentSetupPage(creation.draft, modifier) {
        AgentIdentityPicker(
            sprite = creation.draft.spriteIndex ?: 0,
            showPreview = false,
            avatarColor = creation.draft.avatarColor,
            onShape = { creation.hasCustomizedAppearance = true; creation.draft = creation.draft.copy(spriteIndex = it) },
            onColor = { creation.hasCustomizedAppearance = true; creation.draft = creation.draft.copy(avatarColor = it) },
            modifier = Modifier.padding(horizontal = 24.dp).pageEntrance(0),
        ) {
            val tooLong = creation.draft.name.trim().length > 50
            Column(Modifier.fillMaxWidth().padding(bottom = 14.dp)) {
                SetupHeading("Meet your agent", "Give your agent a name, shape, and color.")
                Row(Modifier.fillMaxWidth().padding(bottom = 7.dp)) {
                    Text("Agent name", Modifier.weight(1f), fontSize = 15.sp, color = Color.White, fontWeight = FontWeight.SemiBold)
                    Text("${creation.draft.name.trim().length}/50", color = if (tooLong) AppColors.appAccentRed else secondary, fontSize = 13.sp)
                }
                Box(Modifier.fillMaxWidth().background(Color.White.copy(alpha = .08f), RoundedCornerShape(14.dp))
                    .padding(horizontal = 16.dp, vertical = 14.dp)) {
                    if (creation.draft.name.isEmpty()) Text("Line Hawk", color = secondary, fontSize = 17.sp)
                    BasicTextField(
                        value = creation.draft.name,
                        onValueChange = { creation.draft = creation.draft.copy(name = it) },
                        textStyle = TextStyle(Color.White, fontSize = 17.sp, fontWeight = FontWeight.Medium),
                        cursorBrush = SolidColor(Color.White),
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
                        modifier = Modifier.fillMaxWidth().semantics { contentDescription = "Agent name" },
                    )
                }
                AgentNameSuggestions(creation)
                if (tooLong) Text("Name must be 50 characters or less", color = AppColors.appAccentRed, fontSize = 13.sp)
            }
        }
    }
}
