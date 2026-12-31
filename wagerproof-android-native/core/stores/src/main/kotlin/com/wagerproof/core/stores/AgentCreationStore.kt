package com.wagerproof.core.stores

import com.wagerproof.core.services.AnalyticsService

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentArchetype
import com.wagerproof.core.models.AgentCustomInsights
import com.wagerproof.core.models.AgentPersonalityParams
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.services.AgentService
import com.wagerproof.core.services.CreateAgentInput
import com.wagerproof.core.services.PresetArchetypeRow
import com.wagerproof.core.services.PresetArchetypeService
import com.wagerproof.core.services.applying
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel

/**
 * `AgentCreationStore` is the source of truth for the 6-step agent creation
 * wizard. Ports the `CreateAgentFormState` machinery from
 * `wagerproof-mobile/app/(drawer)/(tabs)/agents/create.tsx` (formState +
 * helpers) into a single observable.
 *
 * State model:
 *   - `draft` holds the in-progress agent — every field maps to the RN
 *     `CreateAgentFormState` interface (`types/agent.ts:429-449`).
 *   - `step` is the current wizard page (0..5).
 *   - `archetypeRows` is the cached preset list — loaded once when the wizard
 *     opens, mirroring RN's `usePresetArchetypes` query (30-min stale).
 *   - `submitState` tracks the create-agent network call.
 *
 * FIDELITY: Validation matches `validateScreen()` in RN line-for-line — the
 * view consults `canProceed(from:)` before allowing Next.
 */
