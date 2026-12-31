package com.wagerproof.app.features.stories

import com.wagerproof.core.services.AnalyticsService

import android.annotation.SuppressLint
import android.content.Intent
import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import coil3.compose.AsyncImage
import com.wagerproof.app.AppGraph
import com.wagerproof.app.features.outliers.OutlierTeamPalette
import com.wagerproof.core.models.CFBTeamAssets
import com.wagerproof.core.models.NCAABTeamAssets
import com.wagerproof.core.models.NFLTeamAssets
import com.wagerproof.core.models.SportLeague
import com.wagerproof.core.stores.MainTabStore
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import com.wagerproof.core.stores.homefeed.HomePropsLink
import com.wagerproof.app.features.paywall.PaywallDialogHost
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.services.EdgeFunctions
import kotlin.math.cos
import kotlin.math.sin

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
    // Only picks the Watchlist can hold: a typed pick names no game.
    val saveable = remember(story.id) { if (story.picksLocked) emptyList() else story.picks.mapNotNull { it.savedPick() } }
    val saved = watchlist?.contains(saveable) == true
    var showPaywall by remember { mutableStateOf(false) }
    PaywallDialogHost(showPaywall, "tier_upgrade_pro", onDismiss = { showPaywall = false })

    Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            BarButton("Close") { StoryPresenter.close() }
            Spacer(Modifier.weight(1f))
            BarButton("Share") {
                // The public page, not the in-app view of it.
                val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, StoryLinks.page(story.id))
                context.startActivity(Intent.createChooser(send, null))
            }
        }
        StoryWebPage(story.id, Modifier.weight(1f).fillMaxWidth())
        when {
            story.hasPicks && story.picksLocked ->
                BigButton("Unlock the pick", filled = true) { showPaywall = true }
            saveable.isNotEmpty() && watchlist != null -> BigButton(
                when {
                    saved -> "Saved"
                    saveable.size > 1 -> "Save all ${saveable.size} picks"
                    else -> "Save pick"
                },
                filled = !saved,
            ) { watchlist.toggle(saveable, "story") }
        }
        // The first pick with a game behind it decides where "Open" goes.
        if (!story.picksLocked) story.picks.firstOrNull { it.gameId != null }?.let { pick ->
            BigButton(if (pick.market == "prop") "Open player" else "Open game", filled = false) { openPick(graph, pick) }
        }
    }
}

/**
 * The story page from the website, inside the app. The reader's token goes
 * with the first request so the site can show a subscriber a pick everyone
 * else sees locked. Links are refused: the reader never leaves the app.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun StoryWebPage(id: String, modifier: Modifier) {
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
private fun BarButton(text: String, onClick: () -> Unit) {
    Text(text, color = AppColors.appPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold,
        modifier = Modifier.clip(CircleShape).clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 12.dp))
}

@Composable
private fun BigButton(text: String, filled: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(16.dp)
    Box(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp).height(54.dp).clip(shape)
            .background(if (filled) AppColors.appPrimary else Color.Transparent)
            .border(1.dp, if (filled) Color.Transparent else AppColors.appBorderStrong, shape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, color = if (filled) Color(0xFF052E16) else AppColors.appTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.ExtraBold)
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

private fun teamLogo(team: StoryPick.Team?, sport: String?): String? {
    val name = team?.name ?: return null
    return when (sport?.lowercase()) {
        "nfl" -> NFLTeamAssets.logo(name)
        "nba" -> OutlierTeamPalette.logoURL(name, SportLeague.NBA)
        "mlb" -> OutlierTeamPalette.logoURL(name, SportLeague.MLB)
        "ncaab" -> NCAABTeamAssets.logo(name)
        "cfb" -> CFBTeamAssets.logo(name, dark = true)
        else -> null
    }
}

/**
 * The picture over the pick: the team's logo for a side, the player's face
 * for a prop, and both teams with a green up or red down arrow for a total,
 * so nobody has to guess which game an over/under is for.
 */
