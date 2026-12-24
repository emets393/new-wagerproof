package com.wagerproof.app.features.agents.components

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.IntentSender
import android.graphics.Bitmap
import android.net.Uri
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.wagerproof.core.services.runCatchingCancellable
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// Renders a card off screen and hands it to the system share sheet. Used by the
// ticket sheet and the agent profile card.

private const val SHARE_RESULT_ACTION = "com.wagerproof.app.action.PLAY_SHARE_RESULT"

/** Frames to wait for the off-screen host to draw before giving up. */
private const val CAPTURE_FRAME_BUDGET = 8

/**
 * Draws [content] once into a bitmap, transparent wherever it draws nothing.
 *
 * The on-screen card can't be captured directly: it sits in a scroller and leans
 * with the phone. The copy keeps the DEVICE's density. Team logos are sized in
 * dp, so another density would miss the image cache the on-screen card just
 * filled and export an empty logo. Font scale is fixed, so the card's layout is
 * the same for everyone who receives it.
 */
@Composable
internal fun OffscreenCapture(
    token: Any,
    width: Dp,
    onCaptured: (Bitmap?) -> Unit,
    content: @Composable () -> Unit,
) {
    val layer = rememberGraphicsLayer()
    val captured by rememberUpdatedState(onCaptured)
    // Takes no space, and draws only into the layer, so nothing reaches the
    // screen. Measured without a height limit: the export is the whole card.
    Layout(
        content = {
            CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, 1f)) {
                Box(
                    Modifier.width(width).clearAndSetSemantics {}
                        .drawWithContent { layer.record { this@drawWithContent.drawContent() } },
                ) { content() }
            }
        },
    ) { measurables, _ ->
        val placeable = measurables.firstOrNull()?.measure(Constraints())
        layout(0, 0) { placeable?.place(0, 0) }
    }
    LaunchedEffect(token) {
        // The first resume can still precede this composition's draw pass, so
        // wait until the layer has recorded something.
        var frames = 0
        while (layer.size.width == 0 && frames < CAPTURE_FRAME_BUDGET) {
            withFrameNanos { }
            frames++
        }
        captured(runCatchingCancellable { layer.toImageBitmap().asAndroidBitmap() }.getOrNull())
    }
}

/** Shares [bitmap] as a PNG. [text] goes with it, or on its own when the image failed. */
internal suspend fun shareImage(context: Context, bitmap: Bitmap?, title: String, text: String?, sender: IntentSender?) {
    val uri = bitmap?.let {
        withContext(Dispatchers.IO) { runCatchingCancellable { writeShareablePng(context, it) }.getOrNull() }
    }
    val send = Intent(Intent.ACTION_SEND).apply {
        putExtra(Intent.EXTRA_SUBJECT, title)
        text?.let { putExtra(Intent.EXTRA_TEXT, it) }
        if (uri != null) {
            type = "image/png"
            putExtra(Intent.EXTRA_STREAM, uri)
            // Some targets read the clip rather than the extra; without the
            // ClipData they hit a SecurityException on the cached file.
            clipData = ClipData.newRawUri(title, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } else {
            type = "text/plain"
        }
    }
    runCatching { context.startActivity(Intent.createChooser(send, title, sender)) }
}

/**
 * Writes the rendered card to a PNG in the app's cache and hands back a
 * FileProvider uri. Filename is unique per export: a share target that defers
 * reading the file (e.g. a drafted email) can outlive the next share overwriting
 * a fixed name, so old exports are pruned here instead of reusing one file.
 */
private fun writeShareablePng(context: Context, bitmap: Bitmap): Uri {
    val dir = File(context.cacheDir, "shared-plays").apply { mkdirs() }
    dir.listFiles()?.forEach { it.delete() }
    val file = File(dir, "wagerproof-play-${System.currentTimeMillis()}.png")
    file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    // The authority is derived from applicationId so the .debug build doesn't
    // collide with the Play build — never hardcode it.
    return FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
}

/**
 * Registers the chooser's completion callback and returns a factory for the
 * [IntentSender] to hand to [Intent.createChooser].
 *
 * ACTION_SEND alone only proves the chooser OPENED. The chooser's IntentSender is
 * the single signal Android gives that the user committed to a share target,
 * which is the bar `ReviewPromptCoordinator.recordContentShared()` sets.
 */
@Composable
internal fun rememberShareResultSender(onShared: () -> Unit): () -> IntentSender? {
    val context = LocalContext.current
    val callback by rememberUpdatedState(onShared)
    DisposableEffect(context) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context?, intent: Intent?) {
                if (intent?.action == SHARE_RESULT_ACTION) callback()
            }
        }
        // NOT_EXPORTED is safe: the chooser fires our own PendingIntent, so the
        // broadcast arrives with this app's identity.
        ContextCompat.registerReceiver(
            context,
            receiver,
            IntentFilter(SHARE_RESULT_ACTION),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        onDispose { runCatching { context.unregisterReceiver(receiver) } }
    }
    return {
        runCatching {
            PendingIntent.getBroadcast(
                context,
                0,
                Intent(SHARE_RESULT_ACTION).setPackage(context.packageName),
                // MUTABLE so the chooser can fill in EXTRA_CHOSEN_COMPONENT —
                // an immutable sender is rejected outright.
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
            ).intentSender
        }.getOrNull()
    }
}
