package com.wagerproof.app.visual

import android.content.Context
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.edit
import com.wagerproof.app.features.watchlist.WatchlistBody
import com.wagerproof.app.features.watchlist.WatchlistStore
import com.wagerproof.core.services.BetslipLinkRow
import com.wagerproof.core.services.GameFinal
import com.wagerproof.core.stores.homefeed.*
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.time.Instant
import java.time.temporal.ChronoUnit

/** The real Watchlist sheet over saved picks and sportsbook replies that never leave the device. */
@Composable
internal fun WatchlistFixture(state: String) {
    val context = LocalContext.current
    val store = remember(state) {
        // Written as saved data, because the store itself refuses a game that has started.
        context.getSharedPreferences("watchlist.v1.fixture", Context.MODE_PRIVATE).edit(commit = true) {
            clear().putString("picks", Json.encodeToString(picks(state)))
        }
        WatchlistStore(context, "fixture")
    }
    val finals = mapOf("nba|3" to GameFinal(95, 100))
    WatchlistBody(store, finals, {}, {}, Modifier.fillMaxSize().safeDrawingPadding()) { _, game ->
        if (state == "failed" && game == "1") null else quotes(state).filter { it.first == game }.map { it.second }
    }
}

private val celtics = SavedTeam("Boston Celtics", "BOS")
private val heat = SavedTeam("Miami Heat", "MIA")
private val chiefs = SavedTeam("Kansas City Chiefs", "KC")
private val bills = SavedTeam("Buffalo Bills", "BUF")

/** The Home fixture's Bills and Celtics picks, so each state can be compared with iOS pick for pick. */
private fun picks(state: String): List<SavedPick> {
    fun start(hours: Long) = Instant.now().plus(hours, ChronoUnit.HOURS)
    val buffalo = SavedPick("nfl|kc-buf", "NFL", "Bills −1.5", "KC @ BUF", "spread", "home", -1.5, null,
        HomeFeedFormat.dateKey(start(6)), start(6).toEpochMilli(), -112, away = chiefs, home = bills)
    val boston = SavedPick("nba|1", "NBA", "Celtics −3.5", "BOS @ MIA", "spread", "away", -3.5, null,
        HomeFeedFormat.dateKey(start(5)), start(5).toEpochMilli(), -110, away = celtics, home = heat)
    val past = Instant.now().minus(1, ChronoUnit.DAYS)
    val done = boston.copy(game = "nba|3", date = HomeFeedFormat.dateKey(past), start = past.toEpochMilli())
    return when (state) {
        "results" -> listOf(buffalo) + listOf("−3.5" to -3.5, "−5" to -5.0, "−7.5" to -7.5).map { (label, line) -> done.copy(title = "Celtics $label", line = line) } +
            done.copy(game = "nba|4", title = "Celtics ML", market = "moneyline", line = null)
        "empty" -> emptyList()
        "changed" -> listOf(buffalo)
        "same-game" -> listOf(buffalo, buffalo.copy(title = "Over 47.5", market = "total", side = "over", line = 47.5, original = -110, price = -110))
        "pending" -> listOf(buffalo, boston.copy(title = "Celtics ML", market = "moneyline", line = null, price = null, original = null))
        else -> listOf(buffalo, boston)
    }
}

private fun quotes(state: String): List<Pair<String, BetslipLinkRow>> {
    fun row(book: String, market: String, side: String, point: Double, price: Int, sid: String) =
        BetslipLinkRow(book, market = market, selection = side, point = point, price = price, link = "https://example.invalid/$sid", sid = sid,
            updatedAt = Instant.now().toString())
    val moved = "kc-buf" to row("draftkings", "spreads", "home", -2.5, -105, "1")
    val same = "kc-buf" to row("williamhill_us", "spreads", "home", -1.5, -115, "2")
    return when (state) {
        "same-game" -> listOf("kc-buf" to row("draftkings", "spreads", "home", -1.5, -112, "1"), "kc-buf" to row("draftkings", "totals", "over", 47.5, -110, "3"))
        "full" -> listOf(moved, same, "1" to row("williamhill_us", "spreads", "away", -3.5, -108, "4"))
        else -> listOf(moved, same)
    }
}
