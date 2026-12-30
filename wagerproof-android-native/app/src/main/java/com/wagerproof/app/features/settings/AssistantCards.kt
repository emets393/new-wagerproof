package com.wagerproof.app.features.settings

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.wagerproof.app.R
import com.wagerproof.core.design.tokens.Spacing
import com.wagerproof.core.services.EdgeFunctions
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.*
import org.json.JSONObject

private enum class Assistant(
    val title: String, val app: String, val mark: Int, val colors: List<Color>,
    val setup: String, val chat: String, val instructions: String,
) {
    Claude("Claude", "com.anthropic.claude", R.drawable.connector_claude_symbol,
        listOf(Color(0xFF4D2D27), Color(0xFF9D4C3A), Color(0xFFD97757)),
        "https://claude.ai/settings/connectors", "https://claude.ai/new",
        "On the web, open Connectors → + → Add custom connector. Name it WagerProof and paste the URL."),
    ChatGPT("ChatGPT", "com.openai.chatgpt", R.drawable.connector_openai,
        listOf(Color(0xFF0D0F0E), Color(0xFF1F2321), Color(0xFF3A403D)),
        "https://chatgpt.com/plugins", "https://chatgpt.com/",
        "On the web, enable Developer mode in Settings. Open Plugins, press + and add WagerProof with this URL."),
    Muse("Muse", "com.facebook.aura", R.drawable.ai_provider_muse,
        listOf(Color(0xFF06163A), Color(0xFF0A2F86), Color(0xFF0064E0)),
        "https://muse.ai/chat", "https://muse.ai/chat",
        "Add WagerProof as a custom MCP connector using ${ConnectorContent.ENDPOINT} and show me how to sign in.");

    val payload get() = if (this == Muse) instructions else ConnectorContent.ENDPOINT
    fun chatUrl(text: String) = Uri.parse(chat).buildUpon()
        .appendQueryParameter(if (this == Muse) "prompt" else "q", text).build().toString()
}

private enum class Page(val title: String) {
    Setup("Connect to AI"), Desktop("Computer Setup"), Prompts("What can I ask?"), Success("Connected")
}

