package com.example.spend_tracker

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import android.os.Build
import android.util.Log
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit

internal object PaymentReminders {
    const val CHANNEL_ID = "payment_reminders"
    const val OWNER_KEY = "active_owner"
    private const val TAG = "future-payment"
    val lock = Any()

    fun preferences(context: Context) =
        context.getSharedPreferences("payment_reminders", Context.MODE_PRIVATE)

    fun notifications(context: Context): NotificationManager =
        context.getSystemService(NotificationManager::class.java)

    fun notificationTag(id: Long) = "$TAG-$id"

    fun enabled(context: Context): Boolean {
        val manager = notifications(context)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Payment reminders", NotificationManager.IMPORTANCE_DEFAULT)
            )
            if (manager.getNotificationChannel(CHANNEL_ID)?.importance ==
                NotificationManager.IMPORTANCE_NONE
            ) return false
        }
        return manager.areNotificationsEnabled() &&
            (Build.VERSION.SDK_INT < 33 ||
                context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED)
    }

    fun register(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        MethodChannel(messenger, "spend_tracker/payment_reminders").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "enabled" -> result.success(enabled(app))
                    "schedule" -> {
                        val owner = requireNotNull(call.argument<String>("owner"))
                        val payments = requireNotNull(call.argument<List<Map<String, Number>>>("payments"))
                        val work = WorkManager.getInstance(app)
                        synchronized(lock) {
                            preferences(app).edit().putString(OWNER_KEY, owner).apply()
                            for (payment in payments) {
                                val id = requireNotNull(payment["id"]).toLong()
                                val day = requireNotNull(payment["day"]).toInt()
                                val at = requireNotNull(payment["at"]).toLong()
                                val tag = notificationTag(id)
                                val input = Data.Builder()
                                    .putLong("id", id)
                                    .putInt("day", day)
                                    .putString("owner", owner)
                                    .build()
                                val request = OneTimeWorkRequest.Builder(PaymentReminderWorker::class.java)
                                    .setInitialDelay(maxOf(0L, at - System.currentTimeMillis()), TimeUnit.MILLISECONDS)
                                    .setInputData(input)
                                    .addTag(TAG)
                                    .addTag(tag)
                                    .build()
                                work.enqueueUniqueWork("$tag-$day", ExistingWorkPolicy.KEEP, request)
                            }
                        }
                        result.success(null)
                    }
                    "cancel" -> {
                        val tag = notificationTag((call.arguments as Number).toLong())
                        synchronized(lock) {
                            WorkManager.getInstance(app).cancelAllWorkByTag(tag)
                            notifications(app).cancel(tag, 0)
                        }
                        result.success(null)
                    }
                    "clear" -> {
                        synchronized(lock) {
                            preferences(app).edit().remove(OWNER_KEY).apply()
                            WorkManager.getInstance(app).cancelAllWorkByTag(TAG)
                            val manager = notifications(app)
                            for (notice in manager.activeNotifications) {
                                if (notice.tag?.startsWith("$TAG-") == true) {
                                    manager.cancel(notice.tag, notice.id)
                                }
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                Log.w("PaymentReminders", "Reminder request failed", error)
                result.error("reminder_unavailable", "Payment reminders are unavailable.", null)
            }
        }
    }
}

class PaymentReminderWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val id = inputData.getLong("id", -1)
        val day = inputData.getInt("day", -1)
        val owner = inputData.getString("owner") ?: return Result.failure()
        val context = applicationContext
        synchronized(PaymentReminders.lock) {
            if (PaymentReminders.preferences(context).getString(PaymentReminders.OWNER_KEY, null) != owner ||
                !PaymentReminders.enabled(context)
            ) return Result.success()

            val databaseFile = context.getDatabasePath("spend.db")
            if (!databaseFile.exists()) return Result.success()

            return try {
                SQLiteDatabase.openDatabase(databaseFile.path, null, SQLiteDatabase.OPEN_READWRITE)
                    .use { db ->
                        db.beginTransaction()
                        try {
                            val where = "id = ? AND owner_uid = ? AND due_day = ? AND paid = 0 AND reminded = 0"
                            val args = arrayOf(id.toString(), owner, day.toString())
                            val pending = db.query(
                                "future_payments", arrayOf("id"), where, args, null, null, null
                            ).use { it.moveToFirst() }
                            if (pending) {
                                postNotification(context, id)
                                db.execSQL("UPDATE future_payments SET reminded = 1 WHERE $where", args)
                            }
                            db.setTransactionSuccessful()
                        } finally {
                            db.endTransaction()
                        }
                    }
                Result.success()
            } catch (error: SQLiteException) {
                Log.w("PaymentReminders", "Could not read the payment reminder", error)
                Result.retry()
            } catch (error: SecurityException) {
                // Android may revoke notification permission while this work is running.
                Result.success()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun postNotification(context: Context, id: Long) {
        val launch = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val openApp = PendingIntent.getActivity(
            context, 0, launch, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(context, PaymentReminders.CHANNEL_ID)
        } else {
            Notification.Builder(context)
        }
        val notification = builder
            .setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentTitle("Payment reminder")
            .setContentText("A planned payment is due soon. Check Future Payments.")
            .setContentIntent(openApp)
            .setAutoCancel(true)
            .build()
        PaymentReminders.notifications(context).notify(PaymentReminders.notificationTag(id), 0, notification)
    }
}
