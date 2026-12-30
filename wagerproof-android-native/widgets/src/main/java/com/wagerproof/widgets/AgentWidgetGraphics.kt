package com.wagerproof.widgets

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Shader
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.CanvasDrawScope
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.core.graphics.createBitmap
import com.wagerproof.core.design.agents.drawStaticAgentMascot

/**
 * Bitmap production for the Agent Monitor widget.
 *
 * Glance renders through RemoteViews: there is no Canvas composable and no
 * gradient brush, so anything drawn has to be a pre-rendered Bitmap handed to
 * `androidx.glance.Image`. Both helpers here are called from `provideGlance`
 * (before composition), never from a @Composable — Glance re-composes freely
 * and per-pass Canvas work would be wasted every time.
 */
internal object AgentWidgetGraphics {

    /** Render the same static silhouette as the app. RemoteViews keeps this bitmap after process death. */
    fun sprite(spriteIndex: Int, color: Color, pixels: Int = 160): Bitmap {
        val bitmap = createBitmap(pixels, pixels)
        CanvasDrawScope().draw(
            Density(1f), LayoutDirection.Ltr, androidx.compose.ui.graphics.Canvas(Canvas(bitmap)),
            Size(bitmap.width.toFloat(), bitmap.height.toFloat()),
        ) {
            drawStaticAgentMascot(spriteIndex, color)
        }
        return bitmap
    }

    /**
     * The small tile's form sparkline: cumulative graded results as a filled
     * line over two dashed guide rules (iOS `AgentFormGraph`).
     *
     * The widget omits this tile when there are fewer than two points.
     */
    fun formSparkline(
        values: List<Double>,
        color: Color,
        widthPx: Int = SPARK_WIDTH_PX,
        heightPx: Int = SPARK_HEIGHT_PX,
    ): Bitmap {
        val bitmap = Bitmap.createBitmap(widthPx, heightPx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val argb = color.toArgb()

        // Dashed guides at 1/3 and 2/3 height.
        val guide = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 1f
            this.color = WidgetTheme.textMuted.copy(alpha = 0.10f).toArgb()
            pathEffect = android.graphics.DashPathEffect(floatArrayOf(4f, 8f), 0f)
        }
        for (fraction in listOf(0.34f, 0.67f)) {
            val y = heightPx * fraction
            canvas.drawLine(0f, y, widthPx.toFloat(), y, guide)
        }

        val points = sparklinePoints(values, widthPx.toFloat(), heightPx.toFloat())
        if (points.size < 2) return bitmap

        // Area fill under the line, fading to transparent.
        val area = Path().apply {
            moveTo(points.first().x, heightPx.toFloat())
            points.forEach { lineTo(it.x, it.y) }
            lineTo(points.last().x, heightPx.toFloat())
            close()
        }
        canvas.drawPath(
            area,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.FILL
                shader = android.graphics.LinearGradient(
                    0f, 0f, 0f, heightPx.toFloat(),
                    color.copy(alpha = 0.18f).toArgb(),
                    color.copy(alpha = 0f).toArgb(),
                    Shader.TileMode.CLAMP,
                )
            },
        )

        // The line itself.
        val line = Path().apply {
            moveTo(points.first().x, points.first().y)
            points.drop(1).forEach { lineTo(it.x, it.y) }
        }
        canvas.drawPath(
            line,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = 3f
                strokeCap = Paint.Cap.ROUND
                strokeJoin = Paint.Join.ROUND
                this.color = color.copy(alpha = 0.72f).toArgb()
            },
        )

        // Head dot on the most recent result.
        canvas.drawCircle(
            points.last().x,
            points.last().y,
            5f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.FILL
                this.color = argb
            },
        )
        return bitmap
    }

    /** Render size of the sparkline; Glance scales it to the tile. */
    internal const val SPARK_WIDTH_PX = 360
    internal const val SPARK_HEIGHT_PX = 150

    internal data class SparkPoint(val x: Float, val y: Float)

    /**
     * Map a cumulative form series onto canvas coordinates (iOS
     * `AgentFormGraph.coordinates`). The value span is floored at 1 so a
     * perfectly flat series renders as a flat line instead of dividing by zero,
     * and insets keep the head dot and the fill off the canvas edges.
     */
    internal fun sparklinePoints(
        values: List<Double>,
        width: Float,
        height: Float,
        topInset: Float = 12f,
        bottomInset: Float = 18f,
    ): List<SparkPoint> {
        if (values.size < 2) return emptyList()
        val minimum = values.min()
        val maximum = values.max()
        val span = maxOf(1.0, maximum - minimum)
        val available = maxOf(1f, height - topInset - bottomInset)
        return values.mapIndexed { index, value ->
            val x = width * index / (values.size - 1)
            val normalized = if (maximum == minimum) .5f else ((value - minimum) / span).toFloat()
            SparkPoint(x = x, y = height - bottomInset - normalized * available)
        }
    }
}
