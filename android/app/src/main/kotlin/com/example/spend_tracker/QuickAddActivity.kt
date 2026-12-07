package com.example.spend_tracker

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.database.sqlite.SQLiteDatabase
import android.os.Bundle
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.core.content.ContextCompat
import es.antonborri.home_widget.HomeWidgetPlugin
import java.text.NumberFormat
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

class QuickAddActivity : Activity() {
    private var txnType = "debit"
    private var payMode = "cash"

    private lateinit var btnSpent: TextView
    private lateinit var btnReceived: TextView
    private lateinit var btnCash: TextView
    private lateinit var btnOnline: TextView
    private lateinit var amountInput: EditText
    private lateinit var remarkInput: EditText
    private val palette by lazy { WidgetAppearance(HomeWidgetPlugin.getData(this)).current(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_quick_add)

        txnType = if (intent?.data?.getQueryParameter("type") == "credit") "credit" else "debit"

        btnSpent = findViewById(R.id.qa_btn_spent)
        btnReceived = findViewById(R.id.qa_btn_received)
        btnCash = findViewById(R.id.qa_btn_cash)
        btnOnline = findViewById(R.id.qa_btn_online)
        amountInput = findViewById(R.id.qa_amount)
        remarkInput = findViewById(R.id.qa_remark)
        palette?.let { colors ->
            findViewById<LinearLayout>(R.id.qa_panel).backgroundTintList =
                ColorStateList.valueOf(colors.surface)
            for (id in intArrayOf(R.id.qa_title, R.id.qa_cancel)) {
                findViewById<TextView>(id).setTextColor(colors.text)
            }
            for (input in listOf(amountInput, remarkInput)) {
                input.backgroundTintList = ColorStateList.valueOf(colors.control)
                input.setTextColor(colors.text)
                input.setHintTextColor(colors.text)
            }
            findViewById<TextView>(R.id.qa_save).apply {
                backgroundTintList = ColorStateList.valueOf(colors.primary)
                setTextColor(colors.onPrimary)
            }
        }

        btnSpent.setOnClickListener {
            txnType = "debit"
            refreshToggles()
        }
        btnReceived.setOnClickListener {
            txnType = "credit"
            refreshToggles()
        }
        btnCash.setOnClickListener {
            payMode = "cash"
            refreshToggles()
        }
        btnOnline.setOnClickListener {
            payMode = "online"
            refreshToggles()
        }

        val chipsLayout = findViewById<LinearLayout>(R.id.qa_chips)
        val quickRemarks = listOf("Tea", "Food", "Petrol", "Grocery", "Recharge", "Mom", "Dad")
        for ((index, label) in quickRemarks.withIndex()) {
            val chip = TextView(this).apply {
                text = label
                textSize = 12f
                setTextColor(palette?.text ?: ContextCompat.getColor(context, R.color.widget_accent))
                setBackgroundResource(R.drawable.widget_button_secondary)
                palette?.let { backgroundTintList = ColorStateList.valueOf(it.control) }
                setPadding(28, 14, 28, 14)
                val lp = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                )
                if (index > 0) lp.marginStart = 14
                layoutParams = lp
                setOnClickListener {
                    remarkInput.setText(label)
                    remarkInput.setSelection(label.length)
                }
            }
            chipsLayout.addView(chip)
        }

        remarkInput.setOnEditorActionListener { _, actionId, _ ->
            if (actionId == EditorInfo.IME_ACTION_DONE) {
                saveEntry()
                true
            } else {
                false
            }
        }

        findViewById<TextView>(R.id.qa_cancel).setOnClickListener { finish() }
        findViewById<TextView>(R.id.qa_save).setOnClickListener { saveEntry() }

