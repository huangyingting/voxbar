package com.voxbar.voxbar

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Foreground Service keeping microphone and AudioPlaybackCapture recording alive
 * while VoxBar is backgrounded or the screen is locked on Android.
 */
class VoxBarRecordingService : Service() {
    companion object {
        const val CHANNEL_ID = "voxbar_recording_channel"
        const val NOTIFICATION_ID = 4201
        const val EXTRA_TITLE = "title"
        const val EXTRA_INCLUDE_SYSTEM = "includeSystemAudio"
        const val EXTRA_BODY = "body"
        const val EXTRA_PAUSE_LABEL = "pauseLabel"
        const val EXTRA_STOP_LABEL = "stopLabel"
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Restarted by Android after the process was killed: nothing is
        // recording any more, so no notification saying it is.
        if (intent == null && !CaptureEngine.isRecording.get()) {
            stopSelf()
            return START_NOT_STICKY
        }
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "VoxBar Recording"
        val includeSystem = intent?.getBooleanExtra(EXTRA_INCLUDE_SYSTEM, false) ?: false

        ensureNotificationChannel()
        val notification = buildNotification(
            title,
            includeSystem,
            intent?.getStringExtra(EXTRA_BODY),
            intent?.getStringExtra(EXTRA_PAUSE_LABEL) ?: "Pause",
            intent?.getStringExtra(EXTRA_STOP_LABEL) ?: "Stop",
        )

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val serviceType = if (includeSystem) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            } else {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            try {
                startForeground(NOTIFICATION_ID, notification, serviceType)
            } catch (_: SecurityException) {
                // On Android 14+, MEDIA_PROJECTION type requires an active grant;
                // gracefully fall back to microphone-only foreground notification.
                try {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                    )
                } catch (_: Exception) {
                    stopSelf()
                }
            }
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_STICKY
    }

    override fun onDestroy() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        super.onDestroy()
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val mgr = getSystemService(NotificationManager::class.java)
            val existing = mgr?.getNotificationChannel(CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "VoxBar Live Recording",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Active while VoxBar records and transcribes meetings locally."
                }
                mgr?.createNotificationChannel(channel)
            }
        }
    }

    /** Opens VoxBar with [action] (handled in Dart as a quick action). */
    private fun activityIntent(action: String?, requestCode: Int): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            if (action != null) this.action = action
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        return PendingIntent.getActivity(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun buildNotification(
        title: String,
        includeSystem: Boolean,
        body: String?,
        pauseLabel: String,
        stopLabel: String,
    ): Notification {
        val text = body ?: if (includeSystem) {
            "Recording microphone + system audio locally"
        } else {
            "Recording microphone locally"
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        // Pause and Stop from the notification shade and the lock screen;
        // tapping the notification returns to the note.
        @Suppress("DEPRECATION")
        return builder
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_stat_voxbar)
            .setOngoing(true)
            .setUsesChronometer(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(activityIntent(null, 4301))
            .addAction(
                Notification.Action.Builder(
                    android.R.drawable.ic_media_pause,
                    pauseLabel,
                    activityIntent(MainActivity.ACTION_TOGGLE_PAUSE, 4302)
                ).build()
            )
            .addAction(
                Notification.Action.Builder(
                    android.R.drawable.ic_menu_close_clear_cancel,
                    stopLabel,
                    activityIntent(MainActivity.ACTION_STOP_RECORDING, 4303)
                ).build()
            )
            .build()
    }
}
