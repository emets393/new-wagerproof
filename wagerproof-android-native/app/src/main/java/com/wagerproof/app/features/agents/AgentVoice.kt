package com.wagerproof.app.features.agents

import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentPick

/** The agent's configured appetite sets its tone, never its confidence or results. */
internal class AgentTone(agent: Agent) {
    private val risk = agent.personalityParams.riskTolerance

    operator fun invoke(neutral: String, professional: String, cheeky: String): String = when (risk) {
        1, 2 -> professional
        4, 5 -> cheeky
        else -> neutral
    }
}

/**
 * A line from the agent on its own profile. It leads with the actual update, then
 * a tap offers guidance for this state and a fact about the agent's setup.
 * Every line is written here. None of it can become a pick or a performance claim.
 *
 * iOS can ask Apple's on-device model whether the tip or the setup fact should
 * come first. Android always offers the tip first, the same as an iPhone without
 * that model.
 */
internal data class AgentMessage(val update: String, val tip: String, val setup: String) {
    /** The line after [current]: update, tip, setup, then the update again. */
    fun after(current: String): String = when (current) {
        update -> tip
        tip -> setup
        else -> update
    }

    companion object {
        fun of(agent: Agent, update: String, tip: String): AgentMessage {
            val tone = AgentTone(agent)
            val params = agent.personalityParams
            val sport = agent.preferredSports.singleOrNull()
            val setup = when {
                params.parlaysOnly -> tone(
                    "I’m set to build parlays only.", "My strategy allows parlays only.", "Just parlays. I like a plot twist.",
                )
                sport != null -> tone(
                    "I’m focused on the ${sport.label} board.", "I review ${sport.label} only.", "It’s ${sport.label} or nothing for me.",
                )
                params.skipWeakSlates -> tone(
                    "I can sit out a weak slate.", "I can pass on weak slates.", "Even I have standards. I can pass.",
                )
                else -> tone(
                    "You can change my sports in Settings.", "Edit my sports in Settings.", "New sport? Put me in via Settings.",
                )
            }
            return AgentMessage(update, tip, setup)
        }
    }
}

/** What the owner's page is showing, for the bubble's purposes. */
internal sealed interface AgentReviewMode {
    data object Loading : AgentReviewMode
    data object Unavailable : AgentReviewMode
    data object Reviewing : AgentReviewMode
    data object Failed : AgentReviewMode
    data object Delayed : AgentReviewMode
    data class Passed(val noGames: Boolean = false, val weakSlate: Boolean = false) : AgentReviewMode
    data object Reviewed : AgentReviewMode
    data class Ready(val canReview: Boolean) : AgentReviewMode
    data object Tickets : AgentReviewMode
}

internal fun agentProfileMessage(agent: Agent, mode: AgentReviewMode, tickets: List<AgentBetItem>): AgentMessage? {
    val tone = AgentTone(agent)
    val log = tone("See my recent reviews in Activity.", "Review the log in Activity.", "Want receipts? Check Activity.")
    if (!agent.isActive && mode != AgentReviewMode.Reviewing) {
        return AgentMessage.of(
            agent, tone("I’m paused.", "Reviews paused.", "On the bench for now."),
            tone("Use the switch to wake me.", "Turn on Autopilot to resume.", "Flip the switch. Put me in."),
        )
    }
    return when (mode) {
        AgentReviewMode.Loading, AgentReviewMode.Unavailable -> null
        AgentReviewMode.Reviewing -> AgentMessage.of(
            agent, tone("I’m checking the board.", "Review in progress.", "Let’s see what the board’s hiding."),
            tone("Follow my progress below.", "Review steps are below.", "You can peek below."),
        )
        AgentReviewMode.Failed -> AgentMessage.of(
            agent, tone("I couldn’t finish that review.", "Review incomplete.", "Hit a snag mid-review."), "See what happened below.",
        )
        AgentReviewMode.Delayed -> AgentMessage.of(
            agent, tone("I’m waiting for an update.", "Awaiting an update.", "Still waiting. I’ve got time."),
            "Pull down to check my status.",
        )
        is AgentReviewMode.Passed -> AgentMessage.of(
            agent, when {
                mode.noGames -> tone("No games in my sports.", "No eligible games.", "My leagues took the day off.")
                mode.weakSlate -> tone("I passed on a weak slate.", "No picks met my criteria.", "Even I’m passing on this board.")
                else -> tone("No new picks this time.", "No picks added.", "Nothing new made the cut.")
            }, log,
        )
        AgentReviewMode.Reviewed -> AgentMessage.of(
            agent, tone("I checked today’s board.", "Today’s review is complete.", "Board checked. Your move."), log,
        )
        is AgentReviewMode.Ready -> if (!mode.canReview) null else AgentMessage.of(
            agent, tone("Ready to check the board.", "Ready for review.", "Let me at that board."),
            tone("Swipe below to start.", "Swipe to begin the review.", "One swipe and I’m on it."),
        )
        AgentReviewMode.Tickets -> ticketMessage(agent, tone, tickets)
    }
}

private fun ticketMessage(agent: Agent, tone: AgentTone, tickets: List<AgentBetItem>): AgentMessage? {
    if (tickets.isEmpty()) return null
    val pending = tickets.filter { it.result == AgentPick.PickResultStatus.PENDING }
    if (pending.isEmpty()) {
        return AgentMessage.of(
            agent, tone("My tickets have settled.", "All tickets settled.", "Final whistle. Grades are in."), "See results in Performance.",
        )
    }
    // Quote only a real selection and its recorded confidence. For a long prop
    // name, prefer a count over a truncated line or direction.
    val strongest = pending.maxBy { it.confidence }
    val name = (strongest as? AgentBetItem.Pick)?.pick?.pickSelection.orEmpty()
    if (strongest.confidence in 4..5 && name.isNotEmpty() && name.length <= 24) {
        val rating = "${strongest.confidence}/5"
        return AgentMessage.of(
            agent, tone("I rated $name $rating.", "$name · $rating confidence", "Oh, hello. $name · $rating"),
            tone("Tap the pick for my reasons.", "Tap to review the evidence.", "Tap it. I can explain."),
        )
    }
    val sport = pending.map { it.sportForFilter }.distinct().singleOrNull()?.let { " ${it.label}" }.orEmpty()
    val count = "${pending.size} open$sport ${if (pending.size == 1) "ticket" else "tickets"}"
    return AgentMessage.of(
        agent, tone("I have $count.", "$count pending.", "$count. Care to peek?"),
        tone("Tap for my reasoning.", "Tap to review each pick.", "Go on. Check my work."),
    )
}
