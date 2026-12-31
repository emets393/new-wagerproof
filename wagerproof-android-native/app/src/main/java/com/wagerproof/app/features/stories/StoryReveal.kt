package com.wagerproof.app.features.stories

import android.view.HapticFeedbackConstants
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextGeometricTransform
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.SubcomposeAsyncImage
import com.wagerproof.app.features.paywall.isReduceMotionEnabled
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import kotlinx.coroutines.delay
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.random.Random

/**
 * The dramatic opening for a big play: the owner's words slam in, a lock
 * charges for three seconds under the thumb, then detonates into the pick.
 * Port of iOS `StoryRevealView`; timings and radii match it number for number.
 * See .claude/docs/36_edge_stories.md.
 */
@Composable
internal fun StoryIntro(story: StoryPage, headshot: (String) -> String?, onFinished: () -> Unit) {
    val picks = remember(story) { story.bets }
    val lead = picks.firstOrNull()
    val title = story.introTitle ?: "Big Play"
    val context = remember(story) { (lead ?: story.picks.firstOrNull())?.context().orEmpty() }
    val view = LocalView.current
    val androidContext = LocalContext.current
    val still = remember(androidContext) { isReduceMotionEnabled(androidContext) }

    var stage by remember { mutableStateOf(RevealStage.ARRIVING) }
    var charge by remember { mutableStateOf(RevealCharge()) }
    var holding by remember { mutableStateOf(false) }
    var pressing by remember { mutableStateOf(false) }
    var secondsLeft by remember { mutableIntStateOf(3) }
    val appearedAt = remember { System.nanoTime() }
    var burstAt by remember { mutableStateOf<Long?>(null) }
    var stamp by remember { mutableStateOf(false) }
    var showSealed by remember { mutableStateOf(false) }
    /** How many beats of the reveal have landed: title, art, pick, tag line, button. */
    var beat by remember { mutableIntStateOf(0) }
    fun buzz(kind: Int) { view.performHapticFeedback(kind) }

    fun beginHold() {
        if (stage != RevealStage.SEALED || holding) return
        val now = System.nanoTime()
        charge = RevealCharge(now, charge.level(now), 1 / HOLD_SECONDS)
        secondsLeft = secondsLeft(charge.base)
        holding = true
        buzz(HapticFeedbackConstants.VIRTUAL_KEY)
    }
    fun cancelHold() {
        if (!holding || stage != RevealStage.SEALED) return
        val now = System.nanoTime()
        // Drains instead of snapping, and a quick re-press picks up what is left.
        charge = RevealCharge(now, charge.level(now), -1 / DRAIN_SECONDS)
        holding = false
    }

    // Haptics and the count only. The drawing samples the clock itself, so a
    // busy main thread can't stretch the hold.
    LaunchedEffect(holding) {
        if (!holding) return@LaunchedEffect
        var nextTap = System.nanoTime() + 200_000_000L
        while (true) {
            withFrameNanos { }
            val now = System.nanoTime()
            val level = charge.level(now)
            if (level >= 1) {
                charge = RevealCharge(now, 1.0, 0.0)
                burstAt = now
                stage = RevealStage.BURSTING
                return@LaunchedEffect
            }
            if (now >= nextTap) {
                buzz(HapticFeedbackConstants.CLOCK_TICK)
                nextTap = now + ((0.22 - 0.17 * level) * 1e9).toLong()
            }
            secondsLeft(level).let { left ->
                if (left != secondsLeft) { buzz(HapticFeedbackConstants.LONG_PRESS); secondsLeft = left }
            }
        }
    }
    LaunchedEffect(stage) {
        when (stage) {
            RevealStage.ARRIVING -> {
                buzz(HapticFeedbackConstants.LONG_PRESS)
                stamp = true
                delay(1_050)
                stage = RevealStage.SEALED
            }
            RevealStage.SEALED -> {
                delay(100)
                showSealed = true
                // A thumb already resting on the glass when the lock arrives counts.
                if (pressing) beginHold()
            }
            RevealStage.BURSTING -> {
                // The hit lands with the flash, after the rings have collapsed.
                delay((IMPLOSION * 1000).toLong())
                buzz(HapticFeedbackConstants.LONG_PRESS)
                delay(180)
                stage = RevealStage.REVEALED
            }
            RevealStage.REVEALED -> for (wait in longArrayOf(0, 250, 250, 300, 350)) {
                delay(wait)
                beat++
                if (beat != 1 && beat != 4) buzz(HapticFeedbackConstants.VIRTUAL_KEY)
            }
        }
    }

    Box(
        Modifier.fillMaxSize().background(OBSIDIAN)
            .background(Brush.linearGradient(listOf(LIFT, Color.Transparent, Color.Black.copy(alpha = .6f))))
            .pointerInput(Unit) {
                detectTapGestures(onPress = {
                    pressing = true
                    beginHold()
                    tryAwaitRelease()
                    pressing = false
                    cancelHold()
                })
            },
    ) {
        RevealField(appearedAt, stage, charge, burstAt, still)
        AnimatedVisibility(
            stage == RevealStage.ARRIVING, Modifier.align(Alignment.Center), enter = fadeIn(tween(0)),
            exit = if (still) fadeOut(tween(300)) else fadeOut(tween(300)) + scaleOut(tween(300), targetScale = .88f),
        ) { Arriving(title, stamp, still) }
        when (stage) {
            RevealStage.ARRIVING -> Unit
            RevealStage.SEALED, RevealStage.BURSTING ->
                Sealed(title, context, holding, secondsLeft, showSealed && stage == RevealStage.SEALED, charge, still) { beginHold() }
            RevealStage.REVEALED -> Revealed(story, lead, picks.size - 1, title, context, beat, still, headshot, onFinished)
        }
    }
}

