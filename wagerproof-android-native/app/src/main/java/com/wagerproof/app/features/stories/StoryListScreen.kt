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
            Text(storyLabel(story.situation).uppercase(), color = AppColors.appPrimary, fontSize = 11.sp,
                fontWeight = FontWeight.Bold, letterSpacing = 0.8.sp, modifier = Modifier.weight(1f))
            ago(story.publishedAt)?.let { Text(it, color = AppColors.appTextSecondary, fontSize = 12.sp) }
        }
        Text(story.title ?: "Story", color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold, lineHeight = 23.sp)
        story.teaser?.takeIf { it.isNotBlank() }?.let {
            Text(it, color = AppColors.appTextSecondary, fontSize = 14.sp, lineHeight = 20.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (story.dramaticIntro) Tag("Big play")
            if (story.hasPicks) Tag("Pick inside")
        }
    }
}

@Composable
private fun Tag(text: String) {
    Text(text, color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.Bold,
        modifier = Modifier.clip(CircleShape).background(AppColors.appSurfaceMuted).padding(horizontal = 10.dp, vertical = 5.dp))
}

@Composable
private fun Note(title: String, body: String) {
    Column(Modifier.fillMaxWidth().padding(vertical = 70.dp, horizontal = 24.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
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
