package com.wagerproof.app.features.watchlist

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri

fun openBetslip(ctx: Context, url: String, eventLink: String? = null): String {
    startBetslip(ctx, url)?.let { return it }
    val fallback = eventLink?.takeIf { it.isNotBlank() && !it.contains("{") } ?: return "failed"
    return if (startBetslip(ctx, fallback) == null) "failed" else "event_fallback"
}

private fun startBetslip(ctx: Context, url: String): String? {
    val uri = Uri.parse(url)
    val appIntent = Intent(Intent.ACTION_VIEW, uri).apply {
        addFlags(Intent.FLAG_ACTIVITY_REQUIRE_NON_BROWSER)
    }
    return try {
        ctx.startActivity(appIntent)
        "app"
    } catch (_: ActivityNotFoundException) {
        try {
            ctx.startActivity(Intent(Intent.ACTION_VIEW, uri))
            "url_accepted"
        } catch (_: ActivityNotFoundException) {
            null
        }
    }
}
