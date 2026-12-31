package com.wagerproof.core.services

import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.query.Columns
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import io.github.jan.supabase.auth.auth
import kotlinx.coroutines.CancellationException
import java.net.URLEncoder

@Serializable
data class BetslipLinkRow(
    @SerialName("bookmaker_key") val bookmakerKey: String,
    @SerialName("bookmaker_title") val bookmakerTitle: String = bookmakerKey,
    val market: String,
    val selection: String,
    val player: String = "",
    val point: Double? = null,
    val price: Int? = null,
    val link: String,
    val sid: String = "",
    @SerialName("event_link") val eventLink: String? = null,
    @SerialName("updated_at") val updatedAt: String? = null,
)

object BetslipLinks {
    val launchBooks = listOf("draftkings", "fanduel", "williamhill_us", "fanatics")

    fun title(key: String): String = when (key) {
        "williamhill_us" -> "Caesars"
        "draftkings" -> "DraftKings"
        "fanduel" -> "FanDuel"
        "fanatics" -> "Fanatics"
        else -> key
    }

    fun preferred(keys: Set<String>): String =
        launchBooks.firstOrNull { keys.contains(it) } ?: "draftkings"

    suspend fun fetch(sport: String, gameId: String): List<BetslipLinkRow>? = runCatching {
        SupabaseClients.cfb.from("betslip_links_live").select(Columns.list(
            "bookmaker_key", "bookmaker_title", "market", "selection", "player", "point", "price", "link", "sid", "event_link", "updated_at",
        )) {
            filter {
                eq("sport", sport)
                ilike("game_id", gameId.replace("_", "\\_").replace("%", "\\%"))
            }
        }.decodeList<BetslipLinkRow>()
    }.getOrElse { error ->
        if (error is CancellationException) throw error
        return null
    }.filter { it.bookmakerKey in launchBooks && !it.link.contains('{') }

    suspend fun refresh(sport: String, gameId: String, markets: List<String>): List<BetslipLinkRow>? {
        val token = EdgeFunctions.accessTokenOrNull() ?: return null
        val user = SupabaseClients.main.auth.currentUserOrNull() ?: return null
        if (user.email.isNullOrBlank() && user.phone.isNullOrBlank()) return null
        val body = buildJsonObject {
            put("sport", sport)
            put("game", gameId)
            putJsonArray("markets") { markets.distinct().sorted().take(12).forEach { add(it) } }
        }
        return try {
            val reply = EdgeFunctions.post("watchlist-refresh", body.toString(), token)
            val status = Json.parseToJsonElement(reply.body).jsonObject["status"]?.jsonPrimitive?.content
            if (status in listOf("refreshed", "cached")) fetch(sport, gameId) else null
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (_: Exception) { null }
    }

    fun hides(market: String, title: String): Boolean {
        if (market == "custom") return true
        val text = title.lowercase()
        return "1h" in text || "first half" in text || "team total" in text
    }

    fun match(rows: List<BetslipLinkRow>, market: String, selection: String, player: String?, propMarket: String?): List<BetslipLinkRow> =
        rows.filter { row ->
            row.selection == selection && if (market == "prop") {
                row.player.trim().equals(player.orEmpty().trim(), ignoreCase = true) && row.market == propMarket
            } else row.player.isBlank() && row.market == market
        }

    fun label(row: BetslipLinkRow): String {
        val parts = mutableListOf(title(row.bookmakerKey))
        if (row.point != null && row.market != "h2h") {
            parts += if (row.market == "spreads" || row.market == "spreads_h1") {
                if (row.point > 0) "+${row.point}" else row.point.toString()
            } else "${if (row.selection == "under") "U" else "O"} ${row.point}"
        }
        row.price?.let { parts += if (it > 0) "(+$it)" else "($it)" }
        return parts.joinToString(" ")
    }

    fun url(book: String, legs: List<BetslipLinkRow>): String? {
        if (book !in launchBooks || legs.isEmpty()) return null
        if (legs.any { it.bookmakerKey != book || it.sid.isBlank() || it.link.contains('{') }) return null
        if (legs.size == 1) return legs.first().link
        fun encode(value: String) = URLEncoder.encode(value, "UTF-8")
        return when (book) {
            "draftkings" -> "https://sportsbook.draftkings.com/?outcomes=${legs.joinToString(",") { encode(it.sid) }}"
            "fanduel" -> {
                val markets = legs.map { marketId(it.link) ?: return null }
                "https://sportsbook.fanduel.com/addToBetslip?marketIds=${markets.joinToString(",") { encode(it) }}&selectionIds=${legs.joinToString(",") { encode(it.sid) }}"
            }
            "williamhill_us" -> "https://sportsbook.caesars.com/betslip?selectionIds=${legs.joinToString(",") { encode(it.sid) }}&dl=betslip"
            "fanatics" -> fanatics(legs)
            else -> null
        }
    }

    /** A single-leg link can lack the identifiers a parlay link needs. */
    fun canCombine(row: BetslipLinkRow): Boolean = when (row.bookmakerKey) {
        "fanduel" -> row.sid.isNotBlank() && marketId(row.link) != null
        "fanatics" -> url("fanatics", listOf(row, row)) != null
        "draftkings", "williamhill_us" -> row.sid.isNotBlank()
        else -> false
    }

    private fun marketId(link: String): String? =
        link.substringAfter("marketId=", "").substringBefore("&").takeIf { it.isNotBlank() }

    private fun fanatics(legs: List<BetslipLinkRow>): String? {
        val json = Json { ignoreUnknownKeys = true }
        val combined = mutableListOf<Map<String, String>>()
        for (leg in legs) {
            val raw = leg.link.substringAfter("deep_link_sub1=", "").substringBefore("&")
            val decoded = java.net.URLDecoder.decode(raw, "UTF-8")
            val payload = runCatching { json.decodeFromString<FanaticsPayload>(decoded) }.getOrNull() ?: return null
            combined += payload.legs
        }
        val encoded = URLEncoder.encode(json.encodeToString(FanaticsPayload(combined)), "UTF-8")
        val base = legs.first().link.substringBefore("deep_link_sub1=")
        val rest = legs.first().link.substringAfter("deep_link_sub1=").substringAfter("&", "")
        val suffix = if (rest.isBlank()) "" else "&$rest"
        return "${base}deep_link_sub1=$encoded$suffix"
    }
}

@Serializable
private data class FanaticsPayload(val legs: List<Map<String, String>>)
