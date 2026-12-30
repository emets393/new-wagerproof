package com.wagerproof.widgets

import com.wagerproof.core.models.PicksWidgetSnapshot
import com.wagerproof.core.models.WidgetAccess
import com.wagerproof.core.models.serialization.WagerproofJson
import com.wagerproof.core.shared.AppGroup
import kotlinx.serialization.encodeToString

/** Independent keys so a feed update cannot overwrite a background fetch. */
object WidgetFeedCache {
    private const val ACCESS = "widget_access_v1"
    private const val PICKS = "widget_picks_v1"
    private const val OWNER = "widget_owner_v1"

    private inline fun <reified T> read(key: String): T? = AppGroup.prefs.getString(key, null)?.let {
        runCatching { WagerproofJson.decodeFromString<T>(it) }.getOrNull()
    }

    fun access(): WidgetAccess? = read(ACCESS)
    fun picks(): PicksWidgetSnapshot? = read(PICKS)
    fun reset() = AppGroup.prefs.edit().remove(ACCESS).remove(PICKS).remove(OWNER).apply()

    fun publish(owner: String, access: WidgetAccess, snapshot: PicksWidgetSnapshot?): Boolean {
        val same = AppGroup.prefs.getString(OWNER, null) == owner && access() == access
        val previous = if (same && snapshot != null) picks() else null
        if (same && (snapshot == null || (previous?.items == snapshot.items &&
                    snapshot.updatedAt - previous.updatedAt in 0L until 900_000L))) return false
        AppGroup.prefs.edit().apply {
            putString(OWNER, owner)
            putString(ACCESS, WagerproofJson.encodeToString(access))
            // Changing account or plan must also retract the old face/prop data.
            if (!same) remove(PICKS)
            if (snapshot != null) putString(PICKS, WagerproofJson.encodeToString(snapshot))
        }.apply()
        return true
    }
}