private enum class RevealStage { ARRIVING, SEALED, BURSTING, REVEALED }

private const val HOLD_SECONDS = 3.0
/** How long the charge takes to drain when the thumb lifts early. */
private const val DRAIN_SECONDS = 0.5
/** The rings collapse for this long before the flash. */
private const val IMPLOSION = 0.12

private val OBSIDIAN = Color(0xFF030605)
private val LIFT = Color(0xFF0D1814)
private val MINT = Color(0xFF3DF5A0)
private val HOT = Color(0xFFE9FFF4)
/** Android has no expanded system face, so the wide labels are stretched. */
private val WIDE = TextStyle(textGeometricTransform = TextGeometricTransform(scaleX = 1.22f))

private fun secondsLeft(level: Double) = max(1, kotlin.math.ceil(HOLD_SECONDS * (1 - level)).toInt())

/** The charge as a line through time, so the canvas samples it at the display's own rate. */
private data class RevealCharge(val anchor: Long = 0, val base: Double = 0.0, val rate: Double = 0.0) {
    fun level(now: Long): Double = (base + rate * max(0.0, (now - anchor) / 1e9)).coerceIn(0.0, 1.0)
}

/** Frame clock read only while drawing, so a tick never recomposes the words. */
@Composable
private fun frameClock(running: Boolean): State<Long> {
    val clock = remember { mutableLongStateOf(System.nanoTime()) }
    LaunchedEffect(running) { while (running) withFrameNanos { clock.longValue = System.nanoTime() } }
    return clock
}

// ---------------------------------------------------------------------------
// Words
// ---------------------------------------------------------------------------