@Composable
private fun PickPicture(pick: StoryPick, headshot: (String) -> String?) {
    val over = pick.side == "over"
    val arrow: @Composable (Int) -> Unit = { size ->
        Text(if (over) "\u25B2" else "\u25BC", color = if (over) AppColors.appPrimary else AppColors.appAccentRed,
            fontSize = size.sp, fontWeight = FontWeight.Black)
    }
    when (pick.market) {
        "prop" -> Box(contentAlignment = Alignment.BottomEnd) {
            val face = pick.player?.let(headshot)
            if (face != null) {
                AsyncImage(face, contentDescription = pick.player,
                    modifier = Modifier.size(132.dp).clip(CircleShape).background(AppColors.appSurfaceMuted).border(3.dp, AppColors.appPrimary, CircleShape))
            } else {
                // No photo on today's board: initials keep the slot from looking broken.
                Box(Modifier.size(132.dp).clip(CircleShape).background(AppColors.appSurfaceMuted).border(3.dp, AppColors.appPrimary, CircleShape), Alignment.Center) {
                    Text(pick.player.orEmpty().split(" ").mapNotNull { it.firstOrNull()?.uppercase() }.take(2).joinToString(""),
                        color = Color.White, fontSize = 44.sp, fontWeight = FontWeight.Black)
                }
            }
            if (pick.side == "over" || pick.side == "under") {
                Box(Modifier.size(44.dp).clip(CircleShape).background(Color(0xFF0A0A0A)), Alignment.Center) { arrow(22) }
            }
        }
        "total" -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Logo(teamLogo(pick.away, pick.sport), pick.away, 92)
            arrow(54)
            Logo(teamLogo(pick.home, pick.sport), pick.home, 92)
        }
        "spread", "moneyline" -> {
            val team = if (pick.side == "home") pick.home else pick.away
            Logo(teamLogo(team, pick.sport), team, 132)
        }
    }
}

@Composable
private fun Logo(url: String?, team: StoryPick.Team?, size: Int) {
    if (url != null) AsyncImage(url, contentDescription = team?.name, modifier = Modifier.size(size.dp))
    else Box(Modifier.size(size.dp).clip(CircleShape).background(AppColors.appSurfaceMuted), Alignment.Center) {
        Text((team?.abbr ?: team?.name.orEmpty()).take(4).uppercase(), color = Color.White, fontSize = (size / 4).sp, fontWeight = FontWeight.Black)
    }
}

// ---------------------------------------------------------------------------
// Big-play intro
// ---------------------------------------------------------------------------

private const val HOLD_MILLIS = 3000L

/**
 * The owner's phrase, a press-and-hold of exactly three seconds, a burst, then
 * the pick and a button into the story. Nothing advances by itself: the reader
 * decides when to move on.
 */
