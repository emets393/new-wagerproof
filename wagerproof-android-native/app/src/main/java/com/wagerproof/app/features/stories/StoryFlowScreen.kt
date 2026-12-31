package com.wagerproof.app.features.stories

import com.wagerproof.core.services.AnalyticsService

import android.annotation.SuppressLint
import android.content.Intent
import android.net.Uri
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.BookmarkBorder
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.wagerproof.app.AppGraph
import com.wagerproof.app.features.outliers.OutlierTeamPalette
import com.wagerproof.app.features.paywall.PaywallDialogHost
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.CFBTeamAssets
import com.wagerproof.core.models.NCAABTeamAssets
import com.wagerproof.core.models.NFLTeamAssets
import com.wagerproof.core.models.SportLeague
import com.wagerproof.core.services.EdgeFunctions
import com.wagerproof.core.stores.MainTabStore
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.HomePropsLink

/**
 * A story from notification tap to pick saved: the big-play intro when the
 * owner turned it on, then the story page shown inside the app. The Android
 * twin of iOS `StoryFlowView`. See .claude/docs/36_edge_stories.md.
 */
@Composable
fun StoryFlowScreen(story: StoryPage, graph: AppGraph, userId: String?) {
    LaunchedEffect(story.id) {
        AnalyticsService.track("Story Opened", mapOf("story_id" to story.id.toString()))
        AnalyticsService.reached("story")
    }
    var introDone by remember(story.id) { mutableStateOf(!story.dramaticIntro) }
    Box(Modifier.fillMaxSize().background(Color(0xFF0A0A0A))) {
        if (introDone) StoryReader(story, graph, userId)
        else StoryIntro(story, headshot = { player -> headshot(graph, player) }) { introDone = true }
    }
}

// ---------------------------------------------------------------------------
// Reader
// ---------------------------------------------------------------------------

