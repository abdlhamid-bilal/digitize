package de.abdlhamidbilal.ablage

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

const val CHANNEL_WORK = "work"
const val CHANNEL_RESULT = "results"

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        createChannels(applicationContext)
        val app = applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "digitize/background").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> ContextCompat.startForegroundService(app, Intent(app, WorkService::class.java))
                    "stop" -> app.stopService(Intent(app, WorkService::class.java))
                    "notify" -> notify(app, call.argument<Int>("id")!!, call.argument<String>("title")!!, call.argument<String>("text")!!)
                    "askNotifications" -> if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                    ) {
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 71)
                    }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            } catch (e: Exception) {
                result.error("error", e.message, null)
            }
        }
    }
}

fun createChannels(context: Context) {
    if (Build.VERSION.SDK_INT < 26) return
    val manager = context.getSystemService(NotificationManager::class.java)
    // Channels used up to version 1.1.3
    listOf("arbeit", "ergebnis").forEach(manager::deleteNotificationChannel)
    manager.createNotificationChannel(NotificationChannel(CHANNEL_WORK, context.getString(R.string.channel_work), NotificationManager.IMPORTANCE_LOW))
    manager.createNotificationChannel(NotificationChannel(CHANNEL_RESULT, context.getString(R.string.channel_results), NotificationManager.IMPORTANCE_DEFAULT))
}

fun builder(context: Context, channel: String): NotificationCompat.Builder {
    val open = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
    return NotificationCompat.Builder(context, channel)
        .setSmallIcon(R.drawable.ic_notification)
        .setContentIntent(PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE))
}

fun notify(context: Context, id: Int, title: String, text: String) {
    val n = builder(context, CHANNEL_RESULT).setContentTitle(title).setContentText(text)
        .setStyle(NotificationCompat.BigTextStyle().bigText(text)).setAutoCancel(true).build()
    context.getSystemService(NotificationManager::class.java).notify(id, n)
}