@Composable
private fun Arriving(title: String, stamp: Boolean, still: Boolean) {
    val land by animateFloatAsState(if (stamp) 1f else 0f, tween(420, easing = FastOutSlowInEasing), label = "stamp")
    Column(
        Modifier.padding(horizontal = 24.dp).graphicsLayer {
            alpha = land
            if (!still) { scaleX = 1.45f - .45f * land; scaleY = scaleX }
        }.clearAndSetSemantics { contentDescription = title },
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        // One word per line: two short words fill the screen, a long one shrinks to fit.
        title.uppercase().trim().split(Regex("\\s+")).forEach { word ->
            BasicText(
                word, maxLines = 1, softWrap = false, autoSize = TextAutoSize.StepBased(26.sp, 76.sp, 2.sp),
                style = WIDE.copy(
                    brush = Brush.verticalGradient(listOf(Color.White, HOT, MINT)), fontWeight = FontWeight.Black,
                    textAlign = TextAlign.Center, lineHeight = 74.sp,
                ),
            )
        }
    }
}

@Composable
private fun Label(title: String) {
    BasicText(
        title.uppercase(), maxLines = 1, softWrap = false, autoSize = TextAutoSize.StepBased(8.sp, 13.sp, 1.sp),
        style = WIDE.copy(color = MINT, fontWeight = FontWeight.Bold, letterSpacing = 4.sp, textAlign = TextAlign.Center),
    )
}