@Composable
private fun StoryIntro(story: StoryPage, headshot: (String) -> String?, onFinished: () -> Unit) {
    val haptics = LocalHapticFeedback.current
    val pick = story.picks.firstOrNull()
    var holding by remember { mutableStateOf(false) }
    var revealed by remember { mutableStateOf(false) }
    val progress = remember { Animatable(0f) }
    val burst = remember { Animatable(0f) }
    val pulse by rememberInfiniteTransition(label = "pulse").animateFloat(
        0.96f, 1.04f, infiniteRepeatable(tween(900, easing = FastOutSlowInEasing), RepeatMode.Reverse), label = "pulse")

    LaunchedEffect(holding) {
        if (revealed) return@LaunchedEffect
        if (holding) {
            // Timed by the animation clock over the part still to fill, so the
            // hold is three seconds however busy the frame is.
            progress.animateTo(1f, tween(((1f - progress.value) * HOLD_MILLIS).toInt(), easing = LinearEasing))
            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
            revealed = true
            burst.animateTo(1f, tween(900, easing = FastOutSlowInEasing))
        } else {
            progress.animateTo(0f, tween(250))
        }
    }

    Box(Modifier.fillMaxSize().background(Brush.radialGradient(listOf(Color(0xFF0B2A17), Color(0xFF050505)))), Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val center = Offset(size.width / 2, size.height / 2)
            // The burst only. While holding, the rays belong to the button and
            // are drawn there, so they stay centred on it wherever it sits.
            if (revealed) repeat(28) { i ->
                val angle = i * (2 * Math.PI / 28)
                val inner = 190f
                val outer = inner + size.maxDimension * burst.value
                drawLine(
                    AppColors.appPrimary.copy(alpha = (1f - burst.value) * 0.55f),
                    Offset(center.x + (cos(angle) * inner).toFloat(), center.y + (sin(angle) * inner).toFloat()),
                    Offset(center.x + (cos(angle) * outer).toFloat(), center.y + (sin(angle) * outer).toFloat()),
                    strokeWidth = 5f, cap = StrokeCap.Round,
                )
            }
            if (revealed && burst.value < 1f) {
                drawCircle(Color.White.copy(alpha = (1f - burst.value) * 0.7f), radius = size.maxDimension * burst.value, center = center,
                    style = Stroke(width = 18f * (1f - burst.value) + 2f))
            }
        }

        if (!revealed) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(28.dp)) {
                // One word per line, the way it lands on iPhone.
                Text((story.introTitle ?: "Big Play").uppercase().trim().replace(Regex("\\s+"), "\n"),
                    color = Color.White, fontSize = 56.sp, lineHeight = 56.sp, fontWeight = FontWeight.Black, textAlign = TextAlign.Center)
                Box(
                    Modifier.padding(vertical = 34.dp).size(190.dp).scale(if (holding) 1f + 0.08f * progress.value else pulse)
                        .pointerInput(Unit) {
                            detectTapGestures(onPress = {
                                holding = true
                                tryAwaitRelease()
                                holding = false
                            })
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Canvas(Modifier.fillMaxSize()) {
                        // Rays grow outward from the ring as the hold fills. A Canvas
                        // does not clip, so they extend past the button's own box.
                        val radius = size.minDimension / 2
                        val grown = progress.value
                        if (grown > 0f) repeat(32) { i ->
                            val angle = i * (2 * Math.PI / 32)
                            val inner = radius * 1.16f
                            // Kept short of the words above and below the button.
                            val outer = inner + radius * 0.42f * grown
                            drawLine(
                                AppColors.appPrimary.copy(alpha = 0.25f + 0.5f * grown),
                                Offset(center.x + (cos(angle) * inner).toFloat(), center.y + (sin(angle) * inner).toFloat()),
                                Offset(center.x + (cos(angle) * outer).toFloat(), center.y + (sin(angle) * outer).toFloat()),
                                strokeWidth = 5f, cap = StrokeCap.Round,
                            )
                        }
                        drawCircle(AppColors.appPrimary.copy(alpha = 0.16f))
                        drawCircle(Color.White.copy(alpha = 0.18f), style = Stroke(10f))
                        drawArc(AppColors.appPrimary, -90f, 360f * progress.value, false, style = Stroke(14f, cap = StrokeCap.Round))
                    }
                    // The seconds left, counting down while held.
                    Text(if (holding) "${(3 - (progress.value * 3).toInt()).coerceIn(1, 3)}" else "\u26A1",
                        color = Color.White, fontSize = 64.sp, fontWeight = FontWeight.Black)
                }
                Text(if (holding) "KEEP HOLDING" else "HOLD TO UNLOCK", color = Color.White, fontSize = 22.sp,
                    fontWeight = FontWeight.Black, letterSpacing = 2.sp)
            }
        } else {
            Column(Modifier.padding(horizontal = 28.dp).scale(0.7f + 0.3f * burst.value), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(16.dp)) {
                if (pick?.title != null && !story.picksLocked) {
                    PickPicture(pick, headshot)
                    Text("THE PLAY", color = Color(0xFF052E16), fontSize = 13.sp, fontWeight = FontWeight.Black, letterSpacing = 1.6.sp,
                        modifier = Modifier.clip(CircleShape).background(AppColors.appPrimary).padding(horizontal = 14.dp, vertical = 6.dp))
                    Text(pick.title, color = Color.White, fontSize = 38.sp, lineHeight = 42.sp, fontWeight = FontWeight.Black, textAlign = TextAlign.Center)
                    pick.context()?.let { Text(it, color = AppColors.appTextSecondary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold) }
                }
                Text(story.title.orEmpty(), color = Color.White.copy(alpha = 0.9f), fontSize = 18.sp, lineHeight = 24.sp,
                    fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                Spacer(Modifier.height(8.dp))
                BigButton("Read the full story", filled = true, onClick = onFinished)
            }
        }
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
        "player" -> StoryPick("nba", "1", away = bucks, home = thunder, market = "prop", side = "over", line = 27.5,
            player = "Giannis Antetokounmpo", propMarket = "player_points", title = "Giannis Over 27.5 Points")
        "over", "under" -> StoryPick("nba", "1", away = bucks, home = thunder, market = "total", side = kind, line = 228.5,
            title = "${kind.replaceFirstChar { it.uppercase() }} 228.5")
        else -> StoryPick("nba", "1", away = bucks, home = thunder, market = "spread", side = "away", line = 12.5, title = "Bucks Spread (+12.5)")
    }
    val story = StoryPage("preview", title = "Every agent betting this game is on the same side", dramaticIntro = true,
        introTitle = title ?: "Big Play", hasPicks = true, picks = listOf(pick))
    StoryIntro(story, headshot = { null }) {}
}

