package com.wagerproof.app.features.agentresults

import com.wagerproof.core.models.AgentPick.PickResultStatus
import com.wagerproof.core.models.AgentResultsRecap
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import kotlin.math.abs

/** Wording for the results recap, kept apart from the UI so it can be tested. */
internal object AgentResultsFormat {
    fun units(value: Double): String {
        val hundredths = Math.round(abs(value) * 100)
        if (hundredths == 0L) return "0.00u"
        return (if (value > 0) "+" else "−") + String.format(Locale.US, "%.2fu", hundredths / 100.0)
    }

    fun stake(value: Double): String = DecimalFormat("0.#", DecimalFormatSymbols(Locale.US)).format(value) + "u"

    fun count(value: Int, noun: String): String = "$value $noun" + if (value == 1) "" else "s"

    fun day(millis: Long, zone: ZoneId = ZoneId.systemDefault()): String =
        DateTimeFormatter.ofPattern("MMM d").format(Instant.ofEpochMilli(millis).atZone(zone))

    fun time(millis: Long, zone: ZoneId = ZoneId.systemDefault()): String =
        DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT).format(Instant.ofEpochMilli(millis).atZone(zone))

    fun word(result: PickResultStatus): String = when (result) {
        PickResultStatus.WON -> "Won"
        PickResultStatus.LOST -> "Lost"
        PickResultStatus.PUSH -> "Push"
        PickResultStatus.PENDING -> "Pending"
    }

    fun correction(item: AgentResultsRecap.Correction, agent: String?): String {
        val change = if (item.previousResult == item.ticket.result) {
            "Units changed from ${units(item.previousNetUnits)}"
        } else {
            "Changed from ${word(item.previousResult).lowercase()} to ${word(item.ticket.result).lowercase()}"
        }
        return listOfNotNull(agent, change).joinToString(" · ")
    }
}
