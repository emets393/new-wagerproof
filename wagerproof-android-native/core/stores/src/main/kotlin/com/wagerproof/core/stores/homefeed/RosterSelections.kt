package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentParlay
import com.wagerproof.core.models.AgentPick
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.time.Instant

/**
 * The roster shares pending singles with the Home feed. Group them once per list
 * instead of scanning the feed again inside every row and pinned avatar.
 * iOS `RosterSelections`.
 */
class RosterSelections(picks: List<AgentPick>, parlays: List<AgentParlay>, now: Instant = Instant.now()) {
    /** Open tickets by lowercase agent id: soonest slate first, then newest. */
    val byAgent: Map<String, List<AgentBetItem>>

    /** When each agent's newest open ticket was made. */
    val latest: Map<String, String>

    init {
        val today = HomeFeedFormat.dateKey(now)
        val seen = HashSet<String>()
        val groups = LinkedHashMap<String, MutableList<AgentBetItem>>()
        fun add(ticket: AgentBetItem, owner: String) {
            // Date keys are ISO days, so they compare as text.
            if (ticket.result != AgentPick.PickResultStatus.PENDING || ticket.gameDate < today || owner.isEmpty() || !seen.add(ticket.id)) return
            groups.getOrPut(owner.lowercase()) { mutableListOf() }.add(ticket)
        }
        picks.forEach { add(AgentBetItem.Pick(it), it.avatarId) }
        parlays.forEach { add(AgentBetItem.Parlay(it), it.avatarId) }
        val order = compareBy<AgentBetItem> { it.gameDate }.thenByDescending { it.createdAt }.thenBy { it.id }
        byAgent = groups.mapValues { (_, tickets) -> tickets.sortedWith(order) }
        latest = buildMap {
            byAgent.forEach { (id, tickets) ->
                tickets.maxOf { it.createdAt }.takeIf { it.isNotEmpty() }?.let { put(id, it) }
            }
        }
    }
}

/**
 * Up to four short facts behind a ticket. Keeps the agent's own units and
 * qualifiers: a historical rate is not a forecast. iOS `HomeFeedFormat.ticketReasons`.
 */
fun rosterReasons(item: AgentBetItem): List<HomePick.Reason> = when (item) {
    is AgentBetItem.Pick -> rosterReasons(item.pick.keyFactors, item.pick.reasoningText, item.pick.aiDecisionTrace)
    is AgentBetItem.Parlay -> rosterReasons(item.parlay.keyFactors, item.parlay.reasoningText, item.parlay.aiDecisionTrace)
}

internal fun rosterReasons(factors: List<String>?, summary: String, trace: JsonElement?): List<HomePick.Reason> {
    val result = mutableListOf<HomePick.Reason>()
    val seen = HashSet<String>()
    val shownValues = mutableListOf<String>()
    for (metric in (trace as? JsonObject)?.get("leaned_metrics") as? JsonArray ?: JsonArray(emptyList())) {
        val key = metric.text("metric_key") ?: continue
        val value = metric.text("metric_value")?.trim()?.takeIf { text -> text.any(Char::isDigit) } ?: continue
        val line = when (key) {
            "signal_season_record" -> HomePick.Reason(value, "Signal this season")
            "signal_backtest" -> HomePick.Reason("Backtest", value)
            "model_spread_edge" -> HomePick.Reason("Model spread edge", value)
            "home_ats_record" -> HomePick.Reason("Home ATS", value)
            "away_ats_record" -> HomePick.Reason("Away ATS", value)
            "model_away_pred" -> HomePick.Reason("Away projection", value)
            "model_home_pred" -> HomePick.Reason("Home projection", value)
            "market_team_total_under_price" -> HomePick.Reason("Team total under", value)
            "market_team_total_over_price" -> HomePick.Reason("Team total over", value)
            else -> null
        } ?: continue
        if (!seen.add(HomeFeedFormat.fold(line.spoken))) continue
        result += line
        if (result.size == MAX_REASONS) return result
        if (value.length >= 3) shownValues += HomeFeedFormat.fold(value)
    }
    // Older tickets and parlays can have only prose. Prefer a useful sentence to
    // cycling through bare category names such as "Form".
    for (factor in factors.orEmpty()) {
        val text = factor.trim()
        val normalized = HomeFeedFormat.fold(text)
        val isUseful = text.any(Char::isDigit) || text.split(WHITESPACE).count { it.isNotEmpty() } >= 3
        if (!isUseful || shownValues.any { it in normalized } || !seen.add(normalized)) continue
        val split = text.indexOf(": ")
        result += if (split in 1..22) HomePick.Reason(text.take(split), text.drop(split + 2)) else HomePick.Reason("Why", text)
        if (result.size == MAX_REASONS) break
    }
    if (result.isEmpty()) {
        val first = summary.lineSequence().firstOrNull { it.isNotEmpty() }?.substringBefore(". ")?.trim().orEmpty()
        if (first.isNotEmpty()) result += HomePick.Reason("Why", first)
    }
    return result
}

private const val MAX_REASONS = 4
private val WHITESPACE = Regex("\\s+")

private fun JsonElement.text(key: String): String? =
    ((this as? JsonObject)?.get(key) as? JsonPrimitive)?.takeIf { it.isString }?.content
