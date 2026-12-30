package com.wagerproof.widgets

import android.content.Context
import androidx.compose.runtime.*
import androidx.glance.appwidget.updateAll

/** Public refresh facade so the app module need not depend on Glance directly. */
object WagerproofWidgets {
    internal var revision by mutableIntStateOf(0)
        private set

    suspend fun updateAll(context: Context) {
        revision++
        PicksFeedGlanceWidget().updateAll(context)
        AgentMonitorGlanceWidget().updateAll(context)
        TopOutliersGlanceWidget().updateAll(context)
    }
}
