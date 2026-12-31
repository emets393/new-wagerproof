package com.wagerproof.app.features.stories

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import java.time.Duration
import java.time.Instant

/**
 * Every story sent so far, newest first. A notification is easy to swipe
 * away; this is the way back to the story behind it.
 */
@Composable
fun StoryListScreen(onOpen: (String) -> Unit, preview: List<StoryListItem>? = null) {
    var stories by remember { mutableStateOf(preview) }
    var failed by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (preview != null) return@LaunchedEffect
        runCatching { StoryReaderService.list() }.onSuccess { stories = it }.onFailure { failed = true }
    }
    Column(Modifier.fillMaxWidth().background(AppColors.appSurface).padding(horizontal = 16.dp)) {
        Text("Stories", color = AppColors.appTextPrimary, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold,
            modifier = Modifier.fillMaxWidth().padding(vertical = 14.dp), textAlign = TextAlign.Center)
        val rows = stories
        when {
            rows == null && failed -> Note("Could not load stories", "Check your connection and try again.")
            rows == null -> Box(Modifier.fillMaxWidth().padding(vertical = 80.dp), Alignment.Center) {
                CircularProgressIndicator(color = AppColors.appPrimary)
            }
            rows.isEmpty() -> Note("No stories yet", "When we spot something worth your attention, it shows up here.")
            else -> LazyColumn(verticalArrangement = Arrangement.spacedBy(12.dp), contentPadding = PaddingValues(bottom = 24.dp)) {
                items(rows, key = { it.id }) { story -> Row(story) { onOpen(story.id) } }
            }
        }
    }
}

@Composable
private fun Row(story: StoryListItem, onClick: () -> Unit) {
    val shape = RoundedCornerShape(20.dp)
    Column(
        Modifier.fillMaxWidth().clip(shape).background(AppColors.appSurfaceElevated).border(1.dp, AppColors.appBorder, shape)
            .clickable(onClick = onClick).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(storyIcon(story.situation).imageVector, null, tint = AppColors.appPrimary, modifier = Modifier.padding(end = 6.dp).size(16.dp))
            Text(storyLabel(story.situation).uppercase(), color = AppColors.appPrimary, fontSize = 11.sp,
                fontWeight = FontWeight.Bold, letterSpacing = 0.8.sp, modifier = Modifier.weight(1f))
            ago(story.publishedAt)?.let { Text(it, color = AppColors.appTextSecondary, fontSize = 12.sp) }
        }
        Text(story.title ?: "Story", color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold, lineHeight = 23.sp)
        story.teaser?.takeIf { it.isNotBlank() }?.let {
            Text(it, color = AppColors.appTextSecondary, fontSize = 14.sp, lineHeight = 20.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (story.dramaticIntro) Tag("Big play", AppIcon.BOLT_FILL)
            if (story.hasPicks) Tag("Pick inside", AppIcon.CHECKMARK_SEAL_FILL)
            Spacer(Modifier.weight(1f))
            Icon(AppIcon.CHEVRON_RIGHT.imageVector, null, tint = AppColors.appTextMuted, modifier = Modifier.size(20.dp))
        }
    }
}

@Composable
private fun Tag(text: String, icon: AppIcon) {
    Row(
        Modifier.clip(CircleShape).background(AppColors.appSurfaceMuted).padding(horizontal = 10.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Icon(icon.imageVector, null, tint = AppColors.appTextPrimary, modifier = Modifier.size(13.dp))
        Text(text, color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
    }
}

private fun storyIcon(situation: String?): AppIcon = when (situation) {
    "weather" -> AppIcon.WIND
    "birthday" -> AppIcon.GIFT_FILL
    "sharp_split", "book_gap" -> AppIcon.DOLLARSIGN_CIRCLE_FILL
    "prop_streak", "prop_signal", "prop_context", "star_out" -> AppIcon.PERSON
    "ref_lean" -> AppIcon.FLAG_FILL
    "team_streak", "team_spot", "owns_opponent" -> AppIcon.FLAME_FILL
    "hot_signal" -> AppIcon.CHART_LINE_UPTREND
    else -> AppIcon.BRAIN_HEAD_PROFILE
}

@Composable
private fun Note(title: String, body: String) {
    Column(Modifier.fillMaxWidth().padding(vertical = 70.dp, horizontal = 24.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(AppIcon.BOLT_FILL.imageVector, null, tint = AppColors.appPrimary, modifier = Modifier.size(32.dp))
        Text(title, color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold)
        Text(body, color = AppColors.appTextSecondary, fontSize = 14.sp, textAlign = TextAlign.Center)
    }
}

/** "24 minutes ago", "5 hours ago", "yesterday", "3 days ago". */
internal fun ago(raw: String?, now: Instant = Instant.now()): String? {
    val then = raw?.let { runCatching { java.time.OffsetDateTime.parse(it).toInstant() }.getOrNull() } ?: return null
    val minutes = Duration.between(then, now).toMinutes().coerceAtLeast(0)
    return when {
        minutes < 1 -> "just now"
        minutes < 60 -> "$minutes minute${if (minutes == 1L) "" else "s"} ago"
        minutes < 60 * 24 -> (minutes / 60).let { "$it hour${if (it == 1L) "" else "s"} ago" }
        minutes < 60 * 48 -> "yesterday"
        else -> "${minutes / (60 * 24)} days ago"
    }
}
