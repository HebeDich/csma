package com.customservice.custom_service_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

class KeepAliveService : Service() {

    private var currentTitle: String = DEFAULT_TITLE
    private var currentText: String = DEFAULT_TEXT

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        ensureNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action

        if (action == ACTION_STOP) {
            isRunning = false
            try {
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            } catch (e: Exception) {
                Log.w(TAG, "stopForeground failed", e)
            }
            stopSelf()
            return START_NOT_STICKY
        }

        val incomingTitle = intent?.getStringExtra(EXTRA_TITLE)
        if (!incomingTitle.isNullOrBlank()) {
            currentTitle = incomingTitle
        }

        val incomingText = intent?.getStringExtra(EXTRA_TEXT)
        if (!incomingText.isNullOrBlank()) {
            currentText = incomingText
        }

        val inCall = intent?.getBooleanExtra(EXTRA_IN_CALL, false) ?: false
        val displayText = if (inCall && incomingText.isNullOrBlank()) {
            IN_CALL_TEXT
        } else {
            currentText
        }

        val notification = buildNotification(currentTitle, displayText, inCall)
        val serviceType = resolveForegroundServiceType(inCall)

        try {
            ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, serviceType)
            isRunning = true
        } catch (e: Exception) {
            // 兜底 Android 12+ ForegroundServiceStartNotAllowedException / Android 14+ 权限限制等
            Log.e(TAG, "startForeground failed", e)
            isRunning = false
            stopSelf()
            return START_NOT_STICKY
        }

        return START_STICKY
    }

    override fun onTimeout(startId: Int) {
        handleForegroundTimeout(startId, 0)
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        handleForegroundTimeout(startId, fgsType)
    }

    private fun handleForegroundTimeout(startId: Int, fgsType: Int) {
        Log.w(TAG, "Foreground service timed out (startId=$startId, fgsType=$fgsType); stopping gracefully")
        isRunning = false
        try {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        } catch (e: Exception) {
            Log.w(TAG, "stopForeground on timeout failed", e)
        }
        stopSelf()
    }

    override fun onDestroy() {
        isRunning = false
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val channel = NotificationChannel(
                CHANNEL_ID,
                "后台保活服务",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "保持客服消息与语音来电连接畅通"
                enableVibration(false)
                setShowBadge(false)
                setSound(null, null)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun resolveForegroundServiceType(inCall: Boolean): Int {
        return when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE -> {
                val hasRecordAudio = ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.RECORD_AUDIO
                ) == PackageManager.PERMISSION_GRANTED
                if (inCall && hasRecordAudio) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                } else {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                }
            }
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            }
            else -> 0
        }
    }

    private fun buildNotification(title: String, text: String, inCall: Boolean): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(
                if (inCall) NotificationCompat.CATEGORY_CALL else NotificationCompat.CATEGORY_SERVICE
            )
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    companion object {
        private const val TAG = "KeepAliveService"
        const val CHANNEL_ID = "cs_keep_alive"
        const val NOTIFICATION_ID = 1001
        const val ACTION_START = "com.customservice.action.START_KEEP_ALIVE"
        const val ACTION_STOP = "com.customservice.action.STOP_KEEP_ALIVE"
        const val ACTION_UPDATE_CALL = "com.customservice.action.UPDATE_CALL"
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_IN_CALL = "in_call"

        private const val DEFAULT_TITLE = "客服工作台运行中"
        private const val DEFAULT_TEXT = "保持消息与语音来电实时通知"
        private const val IN_CALL_TEXT = "正在进行语音通话"

        @Volatile
        var isRunning: Boolean = false
    }
}
