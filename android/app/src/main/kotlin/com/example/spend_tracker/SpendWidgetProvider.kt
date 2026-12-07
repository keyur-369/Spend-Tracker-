package com.example.spend_tracker

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

class SpendWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.spend_widget).apply {
                val theme = WidgetAppearance(widgetData)
                theme.background(this, R.id.widget_root)
                theme.label(this, R.id.widget_title, 0xCCFFFFFF.toInt())
                theme.label(this, R.id.widget_spent_label, 0xB3FFFFFF.toInt())
                theme.spent(this, R.id.tv_spent, -1)
                theme.received(this, R.id.tv_received, -1)
                for (id in intArrayOf(
                    R.id.tv_month, R.id.tv_top, R.id.btn_add_spent,
                    R.id.btn_add_received, R.id.btn_untagged
                )) {
                    theme.label(this, id, -1)
                }
                val monthLabel =
                    widgetData.getString("month_label", "This month") ?: "This month"
                val spent = widgetData.getString("spent", "₹0") ?: "₹0"
                val received = widgetData.getString("received", "₹0") ?: "₹0"
                val topRemark =
                    widgetData.getString("top_remark", "No expenses yet") ?: "No expenses yet"

                setTextViewText(R.id.tv_month, monthLabel)
                setTextViewText(R.id.tv_spent, spent)
                setTextViewText(R.id.tv_received, "↓ $received")
                setTextViewText(R.id.tv_top, topRemark)

                setOnClickPendingIntent(
                    R.id.widget_root,
                    HomeWidgetLaunchIntent.getActivity(
                        context,
                        MainActivity::class.java,
                        Uri.parse("spendtracker://open")
                    )
                )
                setOnClickPendingIntent(
                    R.id.btn_add_spent,
                    HomeWidgetLaunchIntent.getActivity(
                        context,
                        QuickAddActivity::class.java,
                        Uri.parse("spendtracker://add?type=debit")
                    )
                )
                setOnClickPendingIntent(
                    R.id.btn_add_received,
                    HomeWidgetLaunchIntent.getActivity(
                        context,
                        QuickAddActivity::class.java,
                        Uri.parse("spendtracker://add?type=credit")
                    )
                )
                setOnClickPendingIntent(
                    R.id.btn_untagged,
                    HomeWidgetLaunchIntent.getActivity(
                        context,
                        MainActivity::class.java,
                        Uri.parse("spendtracker://untagged")
                    )
                )
            }
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
