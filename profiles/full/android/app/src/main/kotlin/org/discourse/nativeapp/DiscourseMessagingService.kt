package org.discourse.nativeapp

import android.Manifest
import android.app.ActivityOptions
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.window.SplashScreen
import com.google.firebase.messaging.Constants.MessageNotificationKeys
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

class DiscourseMessagingService : FirebaseMessagingService() {
    override fun handleIntent(intent: Intent) {
        // FCM's automatic background notification omits our launch options.
        // Route Mothership pushes through onMessageReceived while leaving message
        // deduplication and acknowledgement to the SDK.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            intent.getStringExtra(MessageNotificationKeys.ENABLE_NOTIFICATION) == "1" &&
            !intent.hasExtra(MessageNotificationKeys.NO_UI) &&
            DiscoursePushPayload.url(intent.getStringExtra("payload")) != null
        ) {
            super.handleIntent(Intent(intent).apply {
                removeExtra(MessageNotificationKeys.ENABLE_NOTIFICATION)
            })
        } else {
            super.handleIntent(intent)
        }
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val notifications = getSystemService(NotificationManager::class.java)
        if (!notifications.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) return

        val payload = DiscoursePushPayload.decode(message.data["payload"])
        // Clearing the display flag hides message.notification, but the original
        // title (including the topic name) and body are still in the extras.
        val extras = message.toIntent()
        val title = message.notification?.title ?: extras.getStringExtra(MessageNotificationKeys.TITLE)
            ?: payload?.optString("title")
        val body = message.notification?.body ?: extras.getStringExtra(MessageNotificationKeys.BODY)
            ?: payload?.optString("body")
        if (title.isNullOrBlank() && body.isNullOrBlank()) return

        createNotificationChannel(this)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this).setDefaults(Notification.DEFAULT_ALL)
        }
        builder.setSmallIcon(R.drawable.ic_stat_discourse)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setCategory(Notification.CATEGORY_SOCIAL)
            .setAutoCancel(true)

        val url = DiscoursePushPayload.url(message.data["payload"], message.data["discourse_url"])
        val intent = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (url != null) {
            intent.data = Uri.parse(url)
            intent.putExtra("discourse_url", url)
        }
        // Otherwise Android can show a solid window until Flutter's first frame.
        val options = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ActivityOptions.makeBasic()
                .setSplashScreenStyle(SplashScreen.SPLASH_SCREEN_STYLE_ICON)
                .toBundle()
        } else null
        builder.setContentIntent(PendingIntent.getActivity(
            this, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE, options,
        ))
        notifications.notify(message.messageId ?: url ?: "discourse", 0, builder.build())
    }

    companion object {
        private const val CHANNEL_ID = "discourse_notifications"

        fun cancelDelivered(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val notifications = context.getSystemService(NotificationManager::class.java)
            notifications.activeNotifications
                .filter { it.notification.channelId == CHANNEL_ID }
                .forEach { notifications.cancel(it.tag, it.id) }
        }

        fun createNotificationChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID, context.getString(R.string.notification_channel_name),
                    NotificationManager.IMPORTANCE_DEFAULT,
                ),
            )
        }
    }
}