@Composable
private fun Sealed(
    title: String, context: String, holding: Boolean, secondsLeft: Int, shown: Boolean,
    charge: RevealCharge, still: Boolean, onActivate: () -> Unit,
) {
    val alpha by animateFloatAsState(if (shown) 1f else 0f, tween(if (shown) 500 else 120), label = "sealed")
    // Two equal halves pin the core to the exact centre, where RevealField draws the rings.
    Column(Modifier.fillMaxSize().padding(horizontal = 24.dp).graphicsLayer { this.alpha = alpha }, horizontalAlignment = Alignment.CenterHorizontally) {
        Column(
            Modifier.weight(1f).padding(bottom = 26.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.Bottom),
        ) {
            Label(title)
            Text(if (holding) "Keep holding" else "Hold to unlock", color = Color.White, fontSize = 36.sp, lineHeight = 40.sp,
                fontWeight = FontWeight.ExtraBold, letterSpacing = (-.8).sp, maxLines = 1)
        }
        Core(charge, still, Modifier.size(300.dp).clearAndSetSemantics {
            contentDescription = "Unlock $title. Charges for 3 seconds, then shows the play"
            if (holding) stateDescription = "$secondsLeft seconds left"
            // TalkBack and Switch Access cannot hold, so one activation runs the charge.
            onClick { onActivate(); true }
        })
        Column(
            Modifier.weight(1f).padding(top = 20.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(Modifier.height(42.dp), Alignment.Center) {
                if (holding) Text("$secondsLeft", color = MINT, fontSize = 34.sp, fontWeight = FontWeight.ExtraBold)
                else Text("Press for 3 seconds", color = Color.White.copy(alpha = .82f), fontSize = 17.sp, fontWeight = FontWeight.Medium)
            }
            Text(context, color = Color.White.copy(alpha = .6f), fontSize = 14.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.Center)
        }
    }
}

/** The bolt fills from the bottom with the charge; the rings stay clear of the thumb. */
@Composable
private fun Core(charge: RevealCharge, still: Boolean, modifier: Modifier) {
    val clock = frameClock(running = true)
    Box(modifier, Alignment.Center) {
        Icon(AppIcon.BOLT_FILL.imageVector, null, tint = Color.White, modifier = Modifier.size(66.dp)
            .graphicsLayer {
                compositingStrategy = CompositingStrategy.Offscreen
                if (!still) { scaleX = 1 - .08f * charge.level(clock.value).toFloat(); scaleY = scaleX }
            }
            .drawWithContent {
                drawContent()
                val level = charge.level(clock.value).toFloat()
                val dim = Color.White.copy(alpha = .42f)
                drawRect(Brush.verticalGradient(0f to HOT, level to MINT, min(1f, level + .03f) to dim, 1f to dim,
                    startY = size.height, endY = 0f), blendMode = BlendMode.SrcIn)
            })
    }
}

/** One entrance for everything, so the stagger reads as a single motion. */
@Composable
private fun Entrance(shown: Boolean, still: Boolean, y: Int, scale: Float = 1f, content: @Composable () -> Unit) {
    val land by animateFloatAsState(if (shown) 1f else 0f, tween(500, easing = LinearOutSlowInEasing), label = "entrance")
    Box(Modifier.graphicsLayer {
        alpha = land
        if (!still) {
            translationY = (1 - land) * y.dp.toPx()
            scaleX = scale + (1 - scale) * land; scaleY = scaleX
        }
    }, Alignment.Center) { content() }
}

@Composable
private fun Revealed(
    story: StoryPage, lead: StoryPick?, more: Int, title: String, context: String, beat: Int, still: Boolean,
    headshot: (String) -> String?, onFinished: () -> Unit,
) {
    Column(Modifier.fillMaxSize().systemBarsPadding().padding(horizontal = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Spacer(Modifier.weight(1f))
        Entrance(beat >= 1, still, 10) { Label(title) }
        if (lead != null) {
            Spacer(Modifier.height(36.dp))
            Entrance(beat >= 2, still, 0, .72f) { PickPicture(lead, headshot, beat >= 2, still) }
            Spacer(Modifier.height(14.dp))
        }
        Spacer(Modifier.height(22.dp))
        Entrance(beat >= 3, still, 22, 1.14f) { Hero(lead?.title, story.title.orEmpty()) }
        Spacer(Modifier.height(18.dp))
        Entrance(beat >= 4, still, 20) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                if (lead != null) Text(story.title.orEmpty(), color = Color.White.copy(alpha = .88f), fontSize = 19.sp, lineHeight = 25.sp,
                    fontWeight = FontWeight.Medium, textAlign = TextAlign.Center)
                if (context.isNotEmpty()) Text(context, color = Color.White.copy(alpha = .6f), fontSize = 14.sp, fontWeight = FontWeight.Medium,
                    textAlign = TextAlign.Center)
                if (more > 0) Text("+$more more ${if (more == 1) "pick" else "picks"} inside", color = MINT, fontSize = 14.sp, fontWeight = FontWeight.Bold)
            }
        }
        Spacer(Modifier.weight(1f).heightIn(min = 16.dp))
        Entrance(beat >= 5, still, 20) {
            val shape = RoundedCornerShape(18.dp)
            Row(
                Modifier.fillMaxWidth().height(60.dp).clip(shape).background(Brush.verticalGradient(listOf(MINT, AppColors.appPrimary)))
                    .border(1.dp, Color.White.copy(alpha = .28f), shape).clickable(enabled = beat >= 5, onClick = onFinished),
                horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("Read the full story", color = OBSIDIAN, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.width(10.dp))
                Icon(AppIcon.ARROW_RIGHT.imageVector, null, tint = OBSIDIAN, modifier = Modifier.size(20.dp))
            }
        }
        Spacer(Modifier.height(24.dp))
    }
}

/** The pick; on a story with no bet the headline takes its place. */
@Composable
private fun Hero(pickTitle: String?, headline: String) {
    val ink = Brush.verticalGradient(listOf(Color.White, HOT))
    if (pickTitle == null) {
        Text(headline, style = TextStyle(brush = ink), fontSize = 38.sp, lineHeight = 43.sp, fontWeight = FontWeight.ExtraBold,
            letterSpacing = (-.8).sp, textAlign = TextAlign.Center)
        return
    }
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("THE PLAY", style = WIDE, color = Color.White.copy(alpha = .6f), fontSize = 12.sp, fontWeight = FontWeight.Bold, letterSpacing = 3.sp)
        BasicText(pickTitle, maxLines = 3, autoSize = TextAutoSize.StepBased(22.sp, 44.sp, 2.sp), style = TextStyle(
            brush = ink, fontWeight = FontWeight.ExtraBold, letterSpacing = (-1).sp, lineHeight = 1.1.em(), textAlign = TextAlign.Center))
    }
}

