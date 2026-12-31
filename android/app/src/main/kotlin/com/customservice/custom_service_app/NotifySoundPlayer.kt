package com.customservice.custom_service_app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/**
 * 通知提示音 / 试听原生播放器（Android）。
 *
 * 为什么不用 audioplayers_android 5.3.0 播提示音（已核对 5.3.0 源码）：
 *  1) MediaPlayerWrapper.start() 只写 playbackParams.setSpeed(rate) 而不调用系统 start()，
 *     在部分国产 ROM / direct-output AudioSink 下不会进入播放态；
 *  2) setSource() 先 mediaPlayer.reset() 再 setDataSource；同时全局 setAudioContext 先把旧的
 *     defaultAudioContext 应用到 AudioManager 再赋新值（顺序颠倒）；
 *  3) FocusManager 申请焦点失败时不回调 onGranted 也不报错，后续 play 全部静默无声。
 *
 * 这里直接用系统标准 MediaPlayer：显式 AudioAttributes + prepareAsync + 显式 start()，
 * 失败通过 MethodChannel 把真实错误返回 Dart（试听时可弹提示），不再静默无声。
 * 音量走媒体通道（USAGE_MEDIA / STREAM_MUSIC）：与媒体音量键一致、不受通知静音策略影响。
 */
class NotifySoundPlayer(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "NotifySoundPlayer"
        private const val CHANNEL_NAME = "com.customservice.app/notify_sound"
        private const val PREPARE_TIMEOUT_MS = 5_000L
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val timeoutTasks = ConcurrentHashMap<MediaPlayer, Runnable>()

    private var chimePlayer: MediaPlayer? = null
    private var ringPlayer: MediaPlayer? = null
    @Volatile private var disposed = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "play" -> {
                val bytes = call.argument<ByteArray>("bytes")
                val name = call.argument<String>("name")?.substringAfterLast('/')
                if (bytes == null || name.isNullOrBlank()) {
                    result.error("bad_args", "name and bytes are required", null)
                    return
                }
                val loop = call.argument<Boolean>("loop") ?: false
                playAsync(name, bytes, loop, result)
            }
            "stop" -> {
                val loop = call.argument<Boolean>("loop") ?: false
                mainHandler.post {
                    if (loop) stopAndReleaseRing() else stopAndReleaseChime()
                    runCatching { result.success(true) }
                }
            }
            "mediaVolume" -> {
                val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                if (am == null) {
                    result.success(null)
                } else {
                    result.success(am.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble())
                }
            }
            else -> result.notImplemented()
        }
    }

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler(this)
    }

    fun dispose() {
        disposed = true
        mainHandler.post {
            stopAndReleaseChime()
            stopAndReleaseRing()
        }
        ioExecutor.shutdownNow()
    }

    private fun playAsync(name: String, bytes: ByteArray, loop: Boolean, result: MethodChannel.Result) {
        if (disposed) {
            runCatching { result.error("disposed", "player already disposed", null) }
            return
        }
        ioExecutor.execute {
            val fileResult = runCatching { writeCacheFile(name, bytes) }
            mainHandler.post {
                if (disposed) {
                    runCatching { result.error("disposed", "player already disposed", null) }
                    return@post
                }
                val file = fileResult.getOrElse { e ->
                    Log.e(TAG, "write sound cache failed: $name", e)
                    runCatching { result.error("asset_error", e.message ?: "cannot write sound $name", null) }
                    return@post
                }
                startMediaPlayer(file, name, loop, result)
            }
        }
    }

    private fun writeCacheFile(name: String, bytes: ByteArray): File {
        val outFile = File(context.cacheDir, "cs_sound_$name")
        if (!outFile.exists() || outFile.length() != bytes.size.toLong()) {
            FileOutputStream(outFile).use { it.write(bytes) }
        }
        return outFile
    }

    private fun startMediaPlayer(file: File, asset: String, loop: Boolean, result: MethodChannel.Result) {
        var replied = false
        var player: MediaPlayer? = null

        fun clearTimeout(mp: MediaPlayer?) {
            if (mp != null) {
                timeoutTasks.remove(mp)?.let { mainHandler.removeCallbacks(it) }
            }
        }

        fun fail(msg: String, release: Boolean) {
            clearTimeout(player)
            player?.let { p ->
                if (p === chimePlayer) chimePlayer = null
                if (p === ringPlayer) ringPlayer = null
                if (release) runCatching { p.release() }
            }
            if (!replied) {
                replied = true
                runCatching { result.error("play_failed", msg, null) }
            }
        }

        try {
            if (loop) stopAndReleaseRing() else stopAndReleaseChime()

            val mp = MediaPlayer()
            player = mp
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            mp.isLooping = loop
            mp.setVolume(1.0f, 1.0f)
            mp.setDataSource(file.absolutePath)
            mp.setOnPreparedListener { p ->
                try {
                    clearTimeout(p)
                    p.start()
                    if (!replied) {
                        replied = true
                        runCatching { result.success(true) }
                    }
                } catch (e: Exception) {
                    Log.e(TAG, "start failed: $asset", e)
                    fail(e.message ?: "start failed", release = true)
                }
            }
            mp.setOnCompletionListener { p ->
                if (!loop) {
                    clearTimeout(p)
                    if (p === chimePlayer) chimePlayer = null
                    runCatching { p.release() }
                }
            }
            mp.setOnErrorListener { p, what, extra ->
                Log.e(TAG, "MediaPlayer onError what=$what extra=$extra asset=$asset")
                fail("MediaPlayer error what=$what extra=$extra", release = false)
                runCatching { p.release() }
                true
            }

            if (loop) ringPlayer = mp else chimePlayer = mp
            val timeoutTask = Runnable { fail("prepare timeout", release = true) }
            timeoutTasks[mp] = timeoutTask
            mp.prepareAsync()
            mainHandler.postDelayed(timeoutTask, PREPARE_TIMEOUT_MS)
        } catch (e: Exception) {
            Log.e(TAG, "setDataSource/prepare failed: $asset", e)
            fail(e.message ?: "prepare failed", release = true)
        }
    }

    private fun stopAndReleaseChime() {
        val p = chimePlayer
        chimePlayer = null
        releasePlayer(p)
    }

    private fun stopAndReleaseRing() {
        val p = ringPlayer
        ringPlayer = null
        releasePlayer(p)
    }

    private fun releasePlayer(p: MediaPlayer?) {
        if (p == null) return
        timeoutTasks.remove(p)?.let { mainHandler.removeCallbacks(it) }
        runCatching { p.release() }
    }
}
