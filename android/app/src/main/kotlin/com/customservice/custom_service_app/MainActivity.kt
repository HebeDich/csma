package com.customservice.custom_service_app

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL_NAME = "com.customservice.app/keep_alive"
        private const val UPDATE_CHANNEL_NAME = "com.customservice.app/update"
    }

    private lateinit var notifySoundPlayer: NotifySoundPlayer

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        notifySoundPlayer = NotifySoundPlayer(this)
        notifySoundPlayer.register(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startKeepAlive" -> {
                        try {
                            val title = call.argument<String>("title")
                            val text = call.argument<String>("text")
                            val intent = Intent(this, KeepAliveService::class.java).apply {
                                action = KeepAliveService.ACTION_START
                                if (!title.isNullOrBlank()) {
                                    putExtra(KeepAliveService.EXTRA_TITLE, title)
                                }
                                if (!text.isNullOrBlank()) {
                                    putExtra(KeepAliveService.EXTRA_TEXT, text)
                                }
                            }
                            ContextCompat.startForegroundService(this, intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }

                    "stopKeepAlive" -> {
                        try {
                            val stopIntent = Intent(this, KeepAliveService::class.java).apply {
                                action = KeepAliveService.ACTION_STOP
                            }
                            if (KeepAliveService.isRunning) {
                                try {
                                    startService(stopIntent)
                                } catch (_: Exception) {
                                    stopService(Intent(this, KeepAliveService::class.java))
                                }
                            } else {
                                stopService(Intent(this, KeepAliveService::class.java))
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }

                    "isKeepAliveRunning" -> {
                        result.success(KeepAliveService.isRunning)
                    }

                    "updateCallState" -> {
                        try {
                            val inCall = call.argument<Boolean>("inCall") ?: false
                            if (KeepAliveService.isRunning) {
                                val intent = Intent(this, KeepAliveService::class.java).apply {
                                    action = KeepAliveService.ACTION_UPDATE_CALL
                                    putExtra(KeepAliveService.EXTRA_IN_CALL, inCall)
                                }
                                ContextCompat.startForegroundService(this, intent)
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }

                    "isIgnoringBatteryOptimizations" -> {
                        try {
                            val ignoring = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                                pm?.isIgnoringBatteryOptimizations(packageName) ?: false
                            } else {
                                true
                            }
                            result.success(ignoring)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }

                    "requestIgnoreBatteryOptimizations" -> {
                        result.success(requestIgnoreBatteryOptimizationsInternal())
                    }

                    "openNotificationSettings" -> {
                        result.success(openNotificationSettingsInternal())
                    }

                    "openAppDetailsSettings" -> {
                        result.success(openAppDetailsSettingsInternal())
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                @Suppress("UNCHECKED_CAST")
                val args = call.arguments as? Map<String, Any>
                try {
                    val handled = AppUpdater.handleMethodCall(this, call.method, args)
                    if (handled != null) result.success(handled) else result.notImplemented()
                } catch (e: Exception) {
                    result.error("update_error", e.message ?: "update operation failed", null)
                }
            }
    }

    override fun onDestroy() {
        if (::notifySoundPlayer.isInitialized) {
            notifySoundPlayer.dispose()
        }
        super.onDestroy()
    }

    @SuppressLint("BatteryLife")
    private fun requestIgnoreBatteryOptimizationsInternal(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val directIntent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                data = Uri.parse("package:$packageName")
            }
            if (tryStartActivity(directIntent)) {
                return true
            }

            val listIntent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            if (tryStartActivity(listIntent)) {
                return true
            }
        }
        return openAppDetailsSettingsInternal()
    }

    private fun openNotificationSettingsInternal(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            }
            if (tryStartActivity(intent)) {
                return true
            }
        }
        return openAppDetailsSettingsInternal()
    }

    private fun openAppDetailsSettingsInternal(): Boolean {
        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.parse("package:$packageName")
        }
        return tryStartActivity(intent)
    }

    private fun tryStartActivity(intent: Intent): Boolean {
        return try {
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }
}
