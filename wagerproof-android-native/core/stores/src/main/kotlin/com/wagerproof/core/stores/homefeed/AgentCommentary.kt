package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.models.PickFactor
import com.wagerproof.core.models.PickReasoning

/** Keep the projection and its recorded target together. Never infer a direction from prose. */
fun PickReasoning.commentary(used: MutableSet<String> = mutableSetOf()): String? {
    for (factor in factors) {
        val comparison = factor.visual as? PickFactor.Visual.Comparison ?: continue
        if (comparison.projection.isFinite() && comparison.line.isFinite() && used.add("projection")) {
            return "Model ${HomeFeedFormat.number(comparison.projection)} vs line ${HomeFeedFormat.number(comparison.line)}"
        }
    }
    for (factor in factors) {
        if (factor.visual is PickFactor.Visual.Comparison) continue
        val fact = factor.headline.trim()
        if (fact.isNotEmpty() && fact.length <= 100 && used.add(factor.kind.name + ":" + fact.lowercase().replace(Regex("[0-9.]+"), "#"))) return fact
    }
    return null
}
