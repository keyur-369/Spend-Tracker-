package com.example.spend_tracker

import android.content.Context
import android.content.SharedPreferences
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.os.Build
import android.widget.RemoteViews
import org.json.JSONObject

internal class WidgetAppearance(data: SharedPreferences) {
    private val saved = data.getString("app_widget_appearance", null)?.let {
        runCatching { JSONObject(it) }.getOrNull()
    }
    private val light = colors(if (saved?.optString("mode") == "dark") "dark" else "light")
    private val dark = colors(if (saved?.optString("mode") == "light") "light" else "dark")

    private fun colors(key: String): WidgetColors? {
        val colors = saved?.optJSONObject(key) ?: return null
        return runCatching {
            fun color(role: String) = colors.getLong(role).toInt()
            WidgetColors(
                color("surface"), color("text"), color("expense"), color("income"),
                color("control"), color("primary"), color("onPrimary")
            )
        }.getOrNull()
    }

    fun current(context: Context): WidgetColors? =
        if (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
            Configuration.UI_MODE_NIGHT_YES
        ) dark else light

    fun background(views: RemoteViews, id: Int, themedDrawable: Int? = null) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        if (themedDrawable != null) {
            views.setInt(id, "setBackgroundResource", if (light != null) themedDrawable else 0)
        }
        views.setColorStateList(
            id, "setBackgroundTintList",
            light?.surface?.let(ColorStateList::valueOf),
            dark?.surface?.let(ColorStateList::valueOf)
        )
    }

    fun label(views: RemoteViews, id: Int, fallback: Int) =
        text(views, id, fallback, WidgetColors::text)

    fun spent(views: RemoteViews, id: Int, fallback: Int) =
        text(views, id, fallback, WidgetColors::expense)

    fun received(views: RemoteViews, id: Int, fallback: Int) =
        text(views, id, fallback, WidgetColors::income)

    private fun text(views: RemoteViews, id: Int, fallback: Int, color: (WidgetColors) -> Int) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        views.setColorInt(
            id, "setTextColor", light?.let(color) ?: fallback, dark?.let(color) ?: fallback
        )
    }
}

internal data class WidgetColors(
    val surface: Int,
    val text: Int,
    val expense: Int,
    val income: Int,
    val control: Int,
    val primary: Int,
    val onPrimary: Int
)