        refreshToggles()
        amountInput.requestFocus()
    }

    private fun refreshToggles() {
        palette?.let { colors ->
            fun style(button: TextView, selected: Boolean, foreground: Int = colors.text) {
                button.isSelected = selected
                button.backgroundTintList = ColorStateList.valueOf(
                    if (selected) colors.primary else colors.control
                )
                button.setTextColor(if (selected) colors.onPrimary else foreground)
            }
            style(btnSpent, txnType == "debit", colors.expense)
            style(btnReceived, txnType == "credit", colors.income)
            style(btnCash, payMode == "cash")
            style(btnOnline, payMode == "online")
            return
        }
        val activeText = ContextCompat.getColor(this, R.color.widget_on_accent)
        val inactiveText = ContextCompat.getColor(this, R.color.widget_accent)

        if (txnType == "debit") {
            btnSpent.setBackgroundResource(R.drawable.widget_button_primary)
            btnSpent.setTextColor(activeText)
            btnReceived.setBackgroundResource(R.drawable.widget_button_secondary)
            btnReceived.setTextColor(inactiveText)
        } else {
            btnReceived.setBackgroundResource(R.drawable.widget_button_primary)
            btnReceived.setTextColor(activeText)
            btnSpent.setBackgroundResource(R.drawable.widget_button_secondary)
            btnSpent.setTextColor(inactiveText)
        }

        if (payMode == "cash") {
            btnCash.setBackgroundResource(R.drawable.widget_button_primary)
            btnCash.setTextColor(activeText)
            btnOnline.setBackgroundResource(R.drawable.widget_button_secondary)
            btnOnline.setTextColor(inactiveText)
        } else {
            btnOnline.setBackgroundResource(R.drawable.widget_button_primary)
            btnOnline.setTextColor(activeText)
            btnCash.setBackgroundResource(R.drawable.widget_button_secondary)
            btnCash.setTextColor(inactiveText)
        }
    }

    private fun saveEntry() {
        val amount = amountInput.text.toString().trim().toDoubleOrNull()
        val remarkRaw = remarkInput.text.toString().trim()
        if (amount == null || amount <= 0.0) {
            Toast.makeText(this, "Enter a valid amount", Toast.LENGTH_SHORT).show()
            amountInput.requestFocus()
            return
        }
        if (remarkRaw.isEmpty()) {
            Toast.makeText(this, "Enter a remark", Toast.LENGTH_SHORT).show()
            remarkInput.requestFocus()
            return
        }

        val remark = remarkRaw.lowercase(Locale.getDefault())
        val now = System.currentTimeMillis()
        val dbFile = getDatabasePath("spend.db")
        dbFile.parentFile?.mkdirs()

        val db = SQLiteDatabase.openOrCreateDatabase(dbFile, null)
        db.use {
            it.execSQL(
                """CREATE TABLE IF NOT EXISTS txns(
                    ref TEXT PRIMARY KEY,
                    amount REAL NOT NULL,
                    type TEXT NOT NULL,
                    party TEXT NOT NULL,
                    remark TEXT,
                    date INTEGER NOT NULL,
                    account_key TEXT)"""
            )
            val values = ContentValues().apply {
                put("ref", "manual-$now-${java.util.UUID.randomUUID()}")
                put("amount", amount)
                put("type", txnType)
                put("party", payMode)
                put("remark", remark)
                put("date", now)
            }
            it.beginTransaction()
            try {
                it.insertOrThrow("txns", null, values)
                it.setTransactionSuccessful()
            } finally {
                it.endTransaction()
            }
            updateWidgetFromDb(it)
        }

        val money = formatInr(amount)
        val capRemark = remark.replaceFirstChar { c -> c.uppercase() }
        Toast.makeText(this, "Added $money ($capRemark)", Toast.LENGTH_SHORT).show()
        finish()
    }

    private fun updateWidgetFromDb(db: SQLiteDatabase) {
        val cal = Calendar.getInstance().apply {
            set(Calendar.DAY_OF_MONTH, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val from = cal.timeInMillis
        cal.add(Calendar.MONTH, 1)
        val to = cal.timeInMillis

        var spent = 0.0
        var received = 0.0
        db.rawQuery(
            "SELECT type, SUM(amount) FROM txns WHERE date>=? AND date<? GROUP BY type",
            arrayOf(from.toString(), to.toString())
        ).use { c ->
            while (c.moveToNext()) {
                when (c.getString(0)) {
                    "debit" -> spent = c.getDouble(1)
                    "credit" -> received = c.getDouble(1)
                }
            }
        }

        var topRemark = "No expenses yet"
        db.rawQuery(
            """SELECT remark, SUM(amount) total
               FROM txns
               WHERE type='debit' AND remark IS NOT NULL AND date>=? AND date<?
               GROUP BY remark ORDER BY total DESC LIMIT 1""",
            arrayOf(from.toString(), to.toString())
        ).use { c ->
            if (c.moveToFirst()) {
                val r = c.getString(0) ?: ""
                val total = c.getDouble(1)
                if (r.isNotEmpty()) {
                    val cap = if (r.contains("@")) r else r.replaceFirstChar { it.uppercase() }
                    topRemark = "$cap ${formatInr(total)}"
                }
            }
        }

        val monthLabel = SimpleDateFormat("MMM yyyy", Locale.ENGLISH).format(System.currentTimeMillis())
        getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE).edit().apply {
            putString("spent", formatInr(spent))
            putString("received", formatInr(received))
            putString("top_remark", topRemark)
            putString("month_label", monthLabel)
            apply()
        }

        val manager = AppWidgetManager.getInstance(this)
        for (providerClass in listOf(
            SpendWidgetProvider::class.java,
            SpendMiniWidgetProvider::class.java,
            SpendDisplayWidgetProvider::class.java,
            SpendResizableWidgetProvider::class.java,
            SpendOnlyWidgetProvider::class.java,
            ReceivedOnlyWidgetProvider::class.java,
            LiquidPillWidgetProvider::class.java,
            LiquidCustomWidgetProvider::class.java,
            LiquidSpentWidgetProvider::class.java,
            LiquidReceivedWidgetProvider::class.java
        )) {
            val ids = manager.getAppWidgetIds(ComponentName(this, providerClass))
            val updateIntent = Intent(this, providerClass).apply {
                action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
            }
            sendBroadcast(updateIntent)
        }
    }

    private fun formatInr(amount: Double): String {
        val nf = NumberFormat.getCurrencyInstance(Locale("en", "IN")).apply {
            maximumFractionDigits = 0
        }
        return nf.format(amount)
    }
}
