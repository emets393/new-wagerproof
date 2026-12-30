package com.wagerproof.app.visual

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Path
import android.view.View.MeasureSpec
import android.widget.FrameLayout
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import com.wagerproof.widgets.WidgetKind
import com.wagerproof.widgets.samplePreview
import java.io.File
import kotlin.math.roundToInt

/** Render the launcher's three preview images from the same Glance small-size
 * templates used by the in-app widget gallery. Only bundled examples are allowed. */
@Composable
internal fun WidgetPreviewExport() {
    val context = LocalContext.current
    LaunchedEffect(context) {
        val size = DpSize(148.dp, 148.dp)
        val px = (size.width.value * context.resources.displayMetrics.density).roundToInt()
        val spec = MeasureSpec.makeMeasureSpec(px, MeasureSpec.EXACTLY)
        for (kind in WidgetKind.entries) {
            val layout = FrameLayout(context)
            val preview = kind.samplePreview(context, size)
            layout.addView(preview.apply(context, layout), FrameLayout.LayoutParams(-1, -1))
            layout.measure(spec, spec)
            layout.layout(0, 0, px, px)
            val image = Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(image)
            canvas.clipPath(Path().apply {
                addRoundRect(0f, 0f, px.toFloat(), px.toFloat(), px * .15f, px * .15f, Path.Direction.CW)
            })
            layout.draw(canvas)
            File(context.cacheDir, "widget_${kind.name.lowercase()}_preview.png").outputStream().use {
                image.compress(Bitmap.CompressFormat.PNG, 100, it)
            }
        }
    }
}
