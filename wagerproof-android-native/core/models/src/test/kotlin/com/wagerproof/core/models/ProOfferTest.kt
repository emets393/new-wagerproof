package com.wagerproof.core.models

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ProOfferTest {
    @Test fun permanentIdentifiers() {
        assertEquals("wagerproof_pro_v1", ProOffer.OFFERING_ID)
        assertEquals(listOf("\$rc_monthly", "\$rc_annual"), ProOffer.Period.entries.map { it.packageId })
        assertEquals(listOf("wagerproof_pro:monthly", "wagerproof_pro:yearly"), ProOffer.Period.entries.map { it.productId })
        assertEquals(listOf(2999, 23999), ProOffer.Period.entries.map { it.usdCents })
    }

    @Test fun buyersAreFullProAndNeverEnrolledInTiers() {
        val ids = ProOffer.Period.entries.flatMap { listOf(it.productId, it.productId.substringBefore(':')) }.toSet()
        assertEquals(SubscriptionTier.PRO, SubscriptionTier.resolve(setOf("WagerProof Pro")))
        assertFalse(SubscriptionTier.isTieredCustomer(ids, setOf("WagerProof Pro")))
    }

    @Test fun annualSavingsUseRealPrices() {
        assertEquals(33, ProOffer.savingsPercent(239_990_000, 29_990_000L * 12))
        assertNull(ProOffer.savingsPercent(30, 30))
        assertNull(ProOffer.savingsPercent(0, 30))
    }

    @Test fun onlySevenDaysCountsAsThePromisedTrial() {
        assertTrue(ProOffer.isPromisedTrial("P1W"))
        assertTrue(ProOffer.isPromisedTrial("P7D"))
        for (other in listOf(null, "P3D", "P1M", "")) assertFalse(ProOffer.isPromisedTrial(other))
    }

    @Test fun billingLineNeverPromisesAnUnavailableTrial() {
        assertEquals("7 days free, then $29.99/mo", ProOffer.billingLine(ProOffer.Period.MONTHLY, "$29.99", true))
        assertEquals("Billed today at $29.99/mo", ProOffer.billingLine(ProOffer.Period.MONTHLY, "$29.99", false))
        assertEquals("Billed today at $239.99/yr", ProOffer.billingLine(ProOffer.Period.ANNUAL, "$239.99", true))
        assertFalse(ProOffer.purchaseLabel(false).contains("free"))
    }
}
