package com.wagerproof.app.features.settings

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.widget.FrameLayout
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.AppTypography
import com.wagerproof.widgets.GalleryPreview
import com.wagerproof.widgets.WidgetKind
import com.wagerproof.widgets.preview
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

private enum class Format(val label: String, val size: DpSize) {
    SMALL("Small", DpSize(148.dp, 148.dp)),
    MEDIUM("Medium", DpSize(320.dp, 148.dp)),
    LARGE("Large", DpSize(320.dp, 304.dp)),
}

private val WidgetKind.subtitle: String
    get() = when (this) {
        WidgetKind.PICKS -> "Follow the top game picks and player props from For you. Tap a prop to find that player."
        WidgetKind.AGENTS -> "Keep an eye on your agents’ picks, results and seven-day form. Favorites appear first."
        WidgetKind.OUTLIERS -> "Track trends in a single market. Choose a different market for each widget."
    }

@Composable
fun WidgetHelpScreen(onDismiss: () -> Unit, modifier: Modifier = Modifier) {
    BackHandler(onBack = onDismiss)
    val pager = rememberPagerState { WidgetKind.entries.size }
    val scope = rememberCoroutineScope()
    var size by rememberSaveable { mutableStateOf(Format.MEDIUM) }
    val context = LocalContext.current
    val manager = remember(context) { AppWidgetManager.getInstance(context) }
    val kind = WidgetKind.entries[pager.currentPage]
    var showSteps by rememberSaveable { mutableStateOf(false) }

    Column(modifier.fillMaxSize().background(AppColors.appSurface).padding(top = 8.dp)) {
        SettingsSubScreenBar(title = "Widgets", onDismiss = onDismiss)
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            Picker(WidgetKind.entries.map { it.title }, pager.currentPage) { page ->
                scope.launch { pager.animateScrollToPage(page) }
            }
            HorizontalPager(
                state = pager, modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Top,
            ) { page ->
                val widget = WidgetKind.entries[page]
                Column(
                    Modifier.fillMaxWidth(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(widget.title, style = AppTypography.display, color = AppColors.appTextPrimary)
                    Text(widget.subtitle, style = AppTypography.body, color = AppColors.appTextSecondary, textAlign = TextAlign.Center)
                    key(widget, size) { WidgetPreview(widget, size) }
                }
            }
            Picker(Format.entries.map { it.label }, size.ordinal) { size = Format.entries[it] }
            if (manager.isRequestPinAppWidgetSupported) {
                Box(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(50))
                        .background(AppColors.appPrimary)
                        .clickable {
                            // Pinning requires launcher confirmation. The launcher sets the initial size.
                            val requested = runCatching {
                                manager.requestPinAppWidget(ComponentName(context, kind.receiver), null, null)
                            }.getOrDefault(false)
                            showSteps = !requested
                        }.padding(15.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text("Add ${kind.title} to Home screen", fontWeight = FontWeight.Bold, color = Color.Black)
                }
            }
            Text(
                if (showSteps || !manager.isRequestPinAppWidgetSupported)
                    "Hold an empty spot on your Home screen, choose Widgets, then WagerProof. Drag ${kind.title} into place."
                else "Hold the widget on your Home screen to resize it. Your launcher chooses the initial size.",
                style = AppTypography.body, textAlign = TextAlign.Center, color = AppColors.appTextSecondary,
            )
            Text(
                when (kind) {
                    WidgetKind.PICKS -> "Picks refresh when you open WagerProof. Games drop off at the next widget refresh after they start."
                    WidgetKind.AGENTS -> "Your launcher may show agent names and records to anyone who can see your Home screen."
                    WidgetKind.OUTLIERS -> "To switch markets, hold the widget and choose its settings. If your launcher skips setup, add it through the Widgets menu."
                },
                style = AppTypography.captionEmphasized, textAlign = TextAlign.Center, color = AppColors.appTextSecondary,
            )
        }
    }
}

@Composable
private fun Picker(labels: List<String>, choice: Int, onChoose: (Int) -> Unit) {
    Row(
        Modifier.fillMaxWidth().background(AppColors.appSurfaceMuted, RoundedCornerShape(24.dp)).padding(4.dp),
    ) {
        labels.forEachIndexed { index, label ->
            val active = choice == index
            Box(
                Modifier.weight(1f).heightIn(min = 44.dp).clip(RoundedCornerShape(20.dp))
                    .background(if (active) AppColors.appSurfaceElevated else Color.Transparent)
                    .semantics { selected = active }.clickable { onChoose(index) },
                contentAlignment = Alignment.Center,
            ) {
                Text(label, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                    color = if (active) AppColors.appTextPrimary else AppColors.appTextSecondary)
            }
        }
    }
}

@Composable
private fun WidgetPreview(kind: WidgetKind, size: Format) {
    val context = LocalContext.current
    var preview by remember { mutableStateOf<GalleryPreview?>(null) }
    var failed by remember { mutableStateOf(false) }
    LaunchedEffect(kind, size, context) {
        try {
            preview = kind.preview(context, size.size)
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (_: Exception) {
            failed = true
        }
    }
    val content = preview
    Box(
        Modifier.fillMaxWidth().heightIn(min = 196.dp).background(AppColors.appSurfaceMuted, RoundedCornerShape(28.dp))
            .padding(14.dp), contentAlignment = Alignment.Center,
    ) {
        val frame = Modifier.size(size.size).clip(RoundedCornerShape(22.dp))
        when {
            failed -> Text("Preview unavailable", color = AppColors.appTextSecondary)
            content == null -> CircularProgressIndicator(color = AppColors.appPrimary)
            else -> AndroidView(
                modifier = frame,
                factory = { ctx ->
                    FrameLayout(ctx).apply {
                        addView(content.content.apply(ctx, this), FrameLayout.LayoutParams(-1, -1))
                    }
                },
            )
        }
    }
    Text(
        when {
            content == null -> ""
            content.isSample -> "Example data · ${size.label}"
            else -> "From your account · ${size.label}"
        },
        color = AppColors.appTextSecondary, style = AppTypography.captionEmphasized,
    )
}