private fun Double.em() = androidx.compose.ui.unit.TextUnit(toFloat(), androidx.compose.ui.unit.TextUnitType.Em)

// ---------------------------------------------------------------------------
// The picture over the pick
// ---------------------------------------------------------------------------

/**
 * The team's logo for a side, the player's face for a prop, and both teams
 * with a green up or red down arrow for a total, so nobody has to guess which
 * game an over/under is for.
 */
@Composable
private fun PickPicture(pick: StoryPick, headshot: (String) -> String?, shown: Boolean, still: Boolean) {
    val over = pick.side != "under"
    when (pick.market) {
        "prop" -> Halo(shown, still) {
            Portrait(pick.player?.let(headshot), pick.player?.let(::storyInitials), Color(0xFF111A16), MINT, 168, inset = 0)
            if (pick.line != null) ArrowBadge(over, 54, Modifier.align(Alignment.BottomEnd).offset(6.dp, 6.dp))
        }
        "total" -> Box(Modifier.padding(bottom = 22.dp)) {
            val ring = if (over) MINT else AppColors.appAccentRed
            Row(horizontalArrangement = Arrangement.spacedBy((-22).dp)) {
                Portrait(teamLogo(pick.away, pick.sport), pick.away.short(), Color.White, ring, 138, 22)
                Portrait(teamLogo(pick.home, pick.sport), pick.home.short(), Color.White, ring, 138, 22)
            }
            ArrowBadge(over, 66, Modifier.align(Alignment.BottomCenter).offset(y = 26.dp))
        }
        "spread", "moneyline" -> Halo(shown, still) {
            val team = if (pick.side == "home") pick.home else pick.away
            Portrait(teamLogo(team, pick.sport), team.short(), Color.White, MINT, 168, 26)
        }
    }
}

/** What stands in when a school has no logo on file. */
private fun StoryPick.Team?.short(): String? = this?.abbr?.takeIf { it.isNotEmpty() }?.uppercase() ?: this?.name?.let { storyInitials(it).take(3) }

private fun storyInitials(name: String) = name.split(" ").mapNotNull { it.firstOrNull()?.uppercase() }.joinToString("")

/** The lock's segmented ring, redrawn around whoever the pick is on. */
@Composable
private fun Halo(shown: Boolean, still: Boolean, content: @Composable BoxScope.() -> Unit) {
    val sweep by animateFloatAsState(if (shown || still) 360f else 0f, tween(if (still) 0 else 900, easing = LinearOutSlowInEasing), label = "halo")
    Box(Modifier.drawBehind {
        val r = size.minDimension / 2 + 15.dp.toPx()
        drawArc(MINT.copy(alpha = .55f), -90f, sweep, false, Offset(center.x - r, center.y - r), Size(r * 2, r * 2),
            style = Stroke(1.5.dp.toPx(), cap = StrokeCap.Round, pathEffect = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 7.dp.toPx()))))
    }, content = content)
}

@Composable
private fun Portrait(url: String?, fallback: String?, plate: Color, ring: Color, size: Int, inset: Int) {
    val initials: @Composable () -> Unit = {
        Box(Modifier.fillMaxSize(), Alignment.Center) {
            Text(fallback.orEmpty().take(4), color = if (plate == Color.White) Color.Black else Color.White, fontSize = (size * .26f).sp,
                fontWeight = FontWeight.Black, maxLines = 1)
        }
    }
    Box(
        Modifier.size(size.dp)
            .drawBehind {
                val r = this.size.minDimension / 2 + 28.dp.toPx()
                drawCircle(Brush.radialGradient(.72f to ring.copy(alpha = .34f), 1f to Color.Transparent, radius = r), r)
            }
            .clip(CircleShape).background(plate)
            .border(3.dp, Brush.linearGradient(listOf(HOT, ring, ring.copy(alpha = .55f))), CircleShape).padding(inset.dp),
    ) {
        if (url == null) initials()
        else SubcomposeAsyncImage(url, contentDescription = fallback, modifier = Modifier.fillMaxSize(),
            contentScale = if (inset == 0) ContentScale.Crop else ContentScale.Fit, error = { initials() })
    }
}

