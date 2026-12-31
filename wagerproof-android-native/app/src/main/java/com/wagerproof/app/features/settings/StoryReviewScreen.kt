package com.wagerproof.app.features.settings

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.stories.storyLabel
import com.wagerproof.core.services.StoryReviewService as Review
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.time.Instant

@Composable
internal fun StoryReviewScreen(close: () -> Unit) {
    val scope = rememberCoroutineScope()
    var triggers by remember { mutableStateOf<List<Review.Trigger>>(emptyList()) }
    var selected by remember { mutableStateOf<Review.Trigger?>(null) }
    var subjects by remember { mutableStateOf<List<Review.Subject>>(emptyList()) }
    var draft by remember { mutableStateOf<Review.Draft?>(null) }
    var notes by remember { mutableStateOf("") }
    var editing by remember { mutableStateOf(false) }
    var confirm by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf(false) }

    fun run(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        error = false
        scope.launch {
            try { action() }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { error = true }
            finally { busy = false }
        }
    }
    fun inbox() = run {
        editing = false
        selected = null
        draft = null
        notes = ""
        triggers = Review.inbox(HomeFeedFormat.dateKey(Instant.now()))
    }
    fun back() { if (!editing || busy) close() else inbox() }
    BackHandler { back() }
    LaunchedEffect(Unit) { inbox() }
    val trigger = selected
    Surface(Modifier.fillMaxSize()) {
        key(editing) {
            LazyColumn(Modifier.safeDrawingPadding().imePadding(), contentPadding = PaddingValues(18.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                item {
                    TextButton(::back) { Text(if (editing && !busy) "Back to inbox" else "Close") }
                    Text(trigger?.let { storyLabel(it.situation) } ?: if (editing) "New story" else "Edge Stories",
                        fontSize = 24.sp, fontWeight = FontWeight.Bold)
                    if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                    if (error) Text("Couldn’t complete this request. Check the inbox before retrying.", color = MaterialTheme.colorScheme.error)
                }
                if (!editing) {
                    item {
                        Button({ editing = true; subjects = emptyList(); error = false }, enabled = !busy) { Text("Draft from notes") }
                        TextButton(::inbox, enabled = !busy) { Text("Refresh") }
                        if (!busy && !error && triggers.isEmpty()) Text("No upcoming triggers.")
                    }
                    items(triggers, key = { it.id }) { row ->
                        OutlinedCard(onClick = { run {
                            val list = Review.subjects(row.id)
                            draft = row.story?.let { Review.existing(it) }
                            subjects = list
                            selected = row
                            editing = true
                        } }, enabled = !busy) {
                            Column(Modifier.fillMaxWidth().padding(16.dp)) {
                                Text(storyLabel(row.situation),fontWeight = FontWeight.Bold)
                                Text("${row.day} · Priority ${row.priority}")
                                if (row.story != null) Text("Review existing draft")
                            }
                        }
                    }
                } else {
                    items(subjects, key = { it.id }) { subject ->
                        var expanded by remember { mutableStateOf(false) }
                        Text(subject.name, fontWeight = FontWeight.Bold)
                        Text(subject.game)
                        if (expanded) Text(subject.facts.ifBlank { "No additional details." })
                        TextButton({ expanded = !expanded }) { Text(if (expanded) "Hide facts" else "Review facts") }
                        if (draft == null) TextButton({ run {
                            Review.exclude(subject.id,!subject.removed)
                            subjects = Review.subjects(requireNotNull(trigger).id)
                        } }, enabled = !busy) { Text(if (subject.removed) "Restore" else "Exclude") }
                    }
                    item {
                        draft?.let {
                            Text(it.title, fontWeight = FontWeight.Bold)
                            Text(it.text)
                            if (it.warnings.isNotBlank()) Text(it.warnings, color = MaterialTheme.colorScheme.error)
                        }
                        OutlinedTextField(notes,{ notes = it },enabled = !busy, label = { Text("Writer notes") }, modifier = Modifier.fillMaxWidth())
                        Button({ run {
                            draft = Review.write(trigger?.id,draft?.id,notes.trim())
                            notes = ""
                        } }, enabled = !busy && if (trigger != null && draft == null) subjects.any { !it.removed } else notes.isNotBlank()) {
                            Text(if (draft == null) "Create draft" else "Revise draft")
                        }
                        if (trigger != null && draft == null) TextButton({ confirm = true },enabled = !busy) { Text("Dismiss trigger") }
                    }
                }
            }
        }
    }
    if (confirm && trigger != null) AlertDialog(onDismissRequest = { confirm = false },
        title = { Text("Dismiss this trigger?") }, confirmButton = {
            TextButton({ confirm = false; run {
                Review.dismiss(trigger.id)
                triggers = triggers.filterNot { it.id == trigger.id }
                selected = null
                notes = ""
                editing = false
            } }) { Text("Dismiss") }
        }, dismissButton = { TextButton({ confirm = false }) { Text("Cancel") } })
}
