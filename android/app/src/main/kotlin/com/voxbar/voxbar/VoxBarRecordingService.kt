package com.voxbar.voxbar

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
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
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "VoxBar Recording"
        val includeSystem = intent?.getBooleanExtra(EXTRA_INCLUDE_SYSTEM, false) ?: false

        ensureNotificationChannel()
        val notification = buildNotification(title, includeSystem)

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

    private fun buildNotification(title: String, includeSystem: Boolean): Notification {
        val body = if (includeSystem) {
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
        return builder
            .setContentTitle(title)
            .setContentText(body)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .build()
    }
}
