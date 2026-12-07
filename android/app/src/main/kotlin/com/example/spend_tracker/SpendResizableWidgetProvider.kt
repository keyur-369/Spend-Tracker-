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

open class SpendResizableWidgetProvider : HomeWidgetProvider() {
    protected open val standardLayout: Int get() = R.layout.spend_display_widget
    protected open val compactLayout: Int get() = R.layout.spend_display_widget_compact
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        for (appWidgetId in appWidgetIds) {
            val options = appWidgetManager.getAppWidgetOptions(appWidgetId)
            updateWidget(context, appWidgetManager, appWidgetId, widgetData, options)
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        updateWidget(
            context,
            appWidgetManager,
            appWidgetId,
            HomeWidgetPlugin.getData(context),
            newOptions
        )
    }

    private fun updateWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        widgetData: SharedPreferences,
        options: Bundle
    ) {
        val minWidth = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 110)
        val minHeight = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 48)
        val isCompact = minWidth < 155 || minHeight >= 88 && minWidth < 210
        val layoutId = if (isCompact) compactLayout else standardLayout

        val spentText = formatCompactInr(widgetData.getString("spent", "₹0") ?: "₹0")
        val receivedText = formatCompactInr(widgetData.getString("received", "₹0") ?: "₹0")

        val views = RemoteViews(context.packageName, layoutId).apply {
            val theme = WidgetAppearance(widgetData)
            theme.background(this, R.id.display_widget_root)
            theme.spent(this, R.id.display_spent, context.getColor(R.color.display_red))
            theme.received(this, R.id.display_received, context.getColor(R.color.display_green))
            setTextViewText(R.id.display_spent, spentText)
            setTextViewText(R.id.display_received, receivedText)
            setTextViewTextSize(
                R.id.display_spent,
                TypedValue.COMPLEX_UNIT_SP,
                pickTextSizeSp(spentText, minWidth, minHeight, isCompact)
            )
            setTextViewTextSize(
                R.id.display_received,
                TypedValue.COMPLEX_UNIT_SP,
                pickTextSizeSp(receivedText, minWidth, minHeight, isCompact)
            )

            setOnClickPendingIntent(
                R.id.display_widget_root,
                HomeWidgetLaunchIntent.getActivity(
                    context,
                    MainActivity::class.java,
                    Uri.parse("spendtracker://open")
                )
            )
        }
        appWidgetManager.updateAppWidget(appWidgetId, views)
    }

    private fun pickTextSizeSp(
        text: String,
        minWidth: Int,
        minHeight: Int,
        isCompact: Boolean
    ): Float {
        val base = when {
            isCompact && minHeight < 70 -> 14f
            isCompact -> 17f
            minWidth >= 230 && minHeight >= 90 -> 26f
            minWidth >= 180 -> 20f
            else -> 16f
        }
        return when {
            text.length <= 5 -> base
            text.length <= 7 -> (base - 2f).coerceAtLeast(12f)
            else -> (base - 4f).coerceAtLeast(11f)
        }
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
