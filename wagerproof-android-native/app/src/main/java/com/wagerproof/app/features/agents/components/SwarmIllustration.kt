package com.wagerproof.app.features.agents.components

import android.animation.ValueAnimator
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.lerp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.agents.AgentMascot
import kotlin.math.cos
import kotlin.math.sin

private val mint = Color(0xFF72ECC0)
private val blue = Color(0xFF9BB9FF)
private val card = Color(0xFF1E2935)

@Composable
internal fun SwarmMark(modifier: Modifier) {
    Canvas(modifier) {
        val radius = size.minDimension
        drawCircle(mint.copy(alpha = .10f))
        val points = List(6) {
            val a = it * Math.PI / 3.0
            center + Offset(cos(a).toFloat(), sin(a).toFloat()) * (.31f * radius)
        }
        points.forEachIndexed { i, p ->
            drawLine(mint.copy(alpha = .45f), p, points[(i + 1) % 6], radius * .035f)
            drawLine(mint.copy(alpha = .6f), p, center, radius * .035f)
            drawCircle(mint, radius * .056f, p)
        }
        drawCircle(mint, radius * .085f)
    }
}

private enum class Node(val title: String, val description: String) {
    Board("Full board", "Each available matchup, market and player prop can be considered."),
    Swarm("Agent Swarm", "WagerProof refreshes its research throughout the day, even while you’re away."),
    List("Shortlist", "The strongest signals go into a smaller set for closer review."),
    Agent("", "Your agent applies your rules and can go back to the full board for another look."),
    History("History", "Past results and matchup data help test whether a pattern holds."),
    Live("Live data", "Your agent can check the latest lines and odds before making a decision."),
    News("News", "Injury updates and recent news can change the case for a pick."),
    Picks("", "Your agent can share several picks or pass when none meet your criteria."),
}

/** A looping example only. The displayed number of example picks never feeds the live report. */
@Composable
internal fun SwarmIllustration(name: String, spriteIndex: Int, tint: String) {
    val animated = remember { ValueAnimator.areAnimatorsEnabled() }
    val clock = if (animated) {
        rememberInfiniteTransition(label = "swarm").animateFloat(0f, 1f,
            infiniteRepeatable(tween(7200, easing = LinearEasing)), label = "research illustration")
    } else remember { mutableFloatStateOf(1f) }
    val delivered by remember(clock) { derivedStateOf { ((clock.value - .48f) * 10).toInt().coerceIn(0, 3) } }
    var selected by remember { mutableStateOf(Node.Swarm) }
    val anchors = remember { mutableStateMapOf<Node, Offset>() }
    val font = LocalDensity.current.fontScale.coerceIn(1f, 1.6f)
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        BoxWithConstraints(Modifier.fillMaxWidth().height(330.dp * font)) {
            val width = maxWidth
            val height = maxHeight
            Canvas(Modifier.matchParentSize()) {
                val phase = clock.value
                fun wire(from: Node, to: Node, color: Color, t: Float, reverse: Boolean = false) {
                    val a = anchors[from] ?: return
                    val b = anchors[to] ?: return
                    drawLine(color.copy(alpha = .24f), a, b, 1.3.dp.toPx())
                    fun packet(progress: Float) {
                        val pos = lerp(a, b, progress)
                        drawCircle(color.copy(alpha = .18f), 6.dp.toPx(), pos)
                        drawCircle(color, 2.4.dp.toPx(), pos)
                    }
                    if (!animated) return
                    packet(t % 1f)
                    if (reverse) packet(1f - (t + .25f) % 1f)
                }
                wire(Node.Board, Node.Swarm, mint, phase * 8f)
                wire(Node.Swarm, Node.List, mint, phase * 6f + .35f)
                wire(Node.List, Node.Agent, mint, phase * 6f + .55f)
                wire(Node.Board, Node.Agent, blue, phase * 5f, true)
                wire(Node.History, Node.Agent, blue, phase * 8f + .6f, true)
                wire(Node.Live, Node.Agent, blue, phase * 9f + .1f, true)
                wire(Node.News, Node.Agent, blue, phase * 7f + .5f, true)
                if (phase >= .45f) wire(Node.Agent, Node.Picks, mint, phase * 10f)
            }
            @Composable
            fun node(item: Node, x: Float, y: Float, body: @Composable ColumnScope.() -> Unit) {
                val shape = RoundedCornerShape(14.dp)
                val active = selected == item
                Column(Modifier.offset(width * (x - .155f), height * y)
                    .width(width * .31f)
                    .onGloballyPositioned { coords ->
                        anchors[item] = coords.positionInParent() + Offset(coords.size.width / 2f, coords.size.height / 2f)
                    }
                    .background(card, shape)
                    .border(1.dp, if (active) mint else Color.White.copy(alpha = .12f), shape)
                    .clickable(role = Role.Button) { selected = item }
                    .padding(horizontal = 3.dp, vertical = 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, content = body)
            }
            @Composable
            fun label(text: String, color: Color = Color.White) {
                Text(text, color = color, fontSize = 12.sp, lineHeight = 14.sp, maxLines = 2,
                    overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center, fontWeight = FontWeight.SemiBold)
            }
            node(Node.Swarm, .5f, .015f) {
                SwarmMark(Modifier.size(26.dp))
                label(Node.Swarm.title)
                label("Always on", mint)
            }
            node(Node.Board, .16f, .14f) { label(Node.Board.title) }
            node(Node.List, .84f, .14f) { label(Node.List.title, mint) }
            node(Node.Agent, .5f, .32f) {
                AgentMascot(spriteIndex, tint, 48.dp, identity = "swarm-example", working = delivered < 3, static = !animated)
                label(name)
            }
            node(Node.History, .16f, .41f) { label(Node.History.title, blue) }
            node(Node.Live, .84f, .41f) { label(Node.Live.title, blue) }
            node(Node.News, .16f, .62f) { label(Node.News.title, blue) }
            node(Node.Picks, .5f, .725f) {
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    repeat(3) { i ->
                        Box(Modifier.size(19.dp, 23.dp).background(
                            if (i < delivered) mint else Color.White.copy(alpha = .08f), RoundedCornerShape(4.dp)),
                            contentAlignment = Alignment.Center) {
                            if (i < delivered) Text("✓", fontSize = 11.sp, lineHeight = 13.sp, color = card)
                        }
                    }
                }
                label("$delivered example " + if (delivered == 1) "pick" else "picks", mint)
            }
        }
        Text(selected.description, Modifier.fillMaxWidth().background(card, RoundedCornerShape(14.dp)).padding(14.dp),
            color = Color(0xFFD6DBE2), fontSize = 14.sp, lineHeight = 19.sp)
    }
}
