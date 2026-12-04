package com.example.spend_tracker

class LiquidPillWidgetProvider : SpendDisplayWidgetProvider() {
    override val standardLayout: Int get() = R.layout.liquid_pill_widget
    override val compactLayout: Int get() = R.layout.liquid_pill_widget_compact
}
