package com.wagerproof.app.features.agents.medals

import android.content.Context
import com.wagerproof.core.models.AgentMedalAward
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * The 44 medals an agent can earn. This catalogue belongs to the agent, and is
 * separate from the account's own `Achievement*` medals.
 *
 * `assets/agent_medals/catalog.json` is a copy of iOS's `AgentMedals.json`, and
 * the art beside it is the same set as WebP.
 */
@Serializable
internal data class AgentMedalCatalog(val families: List<Family>, val medals: List<Medal>) {
    @Serializable
    data class Family(val id: String, val name: String, val note: String)

    @Serializable
    data class Medal(
        val id: String,
        val family: String,
        val name: String,
        val short: String,
        val rule: String,
        /** 3 when the medal upgrades from bronze to silver to gold, or 1. */
        val grades: Int,
    ) {
        /** A locked medal shows its first grade. */
        fun artFile(grade: Int?): String {
            val shown = grade ?: 1
            val suffix = if (grades == 3 && shown < 3) "-g$shown" else ""
            return "medal-" + id.removePrefix("agent.").replace('.', '-') + suffix + ".webp"
        }

        fun artUri(award: AgentMedalAward?): String = "file:///android_asset/$FOLDER/${artFile(award?.grade)}"
    }

    private val ids by lazy { medals.map { it.id }.toSet() }

    operator fun contains(id: String): Boolean = id in ids

    /** Unlocked medals newest first, then the next one to earn in each family. */
    fun preview(awards: Map<String, AgentMedalAward>): List<Medal> {
        val unlocked = medals.filter { it.id in awards }.sortedByDescending { awards.getValue(it.id).date }
        val next = families.mapNotNull { family -> medals.firstOrNull { it.family == family.id && it.id !in awards } }
        return unlocked + next
    }

    companion object {
        private const val FOLDER = "agent_medals"
        private val json = Json { ignoreUnknownKeys = true }
        private var loaded: AgentMedalCatalog? = null

        fun parse(text: String): AgentMedalCatalog = json.decodeFromString(serializer(), text)

        /** Read once from the app's assets. Call it on the main thread. */
        fun get(context: Context): AgentMedalCatalog = loaded
            ?: parse(context.assets.open("$FOLDER/catalog.json").bufferedReader().use { it.readText() }).also { loaded = it }
    }
}

internal fun medalStatus(award: AgentMedalAward?): String {
    if (award == null) return "Locked"
    val grade = award.grade?.let { listOf("Bronze", "Silver", "Gold").getOrNull(it - 1) } ?: "Earned"
    return "$grade · ${award.date}"
}