/** Green up for an over, red down for an under. */
@Composable
private fun ArrowBadge(over: Boolean, size: Int, modifier: Modifier) {
    Box(
        modifier.size(size.dp).clip(CircleShape).background(if (over) AppColors.appPrimary else AppColors.appAccentRed)
            .border(4.dp, OBSIDIAN, CircleShape),
        Alignment.Center,
    ) {
        Icon((if (over) AppIcon.ARROW_UP else AppIcon.ARROW_DOWN).imageVector, if (over) "Over" else "Under",
            tint = if (over) Color.Black else Color.White, modifier = Modifier.size((size * .6f).dp))
    }
}

// ---------------------------------------------------------------------------
// Light
// ---------------------------------------------------------------------------

private class Mote(val angle: Double, val phase: Double, val speed: Double, val size: Double, val rank: Double)

private val MOTES = List(96) { i ->
    Mote(Random.nextDouble(2 * PI), Random.nextDouble(), Random.nextDouble(.7, 1.3), Random.nextDouble(1.0, 2.6), i / 96.0)
}

/**
 * Everything that is light rather than words: the lock's three rings, sparks
 * spiralling into it, the detonation, and the quiet glow behind the pick.
 * Glow is layered translucent strokes, not blur, to hold full frame rate.
 */
@Composable
private fun RevealField(appearedAt: Long, stage: RevealStage, charge: RevealCharge, burstAt: Long?, still: Boolean) {
    val clock = frameClock(running = true)
    Canvas(Modifier.fillMaxSize()) {
        val now = clock.value
        val area = Size(size.width / density, size.height / density)
        // Drawn in dp, so every radius below is the iOS point value.
        scale(density, density, Offset.Zero) {
            val t = max(0.0, (now - appearedAt) / 1e9)
            val b = burstAt?.let { max(0.0, (now - it) / 1e9) }
            val c = Offset(area.width / 2, area.height / 2)
            if (stage == RevealStage.REVEALED) afterglow(area, t, b ?: 9.0, still)
            lock(c, t, charge.level(now), b, still)
            if (b != null && !still) detonation(c, area, b - IMPLOSION)
        }
    }
}