@Stable
class AgentCreationStore(
    private val createAgent: suspend (CreateAgentInput) -> Agent = AgentService::create,
) {

    sealed interface SubmitState {
        data object Idle : SubmitState
        data object Submitting : SubmitState
        data class Succeeded(val agent: Agent) : SubmitState
        data class Failed(val message: String) : SubmitState
    }

    sealed interface ArchetypesLoadState {
        data object Idle : ArchetypesLoadState
        data object Loading : ArchetypesLoadState
        data object Loaded : ArchetypesLoadState
        data class Failed(val message: String) : ArchetypesLoadState
    }

    /** Display-only provenance retained while editing a copied public build. */
    data class CopySource(
        val agentId: String,
        val name: String,
        val avatarColor: String,
        val spriteIndex: Int,
    )

    /**
     * Mutable draft snapshot. The wizard mutates fields via the store's setter
     * helpers (copy-based) so Compose recomposes on change.
     */
    data class Draft(
        val preferredSports: List<AgentSport> = emptyList(),
        val archetype: AgentArchetype? = null,
        val name: String = "",
        // Defaults match RN INITIAL_FORM_STATE (types/agent.ts:451-462).
        val avatarEmoji: String = "🤖", // 🤖
        val avatarColor: String = "gradient:#6366f1,#ec4899",
        /**
         * Chosen agent shape (0…7). A null value means the host has not selected one yet.
         * hosts seed it once so the preview doesn't reshuffle per keystroke
         * (create_agent has no sprite field — persisted via update_agent right
         * after creation).
         */
        val spriteIndex: Int? = null,
        val personalityParams: AgentPersonalityParams = AgentPersonalityParams.default,
        val customInsights: AgentCustomInsights = AgentCustomInsights.empty,
        val autoGenerate: Boolean = true,
        val autoGenerateTime: String = "09:00",
        val autoGenerateTimezone: String = "America/New_York",
        /** Client-only provenance; never serialized into create_agent. */
        val copySource: CopySource? = null,
    ) {
        companion object {
            /**
             * Seed a draft from a PUBLIC agent's build — personality, insights,
             * sports, archetype, identity. Backs the "Copy build" CTA on public
             * agent detail (iOS `Draft.copying(fromPublicAgent:)`).
             *
             * Nothing is cloned server-side: the viewer ends up creating a
             * brand-new agent they own, which just starts from someone else's
             * settings. `id`/`userId`/performance are deliberately not carried.
             */
            fun copying(fromPublicAgent: Agent): Draft = Draft(
                preferredSports = fromPublicAgent.preferredSports,
                archetype = fromPublicAgent.archetype,
                name = "Copy of ${fromPublicAgent.name}",
                avatarEmoji = fromPublicAgent.avatarEmoji,
                avatarColor = fromPublicAgent.avatarColor,
                spriteIndex = fromPublicAgent.spriteIndex,
                personalityParams = fromPublicAgent.personalityParams,
                customInsights = fromPublicAgent.customInsights,
                // Copies always start manual — the viewer hasn't opted into
                // autopilot scheduling for a build they didn't create.
                autoGenerate = false,
                copySource = CopySource(
                    agentId = fromPublicAgent.id,
                    name = fromPublicAgent.name,
                    avatarColor = fromPublicAgent.avatarColor,
                    spriteIndex = fromPublicAgent.spriteIndex,
                ),
            )
        }
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    // MARK: - State

    var draft by mutableStateOf(Draft())
    /** The user picked a shape or color, so choosing a style keeps their look. */
    var hasCustomizedAppearance = false
    var step by mutableStateOf(0)
    var archetypeRows by mutableStateOf<List<PresetArchetypeRow>>(emptyList())
    var archetypesLoadState by mutableStateOf<ArchetypesLoadState>(ArchetypesLoadState.Idle)
    var submitState by mutableStateOf<SubmitState>(SubmitState.Idle)

    /**
     * Names of agents the user already owns — set by the view after
     * `AgentsStore.refresh()`. Used for duplicate-name validation.
     */
    var existingAgentNames by mutableStateOf<List<String>>(emptyList())

    // MARK: - Archetype loading

    /**
     * Fetch the preset archetypes once. Idempotent — subsequent calls no-op if
     * already loaded. RN uses React Query's 30-min staleTime for equivalent caching.
     */
    suspend fun loadArchetypesIfNeeded() {
        if (archetypesLoadState is ArchetypesLoadState.Loaded) return
        if (archetypesLoadState is ArchetypesLoadState.Loading) return
        archetypesLoadState = ArchetypesLoadState.Loading
        try {
            archetypeRows = PresetArchetypeService.fetchAll()
            archetypesLoadState = ArchetypesLoadState.Loaded
        } catch (cancellation: CancellationException) {
            archetypesLoadState = ArchetypesLoadState.Idle
            throw cancellation
        } catch (t: Throwable) {
            archetypesLoadState = ArchetypesLoadState.Failed(message(t))
        }
    }

    // MARK: - Path selection & toggles

    /**
     * Apply an archetype preset: auto-fills sports, archetype id, and merges
     * the partial personality params on top of defaults. Mirrors RN's
     * `applyArchetypePreset()`.
     */
    fun applyArchetype(row: PresetArchetypeRow) {
        // Row.id may not match a known enum case (server can ship new ids) —
        // leave archetype null (fully-custom) rather than crashing on decode.
        val archetype = AgentArchetype.entries.firstOrNull { it.raw == row.id }
        draft = draft.copy(
            archetype = archetype,
            preferredSports = row.recommendedSports,
            personalityParams = AgentPersonalityParams.applying(row.personalityParams),
            customInsights = row.customInsights,
        )
    }

    /**
     * Reset to the "fully-custom" path: clears the archetype but keeps the
     * user's chosen sports. Mirrors RN's `handleSelectPath('scratch')` flow.
     */
    fun clearArchetype() {
        draft = draft.copy(
            archetype = null,
            personalityParams = AgentPersonalityParams.default,
            customInsights = AgentCustomInsights.empty,
        )
    }

    /**
     * Toggle a sport selection. Plain multi-select — MLB used to be exclusive
     * (single-sport Statcast payload) but the pipeline now supports mixing it.
     */
    fun toggleSport(sport: AgentSport) {
        val current = draft.preferredSports
        draft = if (current.contains(sport)) {
            draft.copy(preferredSports = current.filter { it != sport })
        } else {
            draft.copy(preferredSports = current + sport)
        }
    }

    // MARK: - Validation

    /** Whether the user can advance past the given step. Mirrors `validateScreen()`. */
    fun canProceed(from: Int): Boolean = when (from) {
        0 -> draft.preferredSports.isNotEmpty()
        1 -> identityValidationError() == null
        2, 3, 4, 5 -> true
        else -> false
    }

    /**
     * Builder-independent identity validation. The pixelwave builder places
     * Identity last (rather than at legacy step index 1), so submission must
     * not rely on the old wizard's numeric step gate.
     */
    fun identityValidationError(): String? {
        val trimmed = draft.name.trim()
        return when {
            trimmed.isEmpty() -> "Please enter a name for your agent"
            trimmed.length > 50 -> "Name must be 50 characters or less"
            existingAgentNames.any { it.trim().equals(trimmed, ignoreCase = true) } ->
                "You already have an agent named \"$trimmed\". Please choose a different name."
            draft.avatarEmoji.isEmpty() -> "Please select an emoji"
            draft.avatarColor.isEmpty() -> "Please select a color"
            else -> null
        }
    }

    fun hasDuplicateName(): Boolean {
        val trimmed = draft.name.trim()
        return trimmed.isNotEmpty() &&
            existingAgentNames.any { it.trim().equals(trimmed, ignoreCase = true) }
    }

    /** Surface-friendly explanation of why a step is blocked. Mirrors `getValidationError()`. */
    fun validationError(stepIndex: Int): String? = when (stepIndex) {
        0 -> if (draft.preferredSports.isEmpty()) "Please select at least one sport" else null
        1 -> identityValidationError()
        else -> null
    }

    // MARK: - Navigation

    fun advance() {
        if (step < totalSteps - 1) step += 1
    }

    fun back() {
        if (step > 0) step -= 1
    }

    // MARK: - Submission

    /**
     * Submit the draft via the edge function. Sets `submitState` to either
     * `.succeeded(agent)` or `.failed(reason)`.
     */
    suspend fun submit(autoModeForcedOff: Boolean, source: String = "agents", attempt: Int = 1): Agent? {
        val validationError = when {
            draft.preferredSports.isEmpty() -> "Please select at least one sport"
            else -> identityValidationError()
        }
        if (validationError != null) {
            submitState = SubmitState.Failed(validationError)
            return null
        }
        val trimmedName = draft.name.trim()
        // Honor the "Pro auto-slot full" gate — flip auto_generate off before
        // serializing so the server sees the user's effective intent (manual).
        val shouldStartAuto = draft.autoGenerate && !autoModeForcedOff
        val input = CreateAgentInput(
            name = trimmedName,
            avatarEmoji = draft.avatarEmoji,
            avatarColor = draft.avatarColor,
            preferredSports = draft.preferredSports,
            archetype = draft.archetype,
            personalityParams = draft.personalityParams,
            customInsights = draft.customInsights,
            autoGenerate = shouldStartAuto,
            autoGenerateTime = draft.autoGenerateTime,
            autoGenerateTimezone = draft.autoGenerateTimezone,
        )
        AnalyticsService.track("Agent Creation Submitted", mapOf(
            "source" to source, "attempt" to attempt,
            "sport_count" to draft.preferredSports.size, "auto_generate" to shouldStartAuto))
        submitState = SubmitState.Submitting
        return try {
            val agent = createAgent(input)
            AnalyticsService.track("Agent Creation Confirmed", mapOf("agent_id" to agent.id, "source" to source, "attempt" to attempt))
            submitState = SubmitState.Succeeded(agent)
            agent
        } catch (cancellation: CancellationException) {
            submitState = SubmitState.Idle
            throw cancellation
        } catch (t: Throwable) {
            AnalyticsService.track("Agent Creation Attempt Failed", mapOf("source" to source, "attempt" to attempt))
            if (source != "onboarding" || attempt == 2) {
                AnalyticsService.track("Agent Creation Failed", mapOf("source" to source))
            }
            submitState = SubmitState.Failed(message(t))
            null
        }
    }

    // MARK: - Lifecycle teardown

    fun close() = scope.cancel()

    companion object {
        const val totalSteps = 6

        private fun message(t: Throwable): String =
            t.message?.takeIf { it.isNotEmpty() } ?: "Unknown error"
    }
}
