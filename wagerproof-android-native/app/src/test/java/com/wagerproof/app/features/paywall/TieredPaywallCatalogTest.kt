package com.wagerproof.app.features.paywall

import com.wagerproof.core.models.SubscriptionTier
import org.junit.Assert.*
import org.junit.Test

class TieredPaywallCatalogTest {
    @Test fun packagesMatchSavedPlayBasePlans() {
        for (tier in SubscriptionTier.entries) for (yearly in listOf(false,true)) {
            val period = if(yearly) "yearly" else "monthly"
            assertEquals("${tier.slug}_$period", TieredPaywallCatalog.packageId(tier,yearly))
            assertEquals("wp_tiers_${tier.slug}:$period", TieredPaywallCatalog.productId(tier,yearly))
        }
    }
    @Test fun exactPricesAndAnnualComparisonsMatchIos() {
        assertEquals(listOf(1999,2999,7999),SubscriptionTier.entries.map { TieredPaywallCatalog.priceCents(it,false) })
        assertEquals(listOf(19999,29999,35999),SubscriptionTier.entries.map { TieredPaywallCatalog.priceCents(it,true) })
        assertEquals(71988,TieredPaywallCatalog.comparisonCents(SubscriptionTier.PREMIUM,true))
        assertEquals(155988,TieredPaywallCatalog.comparisonCents(SubscriptionTier.PRO,true))
        assertEquals(58,TieredPaywallCatalog.savings(29999,71988))
        assertEquals(77,TieredPaywallCatalog.savings(35999,155988))
    }
    /** Google Play is the only checkout on Android, including every fallback. */
    @Test fun noPaywallSourceOpensABrowserCheckout() {
        val sources = java.io.File("src/main/java/com/wagerproof/app/features/paywall").walk().filter { it.extension == "kt" }.toList()
        assertTrue(sources.size > 5)
        for (file in sources) for (term in listOf("pay.rev.cat", "stripe_wordmark", "web_checkout"))
            assertFalse("${file.name} contains $term", file.readText().contains(term))
    }
    @Test fun featureAnchorsAreAssignedToCorrectTier() {
        assertEquals(listOf(4,4,3), SubscriptionTier.entries.map { tier -> TieredPaywallCatalog.features.count { it.tier == tier } })
        assertEquals(SubscriptionTier.PRO,TieredPaywallCatalog.features.single { it.id == "agents" }.tier)
        assertEquals(SubscriptionTier.PREMIUM,TieredPaywallCatalog.features.single { it.id == "props" }.tier)
    }
}
