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
                val spent = widgetData.getString("spent", "₹0") ?: "₹0"
                val received = widgetData.getString("received", "₹0") ?: "₹0"
                val topRemark =
                    widgetData.getString("top_remark", "No expenses yet") ?: "No expenses yet"
                val monthLabel =
                    widgetData.getString("month_label", "This month") ?: "This month"

                setTextViewText(R.id.widget_spent, spent)
                setTextViewText(R.id.widget_received, received)
                setTextViewText(R.id.widget_top_remark, topRemark)
                setTextViewText(R.id.widget_month, monthLabel)

                setOnClickPendingIntent(
                    R.id.widget_totals_area,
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
                        MainActivity::class.java,
                        Uri.parse("spendtracker://add?type=debit")
                    )
                )
                setOnClickPendingIntent(
                    R.id.btn_add_received,
                    HomeWidgetLaunchIntent.getActivity(
                        context,
                        MainActivity::class.java,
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