private suspend fun connections(remove: Assistant?): Set<Assistant> = withContext(Dispatchers.IO) {
    val token = checkNotNull(EdgeFunctions.accessTokenOrNull())
    val base = ConnectorContent.ENDPOINT.removeSuffix("/mcp") + "/app/connections"
    val url = if (remove == null) base else "$base/${remove.name.lowercase()}"
    val request = URL(url).openConnection() as HttpURLConnection
    try {
        request.connectTimeout = 10000
        request.readTimeout = 10000
        request.instanceFollowRedirects = false
        request.setRequestProperty("Authorization", "Bearer $token")
        if (remove != null) request.requestMethod = "DELETE"
        check(request.responseCode == 200)
        val names = JSONObject(request.inputStream.bufferedReader().use { it.readText() }).getJSONArray("providers")
        Assistant.entries.filterTo(mutableSetOf()) { a ->
            (0 until names.length()).any { names.getString(it) == a.name.lowercase() }
        }
    } finally {
        request.disconnect()
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
internal fun AssistantCards(onGuide: () -> Unit) {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val uri = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val installed = remember {
        Assistant.entries.filter { context.packageManager.getLaunchIntentForPackage(it.app) != null }
    }
    val ordered = Assistant.entries.sortedByDescending { it in installed }
    var connected by remember { mutableStateOf(emptySet<Assistant>()) }
    var pending by remember { mutableStateOf<Assistant?>(null) }
    var checking by remember { mutableStateOf<Assistant?>(null) }
    var unfinished by remember { mutableStateOf<Assistant?>(null) }
    var removing by remember { mutableStateOf<Assistant?>(null) }
    var selected by remember { mutableStateOf(ordered.first()) }
    var page by remember { mutableStateOf<Page?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var copied by remember(page, selected) { mutableStateOf(false) }

    fun copy(text: String) { clipboard.setText(AnnotatedString(text)) }
    fun launch(prompt: String? = null) {
        val a = selected
        copy(prompt ?: a.payload)
        val link = when {
            prompt != null -> a.chatUrl(prompt)
            a == Assistant.Muse -> a.chatUrl(a.payload)
            else -> a.setup
        }
        if (prompt == null) pending = a
        page = null
        runCatching { uri.openUri(link) }.onFailure { message = "Couldn’t open ${a.title}. Try Computer Setup." }
    }

    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            val target = pending
            checking = target
            try {
                repeat(if (target == null) 1 else 4) {
                    if (it > 0) delay(2000)
                    connected = connections(null)
                    message = null
                    if (target != null && target in connected) {
                        selected = target
                        pending = null
                        unfinished = null
                        page = Page.Success
                        return@repeatOnLifecycle
                    }
                }
                unfinished = target
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                if (target != null) message = "Couldn’t verify the connection. Check in your AI app."
            } finally { checking = null }
        }
    }

    Column(Modifier.padding(horizontal = Spacing.lg), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        ordered.forEach { a ->
            val linked = a in connected
            val shape = RoundedCornerShape(22.dp)
            Box(Modifier.fillMaxWidth().clip(shape).background(Brush.linearGradient(a.colors))
                .border(1.dp, Color.White.copy(alpha = .14f), shape)
                .combinedClickable(enabled = checking != a,
                    onLongClickLabel = if (linked) "Disconnect" else "Set up",
                    onLongClick = { if (linked) removing = a else { selected = a; page = Page.Setup } },
                    onClick = { selected = a; page = if (linked) Page.Prompts else Page.Setup })) {
                Box(Modifier.matchParentSize()) { ChromeScatter() }
                Row(Modifier.fillMaxWidth().heightIn(min = 68.dp).padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Box {
                        Image(painterResource(a.mark), null, Modifier.size(40.dp)
                            .background(Color.White.copy(alpha = .96f), RoundedCornerShape(12.dp)).padding(8.dp))
                        if (linked) Text("✓", Modifier.align(Alignment.BottomEnd).offset(4.dp, 4.dp)
                            .background(Color(0xFF2E9E5B), RoundedCornerShape(50)).padding(horizontal = 3.dp), color = Color.White)
                    }
                    Column(Modifier.weight(1f)) {
                        Text(a.title, color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                        Text(when {
                            checking == a -> "Checking…"
                            linked -> "✓ Connected"
                            unfinished == a -> "Tap to finish setup"
                            a in installed -> "App on this phone"
                            a == Assistant.Muse -> "Muse sets it up"
                            else -> "Custom connector"
                        }, color = Color.White.copy(alpha = .9f), fontSize = 13.sp)
                    }
                    Text(if (linked) "Try it ✦" else "Connect ↗", Modifier.background(Color.White, RoundedCornerShape(50))
                        .padding(horizontal = 14.dp, vertical = 8.dp), color = a.colors.first(), fontSize = 14.sp, fontWeight = FontWeight.Bold)
                }
            }
        }
        if (connected.size < ordered.size) Text("Sign in with the same account you use for WagerProof.", color = Color.LightGray, fontSize = 13.sp)
        message?.let { Text(it, color = Color.LightGray, fontSize = 13.sp) }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            listOf(Page.Prompts, Page.Desktop).forEach { p ->
                FilledTonalButton(modifier = Modifier.weight(1f), contentPadding = PaddingValues(6.dp), onClick = {
                    selected = ordered.firstOrNull { (it in connected) == (p == Page.Prompts) } ?: ordered.first()
                    page = p
                }) { Text(p.title, fontSize = 13.sp) }
            }
        }
    }

    removing?.let { a ->
        AlertDialog(onDismissRequest = { removing = null }, title = { Text("Disconnect ${a.title} from WagerProof?") },
            dismissButton = { TextButton(onClick = { removing = null }) { Text("Cancel") } },
            confirmButton = { TextButton(onClick = {
                removing = null
                scope.launch {
                    try {
                        connected = connections(a)
                        pending = null
                        message = null
                    } catch (e: Exception) {
                        if (e is CancellationException) throw e
                        message = "Couldn’t disconnect. Please try again."
                    }
                }
            }) { Text("Disconnect") } })
    }

    page?.let { p ->
        ModalBottomSheet(onDismissRequest = { page = null }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                if (p == Page.Success) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Image(painterResource(selected.mark), null, Modifier.size(44.dp)
                            .background(Color.White, RoundedCornerShape(13.dp)).padding(9.dp))
                        Text("Connected to ${selected.title} 🎉", style = MaterialTheme.typography.titleLarge)
                    }
                    Text("${selected.title} can now read your agents’ picks and records. Tap a prompt to try it.")
                } else {
                    Text(p.title, style = MaterialTheme.typography.headlineSmall)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        ordered.forEach { a ->
                            FilterChip(selected == a, { selected = a }, { Text(a.title) })
                        }
                    }
                }
                if (p == Page.Prompts || p == Page.Success) {
                    listOf("Use WagerProof to summarize my agents’ picks for today.",
                        "Compare my WagerProof agents’ records over the last 30 days.",
                        "Where do WagerProof’s models disagree most with today’s odds?").forEach { prompt ->
                        Text("$prompt ↗", Modifier.fillMaxWidth().combinedClickable(onClick = { launch(prompt) },
                            onLongClickLabel = "Copy", onLongClick = { copy(prompt) }).padding(vertical = 12.dp))
                    }
                    Text("Access is read-only. Hold a connected tile to disconnect.")
                } else {
                    val a = selected
                    Text(if (a == Assistant.Muse) "Paste this message into a new Muse chat and send it." else a.instructions)
                    Text(a.payload, fontSize = 14.sp)
                    OutlinedButton({ copy(a.payload); copied = true }) {
                        Text(if (copied) "Copied ✓" else if (a == Assistant.Muse) "Copy prompt" else "Copy URL")
                    }
                    val finish = "Use your WagerProof account to approve read-only access, then return here to check the connection."
                    Text(finish)
                    Button({ launch() }) { Text("Copy and open ${a.title} ↗") }
                    TextButton({
                        val steps = listOf("Connect WagerProof to ${a.title}", a.setup, a.instructions,
                            a.payload, finish).distinct().joinToString("\n")
                        context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND)
                            .setType("text/plain").putExtra(Intent.EXTRA_TEXT, steps), "Share instructions"))
                    }) { Text("Share setup instructions") }
                    TextButton({ page = null; onGuide() }) { Text("Full guide and more MCP clients") }
                }
            }
        }
    }
}
