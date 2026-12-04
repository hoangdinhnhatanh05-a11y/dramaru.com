package com.dramaru.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.NotificationCompat
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

// Active automatically when app/android/app/google-services.json exists at build time.
object PushBridge {
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var cachedToken: String? = null

    @Volatile
    var onToken: ((String) -> Unit)? = null

    fun currentToken(): String? = cachedToken

    fun updateToken(token: String?) {
        val clean = token?.trim().orEmpty()
        if (clean.isEmpty()) return
        cachedToken = clean
        mainHandler.post { onToken?.invoke(clean) }
    }

    fun register(callback: (String?) -> Unit) {
        try {
            FirebaseMessaging.getInstance().token
                .addOnSuccessListener { token ->
                    updateToken(token)
                    callback(cachedToken)
                }
                .addOnFailureListener {
                    callback(cachedToken)
                }
        } catch (_: Throwable) {
            callback(null)
        }
    }
}

class DramaRuMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        super.onNewToken(token)
        PushBridge.updateToken(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        super.onMessageReceived(message)
        val title = message.notification?.title ?: return
        val body = message.notification?.body ?: ""
        val kind = message.data["kind"] ?: "recommendation"
        val channelId = when (kind) {
            "reward" -> "daily_rewards"
            "continueWatching", "preview" -> "watch_reminders"
            else -> "recommendations"
        }
        val channelName = when (channelId) {
            "daily_rewards" -> "Ежедневные подарки"
            "watch_reminders" -> "Продолжить просмотр"
            else -> "Новинки и рекомендации"
        }
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (manager.getNotificationChannel(channelId) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(channelId, channelName, NotificationManager.IMPORTANCE_DEFAULT)
                )
            }
        }
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            for ((k, v) in message.data) {
                putExtra(k, v)
            }
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pending = PendingIntent.getActivity(this, (System.currentTimeMillis() % 100000).toInt(), intent, flags)
        val notification = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
            .setContentIntent(pending)
            .build()
        manager.notify((System.currentTimeMillis() % Int.MAX_VALUE).toInt(), notification)
    }
}
