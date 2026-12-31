package com.wagerproof.core.services

import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import kotlinx.serialization.json.*

/** Admin-only review. Reads use the signed-in user's RLS and writes use the existing writer action. */
object StoryReviewService {
    private val db get() = SupabaseClients.main
    private fun JsonObject.text(key: String) = (get(key) as? JsonPrimitive)?.contentOrNull
    data class Trigger(val id: String, val situation: String, val day: String, val priority: String, val story: String?)
    data class Subject(val id: String, val name: String, val game: String, val removed: Boolean, val facts: String)
    data class Draft(val id: String, val title: String, val text: String, val warnings: String)

    suspend fun inbox(day: String) = db.from("story_candidates")
        .select(Columns.list("id","situation","slate_date","priority","status","story_id")) {
            filter { gte("slate_date", day); neq("status","expired"); neq("status","dismissed") }
            order("priority", Order.DESCENDING)
        }.decodeList<JsonObject>().map {
            Trigger(it.getValue("id").jsonPrimitive.content,it.text("situation").orEmpty(),
                it.text("slate_date").orEmpty(),it.text("priority").orEmpty(),it.text("story_id"))
        }

    suspend fun subjects(id: String) = db.from("story_candidate_subjects")
        .select(Columns.list("id","subject_label","game_label","removed","facts","priority")) {
            filter { eq("candidate_id", id) }
            order("priority", Order.DESCENDING)
        }.decodeList<JsonObject>().map {
            val facts = (it["facts"] as? JsonObject)?.entries.orEmpty().mapNotNull { (name,value) ->
                val text = (value as? JsonPrimitive)?.contentOrNull ?: return@mapNotNull null
                "${name.replace('_',' ')} · $text"
            }.joinToString("\n")
            Subject(it.getValue("id").jsonPrimitive.content,it.text("subject_label").orEmpty(),
                it.text("game_label").orEmpty(),it.text("removed") == "true",facts)
        }

    suspend fun exclude(id: String, removed: Boolean) {
        db.from("story_candidate_subjects").update({ set("removed", removed) }) { filter { eq("id",id) } }
    }

    suspend fun dismiss(id: String) {
        db.from("story_candidates").update({ set("status", "dismissed") }) { filter { eq("id",id) } }
    }

    private fun JsonObject.draft(warnings: String = ""): Draft {
        val article = buildList<String> {
            for (block in (get("blocks") as? JsonArray).orEmpty()) {
                val row = block.jsonObject
                row.text("text")?.let { add(it) }
                for (section in listOf(row) + (row["sections"] as? JsonArray).orEmpty().map { it.jsonObject }) {
                    section.text("heading")?.let { add(it) }
                    (section["paragraphs"] as? JsonArray)?.forEach { add(it.jsonPrimitive.content) }
                }
            }
        }.joinToString("\n\n")
        return Draft(getValue("id").jsonPrimitive.content,text("title").orEmpty(),
            article.ifBlank { text("teaser").orEmpty() },warnings)
    }

    suspend fun existing(id: String) = db.from("stories").select(Columns.list("id","title","blocks","teaser")) {
        filter { eq("id",id) }
    }.decodeSingle<JsonObject>().draft()

    suspend fun write(candidate: String?, story: String?, notes: String): Draft {
        val body = buildJsonObject {
            when {
                story != null -> { put("action","reply"); put("story_id",story); put("message",notes) }
                candidate != null -> { put("action","start"); put("candidate_id",candidate); put("notes",notes) }
                else -> { put("action","start_manual"); put("notes",notes) }
            }
        }
        val result = EdgeFunctions.post("story-writer",body.toString(),EdgeFunctions.requireAccessToken())
        check(result.isSuccess)
        val reply = Json.parseToJsonElement(result.body).jsonObject
        return reply.getValue("story").jsonObject.draft(
            (reply["warnings"] as? JsonArray).orEmpty().joinToString("\n") { it.jsonPrimitive.content })
    }
}
