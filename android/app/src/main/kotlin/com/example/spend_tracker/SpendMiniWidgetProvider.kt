package com.example.spend_tracker

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

class SpendMiniWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.spend_mini_widget).apply {
                val theme = WidgetAppearance(widgetData)
                theme.background(this, R.id.mini_widget_root, R.drawable.spend_display_bg)
                theme.spent(this, R.id.mini_spent_label, 0xFFF87171.toInt())
                theme.spent(this, R.id.mini_spent, 0xFFEF4444.toInt())
                theme.received(this, R.id.mini_received_label, 0xFF4ADE80.toInt())
                theme.received(this, R.id.mini_received, 0xFF22C55E.toInt())
                val spent = widgetData.getString("spent", "₹0") ?: "₹0"
                val received = widgetData.getString("received", "₹0") ?: "₹0"

                setTextViewText(R.id.mini_spent, spent)
                setTextViewText(R.id.mini_received, received)

                setOnClickPendingIntent(
                    R.id.mini_widget_root,
                    HomeWidgetLaunchIntent.getActivity(
                        context,
                        MainActivity::class.java,
                        Uri.parse("spendtracker://open")
                    )
                )
            }
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
