package com.wagerproof.app.features.watchlist

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri

fun openBetslip(ctx: Context, url: String, eventLink: String? = null) {
    if (startBetslip(ctx, url)) return
    val fallback = eventLink?.takeIf { it.isNotBlank() && !it.contains("{") } ?: return
    startBetslip(ctx, fallback)
}

private fun startBetslip(ctx: Context, url: String): Boolean {
    val uri = Uri.parse(url)
    val appIntent = Intent(Intent.ACTION_VIEW, uri).apply {
        addFlags(Intent.FLAG_ACTIVITY_REQUIRE_NON_BROWSER)
    }
    return try {
        ctx.startActivity(appIntent)
        true
    } catch (_: ActivityNotFoundException) {
        try {
            ctx.startActivity(Intent(Intent.ACTION_VIEW, uri))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }
}
