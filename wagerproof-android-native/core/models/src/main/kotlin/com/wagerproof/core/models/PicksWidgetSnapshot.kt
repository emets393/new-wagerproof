package com.wagerproof.core.models

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.serialization.Serializable

/** Only artwork leaves the feed. Never include an agent name or ID in a pick. */
@Serializable
data class WidgetFace(val color: String, val spriteIndex: Int)

@Serializable
data class PicksWidgetItem(
    val title: String,
    val mark: String,
    val sport: String,
    val matchup: String,
    val price: String?,
    val dateKey: String,
    val startsAt: Long?,
    val reason: String?,
    val agents: List<WidgetFace>,
    val url: String,
) {
    fun isUpcoming(now: Instant) = startsAt?.let { it > now.toEpochMilli() }
        ?: (dateKey >= WidgetClock.day(now))
}

@Serializable
data class PicksWidgetSnapshot(val items: List<PicksWidgetItem>, val updatedAt: Long)

@Serializable
data class WidgetAccess(val picks: Boolean, val agents: Boolean, val outliers: Boolean)

object WidgetClock {
    private val eastern = ZoneId.of("America/New_York")
    fun day(now: Instant): String = now.atZone(eastern).toLocalDate().toString()

    // No offset? Keep through the Eastern day instead of guessing a kickoff zone.
    fun expiry(raw: String?): Long? {
        val date = raw?.trim()?.takeIf { it.isNotBlank() } ?: return null
        return runCatching { Instant.parse(date).toEpochMilli() }.getOrNull()
            ?: runCatching { LocalDate.parse(date.take(10)).plusDays(1).atStartOfDay(eastern).toInstant().toEpochMilli() }.getOrNull()
    }

    fun label(start: Long?, date: String?, now: Instant): String {
        val time = start?.let { Instant.ofEpochMilli(it).atZone(eastern) }
        val day = time?.toLocalDate() ?: runCatching { LocalDate.parse(date?.take(10)) }.getOrNull() ?: return ""
        val today = now.atZone(eastern).toLocalDate()
        if (kotlin.math.abs(day.toEpochDay() - today.toEpochDay()) > 6) return day.format(DateTimeFormatter.ofPattern("MMM d", Locale.US))
        val weekday = day.format(DateTimeFormatter.ofPattern("EEE", Locale.US))
        if (time == null) return if (day == today) "Today" else weekday
        return (if (day == today) "" else "$weekday ") + time.format(DateTimeFormatter.ofPattern("h:mm a", Locale.US)) + " ET"
    }
}
