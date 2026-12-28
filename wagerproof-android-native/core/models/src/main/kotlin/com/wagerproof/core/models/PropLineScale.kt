package com.wagerproof.core.models

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/** One side of a book's offer. The two best prices need not be at the same line. Build with [of]. */
@ConsistentCopyVisibility
data class PropLinePrice private constructor(val line: Double, val odds: Int, val book: String?) {
    companion object {
        /** Null unless both the line and the American price are usable. */
        fun of(line: Double?, odds: Int?, book: String? = null): PropLinePrice? {
            if (line == null || !line.isFinite() || odds == null || abs(odds.toLong()) !in 100L..1_000_000L) return null
            return PropLinePrice(line, odds, book?.takeIf { it.isNotBlank() })
        }
    }
}

data class PropLineAdjustment(val line: Double, val over: PropLinePrice?, val under: PropLinePrice?) {
    /** A "what if" line: no book posts it, so there is nothing to price or save. */
    val isPreview: Boolean get() = over == null && under == null
}

/**
 * A half-point threshold for each distinct whole-number outcome, plus every exact
 * quote (including whole-number lines). Slider positions are indices, so rounding
 * can never attach a price to a nearby line.
 *
 * Port of iOS `PropLineScale`. Keep the two in step.
 */
class PropLineScale(
    val base: Double?,
    recent: List<Double>,
    private val overs: List<PropLinePrice> = emptyList(),
    private val unders: List<PropLinePrice> = emptyList(),
) {
    val lines: List<Double> = options(base, recent, (overs + unders).map { it.line })

    /** Null at the original line, or at a line this scale does not offer. */
    fun adjustment(line: Double?): PropLineAdjustment? {
        if (line == null || line == base || lines.none { it == line }) return null
        fun best(prices: List<PropLinePrice>) = prices.filter { it.line == line }.maxByOrNull { it.odds }
        return PropLineAdjustment(line, best(overs), best(unders))
    }

    private companion object {
        fun options(base: Double?, recent: List<Double>, quoted: List<Double>): List<Double> {
            if (base == null || !base.isFinite()) return emptyList()
            val options = (quoted + base).toMutableList()
            val sample = recent.filter { it.isFinite() }
            if (sample.isNotEmpty()) {
                val low = sample.min()
                val high = sample.max()
                val lower = max(min(0.5, min(base, floor(low) + 0.5)), floor(min(base - 2, low - 1)) + 0.5)
                val upper = ceil(max(base + 2, high)) + 0.5
                val center = floor(base) + 0.5
                // Bound the generated range even for an outlier in a yardage feed.
                for (offset in -150..150) {
                    val value = center + offset
                    if (value in lower..upper) options += value
                }
            }
            // Boxed -0.0 and 0.0 are different set members; adding 0.0 folds them together.
            return options.map { it + 0.0 }.distinct().sorted()
        }
    }
}