private fun DrawScope.lock(center: Offset, t: Double, h: Double, b: Double?, still: Boolean) {
    // Assembles as the opening words clear, collapses to a point on detonation.
    val build = if (still) ((t - .9) / .4).coerceIn(0.0, 1.0) else easeOut((t - .85) / .8)
    val collapse = min(1.0, (b ?: 0.0) / IMPLOSION)
    val alpha = build * if (still) 1 - min(1.0, (b ?: 0.0) / .25) else max(0.0, 1 - max(0.0, (b ?: 0.0) - .08) / .06)
    if (alpha <= .001) return
    val k = if (still) 1.0 else (1.3 - .3 * build) * (1 - .6 * collapse * collapse)
    // Spin is time plus charge, never time × charge: the phase stays
    // continuous, and a released hold visibly unwinds.
    val clock = if (still) 0.0 else t
    val wind = if (still) 0.0 else h * h
    val tremor = if (still) 0.0 else 1.8 * h.pow(5)
    val c = Offset((center.x + sin(t * 71) * tremor).toFloat(), (center.y + cos(t * 83) * tremor).toFloat())

    glow(c, (170 + 110 * h) * k, MINT, (.14 + .34 * h) * alpha)
    if (!still) sparks(c, t, h, alpha, 1 - .8 * collapse)

    // Idle invitation: one slow ripple leaving the core.
    if (!still && h < 1) {
        val p = (t / 2.4) % 1
        ring(c, (66 + 78 * easeOut(p)) * k, MINT, .34 * (1 - p) * (1 - h) * alpha, 1.2)
    }
    // Outer: sixty ticks lit clockwise by the charge.
    repeat(60) { i ->
        val a = i / 60.0 * 2 * PI - PI / 2
        val on = h > 0 && i / 60.0 <= h
        val from = polar(c, a, 137 * k)
        val to = polar(c, a, (if (i % 5 == 0) 149 else 144) * k + if (on) 2 else 0)
        if (on) { line(from, to, MINT, .22 * alpha, 7.0); line(from, to, MINT, alpha, 2.0) } else line(from, to, Color.White, .17 * alpha, 1.5)
    }
    // Middle: broken arcs turning against each other.
    repeat(3) { i ->
        val major = clock * .28 + wind * 8 + i * 2.094
        arc(c, 118 * k, major, 1.36, MINT, .14 * h * alpha, 9.0)
        arc(c, 118 * k, major, 1.36, MINT, (.38 + .5 * h) * alpha, 1.8)
        arc(c, 126 * k, -clock * .2 - wind * 11 + i * 2.094, .42, HOT, (.22 + .5 * h) * alpha, 1.0)
    }
    // Inner: the charge itself, with a white-hot head.
    ring(c, 96 * k, Color.White, .09 * alpha, 5.0)
    if (h > 0) {
        arc(c, 96 * k, -PI / 2, h * 2 * PI, MINT, .1 * alpha, 20.0)
        arc(c, 96 * k, -PI / 2, h * 2 * PI, MINT, .2 * alpha, 12.0)
        arc(c, 96 * k, -PI / 2, h * 2 * PI, MINT, alpha, 5.0)
        val head = polar(c, h * 2 * PI - PI / 2, 96 * k)
        glow(head, 24.0, HOT, .75 * alpha)
        drawCircle(Color.White.copy(alpha = alpha.toFloat()), 3.6f, head, blendMode = BlendMode.Plus)
    }
    // The pad under the thumb: dark glass that heats from the middle.
    val pad = (66 * k).toFloat()
    drawCircle(Brush.radialGradient(listOf(MINT.copy(alpha = ((.16 + .44 * h) * alpha).toFloat()), MINT.copy(alpha = (.04 * alpha).toFloat())), c, pad),
        pad, c, blendMode = BlendMode.Plus)
    ring(c, 66 * k, MINT, (.35 + .55 * h) * alpha, 1.2)
    glow(c, 80 * k, HOT, (.4 * max(0.0, h - .6) / .4 + .6 * collapse) * alpha)
}

/** Sparks orbit wide, then fall in along a spiral; charge brings more, faster. */
private fun DrawScope.sparks(c: Offset, t: Double, h: Double, alpha: Double, scale: Double) {
    fun place(m: Mote, p: Double) = polar(c, m.angle + t * .12 + 2.6 * p * p, (290 - 216 * p.pow(1.7)) * scale)
    for (m in MOTES) {
        // Each spark fades in at its own point in the charge.
        val present = ((.3 + .8 * h - m.rank) * 6).coerceIn(0.0, 1.0)
        if (present <= 0) continue
        val p = (m.phase + m.speed * (t * .09 + 2.2 * h * h)) % 1
        val bright = sin(PI * min(1.0, p * 1.02)) * (.4 + .6 * h) * present * alpha
        line(place(m, max(0.0, p - .012 - .05 * h)), place(m, p), if (m.rank < .2) HOT else MINT, bright, m.size)
    }
}

