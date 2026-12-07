package com.example.spend_tracker

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.os.Bundle
import android.util.TypedValue
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider
import java.text.NumberFormat
import java.util.Locale

open class ReceivedOnlyWidgetProvider : HomeWidgetProvider() {
    protected open val widgetLayout: Int get() = R.layout.received_only_widget
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        for (appWidgetId in appWidgetIds) {
            val options = appWidgetManager.getAppWidgetOptions(appWidgetId)
            updateSingle(context, appWidgetManager, appWidgetId, widgetData, options)
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        updateSingle(
            context,
            appWidgetManager,
            appWidgetId,
            HomeWidgetPlugin.getData(context),
            newOptions
        )
    }

    private fun updateSingle(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        widgetData: SharedPreferences,
        options: Bundle
    ) {
        val text = formatCompactInr(widgetData.getString("received", "₹0") ?: "₹0")
        val minWidth = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 60)
        val base = if (minWidth >= 110) 22f else 17f
        val sizeSp = when {
            text.length <= 5 -> base
            text.length <= 7 -> (base - 2f).coerceAtLeast(13f)
            else -> (base - 4f).coerceAtLeast(11f)
        }

        val views = RemoteViews(context.packageName, widgetLayout).apply {
            val theme = WidgetAppearance(widgetData)
            theme.background(this, R.id.single_widget_root)
            theme.received(this, R.id.single_amount, context.getColor(R.color.display_green))
            setTextViewText(R.id.single_amount, text)
            setTextViewTextSize(R.id.single_amount, TypedValue.COMPLEX_UNIT_SP, sizeSp)
            setOnClickPendingIntent(
                R.id.single_widget_root,
                HomeWidgetLaunchIntent.getActivity(
                    context,
                    MainActivity::class.java,
                    Uri.parse("spendtracker://open")
                )
            )
        }
        appWidgetManager.updateAppWidget(appWidgetId, views)
    }

    private fun formatCompactInr(raw: String): String {
        val cleaned = raw.replace(Regex("[^0-9.]"), "")
        val value = cleaned.toDoubleOrNull() ?: return raw.ifBlank { "₹0" }
        return when {
            value >= 10_000_000 -> "₹${trimZero(value / 10_000_000)}Cr"
            value >= 100_000 -> "₹${trimZero(value / 100_000)}L"
            value >= 10_000 -> "₹${trimZero(value / 1_000)}K"
            else -> NumberFormat.getCurrencyInstance(Locale("en", "IN")).apply {
                maximumFractionDigits = 0
            }.format(value)
        }
    }

    private fun trimZero(v: Double): String {
        val rounded = String.format(Locale.US, "%.1f", v)
        return if (rounded.endsWith(".0")) rounded.dropLast(2) else rounded
    }
}
