package com.wagerproof.core.models

import java.util.Locale
import kotlin.math.roundToInt

/**
 * The single paid membership. Monthly and annual unlock the same full access.
 * Identifiers are permanent and deliberately outside the `wp_tiers_` prefix, so
 * older builds and the server treat a buyer as a full Pro member.
 */
object ProOffer {
    const val OFFERING_ID = "wagerproof_pro_v1"
    const val READY_KEY = "pro_catalog_ready"
    const val TRIAL_DAYS = 7

    enum class Period(val packageId: String, val productId: String, val usdCents: Int, val suffix: String) {
        MONTHLY("\$rc_monthly", "wagerproof_pro:monthly", 2999, "/mo"),
        ANNUAL("\$rc_annual", "wagerproof_pro:yearly", 23999, "/yr"),
    }

    fun usd(cents: Int): String = String.format(Locale.US, "$%d.%02d", cents / 100, cents % 100)

    /** Whole-percent saving, or null when there is nothing true to advertise. */
    fun savingsPercent(price: Long, reference: Long): Int? =
        if (price <= 0 || reference <= price) null
        else ((1.0 - price.toDouble() / reference) * 100).roundToInt().takeIf { it > 0 }

    /** Accepts the ISO periods Play may return for the same seven days. */
    fun isPromisedTrial(iso8601: String?): Boolean = iso8601 == "P1W" || iso8601 == "P7D"

    fun purchaseLabel(trial: Boolean) = if (trial) "Start free trial with Google Play" else "Continue with Google Play"

    /** One accurate billing line. Annual has no trial, whatever Play offers. */
    fun billingLine(period: Period, price: String, trial: Boolean): String =
        if (period == Period.MONTHLY && trial) "$TRIAL_DAYS days free, then $price${period.suffix}"
        else "Billed today at $price${period.suffix}"
}