/** [b] is zero at the flash. A bloom from the core, never a full white screen. */
private fun DrawScope.detonation(c: Offset, area: Size, b: Double) {
    if (b < 0 || b >= 1.2) return
    val reach = hypot(area.width, area.height) / 2.0
    if (b < .35) glow(c, reach * (.55 + .6 * b / .35), HOT, .72 * (1 - b / .35).pow(2))
    for ((delay, strength) in listOf(0.0 to 1.0, .14 to .35)) {
        val p = (b - delay) / .9
        if (p <= 0 || p >= 1) continue
        val r = 40 + reach * 1.1 * easeOut(p)
        val a = (1 - p).pow(1.5) * strength
        ring(c, r, MINT, .12 * a, 60 * (1 - p) + 8)
        ring(c, r, MINT, .3 * a, 14 * (1 - p) + 3)
        ring(c, r, HOT, a, 3 * (1 - p) + .6)
    }
    for (m in MOTES) {
        val p = b / (.72 + .29 * m.speed)
        if (p >= 1) continue
        val travel = reach * (.35 + .55 * m.phase)
        line(polar(c, m.angle, 40 + travel * easeOut(p - .07)), polar(c, m.angle, 40 + travel * easeOut(p)),
            if (m.rank < .35) HOT else MINT, (1 - p).pow(1.4), m.size)
    }
}

private fun DrawScope.afterglow(area: Size, t: Double, b: Double, still: Boolean) {
    val rise = ((b - .3) / .8).coerceIn(0.0, 1.0)
    val breath = if (still) 0.0 else .03 * sin(t * 1.1)
    glow(Offset(area.width / 2, area.height * .34f), max(area.width, 360f) * .85, MINT, (.2 + breath) * rise)
    if (still) return
    for (m in MOTES.take(16)) {
        val p = (t * .045 * m.speed + m.phase) % 1
        val x = m.angle / (2 * PI) * area.width + sin(t * .5 * m.speed + m.phase * 9) * 12
        drawCircle(MINT.copy(alpha = (.4 * sin(PI * p) * rise).toFloat().coerceIn(0f, 1f)), (m.size * .6).toFloat(),
            Offset(x.toFloat(), (area.height * (1.03 - 1.06 * p)).toFloat()), blendMode = BlendMode.Plus)
    }
}

private fun easeOut(x: Double) = 1 - (1 - x.coerceIn(0.0, 1.0)).pow(3)

private fun polar(c: Offset, angle: Double, r: Double) = Offset((c.x + cos(angle) * r).toFloat(), (c.y + sin(angle) * r).toFloat())

private fun Color.fade(alpha: Double) = copy(alpha = alpha.toFloat().coerceIn(0f, 1f))

private fun DrawScope.line(from: Offset, to: Offset, color: Color, alpha: Double, width: Double) =
    drawLine(color.fade(alpha), from, to, width.toFloat(), StrokeCap.Round, blendMode = BlendMode.Plus)

private fun DrawScope.ring(c: Offset, r: Double, color: Color, alpha: Double, width: Double) =
    drawCircle(color.fade(alpha), r.toFloat(), c, style = Stroke(width.toFloat()), blendMode = BlendMode.Plus)

private fun DrawScope.arc(c: Offset, r: Double, from: Double, sweep: Double, color: Color, alpha: Double, width: Double) = drawArc(
    color.fade(alpha), Math.toDegrees(from).toFloat(), Math.toDegrees(sweep).toFloat(), false,
    Offset((c.x - r).toFloat(), (c.y - r).toFloat()), Size((r * 2).toFloat(), (r * 2).toFloat()),
    style = Stroke(width.toFloat(), cap = StrokeCap.Round), blendMode = BlendMode.Plus,
)

private fun DrawScope.glow(c: Offset, radius: Double, color: Color, alpha: Double) {
    if (alpha <= .001 || radius <= 0) return
    drawCircle(Brush.radialGradient(0f to color.fade(alpha), .42f to color.fade(alpha * .32), 1f to color.fade(0.0), center = c, radius = radius.toFloat()),
        radius.toFloat(), c, blendMode = BlendMode.Plus)
}
