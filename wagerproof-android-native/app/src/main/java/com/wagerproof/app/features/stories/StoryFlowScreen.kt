package com.wagerproof.app.features.stories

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
import com.wagerproof.app.AppGraph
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
    var introDone by remember(story.id) { mutableStateOf(!story.dramaticIntro) }
    Box(Modifier.fillMaxSize().background(Color(0xFF0A0A0A))) {
        if (introDone) StoryReader(story, graph, userId)
        else StoryIntro(story) { introDone = true }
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
            ) { watchlist.toggle(saveable) }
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
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                    request.url != Uri.parse(StoryLinks.appPage(id))
            }
            loadUrl(StoryLinks.appPage(id), token?.let { mapOf("Authorization" to "Bearer $it") } ?: emptyMap())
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
private fun StoryIntro(story: StoryPage, onFinished: () -> Unit) {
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
            val p = if (revealed) burst.value else progress.value
            // Rays build while holding and fly out on the burst.
            repeat(28) { i ->
                val angle = i * (2 * Math.PI / 28)
                val inner = 150f + 40f * p
                val outer = inner + (if (revealed) size.maxDimension * burst.value else 220f * p)
                drawLine(
                    AppColors.appPrimary.copy(alpha = (if (revealed) 1f - burst.value else p) * 0.55f),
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
                    Modifier.size(190.dp).scale(if (holding) 1f + 0.08f * progress.value else pulse)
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