@Composable
private fun StoryReader(story: StoryPage, graph: AppGraph, userId: String?) {
    val context = LocalContext.current
    val watchlist = remember(userId) { userId?.let(graph::watchlist) }
    val saveable = remember(story) { if (story.picksLocked) emptyList() else story.bets.filter { it.savedPick() != null } }
    val items = remember(saveable) { saveable.mapNotNull { it.savedPick() } }
    val saved = items.isNotEmpty() && watchlist?.contains(items) == true
    val games = remember(story) { story.games }
    var choosing by remember { mutableStateOf(false) }
    var progress by remember(story.id) { mutableFloatStateOf(0f) }
    var showPaywall by remember { mutableStateOf(false) }
    PaywallDialogHost(showPaywall, "tier_upgrade_pro", onDismiss = { showPaywall = false })
    if (choosing) GameChooser(games, onDismiss = { choosing = false }) { choosing = false; openPick(graph, it) }

    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(start = 6.dp, end = 6.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            BarButton(AppIcon.XMARK, "Close") { StoryPresenter.close() }
            Spacer(Modifier.weight(1f))
            Row(
                Modifier.height(32.dp).clip(CircleShape).background(AppColors.appSurfaceMuted).padding(horizontal = 14.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Icon(AppIcon.LOCK_FILL.imageVector, null, tint = AppColors.appTextSecondary, modifier = Modifier.size(13.dp))
                Text("wagerproof.bet", color = AppColors.appTextSecondary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
            Spacer(Modifier.weight(1f))
            BarButton(AppIcon.SQUARE_AND_ARROW_UP, "Share this story") {
                // The public page, not the in-app view of it.
                val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, StoryLinks.page(story.id))
                context.startActivity(Intent.createChooser(send, null))
            }
        }
        HorizontalDivider(color = AppColors.appBorder)
        // Holds its place while the sign-in loads, so the bar below never starts at the top.
        // Clipped because a loading WebView paints its dark backing over the header.
        Box(Modifier.weight(1f).fillMaxWidth().clipToBounds()) {
            StoryWebPage(story.id, Modifier.fillMaxSize()) { progress = it }
            if (progress < 1f) Box(Modifier.fillMaxWidth(progress).height(2.dp).background(AppColors.appPrimary))
        }
        val locked = story.picksLocked
        val canSave = items.isNotEmpty() && watchlist != null
        if (locked || canSave || games.isNotEmpty()) {
            HorizontalDivider(color = AppColors.appBorder)
            Row(
                Modifier.fillMaxWidth().background(AppColors.appSurfaceElevated).navigationBarsPadding()
                    .padding(start = 18.dp, end = 18.dp, top = 12.dp, bottom = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (locked) FilledAction(AppIcon.LOCK_FILL.imageVector, "Unlock the pick", null, Modifier.weight(1f)) { showPaywall = true }
                if (canSave) FilledAction(
                    if (saved) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder,
                    if (saved) "Saved" else if (items.size > 1) "Save all ${items.size} picks" else "Save pick",
                    saveable.mapNotNull { it.title }.joinToString(" · "), Modifier.weight(1f),
                ) { watchlist?.toggle(items, "story") }
                if (games.isNotEmpty()) {
                    val label = if (games.size > 1) "Open games" else if (games[0].market == "prop") "Open player" else "Open game"
                    val shape = RoundedCornerShape(14.dp)
                    Row(
                        (if (locked || canSave) Modifier.width(136.dp) else Modifier.weight(1f)).height(52.dp).clip(shape)
                            .border(1.dp, AppColors.appBorderStrong, shape)
                            .clickable { if (games.size == 1) openPick(graph, games[0]) else choosing = true },
                        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(label, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                        Icon(AppIcon.CHEVRON_RIGHT.imageVector, null, tint = AppColors.appTextPrimary, modifier = Modifier.size(18.dp))
                    }
                }
            }
        } else Spacer(Modifier.navigationBarsPadding())
    }
}

/** A story about several games asks which one to open. */
@Composable
private fun GameChooser(games: List<StoryPick>, onDismiss: () -> Unit, onPick: (StoryPick) -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss, title = { Text("Which one?") },
        text = {
            Column {
                games.forEach { game ->
                    Text(if (game.market == "prop") game.player ?: game.matchup ?: "Player" else game.matchup ?: "Game",
                        color = AppColors.appPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.fillMaxWidth().clickable { onPick(game) }.padding(vertical = 14.dp))
                }
            }
        },
        confirmButton = {}, dismissButton = { TextButton(onDismiss) { Text("Cancel") } },
    )
}

/**
 * The story page from the website, inside the app. The reader's token goes
 * with the first request so the site can show a subscriber a pick everyone
 * else sees locked. Links are refused: the reader never leaves the app.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun StoryWebPage(id: String, modifier: Modifier, onProgress: (Float) -> Unit) {
    var token by remember(id) { mutableStateOf<String?>(null) }
    var ready by remember(id) { mutableStateOf(false) }
    LaunchedEffect(id) {
        token = runCatching { EdgeFunctions.accessTokenOrNull() }.getOrNull()
        ready = true
    }
    if (!ready) return
    AndroidView(modifier = modifier, factory = { context ->
        WebView(context).apply {
            setBackgroundColor(0xFF0A0A0A.toInt())
            // The weather graphic is animated SVG; nothing on the page needs more.
            settings.javaScriptEnabled = true
            webChromeClient = object : WebChromeClient() {
                override fun onProgressChanged(view: WebView, newProgress: Int) = onProgress(newProgress / 100f)
            }
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                    if (request.url == Uri.parse(StoryLinks.page(id))) return false
                    if (request.isForMainFrame && request.hasGesture() && request.url.scheme == "https") {
                        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, request.url)) }
                    }
                    return true
                }
            }
            loadUrl(StoryLinks.page(id), token?.let { mapOf("Authorization" to "Bearer $it") } ?: emptyMap())
        }
    })
}

@Composable
private fun BarButton(icon: AppIcon, label: String, onClick: () -> Unit) {
    Box(Modifier.size(44.dp).clip(CircleShape).clickable(onClick = onClick), Alignment.Center) {
        Icon(icon.imageVector, label, tint = AppColors.appTextPrimary, modifier = Modifier.size(20.dp))
    }
}

@Composable
private fun FilledAction(icon: ImageVector, title: String, detail: String?, modifier: Modifier, onClick: () -> Unit) {
    val ink = Color(0xFF052E16)
    Row(
        modifier.height(52.dp).clip(RoundedCornerShape(14.dp)).background(AppColors.appPrimary).clickable(onClick = onClick).padding(horizontal = 12.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = ink, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(8.dp))
        Column(Modifier.weight(1f, fill = false)) {
            Text(title, color = ink, fontSize = 15.sp, lineHeight = 18.sp, fontWeight = FontWeight.ExtraBold, maxLines = 1)
            if (detail != null) Text(detail, color = ink, fontSize = 11.5.sp, lineHeight = 14.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * Close the story and show what its pick is about: the player's props, or the
 * game's own page. A game that is not on today's slate just lands on Home.
 */
private fun openPick(graph: AppGraph, pick: StoryPick) {
    StoryPresenter.close()
    val id = pick.gameId ?: return
    if (pick.market == "prop") {
        graph.mainTab.openProps(HomePropsLink.of(sport = pick.sport, player = pick.player, market = pick.propMarket))
        return
    }
    val games = graph.games.games
    when (pick.sport?.lowercase()) {
        "nfl" -> games.nfl.firstOrNull { it.id == id || it.gameId == id || it.uniqueId == id }?.let(graph.nflGameSheet::openGameSheet)
        "cfb" -> games.cfb.firstOrNull { it.id == id || it.gameId == id || it.uniqueId == id }?.let(graph.cfbGameSheet::openGameSheet)
        "nba" -> games.nba.firstOrNull { it.id == id || it.gameId.toString() == id || it.uniqueId == id }?.let(graph.nbaGameSheet::openGameSheet)
        "ncaab" -> games.ncaab.firstOrNull { it.id == id || it.gameId.toString() == id || it.uniqueId == id }?.let(graph.ncaabGameSheet::openGameSheet)
        "mlb" -> games.mlb.firstOrNull { it.id == id || it.gamePk.toString() == id }?.let(graph.mlbGameSheet::openGameSheet)
    }
    graph.mainTab.select(MainTabStore.Tab.Games)
}

/** The feed already holds a photo for every player on today's prop boards. */
private fun headshot(graph: AppGraph, player: String): String? {
    val name = HomeFeedFormat.fold(player)
    return graph.homeFeed.picks.firstOrNull { it.prop?.playerName?.let(HomeFeedFormat::fold) == name }?.prop?.headshotUrl
}

internal fun teamLogo(team: StoryPick.Team?, sport: String?): String? {
    val name = team?.name ?: return null
    return when (sport?.lowercase()) {
        "nfl" -> NFLTeamAssets.logo(name)
        "nba" -> OutlierTeamPalette.logoURL(name, SportLeague.NBA)
            ?: team.abbr?.let { "https://a.espncdn.com/i/teamlogos/nba/500/${it.lowercase()}.png" }
        "mlb" -> OutlierTeamPalette.logoURL(name, SportLeague.MLB)
        "ncaab" -> NCAABTeamAssets.logo(name)
        "cfb" -> CFBTeamAssets.logo(name, dark = true)
        else -> null
    }
}

/**
 * Debug only: the intro with a sample pick, for `story_preview` launches
 * (`team`, `player`, `over`, `under`). `revealed` skips the hold.
 */
@Composable
fun StoryIntroPreview(kind: String, title: String?) {
    val bucks = StoryPick.Team("Milwaukee Bucks", "MIL")
    val thunder = StoryPick.Team("Oklahoma City Thunder", "OKC")
    val pick = when (kind) {
        "player" -> StoryPick("nba", "1", startsAt = java.time.Instant.now().toString(), away = bucks, home = thunder, market = "prop", side = "over", line = 27.5,
            player = "Giannis Antetokounmpo", propMarket = "player_points", title = "Giannis Over 27.5 Points")
        "over", "under" -> StoryPick("nba", "1", startsAt = java.time.Instant.now().toString(), away = bucks, home = thunder, market = "total", side = kind, line = 228.5,
            title = "${kind.replaceFirstChar { it.uppercase() }} 228.5")
        else -> StoryPick("nba", "1", startsAt = java.time.Instant.now().toString(), away = bucks, home = thunder, market = "spread", side = "away", line = 12.5, title = "Bucks Spread (+12.5)")
    }
    val story = StoryPage("preview", title = "Every agent betting this game is on the same side", dramaticIntro = true,
        introTitle = title ?: "Big Play", hasPicks = true, picks = listOf(pick))
    StoryIntro(story, headshot = { null }) {}
}

